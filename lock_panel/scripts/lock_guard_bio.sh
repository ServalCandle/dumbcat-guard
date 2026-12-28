#!/system/bin/sh
# lock_guard_bio.sh - event watcher for lock_guard.sh (v8)
# One long-lived logcat over main+events buffers (no buffer replay: -T 1):
#   BiometricStatusRepositoryImpl Succeeded(FACE|FINGERPRINT .. DeviceEntryAuthentication) -> set /data/adb/lock_guard.bio
#                                 Started(... DeviceEntryAuthentication)                    -> clear it
#   wm_set_keyguard_shown / screen_toggled -> send "k" to /data/adb/lock_guard.fifo (guard re-reads window policy)
# Heartbeat: sends "t" every 10s (guard uses it as reconcile tick + liveness timeout; guard timeout is 35s).
# No polling / no dumpsys here; idle cost is one blocked logcat + one sleep per 15s.
BB=/data/adb/magisk/busybox
BIO=/data/adb/lock_guard.bio
FIFO=/data/adb/lock_guard.fifo
PID=/data/adb/lock_guard.bio.pid
echo $$ > "$PID"
exec 4> "$FIFO"
echo k >&4   # initial kick: guard applies state right after start
( while :; do $BB sleep 10; echo t >&4; done ) &
while :; do
  logcat -b main -b events -v brief -T 1 -s BiometricStatusRepositoryImpl wm_set_keyguard_shown screen_toggled 2>/dev/null | while IFS= read -r line; do
    case "$line" in
      *"Succeeded(biometricSourceType=FACE"*DeviceEntryAuthentication*|*"Succeeded(biometricSourceType=FINGERPRINT"*DeviceEntryAuthentication*)
        t=${EPOCHREALTIME%.*}; [ -n "$t" ] || t=$(date +%s)
        echo "$t" > "$BIO" 2>/dev/null
        echo k >&4
        ;;
      *"Started(biometricSourceType="*DeviceEntryAuthentication*)
        rm -f "$BIO" 2>/dev/null
        echo k >&4
        ;;
      *wm_set_keyguard_shown*|*screen_toggled*)
        echo k >&4
        ;;
    esac
  done
  $BB sleep 2
done
