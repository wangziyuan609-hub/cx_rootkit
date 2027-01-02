#!/system/bin/sh
# cx_rootkit customize.sh
# Sourced by the KernelSU installer (booted Android, root).
# CX_TEST_ROOT is empty in production; only the offline self-test sets it.

# KernelSU runs install scripts with ASH_STANDALONE=1, so bare `mkdir` uses the
# busybox applet. On at least one tested ROM (OnePlus PJE110 / ColorOS 16) that
# applet fails with: mkdir: can't create directory '/': Invalid argument.
# Use the system toybox mkdir explicitly (a shell function also covers the
# installer's own later mktouch/mkdir calls in this same shell).
if [ -x /system/bin/mkdir ]; then
    mkdir() { /system/bin/mkdir "$@"; }
fi

CX_VERSION=v3.2.0
CX_ROOT="${CX_TEST_ROOT:-}"
CX_ADB="$CX_ROOT/data/adb"
CX_STATE="$CX_ADB/cx_rootkit"
CX_LOG="$CX_STATE/install.log"
mkdir -p "$CX_STATE" 2>/dev/null
: >> "$CX_LOG" 2>/dev/null

cx_say() {
    if command -v ui_print >/dev/null 2>&1; then
        ui_print "$*"
    else
        echo "$*"
    fi
    echo "$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null) $*" >> "$CX_LOG" 2>/dev/null
}

# chown/chmod/chcon a freshly copied module tree the same way the installer does.
cx_perm_tree() {
    d="$1"
    if command -v set_perm_recursive >/dev/null 2>&1; then
        set_perm_recursive "$d" 0 0 0755 0644 2>/dev/null
    fi
    chmod -R u+rwX,go+rX "$d" 2>/dev/null
}

# v3.0.0 single-entry design: hide a companion module from KernelSU's module list
# (ksud list only shows dirs that have module.prop) while keeping its files in
# /data/adb/modules so ReZygisk still finds zygisk/<abi>.so and KernelSU still
# runs its scripts.  disable/remove become symlinks to cx_rootkit's own flags,
# so disabling/uninstalling the one visible module also pauses/removes these.
cx_hide_submodule() {
    d="$1"
    [ -f "$d/module.prop" ] && mv -f "$d/module.prop" "$d/module.prop.kit_orig" 2>/dev/null
    ln -sf ../cx_rootkit/disable "$d/disable" 2>/dev/null
    ln -sf ../cx_rootkit/remove "$d/remove" 2>/dev/null
}

# v3.1.1 ownership marker: uninstall.sh only deletes directories that carry
# this marker, so a module or HMA config that pre-existed before the kit was
# installed (kept by the "already exists" branch) is never removed by our
# uninstall.
cx_mark_owned() {
    : > "$1/.cx_rootkit_owned" 2>/dev/null
}

cx_pick_dir() {
    for p in "$CX_ADB/modules/$1" "$CX_ADB/modules_update/$1"; do
        if [ -d "$p" ]; then
            printf '%s' "$p"
            return 0
        fi
    done
    return 1
}

cx_ensure_apk() {
    pkg="$1"
    apk="$2"
    label="$3"
    if pm path "$pkg" >/dev/null 2>&1; then
        cx_say "- 已安装 $label（$pkg）：保留原样"
        return 0
    fi
    if [ ! -f "$apk" ]; then
        cx_say "! 找不到 $label 的 APK：$apk"
        return 1
    fi
    cx_say "- 正在安装 $label（$pkg）..."
    out=$(pm install -r "$apk" 2>&1)
    rc=$?
    cx_say "  pm 输出：$(printf '%s' "$out" | tr '\n' ' ' | cut -c1-240)"
    if [ "$rc" -eq 0 ]; then
        cx_say "- $label 安装成功"
        return 0
    fi
    cx_say "! $label 安装失败（rc=$rc）；首次开机后 service.sh 会再试"
    return 1
}

