#!/system/bin/sh
# lock panel CGI backend (busybox httpd, 127.0.0.1:8098)

LG=/data/adb/lock_guard.sh
SESS_DIR=/data/adb/lock_guard.sessions
KEYFILE=/data/adb/lock_guard.key
USBCUT=/data/adb/lock_guard.usbcut
APPLIED=/data/adb/lock_guard.applied
ADBKEYS=/data/misc/adb/adb_keys
ADBTMP=/data/misc/adb/adb_temp_keys.xml
QS="$QUERY_STRING"
# optional X SIM spoof (XSimSpoof legacy Xposed module, needs Vector running)
VECTOR_CLI=/data/adb/modules/zygisk_vector/cli
XSIM_PKG=com.servalcandle.xsim
XSIM_CACHE=/data/adb/lock_guard.xsim.state
XSIM_CACHE_TS=/data/adb/lock_guard.xsim.state.ts
BB=/data/adb/magisk/busybox
XSIM_RUN=0
XSIM_EN=0
xsim_err=""

# CSRF guard: only the two local panel origins may call this API (8098 itself,
# 8099 main panel guard card). Foreign Origin/Referer is refused, and every
# call must be POST, so a random web page in the phone browser can't act.
_csrf=""
case "${HTTP_ORIGIN:-}" in
  "") case "${HTTP_REFERER:-}" in
        ""|http://127.0.0.1:8098/*|http://localhost:8098/*|http://127.0.0.1:8099/*|http://localhost:8099/*) ;;
        *) _csrf=1 ;;
      esac ;;
  http://127.0.0.1:8098|http://localhost:8098|http://127.0.0.1:8099|http://localhost:8099) ;;
  *) _csrf=1 ;;
esac
if [ -n "$_csrf" ] || [ "$REQUEST_METHOD" != "POST" ]; then
  printf 'Content-Type: application/json; charset=utf-8\r\n'
  printf 'Cache-Control: no-store\r\n\r\n'
  printf '{"ok":false,"error":"forbidden"}'
  exit 0
fi

if [ "$REQUEST_METHOD" = "POST" ]; then
  case "$CONTENT_TYPE" in
    *application/x-www-form-urlencoded*)
      _body=$(cat)
      if [ -n "$_body" ]; then
        if [ -n "$QS" ]; then QS="$QS&$_body"; else QS="$_body"; fi
      fi
      ;;
  esac
fi

url_decode() {
  printf '%b' "$(printf '%s' "$1" | sed -e 's/+/ /g' -e 's/%\([0-9A-Fa-f][0-9A-Fa-f]\)/\\x\1/g')"
}

get_param() {
  _key="$1"
  _rest="$QS"
  while [ -n "$_rest" ]; do
    _pair="${_rest%%&*}"
    case "$_rest" in *"&"*) _rest="${_rest#*&}" ;; *) _rest="" ;; esac
    case "$_pair" in
      "$_key"=*) url_decode "${_pair#*=}"; return 0 ;;
    esac
  done
  return 1
}

jesc() {
  printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' | tr -d '\r\n'
}

key_hash() {
  printf '%s' "$1" | sha256sum | cut -c1-16
}

# Android's own ADB key fingerprint: MD5 of the base64-decoded key blob,
# uppercase hex separated by colons (same value shown in the USB debugging dialog)
adb_fp() {
  printf '%s' "$1" | base64 -d 2>/dev/null | md5sum 2>/dev/null | cut -d' ' -f1 \
    | tr 'a-f' 'A-F' | sed -e 's/../&:/g' -e 's/:$//'
}

