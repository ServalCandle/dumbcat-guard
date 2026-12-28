#!/system/bin/sh
# DumbCat Guard - Magisk installer script (sourced by Magisk's installer).
# Generates panel_auth.conf with a fresh random password (override with DC_PANEL_USER / DC_PANEL_PASS)
# and sets permissions. Nothing here touches /data/adb outside $MODPATH.
SKIPUNZIP=0

ui_print "- Dumb Cat Security Module by ServalCandle: lock guard + Cast Away + panel 8098 (X SIM switch, holiday themes & icon)"

BB=/data/adb/magisk/busybox
[ -x "$BB" ] || abort "! Magisk busybox not found at $BB"

# ---- feature probes (warn only; scripts probe again at runtime) ----
for _t in iptables ip6tables inotifyd; do
  [ -x "/system/bin/$_t" ] || [ -x "/system/xbin/$_t" ] || [ -x "/data/adb/magisk/$_t" ] || \
    ui_print "! $_t not found - related Cast Away protections may be unavailable on this ROM"
done
if ! cmd phone get-allowed-network-types-for-users >/dev/null 2>&1; then
  ui_print "! cmd phone get-allowed-network-types-for-users failed - Cast Away may not cut mobile data here"
fi

# ---- panel login (browser only; the bundled app authenticates with a per-device appkey) ----
# random 32-hex key per install (no shared key ships in the zip); service.sh copies it into the
# shell app's private files dir at boot so the app logs in without a login screen.
_ak=$($BB od -An -N16 -tx1 /dev/urandom 2>/dev/null | $BB tr -d ' \n')
[ ${#_ak} -eq 32 ] || _ak=$($BB hexdump -n 16 -e '16/1 "%02x"' /dev/urandom 2>/dev/null | $BB tr -d ' \n')
[ ${#_ak} -eq 32 ] || abort "! could not generate appkey"
case "$_ak" in *[!0-9a-f]*) abort "! generated appkey is not hex" ;; esac
_usr="${DC_PANEL_USER:-admin}"
if [ -n "$DC_PANEL_PASS" ]; then
  _pw="$DC_PANEL_PASS"
else
  _pw=$($BB head -c 96 /dev/urandom | $BB base64 | $BB tr -dc 'A-Za-z2-9' | $BB cut -c1-12)
fi
[ -n "$_pw" ] || abort "! could not generate panel password"
_salt=$($BB od -An -N8 -tx1 /dev/urandom 2>/dev/null | $BB tr -d ' \n')
[ -n "$_salt" ] || _salt=$($BB hexdump -n 8 -e '8/1 "%02x"' /dev/urandom 2>/dev/null)
[ -n "$_salt" ] || abort "! could not generate salt"
_hash=$(printf '%s' "$_salt:$_pw" | sha256sum 2>/dev/null | $BB cut -d' ' -f1)
[ -n "$_hash" ] || _hash=$(printf '%s' "$_salt:$_pw" | $BB sha256sum | $BB cut -d' ' -f1)
[ -n "$_hash" ] || abort "! sha256sum unavailable"
{
  echo "user=$_usr"
  echo "salt=$_salt"
  echo "passhash=$_hash"
  echo "appkey=$_ak"
} > "$MODPATH/panel_auth.conf"
rm -f "$MODPATH/appkey"

# ---- lock_guard grant key: per-install random key, sha256 written into lock_guard.sh KEY_HASH ----
_lk=$($BB head -c 48 /dev/urandom | $BB base64 | $BB tr -dc 'A-Za-z0-9' | $BB cut -c1-24)
[ -n "$_lk" ] || abort "! could not generate lock_guard key"
printf '%s' "$_lk" > "$MODPATH/lock_guard.key"
_lh=$(printf '%s' "$_lk" | sha256sum 2>/dev/null | $BB cut -d' ' -f1)
[ -n "$_lh" ] || _lh=$(printf '%s' "$_lk" | $BB sha256sum | $BB cut -d' ' -f1)
[ -n "$_lh" ] || abort "! sha256sum unavailable"
$BB sed -i "s/^KEY_HASH=.*/KEY_HASH=$_lh/" "$MODPATH/lock_guard.sh" || abort "! could not patch KEY_HASH"
grep -q "^KEY_HASH=$_lh\$" "$MODPATH/lock_guard.sh" || abort "! KEY_HASH patch failed"

# ---- permissions ----
set_perm_recursive "$MODPATH" 0 0 0755 0644
for _s in customize.sh service.sh uninstall.sh setpass.sh panel_auth.sh lock_guard.sh lock_guard_bio.sh \
          island_mode.sh island_guard.sh island_guard_event.sh guards_watch_service.sh lock_panel_service.sh \
          lock_panel/cgi-bin/api.sh; do
  [ -f "$MODPATH/$_s" ] && set_perm "$MODPATH/$_s" 0 0 0755
done
set_perm "$MODPATH/panel_auth.conf" 0 0 0600
set_perm "$MODPATH/lock_guard.key" 0 0 0600
[ -f "$MODPATH/lock_panel/httpd_local.conf" ] && set_perm "$MODPATH/lock_panel/httpd_local.conf" 0 0 0600

ui_print "- Panel login (browser http://127.0.0.1:8098/): user=$_usr pass=$_pw"
ui_print "- Change it later: sh /data/adb/modules/dumbcat-guard/setpass.sh <new-password> [user]"
ui_print "- The bundled app (com.servalcandle.dumbcat) needs no login."
[ -f "$MODPATH/app/DumbCatData.apk" ] || ui_print "! app/DumbCatData.apk not bundled - install the app manually"
if [ -f "$MODPATH/xsim/XSimSpoof.apk" ]; then
  ui_print "- X SIM spoof bundled: enabled at boot only if Vector (zygisk_vector) and X are installed"
fi
ui_print "- Reboot to activate."
