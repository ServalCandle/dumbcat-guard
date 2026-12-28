#!/system/bin/sh
# Magisk service.d: start island guard after boot if island mode was left on (state file persists across reboot)
BB=/data/adb/magisk/busybox
STATE=/data/adb/lock_guard.island
PIDF=/data/adb/lock_guard.island.pid
GUARD=/data/adb/island_guard.sh

while [ "$(getprop sys.boot_completed)" != "1" ]; do $BB sleep 2; done
[ -f "$STATE" ] || exit 0
[ -f "$GUARD" ] || exit 0
_p=""; read _p < "$PIDF" 2>/dev/null
if [ -n "$_p" ] && kill -0 "$_p" 2>/dev/null; then
  if tr '\0' ' ' < "/proc/$_p/cmdline" 2>/dev/null | grep -q island_guard; then exit 0; fi
fi
# cut radios right away (boot brings wifi/bt/cellular up before the guard loop starts)
sh "$GUARD" tick >/dev/null 2>&1
exec $BB setsid sh "$GUARD" >/dev/null 2>&1 < /dev/null
