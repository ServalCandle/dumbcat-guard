#!/system/bin/sh
# island_mode.sh - "Island mode": cut every external link WITHOUT airplane mode
#   cellular : restrict allowed network types to UMTS only (this SIM/network has no UMTS) -> phone shows "No service"
#              (airplane mode stays off; toggling airplane mode on/off keeps "No service")
#   Wi-Fi    : svc wifi disable + wifi_scan_always_enabled 0 (hotspot stops as well; no networks found,
#              and "scanning always available" background scans are stopped too)
#   Bluetooth: cmd bluetooth_manager disable + ble_scan_always_enabled 0 (adapter really OFF: BLE_ON would
#              otherwise remain because of background BLE scanning; nothing found / not discoverable)
#   data     : svc data disable (on top of no service)
#   wireless ADB: adb_wifi_enabled 0; off restores it only after Wi-Fi is connected (then toggles 0 -> 1
#              so adbd actually opens its TLS port on Android 11+ / LineageOS)
#   USB data : cut (charging only), NO auto-restore in island mode: stays cut until island mode is turned off
#              (usbcut 0 -> /data/adb/lock_guard.usbcut holds exp=0; island_mode.sh off restores it)
#   guard    : island_guard.sh (event-driven via inotifyd on settings_global.xml + 30 s safety tick)
#              reverts any manual re-enable while island is on
#              (Wi-Fi / Bluetooth / wireless ADB / scan-always / network types / mobile data)
# usage: island_mode.sh on | off | status
# state file: /data/adb/lock_guard.island

STATE=/data/adb/lock_guard.island
LG=/data/adb/lock_guard.sh
LOG=/data/adb/lock_guard.log
BB=/data/adb/magisk/busybox
GUARD=/data/adb/island_guard.sh
GPID=/data/adb/lock_guard.island.pid
IPID=/data/adb/lock_guard.island.inot.pid
# egress block: even if a radio gets turned on in Settings before the guard reacts,
# nothing can leave the phone (loopback stays open for the panels/App)
BLOCK_CHAIN=ISLAND_BLOCK
BLOCK_CHAIN6=ISLAND_BLOCK6
BLOCK_IN=ISLAND_IN
BLOCK_IN6=ISLAND_IN6

block_on() {
  # outbound: reject everything that is not loopback (fast failure, no data leaves)
  if ! iptables -w -C OUTPUT -j "$BLOCK_CHAIN" 2>/dev/null; then
    iptables -w -N "$BLOCK_CHAIN" 2>/dev/null
    iptables -w -C "$BLOCK_CHAIN" ! -o lo -j REJECT 2>/dev/null || iptables -w -A "$BLOCK_CHAIN" ! -o lo -j REJECT 2>/dev/null
    iptables -w -I OUTPUT 1 -j "$BLOCK_CHAIN" 2>/dev/null
  fi
  if ! ip6tables -w -C OUTPUT -j "$BLOCK_CHAIN6" 2>/dev/null; then
    ip6tables -w -N "$BLOCK_CHAIN6" 2>/dev/null
    ip6tables -w -C "$BLOCK_CHAIN6" ! -o lo -j REJECT 2>/dev/null || ip6tables -w -A "$BLOCK_CHAIN6" ! -o lo -j REJECT 2>/dev/null
    ip6tables -w -I OUTPUT 1 -j "$BLOCK_CHAIN6" 2>/dev/null
  fi
  # inbound: silently drop anything arriving on a non-loopback interface (no replies -> no probing)
  if ! iptables -w -C INPUT -j "$BLOCK_IN" 2>/dev/null; then
    iptables -w -N "$BLOCK_IN" 2>/dev/null
    iptables -w -C "$BLOCK_IN" ! -i lo -j DROP 2>/dev/null || iptables -w -A "$BLOCK_IN" ! -i lo -j DROP 2>/dev/null
    iptables -w -I INPUT 1 -j "$BLOCK_IN" 2>/dev/null
  fi
  if ! ip6tables -w -C INPUT -j "$BLOCK_IN6" 2>/dev/null; then
    ip6tables -w -N "$BLOCK_IN6" 2>/dev/null
    ip6tables -w -C "$BLOCK_IN6" ! -i lo -j DROP 2>/dev/null || ip6tables -w -A "$BLOCK_IN6" ! -i lo -j DROP 2>/dev/null
    ip6tables -w -I INPUT 1 -j "$BLOCK_IN6" 2>/dev/null
  fi
}