# Remove one key (id = key_hash) or all keys. We ask system_server's
# AdbDebuggingManager (IAdbManager via `service call adb`) to forget the key:
# it owns the in-memory keystore (adb_temp_keys.xml) and rewrites adb_keys from
# it, so editing the files alone gets undone on the next "Allow USB debugging".
#   transaction 7 = unpairDevice(String fingerprint)
#   transaction 3 = clearDebuggingKeys()
# File edits + adbd restart are kept only as a fallback for keys that are in
# adb_keys but unknown to the keystore.
drop_adbkeys() {
  _id="$1"
  _all="$2"
  if [ "$_all" = "1" ]; then
    echo "$(date '+%Y-%m-%d %H:%M:%S') adb_keys clear all (panel)" >> /data/adb/lock_guard.log
    # let this HTTP response flush first; clearDebuggingKeys() also cycles adbd
    (
      sleep 1
      service call adb 3 >/dev/null 2>&1
      sleep 1
      if [ -f "$ADBKEYS" ] || [ -f "$ADBTMP" ]; then
        rm -f "$ADBKEYS" "$ADBTMP"
        setprop ctl.restart adbd
      fi
    ) >/dev/null 2>&1 </dev/null &
    return 0
  fi
  [ -f "$ADBKEYS" ] || return 0
  _k=""
  _found=""
  while IFS= read -r _l || [ -n "$_l" ]; do
    [ -n "$_l" ] || continue
    _kk="${_l%% *}"
    if [ "$(key_hash "$_kk")" = "$_id" ]; then _k="$_kk"; _found="$_l"; break; fi
  done < "$ADBKEYS"
  [ -n "$_found" ] || return 0
  _fp=$(adb_fp "$_k")
  echo "$(date '+%Y-%m-%d %H:%M:%S') adb_keys remove id=$_id fp=$_fp (panel)" >> /data/adb/lock_guard.log
  (
    sleep 1
    [ -n "$_fp" ] && service call adb 7 s16 "$_fp" >/dev/null 2>&1
    sleep 1
    # fallback: key still listed -> it was not in the keystore, drop the line by hand
    if [ -f "$ADBKEYS" ] && grep -qF "$_k" "$ADBKEYS" 2>/dev/null; then
      _tmp="${ADBKEYS}.tmp.$$"
      grep -vF "$_k" "$ADBKEYS" > "$_tmp" 2>/dev/null
      cat "$_tmp" > "$ADBKEYS" 2>/dev/null
      rm -f "$_tmp"
      chown system:shell "$ADBKEYS" 2>/dev/null
      chmod 640 "$ADBKEYS" 2>/dev/null
    fi
    setprop ctl.restart adbd
  ) >/dev/null 2>&1 </dev/null &
  return 0
}

# ---- X SIM spoof state (Vector must be running; 60 s cache, same as the main 8099 panel) ----
xsim_running() {
  if [ -x "$BB" ] && $BB pidof vectord >/dev/null 2>&1; then return 0; fi
  pidof vectord >/dev/null 2>&1
}
xsim_refresh() {
  XSIM_RUN=0
  xsim_running && XSIM_RUN=1
  XSIM_EN=0
  if [ "$XSIM_RUN" = "1" ] && [ -f "$VECTOR_CLI" ]; then
    _out=$(sh "$VECTOR_CLI" modules ls --json 2>/dev/null | tr -d '\n ')
    printf '%s' "$_out" | grep -qE "\"PACKAGE\":\"$XSIM_PKG\",\"UID\":[0-9]+,\"STATUS\":\"enabled\"" && XSIM_EN=1
  fi
  printf '{"running":%s,"enabled":%s}' "$XSIM_RUN" "$XSIM_EN" > "$XSIM_CACHE" 2>/dev/null
  date +%s > "$XSIM_CACHE_TS" 2>/dev/null
}
xsim_load() {
  _now=$(date +%s)
  _ts=$(cat "$XSIM_CACHE_TS" 2>/dev/null)
  case "$_ts" in ''|*[!0-9]*) _ts=0 ;; esac
  if [ -f "$XSIM_CACHE" ] && [ $((_now - _ts)) -lt 60 ]; then
    _c=$(cat "$XSIM_CACHE" 2>/dev/null)
    XSIM_RUN=0; XSIM_EN=0
    case "$_c" in *'"running":1'*) XSIM_RUN=1 ;; esac
    case "$_c" in *'"enabled":1'*) XSIM_EN=1 ;; esac
  else
    xsim_refresh
  fi
}

