#!/system/bin/sh
# island_guard.sh - keep "island mode" enforced while /data/adb/lock_guard.island exists
#   started by island_mode.sh on (and by service.d/island_guard_boot.sh after a reboot)
#
#   v2 (low power, 2026-12-28 19:26):
#     - event driven: busybox inotifyd watches /data/system/users/0 for changes; every rewrite of
#       settings_global.xml (wifi_on / bluetooth_on / adb_wifi_enabled / *_scan_always_enabled ...)
#       triggers island_guard_event.sh -> "island_guard.sh tick" (debounced to 1/s)
#     - slow safety tick every 30 s (covers things that do not touch global settings, e.g. cellular
#       network types, mobile data, and any missed event)
#     - idle cost: guard shell sleeps in 5 s steps, inotifyd blocks in the kernel -> ~1% of one core
#       (v1 polled with 6 Java "settings/cmd" spawns every second: measured 35% of one core)
#   tick: reverts anything the user turns back on:
#     Wi-Fi (wifi_on=1 -> svc wifi disable)          + wifi_scan_always_enabled -> 0
#     Bluetooth (bluetooth_on=1 -> cmd bluetooth_manager disable) + ble_scan_always_enabled -> 0
#     wireless ADB (adb_wifi_enabled=1 -> 0)
#     cellular network types (anything != UMTS -> UMTS-only mask)
#     mobile data (svc data disable)
#   exits by itself when the state file is gone (island off) or when killed by island_mode.sh off

STATE=/data/adb/lock_guard.island
PID=/data/adb/lock_guard.island.pid
IPID=/data/adb/lock_guard.island.inot.pid
LAST=/data/adb/lock_guard.island.last
LOG=/data/adb/lock_guard.log
BB=/data/adb/magisk/busybox
MASK_NONE=00000000000000000100
EVENT=/data/adb/island_guard_event.sh

log() { echo "$(date '+%Y-%m-%d %H:%M:%S') island-guard: $*" >> "$LOG"; }

ensure_block() {
  if ! iptables -w -C OUTPUT -j ISLAND_BLOCK 2>/dev/null; then
    iptables -w -N ISLAND_BLOCK 2>/dev/null
    iptables -w -C ISLAND_BLOCK ! -o lo -j REJECT 2>/dev/null || iptables -w -A ISLAND_BLOCK ! -o lo -j REJECT 2>/dev/null
    iptables -w -I OUTPUT 1 -j ISLAND_BLOCK 2>/dev/null
  fi
  if ! ip6tables -w -C OUTPUT -j ISLAND_BLOCK6 2>/dev/null; then
    ip6tables -w -N ISLAND_BLOCK6 2>/dev/null
    ip6tables -w -C ISLAND_BLOCK6 ! -o lo -j REJECT 2>/dev/null || ip6tables -w -A ISLAND_BLOCK6 ! -o lo -j REJECT 2>/dev/null
    ip6tables -w -I OUTPUT 1 -j ISLAND_BLOCK6 2>/dev/null
  fi
  if ! iptables -w -C INPUT -j ISLAND_IN 2>/dev/null; then
    iptables -w -N ISLAND_IN 2>/dev/null
    iptables -w -C ISLAND_IN ! -i lo -j DROP 2>/dev/null || iptables -w -A ISLAND_IN ! -i lo -j DROP 2>/dev/null
    iptables -w -I INPUT 1 -j ISLAND_IN 2>/dev/null
  fi
  if ! ip6tables -w -C INPUT -j ISLAND_IN6 2>/dev/null; then
    ip6tables -w -N ISLAND_IN6 2>/dev/null
    ip6tables -w -C ISLAND_IN6 ! -i lo -j DROP 2>/dev/null || ip6tables -w -A ISLAND_IN6 ! -i lo -j DROP 2>/dev/null
    ip6tables -w -I INPUT 1 -j ISLAND_IN6 2>/dev/null
  fi
}

do_tick() {
  ensure_block
  # one `settings list global` instead of five `settings get` spawns
  _wifi=""; _bt=""; _ws=""; _bs=""; _aw=""
  while IFS='=' read -r _k _v; do
    case "$_k" in
      wifi_on) _wifi="$_v" ;;
      bluetooth_on) _bt="$_v" ;;
      wifi_scan_always_enabled) _ws="$_v" ;;
      ble_scan_always_enabled) _bs="$_v" ;;
      adb_wifi_enabled) _aw="$_v" ;;
    esac
  done <<EOF
$(settings list global 2>/dev/null)
EOF
  # Wi-Fi: radio + background scanning
  if [ "$_wifi" = "1" ]; then
    svc wifi disable >/dev/null 2>&1
    log "wifi turned on -> disabled again"
  fi
  if [ "$_ws" != "0" ]; then
    settings put global wifi_scan_always_enabled 0 >/dev/null 2>&1
    log "wifi_scan_always_enabled reset to 0"
  fi
  # Bluetooth: radio + background BLE scanning
  if [ "$_bt" = "1" ]; then
    cmd bluetooth_manager disable >/dev/null 2>&1
    log "bluetooth turned on -> disabled again"
  fi
  if [ "$_bs" != "0" ]; then
    settings put global ble_scan_always_enabled 0 >/dev/null 2>&1
    log "ble_scan_always_enabled reset to 0"
  fi
  # wireless ADB
  if [ "$_aw" = "1" ]; then
    settings put global adb_wifi_enabled 0 >/dev/null 2>&1
    log "adb_wifi_enabled turned on -> set to 0"
  fi
  # cellular: must stay UMTS-only (shows "No service")
  nt=$(cmd phone get-allowed-network-types-for-users 2>/dev/null | head -1)
  if [ "$nt" != "UMTS" ]; then
    cmd phone set-allowed-network-types-for-users -s 0 "$MASK_NONE" >/dev/null 2>&1
    log "network types reset to UMTS-only (was: $nt)"
  fi
  # mobile data off
  svc data disable >/dev/null 2>&1
}

do_run() {
  echo $$ > "$PID"
  log "guard started pid=$$ (event-driven + 30s safety tick)"
  if [ -f "$EVENT" ]; then
    $BB inotifyd "$EVENT" /data/system/users/0:m >/dev/null 2>&1 &
    echo $! > "$IPID"
  fi
  while [ -f "$STATE" ]; do
    do_tick
    # event watcher can die on its own (inotifyd killed/OOM): restart it so re-enables are caught within ~1s
    _ip=""; [ -f "$IPID" ] && read _ip < "$IPID"
    if [ -f "$EVENT" ] && { [ -z "$_ip" ] || ! kill -0 "$_ip" 2>/dev/null; }; then
      $BB inotifyd "$EVENT" /data/system/users/0:m >/dev/null 2>&1 &
      echo $! > "$IPID"
    fi
    _k=0
    while [ "$_k" -lt 6 ] && [ -f "$STATE" ]; do $BB sleep 5; _k=$((_k+1)); done
  done
  _ip=""; [ -f "$IPID" ] && read _ip < "$IPID"
  case "$_ip" in ''|*[!0-9]*) ;; *) kill "$_ip" 2>/dev/null ;; esac
  rm -f "$IPID" "$PID" "$LAST"
  log "guard exit (island off)"
}

case "$1" in
  tick) do_tick ;;
  *) do_run ;;
esac
