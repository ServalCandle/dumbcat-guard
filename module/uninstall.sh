#!/system/bin/sh
# DumbCat Guard - Magisk uninstall hook: stop daemons and undo what the guard last applied
# (the guard has no exit handler, so if it was killed while locked, ADB / USB / shade would stay cut).
MODDIR=${0%/*}
BB=/data/adb/magisk/busybox
[ -x "$BB" ] || BB=/system/bin/sh

# leave Cast Away mode gracefully: restores radios, network types and iptables chains
[ -f "$MODDIR/island_mode.sh" ] && sh "$MODDIR/island_mode.sh" off >/dev/null 2>&1

for _p in "guards_watch_service.sh" "lock_panel_service.sh" "lock_guard.sh run" \
          "lock_guard_bio.sh" "island_guard_event.sh" "island_guard.sh" \
          "island_guard.inot" "httpd -f -p 127.0.0.1:8098"; do
  $BB pkill -f "$_p" 2>/dev/null
done

# undo last applied lock-guard state
if [ -f "$MODDIR/lock_guard.saved" ]; then
  read _a _w < "$MODDIR/lock_guard.saved"
  case "$_a" in 0|1) ;; *) _a=1 ;; esac
  case "$_w" in 0|1) ;; *) _w=1 ;; esac
  settings put global adb_enabled "$_a" 2>/dev/null
  settings put global adb_wifi_enabled "$_w" 2>/dev/null
fi
cmd statusbar send-disable-flag none >/dev/null 2>&1
svc usb enableUsbDataSignal true >/dev/null 2>&1
rm -f "$MODDIR/lock_guard.saved" "$MODDIR/lock_guard.usbcut" "$MODDIR/lock_guard.applied" 2>/dev/null
