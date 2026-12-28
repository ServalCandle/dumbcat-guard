#!/system/bin/sh
# DumbCat Guard - Magisk late_start service: bring the guard suite up after boot,
# install bundled APKs once, and (if Vector + X exist) enable the X SIM spoof module.
MODDIR=${0%/*}
BB=/data/adb/magisk/busybox
VEC=/data/adb/modules/zygisk_vector/cli

[ -x "$BB" ] || exit 0

while [ "$(getprop sys.boot_completed)" != "1" ]; do $BB sleep 2; done

# Cast Away mode was left on: cut radios + re-arm the network block before anything else
if [ -f "$MODDIR/lock_guard.island" ] && [ -f "$MODDIR/island_guard.sh" ]; then
  if ! $BB pgrep -f "island_guard.sh\$" >/dev/null 2>&1; then
    sh "$MODDIR/island_guard.sh" tick >/dev/null 2>&1
    $BB setsid sh "$MODDIR/island_guard.sh" >/dev/null 2>&1 </dev/null &
  fi
fi

$BB sleep 3

# bundled shell app: install / upgrade when missing or when the module version changed
# (the app authenticates with the appkey baked in, so it never asks for the panel login)
if [ -f "$MODDIR/app/DumbCatData.apk" ]; then
  _ver=$(sed -n 's/^version=//p' "$MODDIR/module.prop" 2>/dev/null | head -n 1)
  if ! pm list packages 2>/dev/null | grep -q '^package:com.serva.dumbcat$' || \
     [ "$(cat "$MODDIR/app/.installed" 2>/dev/null)" != "$_ver" ]; then
    if pm install -r "$MODDIR/app/DumbCatData.apk" >/dev/null 2>&1; then
      printf '%s\n' "$_ver" > "$MODDIR/app/.installed"
    fi
  fi
fi

# optional X SIM spoof (Xposed API 82 module; needs Vector + X)
if [ -f "$MODDIR/xsim/XSimSpoof.apk" ] && [ -f "$VEC" ] && \
   pm list packages 2>/dev/null | grep -q '^package:com.twitter.android$'; then
  pm list packages 2>/dev/null | grep -q '^package:com.serva.xsim$' || \
    pm install -r "$MODDIR/xsim/XSimSpoof.apk" >/dev/null 2>&1
  sh "$VEC" modules enable com.serva.xsim >/dev/null 2>&1
  sh "$VEC" scope set com.serva.xsim com.twitter.android/0 >/dev/null 2>&1
fi

# daemons (guards_watch_service also re-checks lock_guard / island_guard every 30 s)
$BB pgrep -f "guards_watch_service.sh" >/dev/null 2>&1 || \
  $BB setsid sh "$MODDIR/guards_watch_service.sh" >/dev/null 2>&1 </dev/null &
$BB pgrep -f "lock_panel_service.sh" >/dev/null 2>&1 || \
  $BB setsid sh "$MODDIR/lock_panel_service.sh" >/dev/null 2>&1 </dev/null &
$BB pgrep -f "lock_guard.sh run" >/dev/null 2>&1 || \
  $BB setsid sh "$MODDIR/lock_guard.sh" run >/dev/null 2>&1 </dev/null &