# Fill $CX_STATE/.pkgs with candidate package names (only used for HMA seed generation).
cx_collect_pkgs() {
    pm list packages -U 2>/dev/null | awk '
        /^package:/ {
            p=$1; sub(/^package:/, "", p);
            u=$2; sub(/^uid:/, "", u); sub(/,.*/, "", u);
            if (u+0 >= 10000 && u+0 < 20000) print p;
        }' > "$CX_STATE/.pkgs"
    n=$(wc -l < "$CX_STATE/.pkgs" 2>/dev/null | tr -d ' ')
    # v3.1.2: fall back to packages.list only when pm gave nothing; a genuinely
    # tiny app list (<20 apps on clean AOSP/emulator devices) is still valid.
    if [ "${n:-0}" -lt 1 ] && [ -f "$CX_ROOT/data/system/packages.list" ]; then
        awk '$2+0 >= 10000 && $2+0 < 20000 { print $1 }' \
            "$CX_ROOT/data/system/packages.list" > "$CX_STATE/.pkgs"
    fi
}

# Make sure HMA has a config.json BEFORE its system service starts at next boot.
# Existing config is never touched.
cx_seed_hma() {
    existing=""
    for d in "$CX_ROOT"/data/misc/hide_my_applist_*; do
        [ -d "$d" ] || continue
        # v3.1.2: only a NON-EMPTY config counts as existing (an empty file is a
        # failed/pending write and gets re-seeded).
        if [ -s "$d/config.json" ]; then
            # v3.2.0-fix: old configs scoped OEM launchers too -> hiding sensitive apps
            # from the desktop hid their icons. If any launcher/protected package is in
            # the scope of the existing config, back it up and regenerate.
            _cx_bad_scope=0
            _cx_exc=$(sh "$MODPATH/scripts/gen_hma_config.sh" --print-exclude 2>/dev/null)
            for _cx_p in $_cx_exc; do
                if grep -q "\"$_cx_p\"[[:space:]]*:" "$d/config.json" 2>/dev/null; then
                    _cx_bad_scope=1
                    break
                fi
            done
            if [ "$_cx_bad_scope" -eq 1 ]; then
                cx_say "- 旧 HMA 配置的 scope 含桌面/受保护包：备份后重新生成（修复桌面图标被隐藏）"
                cp -f "$d/config.json" "$d/config.json.bak_$(date +%s 2>/dev/null || echo old)" 2>/dev/null
                : > "$d/config.json"
                [ -z "$existing" ] && existing="$d"
            else
                cx_say "- 检测到已有 HMA 配置（$d/config.json）：保留原样，不改动"
                # Adopt the default dir created by an older kit (v3.1.0/v3.1.1 wrote
                # no ownership marker) so uninstall still removes it.
                if [ "$d" = "$CX_ROOT/data/misc/hide_my_applist_cxkit" ]; then
                    cx_mark_owned "$d"
                fi
                return 0
            fi
        else
            [ -z "$existing" ] && existing="$d"
        fi
    done

    dest="${existing:-$CX_ROOT/data/misc/hide_my_applist_cxkit}"
    dest_created=0
    if [ ! -d "$dest" ]; then
        mkdir -p "$dest" 2>/dev/null || {
            cx_say "! 无法创建 HMA 配置目录 $dest"
            return 1
        }
        dest_created=1
    fi

    cx_collect_pkgs
    n=$(wc -l < "$CX_STATE/.pkgs" 2>/dev/null | tr -d ' ')
    if [ "${n:-0}" -lt 1 ]; then
        cx_say "! 包列表为空（$n），暂不生成 HMA 配置；post-fs-data.sh 会在开机早期再试"
        return 1
    fi

    if out=$(sh "$MODPATH/scripts/gen_hma_config.sh" "$dest/config.json" < "$CX_STATE/.pkgs" 2>&1); then
        chown 1000:1000 "$dest" "$dest/config.json" 2>/dev/null
        chmod 0700 "$dest" 2>/dev/null
        chmod 0600 "$dest/config.json" 2>/dev/null
        chcon u:object_r:system_data_file:s0 "$dest" "$dest/config.json" 2>/dev/null
        # Ownership: whole dir only when we created it (or it is our default
        # dir); a pre-existing HMA dir only gets its generated config marked.
        if [ "$dest_created" -eq 1 ] || [ "$dest" = "$CX_ROOT/data/misc/hide_my_applist_cxkit" ]; then
            cx_mark_owned "$dest"
        else
            : > "$dest/.cx_rootkit_config" 2>/dev/null
        fi
        cx_say "- 已生成 HMA 全局隐藏配置：$dest/config.json（$out）"
        return 0
    fi
    cx_say "! HMA 配置生成失败：$out（post-fs-data.sh 会重试）"
    return 1
}

