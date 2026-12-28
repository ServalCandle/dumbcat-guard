#!/system/bin/sh
# panel_auth.sh - shared login gate for the two local panels (8098 lock panel, 8099 main panel).
# Deployed at /data/adb/panel_auth.sh and sourced by both cgi-bin/api.sh scripts.
#
#   conf    /data/adb/panel_auth.conf
#             user=<name>
#             salt=<hex>
#             passhash=sha256("<salt>:<password>")
#             appkey=<hex>        per-device random key written at install; the module copies it
#                                 into the app's private files dir (files/appkey), and the app's
#                                 WebView gets it as cookie dc_auth, so no login inside the app
#   cookie  dc_auth=<session-token>   (or the appkey itself)
#   session /data/adb/panel_sessions/<token>   first line = expiry epoch (0 = never)
#
# A browser (any browser, even on the phone itself) gets {"ok":false,"error":"auth"} from every
# action until it POSTs action=login with the right user/password; login sets the cookie.
# The cookie is scoped to host 127.0.0.1 (not the port), so one login unlocks both panels.
PA_CONF=/data/adb/panel_auth.conf
PA_SESS=/data/adb/panel_sessions
PA_TTL=86400

PA_USER=""; PA_SALT=""; PA_HASH=""; PA_APPKEY=""; PA_SETCOOKIE=""

pa_load() {
  PA_USER=""; PA_SALT=""; PA_HASH=""; PA_APPKEY=""
  [ -f "$PA_CONF" ] || return 1
  PA_USER=$(sed -n 's/^user=//p' "$PA_CONF" | head -n 1)
  PA_SALT=$(sed -n 's/^salt=//p' "$PA_CONF" | head -n 1)
  PA_HASH=$(sed -n 's/^passhash=//p' "$PA_CONF" | head -n 1)
  PA_APPKEY=$(sed -n 's/^appkey=//p' "$PA_CONF" | head -n 1)
  [ -n "$PA_SALT" ] && [ -n "$PA_HASH" ] && [ -n "$PA_APPKEY" ]
}

pa_hash() { printf '%s' "$1" | sha256sum | cut -d' ' -f1; }

pa_cookie() {
  _pc="${HTTP_COOKIE:-}"
  [ -n "$_pc" ] || return 1
  _po="$IFS"; IFS=';'
  for _pkv in $_pc; do
    _pkv="${_pkv# }"
    case "$_pkv" in
      dc_auth=*) IFS="$_po"; printf '%s' "${_pkv#dc_auth=}"; return 0 ;;
    esac
  done
  IFS="$_po"
  return 1
}

pa_authed() {
  pa_load || return 1
  _pt=$(pa_cookie) || return 1
  [ -n "$_pt" ] || return 1
  [ "$_pt" = "$PA_APPKEY" ] && return 0
  case "$_pt" in *[!0-9a-f]*) return 1 ;; esac
  _pf="$PA_SESS/$_pt"
  [ -f "$_pf" ] || return 1
  _pexp=$(head -n 1 "$_pf" 2>/dev/null)
  case "$_pexp" in ''|*[!0-9]*) return 1 ;; esac
  _pnow=$(date +%s)
  if [ "$_pexp" = "0" ] || [ "$_pnow" -lt "$_pexp" ]; then return 0; fi
  rm -f "$_pf"
  return 1
}

pa_cors() {
  case "${HTTP_ORIGIN:-}" in
    http://127.0.0.1:8098|http://localhost:8098|http://127.0.0.1:8099|http://localhost:8099)
      printf 'Access-Control-Allow-Origin: %s\r\n' "$HTTP_ORIGIN"
      printf 'Access-Control-Allow-Credentials: true\r\n' ;;
  esac
}

pa_json_headers() {
  printf 'Content-Type: application/json; charset=utf-8\r\n'
  printf 'Cache-Control: no-store\r\n'
  pa_cors
  [ -n "$PA_SETCOOKIE" ] && printf '%s\r\n' "$PA_SETCOOKIE"
  printf '\r\n'
}

pa_gate() {
  # exits the calling script with {"ok":false,"error":"auth"} unless logged in
  pa_authed && return 0
  PA_SETCOOKIE=""
  pa_json_headers
  printf '{"ok":false,"error":"auth"}'
  exit 0
}

pa_login() {
  # $1 user, $2 password; returns 0 and sets PA_SETCOOKIE on success
  PA_SETCOOKIE=""
  pa_load || return 1
  [ -n "$1" ] && [ -n "$2" ] || return 1
  if [ "$1" != "$PA_USER" ]; then sleep 1; return 1; fi
  if [ "$(pa_hash "$PA_SALT:$2")" != "$PA_HASH" ]; then sleep 1; return 1; fi
  mkdir -p "$PA_SESS" 2>/dev/null
  chmod 700 "$PA_SESS" 2>/dev/null
  _ptok=$(head -c 24 /dev/urandom | sha256sum | cut -d' ' -f1)
  case "$_ptok" in ''|*[!0-9a-f]*) return 1 ;; esac
  _pnow=$(date +%s)
  printf '%s\n' "$((_pnow + PA_TTL))" > "$PA_SESS/$_ptok" 2>/dev/null || return 1
  chmod 600 "$PA_SESS/$_ptok" 2>/dev/null
  # prune expired sessions
  for _pf in "$PA_SESS"/*; do
    [ -f "$_pf" ] || continue
    _pexp=$(head -n 1 "$_pf" 2>/dev/null)
    case "$_pexp" in ''|*[!0-9]*) rm -f "$_pf"; continue ;; esac
    if [ "$_pexp" != "0" ] && [ "$_pnow" -ge "$_pexp" ]; then rm -f "$_pf"; fi
  done
  PA_SETCOOKIE="Set-Cookie: dc_auth=$_ptok; Path=/; Max-Age=$PA_TTL; SameSite=Strict; HttpOnly"
  return 0
}

pa_logout() {
  PA_SETCOOKIE=""
  _pt=$(pa_cookie) || _pt=""
  case "$_pt" in
    ''|*[!0-9a-f]*) ;;
    *) rm -f "$PA_SESS/$_pt" ;;
  esac
  PA_SETCOOKIE="Set-Cookie: dc_auth=; Path=/; Max-Age=0; SameSite=Strict; HttpOnly"
  return 0
}
