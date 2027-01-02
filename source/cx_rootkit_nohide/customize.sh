#!/system/bin/sh
# cx_rootkit_nohide customize.sh — 无隐藏版（不含 HMA-OSS，不做应用列表隐藏）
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

CX_VERSION=v3.2.0-nohide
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
# this marker, so a module that pre-existed before the kit was installed is
# never removed by our uninstall.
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

cx_say "============================================================"
cx_say " 学习通 Root 总包 · 无隐藏版 $CX_VERSION（Vector + FocusCloak；不含 HMA-OSS）"
cx_say "============================================================"
cx_say "- 设备：$(getprop ro.product.model 2>/dev/null) / Android $(getprop ro.build.version.release 2>/dev/null) (SDK $(getprop ro.build.version.sdk 2>/dev/null))"

SDK=$(getprop ro.build.version.sdk 2>/dev/null)
if [ -n "$SDK" ] && [ "$SDK" -lt 29 ] 2>/dev/null; then
    cx_say "! Android SDK $SDK < 29，本模块要求 Android 10+，终止安装"
    abort "! Unsupported Android SDK $SDK (min 29)"
fi

mkdir -p "$CX_ADB/modules_update" "$CX_ADB/modules" 2>/dev/null

# ---------- 1) 伴随 KernelSU 模块：Vector（缺失才装，已有绝不覆盖） ----------
VEC_NEW=0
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

if [ "$VEC_NEW" -eq 1 ]; then
    d="$CX_ADB/modules_update/zygisk_vector"
    cx_perm_tree "$d"
    chmod 0755 "$d/cli" "$d/daemon" "$d/service.sh" "$d/action.sh" "$d/uninstall.sh" 2>/dev/null
    chmod 0755 "$d"/bin/* 2>/dev/null
    cx_hide_submodule "$d"
    cx_mark_owned "$d"
fi

# ---------- 1a) 无隐藏版：从旧版总包（带 HMA-OSS）升级时，移除旧版装上的 HMA-OSS ----------
# 只清理总包自己装的那个隐藏伴随目录（有 .cx_rootkit_owned 或旧版隐藏伴随特征）；
# 独立安装的 HMA-OSS 模块（带 module.prop）不碰。
HMA_REMOVED=0
for d in "$CX_ADB/modules/hma_oss_zygisk" "$CX_ADB/modules_update/hma_oss_zygisk"; do
    [ -d "$d" ] || continue
    if [ -f "$d/.cx_rootkit_owned" ] || { [ ! -e "$d/module.prop" ] && { [ -f "$d/module.prop.kit_orig" ] || [ -L "$d/disable" ]; }; }; then
        if rm -rf "$d" 2>/dev/null; then
            HMA_REMOVED=1
            cx_say "- 无隐藏版：已移除旧版总包安装的 HMA-OSS 模块（$d）"
        else
            cx_say "! 无隐藏版：移除旧版 HMA-OSS 模块失败（$d），请重启后在 KernelSU 里手动删除"
        fi
    else
        cx_say "- 检测到单独安装的 HMA-OSS 模块（$d）：不属总包管理，保留原样"
    fi
done
if [ "$HMA_REMOVED" -eq 1 ]; then
    rm -f "$CX_ADB/boot-completed.d/hmaoss.sh" "$CX_ADB/post-fs-data.d/hmaoss.sh" "$CX_ADB/post-mount.d/hmaoss.sh" 2>/dev/null
    cx_say "- 提示：旧 HMA 管理器 App（org.frknkrc44.hma_oss）与 /data/misc/hide_my_applist_* 配置不会自动删除，可手动清理"
fi

# ---------- 1b) v3.2.0: Simple Flag Secure is no longer bundled ----------
# Replaced by FocusCloak's own FLAG_SECURE strip hooks (self-written, no unlicensed third-party).
# Remove a kit-owned SFS left by an older kit (v2.0.0-v3.1.2) when upgrading.
for d in "$CX_ADB/modules/simple_flag_secure_zygisk" "$CX_ADB/modules_update/simple_flag_secure_zygisk"; do
    if [ -d "$d" ] && [ -f "$d/.cx_rootkit_owned" ]; then
        rm -rf "$d" 2>/dev/null
        cx_say "- 已移除旧版总包安装的 Simple Flag Secure 模块（v3.2.0 起由 FocusCloak 自带 FLAG_SECURE 清除，不再打包 SFS）"
    fi
done

# ---------- 1c) adopt hidden Vector companion created by an older kit (v3.1.2) ----------
# v3.1.1 introduced .cx_rootkit_owned but only wrote it when it created a dir.
# Adopt only directories that are hidden (no module.prop) AND show our v3
# layout evidence: module.prop.kit_orig exists, or disable is a symlink.
# A pre-existing VISIBLE user module (module.prop still present) is never adopted.
ad=$(cx_pick_dir zygisk_vector)
if [ -n "$ad" ] && [ -d "$ad" ] && [ ! -e "$ad/module.prop" ] && { [ -f "$ad/module.prop.kit_orig" ] || [ -L "$ad/disable" ]; }; then
    if [ ! -f "$ad/.cx_rootkit_owned" ]; then
        cx_mark_owned "$ad"
        cx_say "- 已接管 1 个旧版隐藏伴随模块的归属标记（卸载时一并清理）"
    fi
fi

# ---------- 2) 管理器 / FocusCloak APK（已安装则跳过） ----------
VEC_DIR=$(cx_pick_dir zygisk_vector)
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
cx_ensure_apk com.screenmind.focuscloak "$MODPATH/payload/FocusCloak.apk" "FocusCloak"

# ---------- 3) ColorOS 屏幕共享保护开关 ----------
if command -v settings >/dev/null 2>&1; then
    out=$(settings put global disable_screen_share_protections_for_apps_and_notifications 1 2>&1)
    rc=$?
    if [ "$rc" -eq 0 ]; then
        cx_say "- 已设置屏幕共享保护开关（disable_screen_share_protections_for_apps_and_notifications=1）"
    else
        cx_say "! 设置屏幕共享保护开关失败（rc=$rc）：$out"
    fi
fi

# ---------- 4) 记录安装结果 ----------
cx_say "- 结果：Vector=$([ "$VEC_NEW" -eq 1 ] && echo 新复制 || echo 已有) HMA=无（无隐藏版不含 HMA-OSS）"
cx_say "------------------------------------------------------------"
if [ "$VEC_NEW" -eq 1 ]; then
    cx_say "- 单一条目模式：Vector 伴随模块已隐藏 module.prop（仅在 /data/adb/modules 保留运行文件），KernelSU 列表只会看到 cx_rootkit 这 1 个新模块。"
fi
cx_say "安装完成。请重启手机：开机后 service.sh 会自动启用 FocusCloak 并追加作用域"
cx_say "（com.chaoxing.mobile、com.android.systemui）。日志：$CX_STATE/service.log"