cx_say "============================================================"
cx_say " 学习通 Root 总包 $CX_VERSION（Vector + HMA + FocusCloak）"
cx_say "============================================================"
cx_say "- 设备：$(getprop ro.product.model 2>/dev/null) / Android $(getprop ro.build.version.release 2>/dev/null) (SDK $(getprop ro.build.version.sdk 2>/dev/null))"

SDK=$(getprop ro.build.version.sdk 2>/dev/null)
if [ -n "$SDK" ] && [ "$SDK" -lt 29 ] 2>/dev/null; then
    cx_say "! Android SDK $SDK < 29，HMA-OSS 不支持此系统版本，终止安装"
    abort "! Unsupported Android SDK $SDK (min 29)"
fi

mkdir -p "$CX_ADB/modules_update" "$CX_ADB/modules" 2>/dev/null

# ---------- 1) 伴随 KernelSU 模块（缺失才装，已有绝不覆盖） ----------
VEC_NEW=0
HMA_NEW=0

# 读取 Vector 模块的 versionCode（被单条目隐藏的伴生模块是 module.prop.kit_orig）
cx_vec_code() {
    _f="$1/module.prop"
    [ -f "$_f" ] || _f="$1/module.prop.kit_orig"
    [ -f "$_f" ] || return 1
    sed -n 's/^versionCode=//p' "$_f" 2>/dev/null | head -n 1 | tr -d '\r '
}

_vec_old_dir=""
for _vd in "$CX_ADB/modules/zygisk_vector" "$CX_ADB/modules_update/zygisk_vector"; do
    [ -d "$_vd" ] && _vec_old_dir="$_vd" && break
done
if [ -n "$_vec_old_dir" ]; then
    _vec_old_code=$(cx_vec_code "$_vec_old_dir")
    _vec_new_code=$(cx_vec_code "$MODPATH/payload/vector")
    # 总包自己装的 Vector（有归属标记，或旧版隐藏伴随没有 module.prop）才允许覆盖升级；
    # 用户自己装的可见 Vector 模块（有 module.prop、无归属标记）保持「保留原样，不覆盖」。
    if { [ -f "$_vec_old_dir/.cx_rootkit_owned" ] || [ ! -e "$_vec_old_dir/module.prop" ]; } && [ -n "$_vec_new_code" ] && [ -n "$_vec_old_code" ] && [ "$_vec_new_code" -gt "$_vec_old_code" ] 2>/dev/null; then
        if rm -rf "$CX_ADB/modules_update/zygisk_vector" && cp -af "$MODPATH/payload/vector" "$CX_ADB/modules_update/zygisk_vector"; then
            VEC_NEW=1
            cx_say "- 总包装的 Vector 是旧版（versionCode=$_vec_old_code），已换入新版（versionCode=$_vec_new_code），重启后生效"
        else
            cx_say "! 升级 Vector 到新版失败"
        fi
    elif [ -f "$_vec_old_dir/.cx_rootkit_owned" ] && [ -n "$_vec_new_code" ] && [ -n "$_vec_old_code" ] && [ "$_vec_old_code" -ge "$_vec_new_code" ] 2>/dev/null; then
        cx_say "- 已存在 Vector 模块（zygisk_vector，versionCode=$_vec_old_code）：已是新版，保留原样"
    else
        cx_say "- 已存在 Vector 模块（zygisk_vector）：保留原样，不覆盖"
    fi
