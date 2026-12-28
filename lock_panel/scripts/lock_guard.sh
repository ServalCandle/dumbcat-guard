#!/system/bin/sh
# lock_guard.sh - lock-screen / USB privacy guard
#   run                        start guard loop (service.d)
#   grant <key> [h] [label]    create trusted session (h omitted=12, 0=until revoke)
#   revoke <id|all>            revoke one or all sessions
#   list                       list sessions: id|label|expires|created
#   usbcut <minutes|0|off>     cut all USB data (0 = until turned off)
#   status                     print state
#
# State source: event-driven. lock_guard_bio.sh streams logcat (biometric success/failure for device entry,
# wm_set_keyguard_shown, screen_toggled), sets/clears /data/adb/lock_guard.bio and pokes the guard through
# /data/adb/lock_guard.fifo ("k" event, "t" 10s heartbeat). The guard blocks on that FIFO (zero idle CPU),
# reads `dumpsys window policy` once per event, plus a slow reconcile (30s locked+screen-on, 60s otherwise).
#
# While device is truly locked (keyguard showing AND inputRestricted=true AND no biometric success flag):
#   - pull-down of notification shade / quick settings is blocked
#   - if no valid session: adb + wireless debugging disabled, USB data cut
#   - if a valid session exists (all trusted computers authorized): only the shade is blocked
# Once unlocked (inputRestricted=false, or biometric-unlocked while keyguard still visible, e.g. face
# unlock with "skip lock screen" off): shade is released.
# Each session is bound to the sha256 of ONE trusted ADB key in /data/misc/adb/adb_keys
# (one computer per session; several computers may each have a session).
# While locked, ADB stays alive ONLY if EVERY key in adb_keys has a valid session:
# a computer that only has system-level USB debugging (no session) makes the guard cut ADB
# when locked, so an unauthorized computer can never operate the phone after screen-off.
# usbcut is an extra manual switch: USB data stays cut regardless of lock state.

DIR=/data/adb
BB=/data/adb/magisk/busybox
KEY_HASH=REPLACED_AT_INSTALL
KEYFILE=$DIR/lock_guard.key
SESS_DIR=$DIR/lock_guard.sessions
USBCUT=$DIR/lock_guard.usbcut
SAVED=$DIR/lock_guard.saved
APPLIED=$DIR/lock_guard.applied
LOG=$DIR/lock_guard.log
BIO=$DIR/lock_guard.bio            # touched by lock_guard_bio.sh on biometric success (device entry)
BIO_PID=$DIR/lock_guard.bio.pid
BIO_WATCH=$DIR/lock_guard_bio.sh
FIFO=$DIR/lock_guard.fifo           # event channel: watcher writes "k" (event) / "t" (10s heartbeat)

log() {
  echo "$(date '+%Y-%m-%d %H:%M:%S') $*" >> "$LOG"
  if [ "$(wc -c < "$LOG" 2>/dev/null)" -gt 262144 ] 2>/dev/null; then
    tail -n 300 "$LOG" > "$LOG.tmp" 2>/dev/null && mv "$LOG.tmp" "$LOG"
  fi
}

adb_key_fps() {
  # sha256 fingerprints of every trusted ADB key in adb_keys (one per line)
  _f=/data/misc/adb/adb_keys
  [ -f "$_f" ] || return 0
  awk 'NF{print $1}' "$_f" 2>/dev/null | while IFS= read -r _k; do
    [ -n "$_k" ] && printf '%s\n' "$_k" | sha256sum | cut -d' ' -f1
  done
}

