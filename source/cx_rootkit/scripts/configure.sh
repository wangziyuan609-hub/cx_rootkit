#!/system/bin/sh
# cx_rootkit configure.sh — idempotent post-boot auto configuration.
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

# ---- 2b) default: inject FocusCloak into ALL installed apps (global scope) ----
if [ -x "$CLI" ]; then
    _tries=0
    while [ "$_tries" -lt 20 ]; do
        _cnt=$(pm list packages 2>/dev/null | wc -l)
        [ "${_cnt:-0}" -gt 20 ] && break
        _tries=$((_tries + 1))
        sleep 1
    done
    _all=""
    for _p in $(pm list packages 2>/dev/null | sed 's/^package://'); do
        case "$_p" in com.screenmind.focuscloak) continue ;; esac
        _all="$_all $_p/0"
    done
    if [ -n "$_all" ]; then
        out=$("$CLI" --json scope add com.screenmind.focuscloak $_all 2>&1)
        rc=$?
        if [ "$rc" -eq 0 ] && printf '%s' "$out" | grep -Eq '"success"[[:space:]]*:[[:space:]]*true'; then
            cx_say "vector scope add ALL apps: OK"
        else
            cx_say "FAIL vector scope add ALL apps: rc=$rc $(printf '%s' "$out" | tr '\n' ' ' | cut -c1-200)"
        fi
    else
        cx_say "vector scope add ALL apps: skipped (pm empty)"
    fi
fi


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
cx_install_missing org.frknkrc44.hma_oss "$CX_ADB/modules/hma_oss_zygisk/manager.apk"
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

# ---- 5) HMA-OSS service status (hooks were loaded before this script) ----
HMA_MODE=""
STATUS_FILE=""
t=0
# v3.1.1: wait up to 60 s (observed HMA ready ~26-29 s after boot_completed; the
# old 30 s cap was too tight once RESULT depends on it) and accept spaces in JSON.
# CX_HMA_WAIT_SECS is a test hook only (sandbox selftest sets it so the negative
# cases do not sit through the whole wait); production leaves it unset => 60.
HMA_WAIT_SECS="${CX_HMA_WAIT_SECS:-60}"
while [ "$t" -lt "$HMA_WAIT_SECS" ]; do
    for f in "$CX_ROOT"/data/misc/hide_my_applist_*/status.json; do
        # v3.1.2: only trust a status.json that sits next to a config.json (the
        # active HMA dir). A stale status.json left in some other leftover
        # hide_my_applist_* dir must not fake hmaMode=1.
        if [ -f "$f" ] && [ -f "${f%/status.json}/config.json" ]; then
            STATUS_FILE="$f"
            HMA_MODE=$(grep -o '"workMode"[[:space:]]*:[[:space:]]*[0-9]*' "$f" 2>/dev/null | head -n 1 | grep -o '[0-9][0-9]*$')
            break
        fi
    done
    [ "$HMA_MODE" = "1" ] && break
    t=$((t + 1))
    sleep 1
done
HMA_OK=0
[ "$HMA_MODE" = "1" ] && HMA_OK=1
cx_say "hma-oss status: workMode=${HMA_MODE:-none} file=${STATUS_FILE:-none} waited=${t}s"

# ---- 6) summary ----
# v3.1.1: HMA is one of the 4 core components. RESULT=OK must require hmaMode=1
# (v3.0.0 once wrote result=OK ... hmaMode=none while HMA was not loaded).
RESULT=FAIL
if [ "$VEC_OK" -eq 1 ] && [ "$SCOPE_OK" -eq 1 ] && [ "$HMA_OK" -eq 1 ]; then
    RESULT=OK
fi
line=$(printf '%s result=%s vector=%s scope=%s hmaMode=%s settings=%s' "$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null)" "$RESULT" "$VEC_OK" "$SCOPE_OK" "${HMA_MODE:-none}" "$SET_OK")
cx_say "summary: $line"
printf '%s\n' "$line" > "$CX_STATE/last-run.txt"

[ "$RESULT" = "OK" ] && exit 0
exit 1
