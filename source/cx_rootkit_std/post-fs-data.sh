#!/system/bin/sh
# cx_rootkit post-fs-data.sh — runs early at boot, before zygote/system_server.
# Safety net: if HMA-OSS is active but has no config.json yet, seed the generic
# global hiding config here so HMAService finds it when it initialises.
# Never touches an existing config.json.

# Busybox mkdir applet is broken on the tested ROM; use system toybox mkdir.
if [ -x /system/bin/mkdir ]; then
    mkdir() { /system/bin/mkdir "$@"; }
fi

CX_ROOT="${CX_TEST_ROOT:-}"
CX_ADB="$CX_ROOT/data/adb"
MODDIR=${0%/*}
CX_STATE="$CX_ADB/cx_rootkit"
CX_LOG="$CX_STATE/post-fs-data.log"

# Any existing NON-EMPTY HMA config -> do nothing (existing setup is sacred).
# v3.1.2: an empty config.json is a failed/pending write and gets re-seeded.
for d in "$CX_ROOT"/data/misc/hide_my_applist_*; do
    if [ -s "$d/config.json" ]; then
        # Adopt the default dir created by an older kit (v3.1.0 wrote no marker).
        if [ "$d" = "$CX_ROOT/data/misc/hide_my_applist_cxkit" ]; then
            : > "$d/.cx_rootkit_owned" 2>/dev/null
        fi
        exit 0
    fi
done

# Only act when the companion HMA module is present and enabled.
[ -d "$CX_ADB/modules/hma_oss_zygisk" ] || exit 0
[ -e "$CX_ADB/modules/hma_oss_zygisk/disable" ] && exit 0
[ -e "$CX_ADB/modules/hma_oss_zygisk/remove" ] && exit 0
[ -f "$CX_ROOT/data/system/packages.list" ] || exit 0

mkdir -p "$CX_STATE" 2>/dev/null
cx_log() {
    echo "$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null) $*" >> "$CX_LOG" 2>/dev/null
}

dest=""
for d in "$CX_ROOT"/data/misc/hide_my_applist_*; do
    [ -d "$d" ] && dest="$d" && break
done
[ -n "$dest" ] || dest="$CX_ROOT/data/misc/hide_my_applist_cxkit"
dest_created=0
if [ ! -d "$dest" ]; then
    mkdir -p "$dest" 2>/dev/null || exit 1
    dest_created=1
fi

tmp="$CX_STATE/.pkgs-ps"
awk '$2+0 >= 10000 && $2+0 < 20000 { print $1 }' "$CX_ROOT/data/system/packages.list" 2>/dev/null > "$tmp"
n=$(wc -l < "$tmp" 2>/dev/null | tr -d ' ')
if [ "${n:-0}" -lt 1 ]; then
    cx_log "post-fs-data: package list empty ($n), skip HMA seed"
    exit 0
fi

if out=$(sh "$MODDIR/scripts/gen_hma_config.sh" "$dest/config.json" < "$tmp" 2>&1); then
    chown 1000:1000 "$dest" "$dest/config.json" 2>/dev/null
    chmod 0700 "$dest" 2>/dev/null
    chmod 0600 "$dest/config.json" 2>/dev/null
    chcon u:object_r:system_data_file:s0 "$dest" "$dest/config.json" 2>/dev/null
    # v3.1.1 ownership markers (see uninstall.sh): whole dir only when we
    # created it (or it is our default dir); otherwise only the generated config.
    if [ "$dest_created" -eq 1 ] || [ "$dest" = "$CX_ROOT/data/misc/hide_my_applist_cxkit" ]; then
        : > "$dest/.cx_rootkit_owned" 2>/dev/null
    else
        : > "$dest/.cx_rootkit_config" 2>/dev/null
    fi
    cx_log "post-fs-data: seeded HMA config $dest/config.json ($out)"
else
    cx_log "post-fs-data: HMA seed failed: $out"
fi
rm -f "$tmp" 2>/dev/null
exit 0