session_has_fp() {
  _want="$1"; _now="$2"
  [ -d "$SESS_DIR" ] || return 1
  for f in "$SESS_DIR"/*; do
    [ -f "$f" ] || continue
    { IFS= read -r exp; IFS= read -r _label; IFS= read -r _created; IFS= read -r sfp; } < "$f" 2>/dev/null
    case "$exp" in ''|*[!0-9]*) continue ;; esac
    if [ "$exp" != "0" ] && [ "$_now" -ge "$exp" ]; then continue; fi
    [ -n "$sfp" ] && [ "$sfp" = "$_want" ] && return 0
  done
  return 1
}

# Keyguard state comes from `dumpsys window policy` (cheap, ~0.1s) once per second; the expensive
# SystemUIService dump (~0.6s) is NOT polled any more. Biometric unlock while keyguard is still shown
# (face/fingerprint success) is event-driven: lock_guard_bio.sh watches logcat for
# "Succeeded(biometricSourceType=FACE|FINGERPRINT ... DeviceEntryAuthentication)" and touches $BIO.
# The flag is cleared when the screen goes off or keyguard is dismissed/restricted=false.
poll_policy() {
  _k=$(dumpsys window policy 2>/dev/null | grep -A 14 'KeyguardServiceDelegate' 2>/dev/null)
  case "$_k" in
    *showing=false*) _p_show=0 ;;
    *showing=true*) _p_show=1 ;;
    *) return 1 ;;
  esac
  case "$_k" in
    *inputRestricted=false*) _p_ir=0 ;;
    *inputRestricted=true*) _p_ir=1 ;;
    *) return 1 ;;
  esac
  case "$_k" in
    *screenState=SCREEN_STATE_ON*) _screen_on=1 ;;
    *) _screen_on=0 ;;
  esac
  return 0
}

decide_locked() {
  # uses cached policy fields (_p_show/_p_ir/_screen_on) + $BIO flag
  if [ "${_p_show:-0}" = "0" ] || [ "${_p_ir:-0}" = "0" ]; then
    [ -f "$BIO" ] && rm -f "$BIO"
    _last_locked=0; return 1
  fi
  if [ "${_screen_on:-0}" != "1" ]; then
    [ -f "$BIO" ] && rm -f "$BIO"
    _last_locked=1; return 0
  fi
  # keyguard showing + inputRestricted, screen on: unlocked only if biometric auth already succeeded
  if [ -f "$BIO" ]; then _last_locked=0; return 1; fi
  _last_locked=1; return 0
}

is_locked() {
  poll_policy || true
  decide_locked
}

prune_sessions() {
  [ -d "$SESS_DIR" ] || return 0
  now="${1:-${EPOCHREALTIME%.*}}"
  for f in "$SESS_DIR"/*; do
    [ -f "$f" ] || continue
    exp=""; read exp < "$f" 2>/dev/null
    case "$exp" in ''|*[!0-9]*) rm -f "$f"; continue ;; esac
    if [ "$exp" != "0" ] && [ "$now" -ge "$exp" ]; then
      rm -f "$f"
      log "session expired: $(basename "$f")"
    fi
  done
}

session_valid() {
  # valid only when adb_keys is non-empty AND every trusted key has a valid session
  now="${1:-${EPOCHREALTIME%.*}}"
  _sig=$($BB stat -c '%s:%Y' /data/misc/adb/adb_keys 2>/dev/null)
  if [ "$_sig" != "${_fps_sig:-}" ] || [ -z "${_fps_sig+x}" ]; then
    _fps=$(adb_key_fps)
    _fps_sig="$_sig"
  else
    _fps=$_fps_val
  fi
  _fps_val=$_fps
  [ -n "$_fps" ] || return 1
  _ok=1
  _oldifs=$IFS
  IFS='
'
  for _fp in $_fps; do
    [ -n "$_fp" ] || continue
    session_has_fp "$_fp" "$now" || { _ok=0; break; }
  done
  IFS=$_oldifs
  [ "$_ok" = "1" ]
}

usbcut_active() {
  [ -f "$USBCUT" ] || return 1
  exp=""; read exp < "$USBCUT" 2>/dev/null
  case "$exp" in ''|*[!0-9]*) rm -f "$USBCUT"; return 1 ;; esac
  if [ "$exp" != "0" ] && [ "${1:-$(date +%s)}" -ge "$exp" ]; then
    rm -f "$USBCUT"
    log "usbcut auto-restored (timer elapsed)"
    return 1
  fi
  return 0
}

lock_shade() {
  cmd statusbar send-disable-flag statusbar-expansion quick-settings >/dev/null 2>&1
}

unlock_shade() {
  cmd statusbar send-disable-flag none >/dev/null 2>&1
}

save_settings() {
  a=$(settings get global adb_enabled 2>/dev/null)
  w=$(settings get global adb_wifi_enabled 2>/dev/null)
  [ "$a" = "1" ] || a=0
  [ "$w" = "1" ] || w=0
  echo "$a $w" > "$SAVED"
}

restore_settings() {
  if [ -f "$SAVED" ]; then
    read a w < "$SAVED"
    case "$a" in 0|1) ;; *) a=1 ;; esac
    case "$w" in 0|1) ;; *) w=1 ;; esac
    settings put global adb_enabled "$a"
    settings put global adb_wifi_enabled "$w"
    rm -f "$SAVED"
  else
    # no saved state: keep ADB off rather than silently turning it (and wireless ADB) on
    settings put global adb_enabled 0
    settings put global adb_wifi_enabled 0
  fi
}

apply_state() {
  new="$1"
  old=""
  [ -f "$APPLIED" ] && read old < "$APPLIED" 2>/dev/null
  [ "$new" = "$old" ] && return
  n_shade=""; n_adb=""; n_usb=""
  for kv in $new; do case "$kv" in *=*) eval "n_${kv%%=*}=${kv#*=}" ;; esac; done
  o_shade=""; o_adb=""; o_usb=""
  for kv in $old; do case "$kv" in *=*) eval "o_${kv%%=*}=${kv#*=}" ;; esac; done
  if [ "$n_shade" != "$o_shade" ]; then
    if [ "$n_shade" = "1" ]; then lock_shade; else unlock_shade; fi
  fi
  if [ "$n_adb" != "$o_adb" ]; then
    if [ "$n_adb" = "1" ]; then
      [ -f "$SAVED" ] || save_settings
      settings put global adb_enabled 0
      settings put global adb_wifi_enabled 0
    else
      if [ -f "$SAVED" ] || [ "$o_adb" = "1" ]; then restore_settings; fi
    fi
  fi
  if [ "$n_usb" != "$o_usb" ]; then
    if [ "$n_usb" = "1" ]; then
      svc usb enableUsbDataSignal false >/dev/null 2>&1
    else
      svc usb enableUsbDataSignal true >/dev/null 2>&1
    fi
  fi
  echo "$new" > "$APPLIED"
  log "state: ${old:-init} -> $new"
}

run_loop() {
  while [ "$(getprop sys.boot_completed)" != "1" ]; do sleep 2; done
  sleep 3
  # runtime USB/statusbar states are reset by reboot: force a full re-apply
  rm -f "$APPLIED"
  # (re)start event watcher: one long-lived logcat over main+events; the guard blocks on a FIFO
  # (no polling loop, no periodic dumpsys): watcher sends "k" on keyguard/screen/biometric events
  # and "t" every 10s as heartbeat + reconcile tick.
  if [ -f "$BIO_PID" ]; then
    _op=$(cat "$BIO_PID" 2>/dev/null)
    [ -n "$_op" ] && kill "$_op" 2>/dev/null
    rm -f "$BIO_PID"
  fi
  $BB pkill -f "lock_guard_bio.sh" 2>/dev/null
  $BB pkill -f "BiometricStatusRepositoryImpl" 2>/dev/null
  rm -f "$BIO" "$FIFO"
  $BB mkfifo "$FIFO" 2>/dev/null
  chmod 600 "$FIFO" 2>/dev/null
  exec 3<> "$FIFO"
  if [ -f "$BIO_WATCH" ]; then sh "$BIO_WATCH" >/dev/null 2>&1 < /dev/null & fi
  log "guard started"
  tick=0; last_pol=0; locked=0; wpid=""; _to=0
  while :; do
    # block until "k" (event) or "t" (heartbeat); 35s timeout (3x the 10s heartbeat) means the heartbeat is gone
    ev=""; IFS= read -r -t 35 ev <&3; rc=$?
    now=${EPOCHREALTIME%.*}; [ -n "$now" ] || now=$(date +%s)
    tick=$((tick + 1))
    if [ "$tick" -ge 4 ]; then tick=0; prune_sessions "$now"; fi
    # watcher liveness (builtin kill -0): restart only on real failure (v8).
    # read -t returns 0 on data, 142 on timeout, 2 when interrupted by SIGCHLD (a child exited);
    # an EINTR (rc=2) while the watcher is still alive is NOT a failure and must not restart it.
    wpid=""; { IFS= read -r wpid < "$BIO_PID"; } 2>/dev/null
    if [ -z "$wpid" ] || ! kill -0 "$wpid" 2>/dev/null; then _dead=1; else _dead=0; fi
    # a timeout while the watcher is alive is usually device suspend freezing the busybox-sleep heartbeat
    # (CLOCK_MONOTONIC) while this alarm-based read fires on resume: restart only after 3 in a row.
    if [ "$rc" -eq 0 ]; then _to=0; elif [ "$rc" -gt 128 ]; then _to=$((_to + 1)); fi
    if [ "$_dead" = "1" ] || [ "$_to" -ge 3 ]; then
      $BB pkill -f "lock_guard_bio.sh" 2>/dev/null
      $BB pkill -f "BiometricStatusRepositoryImpl" 2>/dev/null
      rm -f "$BIO_PID"
      if [ -f "$BIO_WATCH" ]; then sh "$BIO_WATCH" >/dev/null 2>&1 < /dev/null & fi
      last_pol=0
      if [ "$_dead" = "1" ]; then log "watcher restarted (dead rc=$rc)"; else log "watcher restarted (heartbeat timeout rc=$rc)"; fi
      _to=0
      ev="k"
    fi
    need=0
    [ "$ev" = "k" ] && need=1
    if [ "$locked" = "1" ] && [ "${_screen_on:-0}" = "1" ]; then _iv=30; else _iv=60; fi
    [ $((now - last_pol)) -ge "$_iv" ] && need=1
    if [ "$need" = "1" ]; then
      poll_policy && last_pol=$now
    fi
    locked=0; decide_locked && locked=1
    sess=1
    if [ "$locked" = "1" ]; then sess=0; session_valid "$now" && sess=1; fi
    cut=0; usbcut_active "$now" && cut=1
    adb_block=0
    [ "$locked" = "1" ] && [ "$sess" = "0" ] && adb_block=1
    usb_off=$adb_block
    [ "$cut" = "1" ] && usb_off=1
    apply_state "shade=$locked adb=$adb_block usb=$usb_off"
  done
}

cmd_grant() {
  key="$1"
  hours="$2"
  label="$3"
  fp="$4"
  [ -n "$key" ] || { echo "usage: grant <key> [hours] [label] [adb_fp]"; exit 1; }
  [ -n "$hours" ] || hours=12
  label=$(printf '%s' "$label" | tr -d '\r\n')
  [ -n "$label" ] || label="AI"
  h=$(printf '%s' "$key" | sha256sum | cut -d' ' -f1)
  if [ "$h" != "$KEY_HASH" ]; then echo "invalid key"; exit 1; fi
  case "$hours" in ''|*[!0-9]*) echo "invalid hours"; exit 1 ;; esac
  _fps=$(adb_key_fps)
  if [ -z "$fp" ]; then
    _n=$(printf '%s\n' "$_fps" | grep -c .)
    if [ "$_n" != "1" ]; then
      echo "need adb_fp: adb_keys has $_n keys (pass fp explicitly)"
      exit 1
    fi
    fp="$_fps"
  else
    if ! printf '%s\n' "$_fps" | grep -qx "$fp"; then
      echo "invalid adb_fp (not a trusted ADB key in adb_keys)"
      exit 1
    fi
  fi
  mkdir -p "$SESS_DIR"
  now=$(date +%s)
  if [ "$hours" = "0" ]; then exp=0; else exp=$(( now + hours * 3600 )); fi
  id=""
  for f in "$SESS_DIR"/*; do
    [ -f "$f" ] || continue
    if [ "$(sed -n 4p "$f" 2>/dev/null)" = "$fp" ]; then id=$(basename "$f"); break; fi
  done
  if [ -n "$id" ]; then
    created=$(sed -n 3p "$SESS_DIR/$id" 2>/dev/null)
    [ -n "$created" ] || created=$now
    printf '%s\n%s\n%s\n%s\n' "$exp" "$label" "$created" "$fp" > "$SESS_DIR/$id"
    log "session updated id=$id label=$label hours=$hours exp=$exp adb_fp=$fp"
    echo "OK id=$id label=$label exp=$exp adb_fp=$fp (updated)"
  else
    id="s${now}${RANDOM}"
    printf '%s\n%s\n%s\n%s\n' "$exp" "$label" "$now" "$fp" > "$SESS_DIR/$id"
    log "session granted id=$id label=$label hours=$hours exp=$exp adb_fp=$fp"
    echo "OK id=$id label=$label exp=$exp adb_fp=$fp"
  fi
}

cmd_rename() {
  id="$1"
  label="$2"
  case "$id" in ''|*/*|*..*) echo "invalid id"; exit 1 ;; esac
  [ -f "$SESS_DIR/$id" ] || { echo "not found"; exit 1; }
  label=$(printf '%s' "$label" | tr -d '\r\n')
  [ -n "$label" ] || { echo "empty label"; exit 1; }
  exp=$(sed -n 1p "$SESS_DIR/$id" 2>/dev/null)
  created=$(sed -n 3p "$SESS_DIR/$id" 2>/dev/null)
  fp=$(sed -n 4p "$SESS_DIR/$id" 2>/dev/null)
  printf '%s\n%s\n%s\n%s\n' "$exp" "$label" "$created" "$fp" > "$SESS_DIR/$id.tmp.$$" && mv "$SESS_DIR/$id.tmp.$$" "$SESS_DIR/$id"
  log "session renamed id=$id label=$label"
  echo "OK id=$id label=$label"
}

