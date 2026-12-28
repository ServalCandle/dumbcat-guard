#!/system/bin/sh
# Magisk service.d entry: start lock_guard daemon after boot
exec /system/bin/sh /data/adb/lock_guard.sh run
