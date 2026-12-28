#!/system/bin/sh
# Magisk service.d: keep the two guards alive.
#   - lock_guard.sh run            : should always be running
#   - island_guard.sh              : only while /data/adb/lock_guard.island exists
# If either was killed (pkill, OOM, module action) it is restarted within ~30s
# instead of staying dead until the next reboot.
BB=/data/adb/magisk/busybox
LG=/data/adb/lock_guard.sh
IG=/data/adb/island_guard.sh
ISTATE=/data/adb/lock_guard.island

while [ "$(getprop sys.boot_completed)" != "1" ]; do $BB sleep 2; done
$BB sleep 20

while :; do
  if [ -f "$LG" ] && ! $BB pgrep -f "lock_guard.sh run" >/dev/null 2>&1; then
    $BB setsid sh "$LG" run >/dev/null 2>&1 < /dev/null &
  fi
  if [ -f "$ISTATE" ] && [ -f "$IG" ]; then
    # match any running island_guard (not just the pid file: two guards must never coexist)
    if ! $BB pgrep -f "island_guard.sh\$" >/dev/null 2>&1; then
      $BB setsid sh "$IG" >/dev/null 2>&1 < /dev/null &
    fi
  fi
  $BB sleep 30
done