block_off() {
  iptables -w -D OUTPUT -j "$BLOCK_CHAIN" 2>/dev/null
  iptables -w -F "$BLOCK_CHAIN" 2>/dev/null
  iptables -w -X "$BLOCK_CHAIN" 2>/dev/null
  ip6tables -w -D OUTPUT -j "$BLOCK_CHAIN6" 2>/dev/null
  ip6tables -w -F "$BLOCK_CHAIN6" 2>/dev/null
  ip6tables -w -X "$BLOCK_CHAIN6" 2>/dev/null
  iptables -w -D INPUT -j "$BLOCK_IN" 2>/dev/null
  iptables -w -F "$BLOCK_IN" 2>/dev/null
  iptables -w -X "$BLOCK_IN" 2>/dev/null
  ip6tables -w -D INPUT -j "$BLOCK_IN6" 2>/dev/null
  ip6tables -w -F "$BLOCK_IN6" 2>/dev/null
  ip6tables -w -X "$BLOCK_IN6" 2>/dev/null
}

# bitmasks for cmd phone set-allowed-network-types-for-users
MASK_NONE=00000000000000000100   # UMTS only -> this SIM/network has no UMTS -> OUT_OF_SERVICE, not emergency-only -> UI shows "No service"
MASK_FULL=11001111101111111111   # default: NR|LTE|LTE_CA|CDMA|EVDO|GSM|WCDMA families

log() { echo "$(date '+%Y-%m-%d %H:%M:%S') island: $*" >> "$LOG"; }

is_on() { [ -f "$STATE" ]; }

get_state() { sed -n "s/^$1=//p" "$STATE" 2>/dev/null | head -1; }

# Wi-Fi really connected (not just a stale address on wlan0). Prefer `cmd wifi status`;
# fall back to an IPv4 address on wlan0 when cmd wifi is unavailable.
_wifi_connected() {
  _ws=$(cmd wifi status 2>/dev/null)
  case "$_ws" in
    *"Wifi is connected"*|*"Wi-Fi is connected"*) return 0 ;;
    *"Wifi is "*|*"Wi-Fi is "*) return 1 ;;
  esac
  ip -4 addr show wlan0 2>/dev/null | grep -q "inet "
}

# names_to_mask "GPRS|EDGE|...|NR" -> 20-char bitmask (bit 20 NR .. bit 1 GPRS),
# the format cmd phone set-allowed-network-types-for-users expects.
names_to_mask() {
  _m=""
  _b=20
  while [ "$_b" -ge 1 ]; do
    _n=""
    case "$_b" in
      20) _n=NR ;; 19) _n=LTE_CA ;; 17) _n=TD_SCDMA ;; 16) _n=GSM ;; 15) _n="HSPA+" ;;
      14) _n="CDMA - eHRPD" ;; 13) _n=LTE ;; 12) _n="CDMA - EvDo rev. B" ;;
      10) _n=HSPA ;; 9) _n=HSUPA ;; 8) _n=HSDPA ;; 7) _n="CDMA - 1xRTT" ;;
      6) _n="CDMA - EvDo rev. A" ;; 5) _n="CDMA - EvDo rev. 0" ;; 4) _n=CDMA ;;
      3) _n=UMTS ;; 2) _n=EDGE ;; 1) _n=GPRS ;;
    esac
    _bit=0
    if [ -n "$_n" ]; then
      case "|$1|" in *"|$_n|"*) _bit=1 ;; esac
    fi
    _m="$_m$_bit"
    _b=$((_b - 1))
  done
  printf '%s' "$_m"
}

