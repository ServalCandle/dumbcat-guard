#!/system/bin/sh
# lock panel: busybox httpd on 127.0.0.1:8098 ONLY (no auth, on-device only)
BB=/data/adb/magisk/busybox
DIR=/data/adb/lock_panel
PIDF=$DIR/httpd.pid
LOG=/data/adb/lock_guard.log

while [ "$(getprop sys.boot_completed)" != "1" ]; do sleep 2; done
sleep 2
rm -f "$PIDF" "$DIR/httpd_ext.pid"

alive() {
  _p=""; read _p < "$PIDF" 2>/dev/null
  [ -n "$_p" ] || return 1
  kill -0 "$_p" 2>/dev/null || return 1
  _cl=""; read -r _cl < "/proc/$_p/cmdline" 2>/dev/null
  case "$_cl" in *"127.0.0.1:8098"*) return 0 ;; esac
  return 1
}

find_httpd() {
  for _p in $(pgrep -f "httpd -f -p 127.0.0.1:8098" 2>/dev/null); do
    if tr '\0' ' ' < "/proc/$_p/cmdline" 2>/dev/null | grep -q httpd; then
      echo "$_p"
      return 0
    fi
  done
  return 1
}

while :; do
  if ! alive; then
    if _ex=$(find_httpd); then
      echo "$_ex" > "$PIDF"
    else
      $BB httpd -f -p 127.0.0.1:8098 -h "$DIR" -c "$DIR/httpd_local.conf" >/dev/null 2>&1 &
      echo $! > "$PIDF"
      echo "$(date '+%Y-%m-%d %H:%M:%S') local panel httpd started" >> "$LOG"
    fi
  fi
  $BB sleep 20
done
