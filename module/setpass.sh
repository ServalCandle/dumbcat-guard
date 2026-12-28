#!/system/bin/sh
# Change the browser login for the local panel (8098).
# usage: sh setpass.sh <new-password> [username]      (username defaults to the current one)
# Keeps appkey unchanged, so the bundled app keeps working without a reinstall.
MODDIR=${0%/*}
BB=/data/adb/magisk/busybox
CONF="$MODDIR/panel_auth.conf"
[ -f "$CONF" ] || { echo "no panel_auth.conf in $MODDIR"; exit 1; }
_pw="$1"; _usr="$2"
[ -n "$_pw" ] || { echo "usage: sh setpass.sh <new-password> [user]"; exit 1; }
[ -n "$_usr" ] || _usr=$(sed -n 's/^user=//p' "$CONF" | head -n 1)
_ak=$(sed -n 's/^appkey=//p' "$CONF" | head -n 1)
[ -n "$_ak" ] || { echo "appkey missing in $CONF"; exit 1; }
_salt=$($BB od -An -N8 -tx1 /dev/urandom 2>/dev/null | $BB tr -d ' \n')
[ -n "$_salt" ] || _salt=$($BB hexdump -n 8 -e '8/1 "%02x"' /dev/urandom 2>/dev/null)
[ -n "$_salt" ] || { echo "could not generate salt"; exit 1; }
_hash=$(printf '%s' "$_salt:$_pw" | sha256sum 2>/dev/null | $BB cut -d' ' -f1)
[ -n "$_hash" ] || _hash=$(printf '%s' "$_salt:$_pw" | $BB sha256sum | $BB cut -d' ' -f1)
[ -n "$_hash" ] || { echo "sha256sum unavailable"; exit 1; }
{
  echo "user=$_usr"
  echo "salt=$_salt"
  echo "passhash=$_hash"
  echo "appkey=$_ak"
} > "$CONF.tmp" && mv "$CONF.tmp" "$CONF"
chmod 600 "$CONF"
rm -f "$MODDIR"/panel_sessions/* 2>/dev/null
echo "OK user=$_usr (all browser sessions cleared)"