do_on() {
  if ! is_on; then
    w=$(settings get global wifi_on 2>/dev/null); case "$w" in 0|1) ;; *) w=1 ;; esac
    b=$(settings get global bluetooth_on 2>/dev/null); case "$b" in 0|1) ;; *) b=1 ;; esac
    d=$(settings get global mobile_data 2>/dev/null); case "$d" in 0|1) ;; *) d=1 ;; esac
    aw=$(settings get global adb_wifi_enabled 2>/dev/null); case "$aw" in 0|1) ;; *) aw=0 ;; esac
    ws=$(settings get global wifi_scan_always_enabled 2>/dev/null); case "$ws" in 0|1) ;; *) ws=1 ;; esac
    bs=$(settings get global ble_scan_always_enabled 2>/dev/null); case "$bs" in 0|1) ;; *) bs=1 ;; esac
    nm=$(cmd phone get-allowed-network-types-for-users 2>/dev/null | head -1)
    nmask=$(names_to_mask "$nm")
    case "$nmask" in
      ""|*[!01]*) nmask=$MASK_FULL ;;
    esac
    [ "${#nmask}" = "20" ] || nmask=$MASK_FULL
    {
      echo "wifi=$w"
      echo "bt=$b"
      echo "data=$d"
      echo "adbwifi=$aw"
      echo "wscan=$ws"
      echo "bscan=$bs"
      echo "nettypes=$nm"
      echo "netmask=$nmask"
    } > "$STATE"
  fi
  # wireless debugging off
  settings put global adb_wifi_enabled 0 >/dev/null 2>&1
  # cellular: restrict to GPRS only -> no service (no airplane mode involved)
  cmd phone set-allowed-network-types-for-users -s 0 "$MASK_NONE" >/dev/null 2>&1
  svc data disable >/dev/null 2>&1
  # stop background Wi-Fi / BLE scanning ("scanning always available") first, then switch radios off
  settings put global wifi_scan_always_enabled 0 >/dev/null 2>&1
  settings put global ble_scan_always_enabled 0 >/dev/null 2>&1
  # Wi-Fi + hotspot off, Bluetooth off
  svc wifi disable >/dev/null 2>&1
  cmd bluetooth_manager disable >/dev/null 2>&1
  # block all non-loopback egress (covers the sub-second window before the guard disables a radio)
  block_on
  # cut USB data (charging only); NO auto-restore timer in island mode: stays cut until island mode is turned off
  sh "$LG" usbcut 0 >/dev/null 2>&1
  exp=$(cat /data/adb/lock_guard.usbcut 2>/dev/null)
  case "$exp" in ''|*[!0-9]*) exp=0 ;; esac
  grep -v '^exp=' "$STATE" > "$STATE.tmp" 2>/dev/null
  echo "exp=$exp" >> "$STATE.tmp"
  mv "$STATE.tmp" "$STATE"
  # start the enforcement guard (idempotent): reverts manual Wi-Fi / Bluetooth / wireless ADB re-enable
  gp=""; [ -f "$GPID" ] && read gp < "$GPID"
  gok=0
  if [ -n "$gp" ] && kill -0 "$gp" 2>/dev/null; then
    if tr '\0' ' ' < "/proc/$gp/cmdline" 2>/dev/null | grep -q island_guard; then gok=1; fi
  fi
  # pid file can be stale/overwritten (watchdog may have started a guard first)
  [ "$gok" = "0" ] && $BB pgrep -f "island_guard.sh\$" >/dev/null 2>&1 && gok=1
  if [ "$gok" = "0" ] && [ -f "$GUARD" ]; then
    $BB setsid sh "$GUARD" >/dev/null 2>&1 < /dev/null &
  fi
  log "ON (usbcut no-auto-restore exp=$exp)"
  echo "OK island on exp=$exp"
}

