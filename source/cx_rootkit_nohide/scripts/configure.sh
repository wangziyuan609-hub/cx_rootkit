#!/system/bin/sh
# cx_rootkit_nohide configure.sh — 无隐藏版（不含 HMA-OSS）开机自动配置。
# Called by service.sh (background, every boot) and action.sh (on demand).
# Never removes scopes: Vector scopes are only appended, never overwritten.

# Busybox mkdir applet is broken on the tested ROM; use system toybox mkdir.
if [ -x /system/bin/mkdir ]; then
    mkdir() { /system/bin/mkdir "$@"; }
fi

CX_ROOT="${CX_TEST_ROOT:-}"
CX_ADB="$CX_ROOT/data/adb"
MODDIR=$(cd "${0%/*}/.." 2>/dev/null && pwd)
[ -n "$MODDIR" ] || MODDIR=${0%/*}/..
CX_STATE="$CX_ADB/cx_rootkit"
CX_LOG="$CX_STATE/service.log"
mkdir -p "$CX_STATE" 2>/dev/null

# Rotate the log if it grew too large (or simply absent on the first run).
size=0
[ -f "$CX_LOG" ] && size=$(wc -c < "$CX_LOG" 2>/dev/null | tr -d ' ')
if [ "${size:-0}" -gt 200000 ]; then
    tail -n 300 "$CX_LOG" > "$CX_LOG.tmp" 2>/dev/null && mv "$CX_LOG.tmp" "$CX_LOG"
fi

cx_say() {
    ts=$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null)
    echo "[$ts] $*"
    echo "[$ts] $*" >> "$CX_LOG" 2>/dev/null
}

cx_say "configure: start (model=$(getprop ro.product.model 2>/dev/null) sdk=$(getprop ro.build.version.sdk 2>/dev/null))"

# ---- 1) Vector FIRST: enable FocusCloak + append scopes as early as boot allows ----
# On a fresh install Vector starts with an empty DB.  If we wait for the whole
# boot to finish, SystemUI has already started WITHOUT FocusCloak's
# MediaProjection hooks.  So try to enable right after the Vector daemon is up
# (before SystemUI starts if we win the race), and as a safety net restart
# SystemUI once when it was already running without the module enabled.
CLI="$CX_ADB/modules/zygisk_vector/cli"
[ -x "$CLI" ] || CLI="$CX_ADB/modules_update/zygisk_vector/cli"

VEC_READY=0
VEC_OK=0
SCOPE_OK=0
ENABLE_OK=0
ADD_OK=0
WAS_ENABLED=0
HAD_SYSUI_SCOPE=0

if [ -x "$CLI" ]; then
    attempt=0
    while [ "$attempt" -lt 90 ]; do
        out=$("$CLI" --json status 2>&1)
        if printf '%s' "$out" | grep -Eq '"success"[[:space:]]*:[[:space:]]*true'; then
            VEC_READY=1
            break
        fi
        attempt=$((attempt + 1))
        sleep 1
    done
    cx_say "vector-cli readiness (early): ready=$VEC_READY after ${attempt}s"
else
    cx_say "! vector-cli not found (looked for zygisk_vector/cli)"
fi

if [ "$VEC_READY" -eq 1 ]; then
    # Was FocusCloak already enabled, and was SystemUI already in scope, BEFORE this run?
    before_mods=$("$CLI" --json modules ls 2>&1)
    if printf '%s' "$before_mods" | grep -A4 'com.screenmind.focuscloak' | grep -q '"STATUS"[[:space:]]*:[[:space:]]*"enabled"'; then
        WAS_ENABLED=1
    fi
    bscope=$("$CLI" --json scope ls com.screenmind.focuscloak 2>&1)
    if printf '%s' "$bscope" | grep -q 'com.android.systemui'; then
        HAD_SYSUI_SCOPE=1
    fi
    cx_say "vector pre-state: focuscloak_enabled=$WAS_ENABLED systemui_in_scope=$HAD_SYSUI_SCOPE"

    out=$("$CLI" --json modules enable com.screenmind.focuscloak 2>&1)
    rc=$?
    if [ "$rc" -eq 0 ] && printf '%s' "$out" | grep -Eq '"success"[[:space:]]*:[[:space:]]*true'; then
        cx_say "vector modules enable com.screenmind.focuscloak: OK"
        ENABLE_OK=1
    else
        cx_say "FAIL vector modules enable: rc=$rc $(printf '%s' "$out" | tr '\n' ' ' | cut -c1-300)"
    fi

    out=$("$CLI" --json scope add com.screenmind.focuscloak com.chaoxing.mobile/0 com.android.systemui/0 2>&1)
    rc=$?
    if [ "$rc" -eq 0 ] && printf '%s' "$out" | grep -Eq '"success"[[:space:]]*:[[:space:]]*true'; then
        cx_say "vector scope add com.chaoxing.mobile/0 com.android.systemui/0: OK"
        ADD_OK=1
    else
        cx_say "FAIL vector scope add: rc=$rc $(printf '%s' "$out" | tr '\n' ' ' | cut -c1-300)"
    fi

    sout=$("$CLI" --json scope ls com.screenmind.focuscloak 2>&1)
    if printf '%s' "$sout" | grep -q 'com.chaoxing.mobile' && printf '%s' "$sout" | grep -q 'com.android.systemui'; then
        SCOPE_OK=1
    fi
    cx_say "vector scope now: $(printf '%s' "$sout" | grep -o '"APP_PACKAGE"[^,]*' | tr '\n' ' ' | cut -c1-500)"
    [ "$ENABLE_OK" -eq 1 ] && [ "$ADD_OK" -eq 1 ] && VEC_OK=1

    # Safety net: SystemUI started before FocusCloak was enabled (fresh install).
    # Kill it once so it restarts with the hook; Android restarts SystemUI itself.
    if [ "$VEC_OK" -eq 1 ] && { [ "$WAS_ENABLED" -eq 0 ] || [ "$HAD_SYSUI_SCOPE" -eq 0 ]; }; then
        spid=$(pidof com.android.systemui 2>/dev/null | tr ' ' '\n' | head -n 1)
        if [ -n "$spid" ]; then
            cx_say "SystemUI was already running before FocusCloak was effective; restarting SystemUI (pid $spid)"
            kill "$spid" 2>/dev/null
            sleep 5
            cx_say "SystemUI pid after restart: $(pidof com.android.systemui 2>/dev/null | tr ' ' '\n' | head -n 1)"
        else
            cx_say "SystemUI not up yet; FocusCloak will load on its first start"
        fi
    fi
else
    cx_say "! vector-cli never became ready (90 s)"
fi

# ---- 2) wait for Android boot_completed (max 180 s) ----
i=0
while [ "$(getprop sys.boot_completed 2>/dev/null)" != "1" ]; do
    i=$((i + 1))
    if [ "$i" -ge 180 ]; then
        cx_say "! timeout waiting for sys.boot_completed (180 s)"
        break
    fi
    sleep 1
done
cx_say "boot_completed=$(getprop sys.boot_completed 2>/dev/null) after ${i}s wait"

# ---- 3) one more chance to install any missing app (in case customize.sh's pm failed) ----
cx_install_missing() {
    pkg="$1"
    apk="$2"
    pm path "$pkg" >/dev/null 2>&1 && return 0
    if [ ! -f "$apk" ]; then
        cx_say "! APK not found for $pkg: $apk"
        return 1
    fi
    out=$(pm install -r "$apk" 2>&1)
    rc=$?
    cx_say "retry install $pkg rc=$rc: $(printf '%s' "$out" | tr '\n' ' ' | cut -c1-200)"
    [ "$rc" -eq 0 ]
}

cx_install_missing org.matrix.vector.manager "$CX_ADB/modules/zygisk_vector/manager.apk"
cx_install_missing com.screenmind.focuscloak "$MODDIR/payload/FocusCloak.apk"

# ---- 4) ColorOS screen-share protection switch (idempotent, harmless elsewhere) ----
if command -v settings >/dev/null 2>&1; then
    settings put global disable_screen_share_protections_for_apps_and_notifications 1 >/dev/null 2>&1
    SET_OK=1
    cx_say "settings: disable_screen_share_protections_for_apps_and_notifications=$(settings get global disable_screen_share_protections_for_apps_and_notifications 2>/dev/null)"
else
    SET_OK=0
fi

# ---- 4b) v3.2.0: FLAG_SECURE bypass is done by FocusCloak (self-written); SFS is no longer bundled ----

# ---- 5) summary ----
# 无隐藏版（nohide）：包内没有 HMA-OSS，不做应用列表隐藏，RESULT 只看 Vector 与 scope。
RESULT=FAIL
if [ "$VEC_OK" -eq 1 ] && [ "$SCOPE_OK" -eq 1 ]; then
    RESULT=OK
fi
line=$(printf '%s result=%s vector=%s scope=%s settings=%s hide=none' "$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null)" "$RESULT" "$VEC_OK" "$SCOPE_OK" "$SET_OK")
cx_say "summary: $line"
printf '%s\n' "$line" > "$CX_STATE/last-run.txt"

[ "$RESULT" = "OK" ] && exit 0
exit 1
