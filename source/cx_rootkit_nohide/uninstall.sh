#!/system/bin/sh
# cx_rootkit uninstall.sh (v3.1.1 ownership-aware)
#
# v3.1.0 deleted the companion module dirs, /data/adb/lspd and the HMA config
# unconditionally.  If any of them pre-existed before the kit was installed
# (customize.sh keeps existing modules/configs untouched), that wiped the
# user's own setup.  From v3.1.1 every directory this kit creates carries a
# .cx_rootkit_owned marker and only those are removed.  A generated config.json
# inside a pre-existing HMA dir is marked .cx_rootkit_config so only that
# generated file is deleted.
#
# CX_TEST_ROOT is empty on a real uninstall; the offline self-test sets it.

CX_ROOT="${CX_TEST_ROOT:-}"
CX_ADB="$CX_ROOT/data/adb"
MISC="$CX_ROOT/data/misc"

# --- ownership flags must be read BEFORE deleting anything ---
VEC_OWNED=0
HMA_OWNED=0
for p in "$CX_ADB/modules/zygisk_vector/.cx_rootkit_owned" "$CX_ADB/modules_update/zygisk_vector/.cx_rootkit_owned"; do
    [ -f "$p" ] && VEC_OWNED=1
done
for p in "$CX_ADB/modules/hma_oss_zygisk/.cx_rootkit_owned" "$CX_ADB/modules_update/hma_oss_zygisk/.cx_rootkit_owned"; do
    [ -f "$p" ] && HMA_OWNED=1
done

# --- companion modules created by the kit (installed or still pending) ---
for name in zygisk_vector hma_oss_zygisk simple_flag_secure_zygisk; do
    for base in "$CX_ADB/modules" "$CX_ADB/modules_update"; do
        d="$base/$name"
        if [ -f "$d/.cx_rootkit_owned" ]; then
            rm -rf "$d"
        fi
    done
done

# --- Vector's data dir only when Vector itself was installed by the kit ---
if [ "$VEC_OWNED" -eq 1 ]; then
    rm -rf "$CX_ADB/lspd"
fi

# --- stale upstream HMA hooks only when HMA itself was installed by the kit ---
if [ "$HMA_OWNED" -eq 1 ]; then
    rm -f "$CX_ADB/boot-completed.d/hmaoss.sh" "$CX_ADB/post-fs-data.d/hmaoss.sh" "$CX_ADB/post-mount.d/hmaoss.sh"
fi

# --- HMA config dirs: whole dir only if we created it; generated config only otherwise ---
for d in "$MISC"/hide_my_applist_*; do
    [ -d "$d" ] || continue
    if [ -f "$d/.cx_rootkit_owned" ]; then
        rm -rf "$d"
    elif [ -f "$d/.cx_rootkit_config" ]; then
        rm -f "$d/config.json" "$d/.cx_rootkit_config"
    fi
done

# --- the kit's own state/log dir is always ours ---
rm -rf "$CX_ADB/cx_rootkit"
exit 0
