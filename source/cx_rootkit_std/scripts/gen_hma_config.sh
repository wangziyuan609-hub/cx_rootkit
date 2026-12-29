#!/system/bin/sh
# cx_rootkit: build an HMA-OSS (oss-179, configVersion 95) config.json.
#
# Usage:   gen_hma_config.sh <out.json> < package_names_on_stdin
# Input:   one package name per line (extra columns are ignored).
#
# The generated config mirrors the phone-side global hiding setup:
#   - every user app (package list supplied by caller) gets the common template
#   - template = presets detector_apps, root_apps, sus_apps, xposed, shizuku_dhizuku
#     + the 16 extra hidden packages (root / Xposed managers, this kit's own apps, ...)
#   - management / launcher / SystemUI / installer packages are excluded from scope
#
# Exit 0 on success; prints "scope=<n>" for the caller's log.

OUT="$1"
if [ -z "$OUT" ]; then
    echo "usage: gen_hma_config.sh <out.json>" >&2
    exit 2
fi

SCRIPT_DIR=${0%/*}
CFG_DIR="$SCRIPT_DIR/../config"
APP_CFG=$(cat "$CFG_DIR/appconfig.json" 2>/dev/null)
TOP_CFG=$(cat "$CFG_DIR/top.json" 2>/dev/null)
if [ -z "$APP_CFG" ] || [ -z "$TOP_CFG" ]; then
    echo "gen_hma_config: template files missing in $CFG_DIR" >&2
    exit 3
fi

# Apps that must never be scoped (they are launchers / SystemUI / installers /
# permission controllers / our own management apps and hiding utilities).
EXCLUDE="com.android.systemui
com.android.launcher
com.android.launcher2
com.android.launcher3
com.miui.home
com.mi.android.globallauncher
com.oppo.launcher
com.coloros.launcher
com.oneplus.launcher
net.oneplus.launcher
com.bbk.launcher2
com.vivo.launcher
com.huawei.android.launcher
com.hihonor.android.launcher
com.sec.android.app.launcher
com.google.android.apps.nexuslauncher
com.motorola.launcher3
com.nothing.launcher
com.sonymobile.home
com.lge.launcher3
com.transsion.hilauncher
com.teslacoilsw.launcher
com.android.packageinstaller
com.google.android.packageinstaller
com.android.permissioncontroller
com.google.android.permissioncontroller
com.android.settings
com.android.shell
com.sukisu.ultra
com.termux
bin.mt.plus
bin.mt.termex
moe.shizuku.privileged.api
com.yshalsager.shizukushortcuts
io.github.vvb2060.keyattestation
com.lv.kernel
com.jiangan.mask516
io.github.y313238812_arch.xmy
com.coloros16.liquidglass
com.elleng.adbswitch
com.screenmind.app
com.screenmind.focuscloak
org.frknkrc44.hma_oss
org.matrix.vector.manager"

# Also exclude every HOME launcher installed on this device (OEM desktop names vary).
# Otherwise the desktop ends up in scope, receives the "hide sensitive apps" template,
# and desktop icons of hidden apps (SukiSU, Termux, HMA manager, ...) vanish.
if command -v cmd >/dev/null 2>&1; then
    for _lp in $(cmd package query-activities --brief -a android.intent.action.MAIN -c android.intent.category.HOME 2>/dev/null \
            | tr -d '\r' | awk -F/ 'NF>=2 && $1 ~ /^[A-Za-z0-9_.]+$/ {print $1}' | sort -u); do
        case "$EXCLUDE" in
            *"
$_lp"*) : ;;
            *) EXCLUDE="$EXCLUDE
$_lp" ;;
        esac
    done
fi

if [ "$1" = "--print-exclude" ]; then
    printf '%s\n' "$EXCLUDE" | grep -E '^[A-Za-z0-9_.]+$' | sort -u
    exit 0
fi

TMP_PKGS="${OUT}.pkgs.$$"
TMP_EXCL="${OUT}.excl.$$"
TMP_OUT="${OUT}.tmp.$$"

# Normalise stdin -> unique, syntactically safe package names.
tr -d '\r' | awk '{print $1}' | grep -E '^[A-Za-z0-9_.]+$' | sort -u > "$TMP_PKGS"
printf '%s\n' "$EXCLUDE" | grep -E '^[A-Za-z0-9_.]+$' | sort -u > "$TMP_EXCL"
grep -F -x -v -f "$TMP_EXCL" "$TMP_PKGS" > "${TMP_PKGS}.kept"
mv "${TMP_PKGS}.kept" "$TMP_PKGS"

count=$(wc -l < "$TMP_PKGS" | tr -d ' ')

{
    printf '%s' "$TOP_CFG" | sed 's/}$//'
    printf ',"defaultConfig":%s,"scope":{' "$APP_CFG"
    first=1
    while IFS= read -r pkg; do
        [ -n "$pkg" ] || continue
        if [ "$first" -eq 1 ]; then
            first=0
        else
            printf ','
        fi
        printf '"%s":%s' "$pkg" "$APP_CFG"
    done < "$TMP_PKGS"
    printf '}}\n'
} > "$TMP_OUT"

if ! grep -q '"scope":{' "$TMP_OUT"; then
    rm -f "$TMP_OUT" "$TMP_PKGS" "$TMP_EXCL"
    echo "gen_hma_config: failed to build json" >&2
    exit 4
fi

mv "$TMP_OUT" "$OUT" || exit 5
rm -f "$TMP_PKGS" "$TMP_EXCL"
echo "scope=$count"
exit 0
