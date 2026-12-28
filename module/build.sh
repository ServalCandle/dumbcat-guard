#!/usr/bin/env bash
# Assemble the generic "DumbCat Guard" Magisk module zip from this repo.
# Repo-only: nothing here talks to a device.
#
#   ./build.sh [out.zip]
#
# Inputs (all optional except the repo sources):
#   DC_APP_APK    shell app APK to bundle   (default: PC backup DumbCatData_v2.4.apk)
#   DC_XSIM_APK   XSimSpoof APK to bundle   (default: xsim/build/XSimSpoof.apk, run xsim/build.sh first)
#   DC_APPKEY     appkey baked into the app (default: read from DC_AUTH_CONF)
#   DC_AUTH_CONF  panel_auth.conf to read appkey from (default: PC backup copy; never stored in git)
set -e
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ROOTW="$(cd "$ROOT" && pwd -W 2>/dev/null || echo "$ROOT")"
ID=dumbcat-guard
VER=$(sed -n 's/^version=//p' "$ROOT/module/module.prop")
HERE="$ROOT/module"
WORK="$HERE/.build"
MOD="$WORK/$ID"
DIST="$HERE/dist"
OUT="${1:-$DIST/$ID-$VER.zip}"

APP_APK="${DC_APP_APK:-$HOME/Downloads/dumbcat-build/dumbcat-app/DumbCatData_v2.4.apk}"
XSIM_APK="${DC_XSIM_APK:-$ROOT/xsim/build/XSimSpoof.apk}"
CONF="${DC_AUTH_CONF:-$HOME/Downloads/dumbcat-build/tmp_authy/panel_auth.conf}"

if [ -n "${DC_APPKEY:-}" ]; then AK="$DC_APPKEY"; else
  AK="$(sed -n 's/^appkey=//p' "$CONF" 2>/dev/null | head -n 1 | tr -d ' \r\n')"
fi
[ -n "$AK" ] || { echo "ERROR: appkey not found (set DC_APPKEY or DC_AUTH_CONF)" >&2; exit 1; }

rm -rf "$WORK"
mkdir -p "$MOD/lock_panel/cgi-bin" "$MOD/app" "$MOD/xsim" "$DIST"
printf '%s\n' "$AK" > "$MOD/appkey"

# --- copy + rewrite: legacy flat /data/adb/<file> -> /data/adb/modules/dumbcat-guard/<file> ---
# (keeps /data/adb/magisk and /data/adb/modules untouched; refuses to leave stray flat paths)
MODW="$(cd "$MOD" && pwd -W 2>/dev/null || echo "$MOD")"
python - "$ROOTW" "$MODW" <<'PY'
import os, re, sys
root, mod = sys.argv[1], sys.argv[2]
pat = re.compile(r'/data/adb(?!/magisk\b|/modules\b)(?![\w.-])')
files = [
    ('lock_panel/scripts/lock_guard.sh', 'lock_guard.sh'),
    ('lock_panel/scripts/lock_guard_bio.sh', 'lock_guard_bio.sh'),
    ('lock_panel/scripts/island_mode.sh', 'island_mode.sh'),
    ('lock_panel/scripts/island_guard.sh', 'island_guard.sh'),
    ('lock_panel/scripts/island_guard_event.sh', 'island_guard_event.sh'),
    ('lock_panel/scripts/guards_watch_service.sh', 'guards_watch_service.sh'),
    ('lock_panel/scripts/lock_panel_service.sh', 'lock_panel_service.sh'),
    ('panel/panel_auth.sh', 'panel_auth.sh'),
    ('lock_panel/cgi-bin/api.sh', 'lock_panel/cgi-bin/api.sh'),
    ('lock_panel/index.html', 'lock_panel/index.html'),
    ('lock_panel/holiday.html', 'lock_panel/holiday.html'),
    ('lock_panel/holiday.js', 'lock_panel/holiday.js'),
    ('lock_panel/manifest.json', 'lock_panel/manifest.json'),
]
for src, dst in files:
    s = open(os.path.join(root, src), 'r', encoding='utf-8', newline='').read()
    s2 = pat.sub('/data/adb/modules/dumbcat-guard', s)
    bad = [m.group(0) for m in pat.finditer(s2)]
    if bad:
        sys.exit('stray /data/adb path in %s: %r' % (dst, bad[:3]))
    out = os.path.join(mod, dst)
    os.makedirs(os.path.dirname(out), exist_ok=True)
    open(out, 'w', encoding='utf-8', newline='').write(s2)
print('rewrote %d files' % len(files))
PY

# --- static module files ---
for f in module.prop customize.sh service.sh uninstall.sh setpass.sh; do
  cp "$HERE/$f" "$MOD/$f"
done
: > "$MOD/lock_panel/httpd_local.conf"

# --- optional bundled APKs ---
if [ -f "$APP_APK" ]; then cp "$APP_APK" "$MOD/app/DumbCatData.apk"; else echo "WARN: app APK not found: $APP_APK"; fi
if [ -f "$XSIM_APK" ]; then cp "$XSIM_APK" "$MOD/xsim/XSimSpoof.apk"; else echo "WARN: xsim APK not found: $XSIM_APK (run xsim/build.sh)"; fi

# --- syntax check + zip ---
for f in "$MOD"/*.sh "$MOD/lock_panel/cgi-bin/api.sh"; do
  sh -n "$f" || { echo "syntax error: $f" >&2; exit 1; }
done
MODW="$(cd "$MOD" && pwd -W 2>/dev/null || echo "$MOD")"
OUTW="$(cd "$DIST" && pwd -W 2>/dev/null || echo "$DIST")/$(basename "$OUT")"
python - "$MODW" "$OUTW" <<'PY'
import os, sys, zipfile
mod, out = sys.argv[1], sys.argv[2]
with zipfile.ZipFile(out, 'w', zipfile.ZIP_DEFLATED) as z:
    for base, _, names in os.walk(mod):
        for n in sorted(names):
            full = os.path.join(base, n)
            rel = os.path.relpath(full, mod).replace('\\', '/')
            zi = zipfile.ZipInfo(rel, date_time=(2026, 1, 1, 0, 0, 0))
            zi.compress_type = zipfile.ZIP_DEFLATED
            zi.external_attr = (0o755 if n.endswith('.sh') else 0o644) << 16
            with open(full, 'rb') as f:
                z.writestr(zi, f.read())
print('zip:', out)
PY
ls -la "$OUT"
md5sum "$OUT"
python -c "import zipfile,sys; [print('%8d  %s' % (i.file_size, i.filename)) for i in zipfile.ZipFile(sys.argv[1]).infolist()]" "$OUTW"