else
    if cp -af "$MODPATH/payload/vector" "$CX_ADB/modules_update/zygisk_vector"; then
        VEC_NEW=1
        cx_say "- 已复制 Vector 模块 → modules_update/zygisk_vector"
    else
        cx_say "! 复制 Vector 模块失败"
    fi
fi

if [ -e "$CX_ADB/modules/hma_oss_zygisk" ] || [ -e "$CX_ADB/modules_update/hma_oss_zygisk" ]; then
    cx_say "- 已存在 HMA-OSS 模块（hma_oss_zygisk）：保留原样，不覆盖"
else
    if cp -af "$MODPATH/payload/hma" "$CX_ADB/modules_update/hma_oss_zygisk"; then
        HMA_NEW=1
        cx_say "- 已复制 HMA-OSS 模块 → modules_update/hma_oss_zygisk"
    else
        cx_say "! 复制 HMA-OSS 模块失败"
    fi
fi

if [ "$VEC_NEW" -eq 1 ]; then
    d="$CX_ADB/modules_update/zygisk_vector"
    cx_perm_tree "$d"
    chmod 0755 "$d/cli" "$d/daemon" "$d/service.sh" "$d/action.sh" "$d/uninstall.sh" 2>/dev/null
    chmod 0755 "$d"/bin/* 2>/dev/null
    cx_hide_submodule "$d"
    cx_mark_owned "$d"
fi

if [ "$HMA_NEW" -eq 1 ]; then
    d="$CX_ADB/modules_update/hma_oss_zygisk"
    cx_perm_tree "$d"
    chmod 0755 "$d/action.sh" "$d/hmaoss.sh" "$d/update_desc.sh" "$d/uninstall.sh" 2>/dev/null
    cx_hide_submodule "$d"
    cx_mark_owned "$d"
    # v3: do NOT install the upstream boot-completed/hmaoss.sh hook - it does
    # `cp module.prop.bak module.prop`, which would make HMA visible in ksud list again.
    # v3.1.1: a stale hook from an earlier manual HMA install would do the same;
    # drop it only when HMA is freshly installed by this kit (never touch a
    # pre-existing HMA module that is being kept as-is).
    rm -f "$CX_ADB/boot-completed.d/hmaoss.sh" "$CX_ADB/post-fs-data.d/hmaoss.sh" "$CX_ADB/post-mount.d/hmaoss.sh" 2>/dev/null
fi

# ---------- 1b) HMA ZygoteLoader payload -> visible cx_rootkit slot (v3.1.1) ----------
# HMA is a ZygoteLoader module: its native lib reads `entrypoint` from the
# module.prop of the module dir whose zygisk/*.so was loaded (via
# /proc/self/fd/<moduleDirFD>/module.prop).  We hide HMA's own module.prop, so
# its zygisk slot + classes.dex + packages must live in the visible cx_rootkit
# module and cx_rootkit/module.prop must carry entrypoint + attachNativeLibs.
#
# v3.1.0 only merged when HMA_NEW=1.  On a reflash over an existing single-entry
# install KernelSU replaces the whole modules/cx_rootkit dir with the zip's
# content (module.prop straight from the zip, no top-level zygisk/classes.dex/
# packages), so HMA never loaded after a reflash.  Rebuild the slot from the
# payload whenever our hidden HMA companion is present - fresh install or not.
HMA_DIR=$(cx_pick_dir hma_oss_zygisk)
HMA_MERGE=0
if [ "$HMA_NEW" -eq 1 ]; then
    HMA_MERGE=1
elif [ -n "$HMA_DIR" ] && [ -d "$HMA_DIR" ] && [ ! -e "$HMA_DIR/module.prop" ]; then
    # Hidden companion (no module.prop => not listed by KernelSU; v3 layout).
    HMA_MERGE=1
fi

# Append a key=value line to $MODPATH/module.prop, adding the missing trailing
# newline first so an old zip's module.prop (no final \n) cannot glue lines.
cx_prop_append() {
    if [ -s "$MODPATH/module.prop" ] && [ "$(tail -c 1 "$MODPATH/module.prop" 2>/dev/null | wc -l | tr -d ' ')" = "0" ]; then
        printf '\n' >> "$MODPATH/module.prop"
    fi
    printf '%s\n' "$1" >> "$MODPATH/module.prop"
}

cx_merge_hma() {
    src="$MODPATH/payload/hma"
    if [ ! -f "$src/zygisk/arm64-v8a.so" ] || [ ! -f "$src/classes.dex" ] || [ ! -d "$src/packages" ]; then
        cx_say "! HMA payload incomplete in $src; cx_rootkit zygisk slot not rebuilt"
        return 1
    fi
    mkdir -p "$MODPATH/zygisk" "$MODPATH/packages" 2>/dev/null || return 1
    cp -af "$src"/zygisk/*.so "$MODPATH/zygisk/" 2>/dev/null || return 1
    cp -af "$src/classes.dex" "$MODPATH/classes.dex" 2>/dev/null || return 1
    cp -af "$src/packages/." "$MODPATH/packages/" 2>/dev/null || return 1
    if ! grep -q '^entrypoint=' "$MODPATH/module.prop" 2>/dev/null; then
        cx_prop_append 'entrypoint=org.frknkrc44.hma_oss.zygote.ZygoteEntry'
    fi
    if ! grep -q '^attachNativeLibs=' "$MODPATH/module.prop" 2>/dev/null; then
        cx_prop_append 'attachNativeLibs=false'
    fi
    # HMA's own zygisk dir must not stay loadable, or ReZygisk loads HMA twice.
    if [ -n "$HMA_DIR" ] && [ -d "$HMA_DIR/zygisk" ]; then
        if [ -e "$HMA_DIR/zygisk.merged_into_cx_rootkit" ]; then
            rm -rf "$HMA_DIR/zygisk" 2>/dev/null
        else
            mv "$HMA_DIR/zygisk" "$HMA_DIR/zygisk.merged_into_cx_rootkit" 2>/dev/null
        fi
    fi
    return 0
}

if [ "$HMA_MERGE" -eq 1 ]; then
    if cx_merge_hma; then
        if [ "$HMA_NEW" -eq 1 ]; then
            cx_say "- HMA Zygisk 已并入 cx_rootkit 的 zygisk 槽（主 module.prop 带上 entrypoint；HMA 自己的 zygisk 目录改名为 zygisk.merged_into_cx_rootkit）"
        else
            cx_say "- 重刷：HMA Zygisk 槽已重建到 cx_rootkit（zygisk/*.so + classes.dex + packages，module.prop 带 entrypoint/attachNativeLibs）"
        fi
    else
        cx_say "! HMA Zygisk 并入 cx_rootkit 失败（HMA 将无法加载，请检查安装日志）"
    fi
fi

# ---------- 1b2) v3.2.0: Simple Flag Secure is no longer bundled ----------
# Replaced by FocusCloak's own FLAG_SECURE strip hooks (self-written, no unlicensed third-party).
# Remove a kit-owned SFS left by an older kit (v2.0.0-v3.1.2) when upgrading.
for d in "$CX_ADB/modules/simple_flag_secure_zygisk" "$CX_ADB/modules_update/simple_flag_secure_zygisk"; do
    if [ -d "$d" ] && [ -f "$d/.cx_rootkit_owned" ]; then
        rm -rf "$d" 2>/dev/null
        cx_say "- 已移除旧版总包安装的 Simple Flag Secure 模块（v3.2.0 起由 FocusCloak 自带 FLAG_SECURE 清除，不再打包 SFS）"
    fi
done

# ---------- 1c) adopt hidden companions created by an older kit (v3.1.2) ----------
# v3.1.1 introduced .cx_rootkit_owned but only wrote it when it created a dir.
# A phone upgraded from v3.1.0 has hidden companions WITHOUT the marker, so an
# uninstall after the upgrade would leave them behind (T1 in the edge probe).
# Adopt only directories that are hidden (no module.prop) AND show our v3
# layout evidence: module.prop.kit_orig exists, or disable is a symlink.
# A pre-existing VISIBLE user module (module.prop still present) is never adopted.
ADOPTED=0
for n in zygisk_vector hma_oss_zygisk; do
    ad=$(cx_pick_dir "$n")
    [ -n "$ad" ] || continue
    if [ -d "$ad" ] && [ ! -e "$ad/module.prop" ] && { [ -f "$ad/module.prop.kit_orig" ] || [ -L "$ad/disable" ]; }; then
        if [ ! -f "$ad/.cx_rootkit_owned" ]; then
            cx_mark_owned "$ad"
            ADOPTED=$((ADOPTED + 1))
        fi
    fi
done
if [ "$ADOPTED" -gt 0 ]; then
    cx_say "- 已接管 $ADOPTED 个旧版隐藏伴随模块的归属标记（卸载时一并清理）"
fi

# ---------- 2) 管理器 / FocusCloak APK（已安装则跳过） ----------
VEC_DIR=$(cx_pick_dir zygisk_vector)
# HMA_DIR was resolved in section 1b (same cx_pick_dir order).

if [ -n "$VEC_DIR" ]; then
    if [ "$VEC_NEW" -eq 1 ] && pm path org.matrix.vector.manager >/dev/null 2>&1 && [ -f "$MODPATH/payload/vector/manager.apk" ]; then
        cx_say "- 正在更新 Vector 管理器到新版（versionCode=${_vec_new_code:-?}）..."
        out=$(pm install -r "$MODPATH/payload/vector/manager.apk" 2>&1)
        rc=$?
        cx_say "  pm 输出：$(printf '%s' "$out" | tr '\n' ' ' | cut -c1-240)"
        if [ "$rc" -eq 0 ]; then
            cx_say "- Vector 管理器更新成功"
        else
            cx_say "! Vector 管理器更新失败（rc=$rc）；首次开机后 service.sh 会再试"
        fi
    else
        cx_ensure_apk org.matrix.vector.manager "$VEC_DIR/manager.apk" "Vector 管理器"
    fi
fi
if [ -n "$HMA_DIR" ]; then
    cx_ensure_apk org.frknkrc44.hma_oss "$HMA_DIR/manager.apk" "HMA-OSS 管理器"
fi
cx_ensure_apk com.screenmind.focuscloak "$MODPATH/payload/FocusCloak.apk" "FocusCloak"

# ---------- 3) HMA 首次配置文件（只在自己生成时写） ----------
cx_seed_hma

# ---------- 4) ColorOS 屏幕共享保护开关 ----------
if command -v settings >/dev/null 2>&1; then
    out=$(settings put global disable_screen_share_protections_for_apps_and_notifications 1 2>&1)
    rc=$?
    if [ "$rc" -eq 0 ]; then
        cx_say "- 已设置屏幕共享保护开关（disable_screen_share_protections_for_apps_and_notifications=1）"
    else
        cx_say "! 设置屏幕共享保护开关失败（rc=$rc）：$out"
    fi
fi

# ---------- 5) 记录安装结果 ----------
cx_say "- 结果：Vector=$([ "$VEC_NEW" -eq 1 ] && echo 新复制 || echo 已有) HMA=$([ "$HMA_NEW" -eq 1 ] && echo 新复制 || echo 已有)"
cx_say "------------------------------------------------------------"
if [ "$VEC_NEW" -eq 1 ] && [ "$HMA_NEW" -eq 1 ]; then
    cx_say "- 单一条目模式：3 个伴随模块已隐藏 module.prop（仅在 /data/adb/modules 保留运行文件），KernelSU 列表只会看到 cx_rootkit 这 1 个新模块。"
elif [ "$HMA_MERGE" -eq 1 ]; then
    cx_say "- 单一条目模式（重刷）：已有伴随模块保留原样，HMA Zygisk 槽已重建到 cx_rootkit。"
fi
cx_say "安装完成。请重启手机：开机后 service.sh 会自动启用 FocusCloak 并追加作用域"
cx_say "（com.chaoxing.mobile、com.android.systemui）。日志：$CX_STATE/service.log"