# ---- login gate: browser sessions / app key (see /data/adb/panel_auth.sh) ----
if [ -f /data/adb/panel_auth.sh ]; then . /data/adb/panel_auth.sh; fi
if ! command -v pa_gate >/dev/null 2>&1; then
  printf 'Content-Type: application/json; charset=utf-8\r\n'
  printf 'Cache-Control: no-store\r\n\r\n'
  printf '{"ok":false,"error":"auth"}'
  exit 0
fi
action=$(get_param action)
case "$action" in
  auth)
    PA_SETCOOKIE=""
    if pa_authed; then pa_json_headers; printf '{"ok":true}'; else pa_json_headers; printf '{"ok":false,"error":"auth"}'; fi
    exit 0 ;;
  login)
    if pa_login "$(get_param user)" "$(get_param pass)"; then
      pa_json_headers; printf '{"ok":true}'
    else
      PA_SETCOOKIE=""
      pa_json_headers; printf '{"ok":false,"error":"badlogin"}'
    fi
    exit 0 ;;
  logout)
    pa_logout
    pa_json_headers; printf '{"ok":true}'
    exit 0 ;;
esac
pa_gate
wifiadb_err=""

case "$action" in
  credstate)
    # current browser-login user name (never the password / hash)
    pa_load
    pa_json_headers; printf '{"ok":true,"user":"%s"}' "$(jesc "$PA_USER")"
    exit 0 ;;
  setcred)
    # change the browser login (user/pass); appkey is kept so the app keeps working.
    # Any authenticated caller may call it (app key cookie or a valid browser session);
    # all browser sessions are cleared afterwards, so browsers must log in again.
    _u=$(get_param user | tr -d '\r\n' | cut -c1-32)
    _p=$(get_param pass)
    pa_load
    [ -n "$_u" ] || _u="$PA_USER"
    case "$_u" in
      ''|*[!A-Za-z0-9._-]*)
        pa_json_headers; printf '{"ok":false,"error":"baduser"}'; exit 0 ;;
    esac
    [ "${#_p}" -ge 4 ] || { pa_json_headers; printf '{"ok":false,"error":"shortpass"}'; exit 0; }
    _salt=$(od -An -N8 -tx1 /dev/urandom 2>/dev/null | tr -d ' \n')
    [ -n "$_salt" ] || { pa_json_headers; printf '{"ok":false,"error":"salt"}'; exit 0; }
    _hash=$(printf '%s' "$_salt:$_p" | sha256sum 2>/dev/null | cut -d' ' -f1)
    [ -n "$_hash" ] || { pa_json_headers; printf '{"ok":false,"error":"hash"}'; exit 0; }
    _ak=$(sed -n 's/^appkey=//p' /data/adb/panel_auth.conf 2>/dev/null | head -n 1)
    [ -n "$_ak" ] || { pa_json_headers; printf '{"ok":false,"error":"conf"}'; exit 0; }
    if printf 'user=%s\nsalt=%s\npasshash=%s\nappkey=%s\n' "$_u" "$_salt" "$_hash" "$_ak" > /data/adb/panel_auth.conf.tmp; then
      chmod 600 /data/adb/panel_auth.conf.tmp 2>/dev/null
      mv -f /data/adb/panel_auth.conf.tmp /data/adb/panel_auth.conf
      rm -f /data/adb/panel_sessions/* 2>/dev/null
      echo "$(date '+%Y-%m-%d %H:%M:%S') panel creds changed user=$_u (browser sessions cleared)" >> /data/adb/lock_guard.log
      pa_json_headers; printf '{"ok":true,"user":"%s"}' "$(jesc "$_u")"
    else
      rm -f /data/adb/panel_auth.conf.tmp 2>/dev/null
      pa_json_headers; printf '{"ok":false,"error":"write"}'
    fi
    exit 0 ;;
  wifiadb)
    on=$(get_param on)
    if [ "$on" = "1" ]; then
      if [ -f /data/adb/lock_guard.island ]; then
        # island mode owns wireless ADB (off + locked); refuse to enable it
        wifiadb_err="island_on"
      else
        _ap=$(cat "$APPLIED" 2>/dev/null)
        case "$_ap" in
          *adb=1*) wifiadb_err="locked_no_session" ;;
          *)
            settings put global adb_enabled 1
            settings put global adb_wifi_enabled 1
            ;;
        esac
      fi
    else
      settings put global adb_wifi_enabled 0
    fi
    ;;
  island)
    on=$(get_param on)
    if [ "$on" = "1" ]; then
      sh /data/adb/island_mode.sh on >/dev/null 2>&1
    else
      sh /data/adb/island_mode.sh off >/dev/null 2>&1
    fi
    ;;
  usbcut)
    # while island mode is on, the standalone USB cut switch is locked (island owns usbcut, no auto-restore)
    if [ ! -f /data/adb/lock_guard.island ]; then
      on=$(get_param on)
      minutes=$(get_param minutes)
      if [ "$on" = "1" ]; then
        case "$minutes" in ''|*[!0-9]*) minutes=30 ;; esac
        sh "$LG" usbcut "$minutes" >/dev/null 2>&1
      else
        sh "$LG" usbcut off >/dev/null 2>&1
      fi
    fi
    ;;
  delkey)
    id=$(get_param id)
    case "$id" in ''|*[!0-9a-f]*) ;; *) drop_adbkeys "$id" 0 ;; esac
    ;;
  delallkeys*)
    drop_adbkeys "" 1
    ;;
  grantsess)
    # grant screen-off ADB permission (lock_guard session) to ONE system-trusted computer key
    fp=$(get_param fp)
    label=$(get_param label | tr -d '\r\n' | cut -c1-48)
    [ -n "$label" ] || label="Computer"
    case "$fp" in
      *[!0-9a-f]*|'') ;;
      *)
        if [ "${#fp}" = "64" ] && [ -f "$KEYFILE" ]; then
          _k=$(cat "$KEYFILE" 2>/dev/null)
          _out=$(sh "$LG" grant "$_k" 0 "$label" "$fp" 2>&1)
          echo "$(date '+%Y-%m-%d %H:%M:%S') panel grant fp=$fp label=$label -> $(printf '%s' "$_out" | tr '\n' ' ')" >> /data/adb/lock_guard.log
        fi
        ;;
    esac
    ;;
  renamesess)
    id=$(get_param id)
    label=$(get_param label | tr -d '\r\n' | cut -c1-48)
    case "$id" in ''|*[!0-9a-zA-Z]*) ;; *)
      [ -n "$label" ] && sh "$LG" rename "$id" "$label" >/dev/null 2>&1
    ;; esac
    ;;
  revokesess)
    id=$(get_param id)
    case "$id" in ''|*[!0-9a-zA-Z]*) ;; *)
      sh "$LG" revoke "$id" >/dev/null 2>&1
    ;; esac
    ;;
  xsimon)
    if ! xsim_running; then xsim_err="vector not running"
    elif [ ! -f "$VECTOR_CLI" ]; then xsim_err="vector cli missing"
    else
      _r=$(sh "$VECTOR_CLI" modules enable "$XSIM_PKG" 2>&1 | head -n 1)
      /system/bin/am force-stop com.twitter.android >/dev/null 2>&1
      rm -f "$XSIM_CACHE_TS" 2>/dev/null
      case "$_r" in Enabled:*) ;; *) xsim_err="$_r" ;; esac
    fi
    ;;
  xsimoff)
    if ! xsim_running; then xsim_err="vector not running"
    elif [ ! -f "$VECTOR_CLI" ]; then xsim_err="vector cli missing"
    else
      _r=$(sh "$VECTOR_CLI" modules disable "$XSIM_PKG" 2>&1 | head -n 1)
      /system/bin/am force-stop com.twitter.android >/dev/null 2>&1
      rm -f "$XSIM_CACHE_TS" 2>/dev/null
      case "$_r" in Disabled:*) ;; *) xsim_err="$_r" ;; esac
    fi
    ;;
esac

now=$(date +%s)

locked=false
_kp=$(dumpsys window policy 2>/dev/null | grep -A 14 'KeyguardServiceDelegate' 2>/dev/null)
case "$_kp" in
  *showing=true*)
    case "$_kp" in
      *inputRestricted=false*) ;;
      *)
        # keyguard showing + inputRestricted: unlocked only if biometric auth already succeeded
        case "$_kp" in *screenState=SCREEN_STATE_ON*) _son=1 ;; *) _son=0 ;; esac
        if [ "$_son" = "1" ] && [ -f /data/adb/lock_guard.bio ]; then :; else locked=true; fi
        ;;
    esac
    ;;
esac

adb_en=$(settings get global adb_enabled 2>/dev/null)
adb_wifi=$(settings get global adb_wifi_enabled 2>/dev/null)

usbcut_active=false
usbcut_exp=0
usbcut_rem=0
if [ -f "$USBCUT" ]; then
  exp=$(cat "$USBCUT" 2>/dev/null)
  case "$exp" in
    ''|*[!0-9]*) ;;
    0) usbcut_active=true ;;
    *)
      if [ "$now" -lt "$exp" ]; then
        usbcut_active=true
        usbcut_exp=$exp
        usbcut_rem=$((exp - now))
      fi
      ;;
  esac
fi

USB_DUMP=$(dumpsys usb 2>/dev/null)
usb_connected=false
echo "$USB_DUMP" | grep -q 'connected=true' && usb_connected=true
usb_charging=false
echo "$USB_DUMP" | grep -q 'usb_charging=true' && usb_charging=true
usb_data="unknown"
echo "$USB_DUMP" | grep -q 'usb_data_status=disabled' && usb_data="disabled"
echo "$USB_DUMP" | grep -q 'usb_data_status=enabled' && usb_data="enabled"

applied=$(cat "$APPLIED" 2>/dev/null)

wifiadb_port=0
_tp=$(dumpsys adb 2>/dev/null | sed -n 's/.*tls_port=\([0-9][0-9]*\).*/\1/p' | head -1)
case "$_tp" in ''|*[!0-9]*) ;; *) wifiadb_port=$_tp ;; esac

