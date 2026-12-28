#!/system/bin/sh
# island_guard_event.sh - inotifyd handler for island_guard.sh
#   inotifyd runs: PROG ACTUAL_EVENTS WATCHED_DIR SUBFILE
#   Android SettingsProvider rewrites settings_global.xml via settings_global.xml.new + rename,
#   so island_guard.sh watches the directory and this handler only reacts to settings_global.xml* changes.
#   Debounced to one tick per second (a single settings write fires several directory events).
# $1=events  $2=watched dir  $3=subfile
case "$3" in
  settings_global.xml|settings_global.xml.new|settings_global.xml.bak) ;;
  *) exit 0 ;;
esac
[ -f /data/adb/lock_guard.island ] || exit 0
NOW=$(date +%s 2>/dev/null)
LAST=""; [ -f /data/adb/lock_guard.island.last ] && read LAST < /data/adb/lock_guard.island.last
if [ "$NOW" = "$LAST" ]; then exit 0; fi
echo "$NOW" > /data/adb/lock_guard.island.last
exec sh /data/adb/island_guard.sh tick