cmd_revoke() {
  what="$1"
  [ -n "$what" ] || { echo "usage: revoke <id|all>"; exit 1; }
  if [ "$what" = "all" ]; then
    rm -rf "$SESS_DIR"
    log "all sessions revoked"
    echo "OK all revoked"
  else
    case "$what" in */*|*..*) echo "invalid id"; exit 1 ;; esac
    if [ -f "$SESS_DIR/$what" ]; then
      rm -f "$SESS_DIR/$what"
      log "session revoked id=$what"
      echo "OK revoked $what"
    else
      echo "not found"
      exit 1
    fi
  fi
}

cmd_list() {
  prune_sessions
  [ -d "$SESS_DIR" ] || exit 0
  for f in "$SESS_DIR"/*; do
    [ -f "$f" ] || continue
    exp=$(sed -n 1p "$f" 2>/dev/null)
    label=$(sed -n 2p "$f" 2>/dev/null)
    created=$(sed -n 3p "$f" 2>/dev/null)
    fp=$(sed -n 4p "$f" 2>/dev/null)
    echo "$(basename "$f")|$label|$exp|$created|$fp"
  done
}

cmd_usbcut() {
  arg="$1"
  [ -n "$arg" ] || { echo "usage: usbcut <minutes|0|off>"; exit 1; }
  if [ "$arg" = "off" ]; then
    rm -f "$USBCUT"
    log "usbcut OFF (manual)"
    echo "OK usbcut off"
    return
  fi
  case "$arg" in ''|*[!0-9]*) echo "invalid minutes"; exit 1 ;; esac
  if [ "$arg" = "0" ]; then exp=0; else exp=$(( $(date +%s) + arg * 60 )); fi
  echo "$exp" > "$USBCUT"
  log "usbcut ON minutes=$arg exp=$exp"
  echo "OK usbcut on exp=$exp"
}

cmd_status() {
  if is_locked; then echo "keyguard: locked"; else echo "keyguard: unlocked"; fi
  if session_valid; then echo "session: valid (all trusted computers authorized)"; else echo "session: none/expired/unauthorized-computer"; fi
  _now=${EPOCHREALTIME%.*}; [ -n "$_now" ] || _now=$(date +%s)
  _fps=$(adb_key_fps); _n=0; _a=0
  _oldifs=$IFS; IFS='
'
  for _fp in $_fps; do
    [ -n "$_fp" ] || continue
    _n=$((_n+1))
    session_has_fp "$_fp" "$_now" && _a=$((_a+1))
  done
  IFS=$_oldifs
  echo "adb_keys: $_n authorized: $_a"
  if usbcut_active; then echo "usbcut: on (exp=$(cat "$USBCUT" 2>/dev/null))"; else echo "usbcut: off"; fi
  echo "bio: $([ -f "$BIO" ] && echo "flag set ($(cat "$BIO" 2>/dev/null))" || echo none)"
  _wp=$(cat "$BIO_PID" 2>/dev/null); echo "watcher: ${_wp:-none}$( [ -n "$_wp" ] && kill -0 "$_wp" 2>/dev/null && echo ' (alive)')"
  echo "applied: $(cat "$APPLIED" 2>/dev/null)"
  echo "saved: $(cat "$SAVED" 2>/dev/null)"
  echo "adb_enabled=$(settings get global adb_enabled 2>/dev/null) adb_wifi_enabled=$(settings get global adb_wifi_enabled 2>/dev/null)"
  echo "sessions: $(cmd_list | wc -l)"
}

case "$1" in
  run) run_loop ;;
  grant)
    _k="$2"; _h="$3"; _l="$4"; _fp="$5"
    cmd_grant "$_k" "$_h" "$_l" "$_fp"
    ;;
  rename) cmd_rename "$2" "$3" ;;
  revoke) cmd_revoke "$2" ;;
  list) cmd_list ;;
  usbcut) cmd_usbcut "$2" ;;
  status) cmd_status ;;
  *) echo "usage: $0 {run|grant <key> [h] [label] [adb_fp]|rename <id> <label>|revoke <id|all>|list|usbcut <min|0|off>|status}" ;;
esac
