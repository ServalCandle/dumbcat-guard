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
# (the app authenticates with the per-device appkey; see the sync block below)
if [ -f "$MODDIR/app/DumbCatData.apk" ]; then
  _ver=$(sed -n 's/^version=//p' "$MODDIR/module.prop" 2>/dev/null | head -n 1)
  if ! pm list packages 2>/dev/null | grep -q '^package:com.servalcandle.dumbcat$' || \
     [ "$(cat "$MODDIR/app/.installed" 2>/dev/null)" != "$_ver" ]; then
    if pm install -r "$MODDIR/app/DumbCatData.apk" >/dev/null 2>&1; then
      printf '%s\n' "$_ver" > "$MODDIR/app/.installed"
    fi
  fi
fi

# per-device panel key: copy appkey from panel_auth.conf into the app's private files dir
# (root writes it, chown to the app uid, chcon to the app data context; the app reads it at launch)
if [ -f "$MODDIR/panel_auth.conf" ] && [ -d /data/data/com.servalcandle.dumbcat ]; then
  _ak=$(sed -n 's/^appkey=//p' "$MODDIR/panel_auth.conf" 2>/dev/null | head -n 1 | tr -d ' \r\n')
  if [ -n "$_ak" ]; then
    _dd=/data/data/com.servalcandle.dumbcat
    _f="$_dd/files/appkey"
    if [ ! -f "$_f" ] || [ "$(cat "$_f" 2>/dev/null)" != "$_ak" ]; then
      mkdir -p "$_dd/files" 2>/dev/null
      _uid=$($BB stat -c %u "$_dd" 2>/dev/null)
      _gid=$($BB stat -c %g "$_dd" 2>/dev/null)
      _ctx=$($BB ls -Zd "$_dd" 2>/dev/null | $BB awk '{print $1}')
      printf '%s\n' "$_ak" > "$_f" 2>/dev/null
      [ -n "$_uid" ] && [ -n "$_gid" ] && $BB chown "$_uid:$_gid" "$_f" "$_dd/files" 2>/dev/null
      $BB chmod 600 "$_f" 2>/dev/null
      $BB chmod 700 "$_dd/files" 2>/dev/null
      case "$_ctx" in u:object_r:*) $BB chcon "$_ctx" "$_f" "$_dd/files" 2>/dev/null ;; esac
    fi
  fi
fi

# optional X SIM spoof (Xposed API 82 module; needs Vector + X)
if [ -f "$MODDIR/xsim/XSimSpoof.apk" ] && [ -f "$VEC" ] && \
   pm list packages 2>/dev/null | grep -q '^package:com.twitter.android$'; then
  pm list packages 2>/dev/null | grep -q '^package:com.servalcandle.xsim$' || \
    pm install -r "$MODDIR/xsim/XSimSpoof.apk" >/dev/null 2>&1
  sh "$VEC" modules enable com.servalcandle.xsim >/dev/null 2>&1
  sh "$VEC" scope set com.servalcandle.xsim com.twitter.android/0 >/dev/null 2>&1
fi

# daemons (guards_watch_service also re-checks lock_guard / island_guard every 30 s)
$BB pgrep -f "guards_watch_service.sh" >/dev/null 2>&1 || \
  $BB setsid sh "$MODDIR/guards_watch_service.sh" >/dev/null 2>&1 </dev/null &
$BB pgrep -f "lock_panel_service.sh" >/dev/null 2>&1 || \
  $BB setsid sh "$MODDIR/lock_panel_service.sh" >/dev/null 2>&1 </dev/null &
$BB pgrep -f "lock_guard.sh run" >/dev/null 2>&1 || \
  $BB setsid sh "$MODDIR/lock_guard.sh" run >/dev/null 2>&1 </dev/null &