ISLAND_STATE=/data/adb/lock_guard.island
island_active=false
island_exp=0
island_rem=0
if [ -f "$ISLAND_STATE" ]; then
  island_active=true
  _ie=$(sed -n 's/^exp=\([0-9]*\)$/\1/p' "$ISLAND_STATE" 2>/dev/null | head -1)
  case "$_ie" in ''|*[!0-9]*) _ie=0 ;; esac
  island_exp=$_ie
  if [ "$_ie" -gt "$now" ]; then island_rem=$((_ie - now)); fi
fi

adbkeys=""
keys_n=0
keys_a=0
if [ -f "$ADBKEYS" ]; then
  while IFS= read -r _l || [ -n "$_l" ]; do
    [ -n "$_l" ] || continue
    _k="${_l%% *}"
    _label="${_l#* }"
    [ "$_label" = "$_l" ] && _label="(unnamed)"
    _h=$(key_hash "$_k")
    _fp=$(adb_fp "$_k")
    _sha=$(printf '%s\n' "$_k" | sha256sum | cut -d' ' -f1)
    keys_n=$((keys_n + 1))
    _sess_id=""
    if [ -d "$SESS_DIR" ]; then
      for _sf in "$SESS_DIR"/*; do
        [ -f "$_sf" ] || continue
        [ "$(sed -n 4p "$_sf" 2>/dev/null)" = "$_sha" ] || continue
        _se=$(sed -n 1p "$_sf" 2>/dev/null)
        case "$_se" in ''|*[!0-9]*) continue ;; esac
        if [ "$_se" = "0" ] || [ "$now" -lt "$_se" ]; then _sess_id=$(basename "$_sf"); break; fi
      done
    fi
    _granted=false
    if [ -n "$_sess_id" ]; then _granted=true; keys_a=$((keys_a + 1)); fi
    _item="{\"id\":\"$_h\",\"label\":\"$(jesc "$_label")\",\"fp\":\"$_fp\",\"sha\":\"$_sha\",\"granted\":$_granted,\"sess_id\":\"$_sess_id\"}"
    if [ -n "$adbkeys" ]; then adbkeys="$adbkeys,$_item"; else adbkeys="$_item"; fi
  done < "$ADBKEYS"
fi

sess_valid=false
[ "$keys_n" -gt 0 ] && [ "$keys_a" = "$keys_n" ] && sess_valid=true

sessions=""
if [ -d "$SESS_DIR" ]; then
  for _sf in "$SESS_DIR"/*; do
    [ -f "$_sf" ] || continue
    _id=$(basename "$_sf")
    _exp=$(sed -n 1p "$_sf" 2>/dev/null)
    case "$_exp" in ''|*[!0-9]*) continue ;; esac
    _label=$(sed -n 2p "$_sf" 2>/dev/null)
    _created=$(sed -n 3p "$_sf" 2>/dev/null)
    case "$_created" in ''|*[!0-9]*) _created=0 ;; esac
    _fp=$(sed -n 4p "$_sf" 2>/dev/null)
    _exp_ok=false
    if [ "$_exp" = "0" ] || [ "$now" -lt "$_exp" ]; then _exp_ok=true; fi
    _in_sys=false; _kfp=""; _klabel=""
    if [ -f "$ADBKEYS" ] && [ -n "$_fp" ]; then
      while IFS= read -r _l || [ -n "$_l" ]; do
        [ -n "$_l" ] || continue
        _k="${_l%% *}"
        if [ "$(printf '%s\n' "$_k" | sha256sum | cut -d' ' -f1)" = "$_fp" ]; then
          _in_sys=true
          _kfp=$(adb_fp "$_k")
          _klabel="${_l#* }"
          [ "$_klabel" = "$_l" ] && _klabel=""
          break
        fi
      done < "$ADBKEYS"
    fi
    _active=false
    if [ "$_exp_ok" = "true" ] && [ "$_in_sys" = "true" ]; then _active=true; fi
    _item="{\"id\":\"$(jesc "$_id")\",\"label\":\"$(jesc "$_label")\",\"exp\":$_exp,\"created\":$_created,\"fp\":\"$_fp\",\"in_system\":$_in_sys,\"key_label\":\"$(jesc "$_klabel")\",\"key_fp\":\"$_kfp\",\"active\":$_active}"
    if [ -n "$sessions" ]; then sessions="$sessions,$_item"; else sessions="$_item"; fi
  done
fi

xsim_load

json="{\"now\":$now,\"locked\":$locked,\"adb_enabled\":\"$adb_en\",\"adb_wifi_enabled\":\"$adb_wifi\",\"usb\":{\"connected\":$usb_connected,\"charging\":$usb_charging,\"data\":\"$usb_data\"},\"usbcut\":{\"active\":$usbcut_active,\"expires\":$usbcut_exp,\"remaining\":$usbcut_rem},\"wifiadb\":{\"port\":$wifiadb_port,\"err\":\"$(jesc "$wifiadb_err")\"},\"island\":{\"active\":$island_active,\"exp\":$island_exp,\"remaining\":$island_rem},\"xsim\":{\"running\":$XSIM_RUN,\"enabled\":$XSIM_EN,\"err\":\"$(jesc "$xsim_err")\"},\"applied\":\"$(jesc "$applied")\",\"adbkeys\":[$adbkeys],\"sessions\":[$sessions],\"sess\":{\"keys\":$keys_n,\"authorized\":$keys_a,\"valid\":$sess_valid}}"

printf 'Content-Type: application/json; charset=utf-8\r\n'
printf 'Cache-Control: no-store\r\n'
# allow the main panel (Dumb Cat Data, http://127.0.0.1:8099) to call this API cross-port
_org=$(printf '%s' "${HTTP_ORIGIN:-}" | tr -d '\r')
case "$_org" in
  http://127.0.0.1:8099|http://localhost:8099)
    printf 'Access-Control-Allow-Origin: %s\r\n' "$_org"
    printf 'Access-Control-Allow-Credentials: true\r\n' ;;
esac
printf '\r\n'
printf '%s' "$json"