do_off() {
  is_on || { echo "OK island already off"; return 0; }
  # stop the enforcement guard first (and its inotifyd child), wait until both are really gone,
  # so they cannot re-disable radios we restore below
  for _pf in "$GPID" "$IPID"; do
    _p=""; [ -f "$_pf" ] && read _p < "$_pf"
    case "$_p" in ''|*[!0-9]*) ;; *) kill "$_p" 2>/dev/null ;; esac
  done
  # also catch stray copies (pid file can only name one guard)
  $BB pkill -f "island_guard.sh\$" 2>/dev/null
  $BB pkill -f "island_guard_event.sh" 2>/dev/null
  _i=0
  while [ "$_i" -lt 25 ]; do
    _alive=0
    for _pf in "$GPID" "$IPID"; do
      _p=""; [ -f "$_pf" ] && read _p < "$_pf"
      case "$_p" in ''|*[!0-9]*) ;; *) kill -0 "$_p" 2>/dev/null && _alive=1 ;; esac
    done
    $BB pgrep -f "island_guard.sh\$" >/dev/null 2>&1 && _alive=1
    [ "$_alive" = "0" ] && break
    $BB sleep 0.1; _i=$((_i+1))
  done
  rm -f "$GPID" "$IPID" /data/adb/lock_guard.island.last
  block_off
  w=$(get_state wifi); case "$w" in 0|1) ;; *) w=1 ;; esac
  b=$(get_state bt); case "$b" in 0|1) ;; *) b=1 ;; esac
  d=$(get_state data); case "$d" in 0|1) ;; *) d=1 ;; esac
  aw=$(get_state adbwifi); case "$aw" in 0|1) ;; *) aw=0 ;; esac
  ws=$(get_state wscan); case "$ws" in 0|1) ;; *) ws=1 ;; esac
  bs=$(get_state bscan); case "$bs" in 0|1) ;; *) bs=1 ;; esac
  # cellular: restore the allowed network types that were set before island mode
  nm=$(get_state netmask)
  case "$nm" in
    ""|*[!01]*) nm=$MASK_FULL ;;
  esac
  [ "${#nm}" = "20" ] || nm=$MASK_FULL
  cmd phone set-allowed-network-types-for-users -s 0 "$nm" >/dev/null 2>&1
  # restore scan-always flags to their saved values
  settings put global wifi_scan_always_enabled "$ws" >/dev/null 2>&1
  settings put global ble_scan_always_enabled "$bs" >/dev/null 2>&1
  # restore radios explicitly
  if [ "$w" = "1" ]; then svc wifi enable >/dev/null 2>&1; else svc wifi disable >/dev/null 2>&1; fi
  if [ "$b" = "1" ]; then cmd bluetooth_manager enable >/dev/null 2>&1; else cmd bluetooth_manager disable >/dev/null 2>&1; fi
  if [ "$d" = "1" ]; then svc data enable >/dev/null 2>&1; else svc data disable >/dev/null 2>&1; fi
  # restore wireless debugging
  # Android 11+ adbd only opens its TLS port when Wi-Fi is already connected: setting adb_wifi_enabled=1
  # while wlan0 is still connecting leaves "enabled=true, tls_port=0" and no mDNS entry (seen on LineageOS 24).
  # So wait until Wi-Fi is really connected, then toggle 0 -> 1 and give adbd a moment to open the port
  # (retry the toggle if Wi-Fi roamed / adbd missed it).
  if [ "$aw" = "1" ]; then
    settings put global adb_enabled 1 >/dev/null 2>&1
    _up=0
    if [ "$w" = "1" ]; then
      _i=0
      while [ "$_i" -lt 30 ]; do
        if _wifi_connected; then _up=1; break; fi
        $BB sleep 0.5; _i=$((_i+1))
      done
    fi
    if [ "$_up" = "1" ]; then
      _a=0
      while [ "$_a" -lt 3 ]; do
        settings put global adb_wifi_enabled 0 >/dev/null 2>&1
        $BB sleep 0.5
        settings put global adb_wifi_enabled 1 >/dev/null 2>&1
        _i=0
        while [ "$_i" -lt 12 ]; do
          dumpsys adb 2>/dev/null | grep -Eq 'tls_port=[1-9]' && break
          $BB sleep 0.5; _i=$((_i+1))
        done
        dumpsys adb 2>/dev/null | grep -Eq 'tls_port=[1-9]' && break
        _a=$((_a+1))
        $BB sleep 1
      done
    else
      settings put global adb_wifi_enabled 0 >/dev/null 2>&1
      $BB sleep 0.5
      settings put global adb_wifi_enabled 1 >/dev/null 2>&1
    fi
  fi
  # restore USB data
  sh "$LG" usbcut off >/dev/null 2>&1
  rm -f "$STATE"
  log "OFF (restored wifi=$w bt=$b data=$d adbwifi=$aw wscan=$ws bscan=$bs netmask=$nm)"
  echo "OK island off"
}

case "$1" in
  on) do_on ;;
  off) do_off ;;
  status)
    if is_on; then
      echo "island: on"
      if iptables -w -C OUTPUT -j "$BLOCK_CHAIN" 2>/dev/null && iptables -w -C INPUT -j "$BLOCK_IN" 2>/dev/null; then echo "net-block: on (in+out)"; else echo "net-block: off/partial"; fi
      cat "$STATE"
      gp=""; [ -f "$GPID" ] && read gp < "$GPID"
      if [ -n "$gp" ] && kill -0 "$gp" 2>/dev/null; then echo "guard: $gp (alive)"; else echo "guard: not running"; fi
      ip=""; [ -f "$IPID" ] && read ip < "$IPID"
      if [ -n "$ip" ] && kill -0 "$ip" 2>/dev/null; then echo "inotifyd: $ip (alive)"; else echo "inotifyd: not running"; fi
    else
      echo "island: off"
    fi
    ;;
  *) echo "usage: $0 {on|off|status}" ;;
esac
