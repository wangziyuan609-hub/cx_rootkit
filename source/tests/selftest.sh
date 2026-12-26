#!/system/bin/sh
# cx_rootkit sandbox self-test — runs ON the phone under busybox sh.
# It NEVER touches the real /data/adb or /data/misc: everything lives under
# /data/local/tmp/cx_selftest and every path in the kit goes through CX_TEST_ROOT.
#
# Covers: fresh install (payload copy, APK install calls, HMA config seed),
# simulated reboot + configure.sh with a stub vector-cli, post-fs-data fallback,
# and an "existing setup" install where nothing may be overwritten.

# The test harness also runs under ASH_STANDALONE=1; same busybox mkdir workaround.
if [ -x /system/bin/mkdir ]; then
    mkdir() { /system/bin/mkdir "$@"; }
fi

WD=/data/local/tmp/cx_selftest
KIT=$WD/kit
PASS=0
FAIL=0

check() {
    if eval "$2"; then
        echo "PASS: $1"
        PASS=$((PASS + 1))
    else
        echo "FAIL: $1"
        FAIL=$((FAIL + 1))
    fi
}

rm -rf "$WD/run" "$KIT" "$WD/stub"
mkdir -p "$WD/run" "$KIT" "$WD/stub"

# unzip the delivered zip (as KernelSU would extract it)
/data/adb/ksu/bin/busybox unzip -q "$WD/kit.zip" -d "$KIT" || { echo "cannot unzip kit"; exit 2; }

# ---------- stubs (only visible through PATH inside this script) ----------
cat > "$WD/stub/pm" <<'EOF'
#!/system/bin/sh
echo "pm $*" >> "$STUB_LOG"
case "$1" in
  path)
    if [ "${STUB_INSTALLED:-0}" = "1" ]; then
      echo "package:/data/app/fake/base.apk"
      exit 0
    fi
    echo "Error: package not found"
    exit 1
    ;;
  install)
    echo "Success"
    exit 0
    ;;
  list)
    cat "$STUB_PKGLIST"
    exit 0
    ;;
esac
exit 0
EOF

cat > "$WD/stub/settings" <<'EOF'
#!/system/bin/sh
echo "settings $*" >> "$STUB_LOG"
if [ "$1" = "get" ]; then echo 1; fi
exit 0
EOF

cat > "$WD/stub/cli" <<'EOF'
#!/system/bin/sh
echo "cli $*" >> "$STUB_LOG"
case "$2" in
  status) echo '{"data":{},"isFdAttached":false,"success":true}' ;;
  modules) echo '{"data":{"Enabled":["com.screenmind.focuscloak"],"Failed":[]},"success":true}' ;;
  scope) echo '{"data":[{"APP_PACKAGE":"com.android.systemui","USER_ID":0},{"APP_PACKAGE":"com.chaoxing.mobile","USER_ID":0}],"success":true}' ;;
  *) echo '{"success":true}' ;;
esac
exit 0
EOF

# v3.1.1 sandbox stubs: configure.sh restarts SystemUI once on a fresh install
# (kill $(pidof com.android.systemui)). The sandbox must never touch the real
# phone's SystemUI, so pidof reports nothing here. sleep is a no-op so polling
# loops finish instantly (configure.sh's 60 s HMA wait).
cat > "$WD/stub/pidof" <<'EOF'
#!/system/bin/sh
echo "pidof $*" >> "$STUB_LOG"
exit 1
EOF

cat > "$WD/stub/sleep" <<'EOF'
#!/system/bin/sh
exit 0
EOF

chmod 0755 "$WD/stub/pm" "$WD/stub/settings" "$WD/stub/cli" "$WD/stub/pidof" "$WD/stub/sleep"
export PATH="$WD/stub:$PATH"
export STUB_PKGLIST="$WD/packages_uids.txt"

# ============================================================
# Scenario A — fresh install (no old modules, no old HMA config)
# ============================================================
FR="$WD/run/fresh"
mkdir -p "$FR/data/adb/modules_update" "$FR/data/adb/modules" "$FR/data/misc" "$FR/data/system"
cp -a "$KIT" "$FR/data/adb/modules_update/cx_rootkit"
cp "$WD/packages.list" "$FR/data/system/packages.list"
# v3.1.1: stale upstream HMA hooks left by an older manual install must be
# removed when the kit freshly installs HMA (they would re-create module.prop).
mkdir -p "$FR/data/adb/boot-completed.d" "$FR/data/adb/post-fs-data.d" "$FR/data/adb/post-mount.d"
echo stale > "$FR/data/adb/boot-completed.d/hmaoss.sh"
echo stale > "$FR/data/adb/post-fs-data.d/hmaoss.sh"
echo stale > "$FR/data/adb/post-mount.d/hmaoss.sh"

export CX_TEST_ROOT="$FR"
export STUB_LOG="$WD/run/fresh_install.log"
export STUB_INSTALLED=0
: > "$STUB_LOG"

subshell_rc=0
( MODPATH="$FR/data/adb/modules_update/cx_rootkit"; . "$MODPATH/customize.sh" ) > "$WD/run/fresh_install.out" 2>&1 || subshell_rc=$?

check "fresh: customize.sh exit rc=0" "[ $subshell_rc -eq 0 ]"
check "fresh: vector payload copied to modules_update" "[ -d $FR/data/adb/modules_update/zygisk_vector ]"
check "fresh: hma payload copied to modules_update" "[ -f $FR/data/adb/modules_update/hma_oss_zygisk/module.prop.kit_orig ]"
check "fresh: SFS payload copied to modules_update" "[ -f $FR/data/adb/modules_update/simple_flag_secure_zygisk/module.prop.kit_orig ]"
check "fresh: Vector module.prop hidden (single-entry)" "[ ! -e $FR/data/adb/modules_update/zygisk_vector/module.prop ] && [ -f $FR/data/adb/modules_update/zygisk_vector/module.prop.kit_orig ]"
check "fresh: HMA module.prop hidden (single-entry)" "[ ! -e $FR/data/adb/modules_update/hma_oss_zygisk/module.prop ]"
check "fresh: SFS module.prop hidden (single-entry)" "[ ! -e $FR/data/adb/modules_update/simple_flag_secure_zygisk/module.prop ]"
check "fresh: companion disable symlinks point to cx_rootkit" "[ \"$(readlink $FR/data/adb/modules_update/zygisk_vector/disable)\" = ../cx_rootkit/disable ]"
check "fresh: HMA zygisk merged into cx_rootkit slot" "[ -f $FR/data/adb/modules_update/cx_rootkit/zygisk/arm64-v8a.so ] && [ -f $FR/data/adb/modules_update/cx_rootkit/classes.dex ]"
check "fresh: HMA original zygisk dir renamed" "[ ! -e $FR/data/adb/modules_update/hma_oss_zygisk/zygisk ] && [ -d $FR/data/adb/modules_update/hma_oss_zygisk/zygisk.merged_into_cx_rootkit ]"
check "fresh: cx_rootkit module.prop has HMA entrypoint" "grep -q '^entrypoint=org.frknkrc44.hma_oss.zygote.ZygoteEntry' $FR/data/adb/modules_update/cx_rootkit/module.prop"
check "fresh: SFS action.sh executable" "[ -x $FR/data/adb/modules_update/simple_flag_secure_zygisk/action.sh ]"
check "fresh: vector cli is executable" "[ -x $FR/data/adb/modules_update/zygisk_vector/cli ]"
check "fresh: vector daemon is executable" "[ -x $FR/data/adb/modules_update/zygisk_vector/daemon ]"
check "fresh: HMA boot-completed hook NOT installed (would re-create module.prop)" "[ ! -e $FR/data/adb/boot-completed.d/hmaoss.sh ]"
check "fresh: HMA config seeded" "[ -s $FR/data/misc/hide_my_applist_cxkit/config.json ]"
check "fresh: HMA config is system-owned 0600" "[ \"$(stat -c %u:%g $FR/data/misc/hide_my_applist_cxkit/config.json)\" = 1000:1000 ] && [ \"$(stat -c %a $FR/data/misc/hide_my_applist_cxkit/config.json)\" = 600 ]"
check "fresh: 3 pm install calls" "[ \"$(grep -c '^pm install -r ' $STUB_LOG)\" -eq 3 ]"
check "fresh: pm installed vector manager" "grep -q '^pm install -r .*/zygisk_vector/manager.apk' $STUB_LOG"
check "fresh: pm installed hma manager" "grep -q '^pm install -r .*/hma_oss_zygisk/manager.apk' $STUB_LOG"
check "fresh: pm installed FocusCloak" "grep -q '^pm install -r .*/FocusCloak.apk' $STUB_LOG"
check "fresh: settings put called" "grep -q '^settings put global disable_screen_share_protections_for_apps_and_notifications 1' $STUB_LOG"
check "fresh: install.log written" "[ -s $FR/data/adb/cx_rootkit/install.log ]"
check "fresh: stale upstream HMA hooks removed" "[ ! -e $FR/data/adb/boot-completed.d/hmaoss.sh ] && [ ! -e $FR/data/adb/post-fs-data.d/hmaoss.sh ] && [ ! -e $FR/data/adb/post-mount.d/hmaoss.sh ]"
check "fresh: 3 kit-created companion dirs are marked owned" "[ -f $FR/data/adb/modules_update/zygisk_vector/.cx_rootkit_owned ] && [ -f $FR/data/adb/modules_update/hma_oss_zygisk/.cx_rootkit_owned ] && [ -f $FR/data/adb/modules_update/simple_flag_secure_zygisk/.cx_rootkit_owned ]"
check "fresh: kit-created HMA config dir is marked owned" "[ -f $FR/data/misc/hide_my_applist_cxkit/.cx_rootkit_owned ]"

# Simulated reboot: KernelSU's handle_updated_modules() moves modules_update/* -> modules/*
mv "$FR/data/adb/modules_update/"* "$FR/data/adb/modules/" 2>/dev/null
rmdir "$FR/data/adb/modules_update" 2>/dev/null
# Sandbox: stub the CLI so configure.sh cannot talk to the real Vector daemon.
cp "$WD/stub/cli" "$FR/data/adb/modules/zygisk_vector/cli"
chmod 0755 "$FR/data/adb/modules/zygisk_vector/cli"
# Simulated HMA service status after boot
mkdir -p "$FR/data/misc/hide_my_applist_cxkit"
echo '{"workMode":1,"managerUid":10000}' > "$FR/data/misc/hide_my_applist_cxkit/status.json"
export STUB_INSTALLED=1
export STUB_LOG="$WD/run/fresh_configure.log"
: > "$STUB_LOG"

sh "$FR/data/adb/modules/cx_rootkit/scripts/configure.sh" > "$WD/run/fresh_configure.out" 2>&1
cfg_rc=$?
check "fresh: configure.sh rc=0" "[ $cfg_rc -eq 0 ]"
check "fresh: last-run result=OK" "grep -q 'result=OK vector=1 scope=1 hmaMode=1 settings=1' $FR/data/adb/cx_rootkit/last-run.txt"
check "fresh: last-run has sfs=1" "grep -q 'sfs=1' $FR/data/adb/cx_rootkit/last-run.txt"
check "fresh: vector-cli modules enable called" "grep -q 'cli --json modules enable com.screenmind.focuscloak' $STUB_LOG"
check "fresh: vector-cli scope add called with both packages" "grep -q 'cli --json scope add com.screenmind.focuscloak com.chaoxing.mobile/0 com.android.systemui/0' $STUB_LOG"
check "fresh: no pm install retry when apps already present" "[ \"$(grep -c '^pm install' $STUB_LOG)\" -eq 0 ]"
check "fresh: service.log written" "[ -s $FR/data/adb/cx_rootkit/service.log ]"

# post-fs-data fallback: remove config.json, run hook, expect it re-seeded from packages.list
rm -f "$FR/data/misc/hide_my_applist_cxkit/config.json"
sh "$FR/data/adb/modules/cx_rootkit/post-fs-data.sh" > "$WD/run/fresh_postfs.out" 2>&1
check "post-fs-data: re-seeds missing HMA config.json" "[ -s $FR/data/misc/hide_my_applist_cxkit/config.json ]"
h1=$(sha256sum "$FR/data/misc/hide_my_applist_cxkit/config.json" 2>/dev/null | awk '{print $1}')
sh "$FR/data/adb/modules/cx_rootkit/post-fs-data.sh" > /dev/null 2>&1
h2=$(sha256sum "$FR/data/misc/hide_my_applist_cxkit/config.json" 2>/dev/null | awk '{print $1}')
check "post-fs-data: second run leaves existing config untouched" "[ -n \"$h1\" ] && [ \"$h1\" = \"$h2\" ]"
check "post-fs-data: re-seeded config keeps dir ownership marker" "[ -f $FR/data/misc/hide_my_applist_cxkit/.cx_rootkit_owned ]"

# ============================================================
# Scenario B — existing setup must never be overwritten
# ============================================================
EX="$WD/run/existing"
mkdir -p "$EX/data/adb/modules" "$EX/data/adb/modules_update" "$EX/data/misc" "$EX/data/system"
cp -a "$KIT" "$EX/data/adb/modules_update/cx_rootkit"
cp -a "$KIT/payload/vector" "$EX/data/adb/modules/zygisk_vector"
cp -a "$KIT/payload/hma" "$EX/data/adb/modules/hma_oss_zygisk"
mkdir -p "$EX/data/misc/hide_my_applist_phhymx1ud8kxdaqf"
cp "$WD/orig_hma_config.json" "$EX/data/misc/hide_my_applist_phhymx1ud8kxdaqf/config.json"
echo '{"workMode":1,"managerUid":10000}' > "$EX/data/misc/hide_my_applist_phhymx1ud8kxdaqf/status.json"
cp "$WD/packages.list" "$EX/data/system/packages.list"

( cd "$EX" && find data/adb/modules/zygisk_vector data/adb/modules/hma_oss_zygisk data/misc -type f | sort | xargs sha256sum ) > "$WD/run/existing.before"
cp "$EX/data/misc/hide_my_applist_phhymx1ud8kxdaqf/config.json" "$WD/run/existing.config.before"

export CX_TEST_ROOT="$EX"
export STUB_LOG="$WD/run/existing_install.log"
export STUB_INSTALLED=1
: > "$STUB_LOG"
ex_rc=0
( MODPATH="$EX/data/adb/modules_update/cx_rootkit"; . "$MODPATH/customize.sh" ) > "$WD/run/existing_install.out" 2>&1 || ex_rc=$?
( cd "$EX" && find data/adb/modules/zygisk_vector data/adb/modules/hma_oss_zygisk data/misc -type f | sort | xargs sha256sum ) > "$WD/run/existing.after"

check "existing: customize.sh exit rc=0" "[ $ex_rc -eq 0 ]"
check "existing: no new zygisk_vector in modules_update" "[ ! -e $EX/data/adb/modules_update/zygisk_vector ]"
check "existing: no new hma in modules_update" "[ ! -e $EX/data/adb/modules_update/hma_oss_zygisk ]"
check "existing: all existing module/config hashes unchanged" "diff -q $WD/run/existing.before $WD/run/existing.after >/dev/null"
check "existing: HMA config byte-identical" "cmp -s $WD/run/existing.config.before $EX/data/misc/hide_my_applist_phhymx1ud8kxdaqf/config.json"
check "existing: no pm install calls" "[ \"$(grep -c '^pm install' $STUB_LOG)\" -eq 0 ]"
check "existing: no HMA seed dir created" "[ ! -e $EX/data/misc/hide_my_applist_cxkit ]"
check "existing: install.log says existing HMA config kept" "grep -q '已有 HMA 配置' $EX/data/adb/cx_rootkit/install.log"
check "existing: no ownership marker on kept Vector/HMA dirs" "[ ! -e $EX/data/adb/modules/zygisk_vector/.cx_rootkit_owned ] && [ ! -e $EX/data/adb/modules/hma_oss_zygisk/.cx_rootkit_owned ]"
check "existing: kit-created SFS dir is marked owned" "[ -f $EX/data/adb/modules_update/simple_flag_secure_zygisk/.cx_rootkit_owned ]"
check "existing: no ownership marker in kept HMA config dir" "[ ! -e $EX/data/misc/hide_my_applist_phhymx1ud8kxdaqf/.cx_rootkit_owned ] && [ ! -e $EX/data/misc/hide_my_applist_phhymx1ud8kxdaqf/.cx_rootkit_config ]"

# ============================================================
# Scenario C — reflash over an installed single-entry layout (v3.1.1 regression)
# ============================================================
# FR after the simulated reboot = the v3.1.0 end state: modules/cx_rootkit holds
# the merged HMA slot and 3 hidden companions live under modules/. A reflash
# makes KernelSU replace modules/cx_rootkit with the zip's content while all
# companions already exist (VEC_NEW=HMA_NEW=SFS_NEW=0).
RF="$WD/run/reflash"
rm -rf "$RF"
cp -a "$FR" "$RF"
mkdir -p "$RF/data/adb/modules_update"
cp -a "$KIT" "$RF/data/adb/modules_update/cx_rootkit"
# Worst case: staged module.prop has no ZygoteLoader keys (as the v3.1.0 zip).
grep -v -E '^(entrypoint|attachNativeLibs)=' "$RF/data/adb/modules_update/cx_rootkit/module.prop" > "$RF/data/adb/modules_update/cx_rootkit/module.prop.tmp"
mv -f "$RF/data/adb/modules_update/cx_rootkit/module.prop.tmp" "$RF/data/adb/modules_update/cx_rootkit/module.prop"
check "reflash: precondition staged zip has no HMA slot/entrypoint" "[ ! -e $RF/data/adb/modules_update/cx_rootkit/zygisk ] && ! grep -q '^entrypoint=' $RF/data/adb/modules_update/cx_rootkit/module.prop"
( cd "$RF" && find data/adb/modules/zygisk_vector data/adb/modules/hma_oss_zygisk data/adb/modules/simple_flag_secure_zygisk data/misc -type f | sort | xargs sha256sum ) > "$WD/run/reflash.before"
export CX_TEST_ROOT="$RF"
export STUB_LOG="$WD/run/reflash_install.log"
export STUB_INSTALLED=1
: > "$STUB_LOG"
rf_rc=0
( MODPATH="$RF/data/adb/modules_update/cx_rootkit"; . "$MODPATH/customize.sh" ) > "$WD/run/reflash_install.out" 2>&1 || rf_rc=$?
( cd "$RF" && find data/adb/modules/zygisk_vector data/adb/modules/hma_oss_zygisk data/adb/modules/simple_flag_secure_zygisk data/misc -type f | sort | xargs sha256sum ) > "$WD/run/reflash.after"
check "reflash: customize.sh exit rc=0" "[ $rf_rc -eq 0 ]"
check "reflash: no companion copied into modules_update" "[ ! -e $RF/data/adb/modules_update/zygisk_vector ] && [ ! -e $RF/data/adb/modules_update/hma_oss_zygisk ] && [ ! -e $RF/data/adb/modules_update/simple_flag_secure_zygisk ]"
check "reflash: HMA zygisk .so rebuilt in cx_rootkit slot" "[ -f $RF/data/adb/modules_update/cx_rootkit/zygisk/arm64-v8a.so ] && [ -f $RF/data/adb/modules_update/cx_rootkit/zygisk/armeabi-v7a.so ]"
check "reflash: HMA classes.dex rebuilt" "[ -f $RF/data/adb/modules_update/cx_rootkit/classes.dex ]"
check "reflash: HMA packages rebuilt" "[ -f $RF/data/adb/modules_update/cx_rootkit/packages/android ]"
check "reflash: module.prop got HMA entrypoint" "grep -q '^entrypoint=org.frknkrc44.hma_oss.zygote.ZygoteEntry' $RF/data/adb/modules_update/cx_rootkit/module.prop"
check "reflash: module.prop got attachNativeLibs=false" "grep -q '^attachNativeLibs=false' $RF/data/adb/modules_update/cx_rootkit/module.prop"
check "reflash: existing companions/config untouched" "diff -q $WD/run/reflash.before $WD/run/reflash.after >/dev/null"
check "reflash: no pm install calls" "[ \"$(grep -c '^pm install' $STUB_LOG)\" -eq 0 ]"
check "reflash: install.log says HMA slot rebuilt" "grep -q 'HMA Zygisk 槽已重建' $RF/data/adb/cx_rootkit/install.log"

# Simulated reboot: KernelSU replaces modules/cx_rootkit with the staged dir.
rm -rf "$RF/data/adb/modules/cx_rootkit"
mv "$RF/data/adb/modules_update/cx_rootkit" "$RF/data/adb/modules/cx_rootkit"
rmdir "$RF/data/adb/modules_update" 2>/dev/null
check "reflash+reboot: installed cx_rootkit has HMA zygisk lib" "[ -f $RF/data/adb/modules/cx_rootkit/zygisk/arm64-v8a.so ]"
check "reflash+reboot: installed cx_rootkit has classes.dex" "[ -f $RF/data/adb/modules/cx_rootkit/classes.dex ]"
check "reflash+reboot: installed module.prop keeps entrypoint" "grep -q '^entrypoint=org.frknkrc44.hma_oss.zygote.ZygoteEntry' $RF/data/adb/modules/cx_rootkit/module.prop"
export STUB_LOG="$WD/run/reflash_configure.log"
: > "$STUB_LOG"
rfcfg_rc=0
sh "$RF/data/adb/modules/cx_rootkit/scripts/configure.sh" > "$WD/run/reflash_configure.out" 2>&1 || rfcfg_rc=$?
check "reflash+reboot: configure.sh rc=0" "[ $rfcfg_rc -eq 0 ]"
check "reflash+reboot: last-run result=OK with hmaMode=1" "grep -q 'result=OK vector=1 scope=1 hmaMode=1 settings=1 sfs=1' $RF/data/adb/cx_rootkit/last-run.txt"

# C2 — same reflash from a v3.0.0-like state: hidden HMA companion still has its
# own zygisk/ dir and cx_rootkit has no slot. The merge must rebuild the slot AND
# rename the companion zygisk dir so ReZygisk does not load HMA twice.
RF2="$WD/run/reflash_from_v300"
rm -rf "$RF2"
cp -a "$RF" "$RF2"
mv "$RF2/data/adb/modules/hma_oss_zygisk/zygisk.merged_into_cx_rootkit" "$RF2/data/adb/modules/hma_oss_zygisk/zygisk"
rm -rf "$RF2/data/adb/modules/cx_rootkit/zygisk" "$RF2/data/adb/modules/cx_rootkit/classes.dex" "$RF2/data/adb/modules/cx_rootkit/packages"
mkdir -p "$RF2/data/adb/modules_update"
cp -a "$KIT" "$RF2/data/adb/modules_update/cx_rootkit"
grep -v -E '^(entrypoint|attachNativeLibs)=' "$RF2/data/adb/modules_update/cx_rootkit/module.prop" > "$RF2/data/adb/modules_update/cx_rootkit/module.prop.tmp"
mv -f "$RF2/data/adb/modules_update/cx_rootkit/module.prop.tmp" "$RF2/data/adb/modules_update/cx_rootkit/module.prop"
export CX_TEST_ROOT="$RF2"
export STUB_LOG="$WD/run/reflash2_install.log"
: > "$STUB_LOG"
rf2_rc=0
( MODPATH="$RF2/data/adb/modules_update/cx_rootkit"; . "$MODPATH/customize.sh" ) > "$WD/run/reflash2_install.out" 2>&1 || rf2_rc=$?
check "reflash(v3.0.0 state): customize.sh exit rc=0" "[ $rf2_rc -eq 0 ]"
check "reflash(v3.0.0 state): slot rebuilt" "[ -f $RF2/data/adb/modules_update/cx_rootkit/zygisk/arm64-v8a.so ] && [ -f $RF2/data/adb/modules_update/cx_rootkit/classes.dex ]"
check "reflash(v3.0.0 state): companion zygisk dir renamed to merged" "[ ! -e $RF2/data/adb/modules/hma_oss_zygisk/zygisk ] && [ -d $RF2/data/adb/modules/hma_oss_zygisk/zygisk.merged_into_cx_rootkit ]"

# ============================================================
# Scenario D — configure.sh RESULT must require hmaMode=1 (v3.1.1)
# ============================================================
# Test hook: mksh's builtin sleep ignores the PATH stub, so shorten the HMA wait
# window instead of sitting through 60 s per negative configure run.
export CX_HMA_WAIT_SECS=2
export CX_TEST_ROOT="$RF"
export STUB_LOG="$WD/run/negative_configure.log"
: > "$STUB_LOG"
cp "$RF/data/misc/hide_my_applist_cxkit/status.json" "$WD/run/status.before"
echo '{"workMode":0,"managerUid":10000}' > "$RF/data/misc/hide_my_applist_cxkit/status.json"
d0_rc=0
sh "$RF/data/adb/modules/cx_rootkit/scripts/configure.sh" > "$WD/run/negative_configure_0.out" 2>&1 || d0_rc=$?
check "negative: workMode=0 -> configure rc=1" "[ $d0_rc -eq 1 ]"
check "negative: workMode=0 -> result=FAIL hmaMode=0" "grep -q 'result=FAIL vector=1 scope=1 hmaMode=0 settings=1 sfs=1' $RF/data/adb/cx_rootkit/last-run.txt"
rm -f "$RF/data/misc/hide_my_applist_cxkit/status.json"
d1_rc=0
sh "$RF/data/adb/modules/cx_rootkit/scripts/configure.sh" > "$WD/run/negative_configure_none.out" 2>&1 || d1_rc=$?
check "negative: missing status.json -> configure rc=1" "[ $d1_rc -eq 1 ]"
check "negative: missing status.json -> result=FAIL hmaMode=none" "grep -q 'result=FAIL vector=1 scope=1 hmaMode=none settings=1 sfs=1' $RF/data/adb/cx_rootkit/last-run.txt"
cp "$WD/run/status.before" "$RF/data/misc/hide_my_applist_cxkit/status.json"

# ============================================================
# Scenario E — uninstall.sh only removes what the kit created (v3.1.1)
# ============================================================
# E1: everything owned (FR = clean fresh install by the kit).
UN="$WD/run/uninstall_owned"
rm -rf "$UN"
cp -a "$FR" "$UN"
mkdir -p "$UN/data/adb/lspd/config" "$UN/data/adb/boot-completed.d" "$UN/data/adb/post-fs-data.d" "$UN/data/adb/post-mount.d"
echo x > "$UN/data/adb/lspd/config/owned.txt"
echo x > "$UN/data/adb/boot-completed.d/hmaoss.sh"
echo x > "$UN/data/adb/post-fs-data.d/hmaoss.sh"
echo x > "$UN/data/adb/post-mount.d/hmaoss.sh"
e1_rc=0
CX_TEST_ROOT="$UN" sh "$UN/data/adb/modules/cx_rootkit/uninstall.sh" > "$WD/run/uninstall_owned.out" 2>&1 || e1_rc=$?
check "uninstall(owned): rc=0" "[ $e1_rc -eq 0 ]"
check "uninstall(owned): owned companion modules removed" "[ ! -e $UN/data/adb/modules/zygisk_vector ] && [ ! -e $UN/data/adb/modules/hma_oss_zygisk ] && [ ! -e $UN/data/adb/modules/simple_flag_secure_zygisk ]"
check "uninstall(owned): /data/adb/lspd removed (Vector was ours)" "[ ! -e $UN/data/adb/lspd ]"
check "uninstall(owned): HMA hooks removed (HMA was ours)" "[ ! -e $UN/data/adb/boot-completed.d/hmaoss.sh ] && [ ! -e $UN/data/adb/post-fs-data.d/hmaoss.sh ] && [ ! -e $UN/data/adb/post-mount.d/hmaoss.sh ]"
check "uninstall(owned): owned HMA config dir removed" "[ ! -e $UN/data/misc/hide_my_applist_cxkit ]"
check "uninstall(owned): cx state dir removed" "[ ! -e $UN/data/adb/cx_rootkit ]"

# E2: pre-existing (kept) Vector/HMA + old HMA config (EX from Scenario B).
UN2="$WD/run/uninstall_existing"
rm -rf "$UN2"
cp -a "$EX" "$UN2"
mkdir -p "$UN2/data/adb/lspd/config" "$UN2/data/adb/boot-completed.d"
echo keep > "$UN2/data/adb/lspd/config/keep.txt"
echo keep > "$UN2/data/adb/boot-completed.d/hmaoss.sh"
e2_rc=0
CX_TEST_ROOT="$UN2" sh "$UN2/data/adb/modules_update/cx_rootkit/uninstall.sh" > "$WD/run/uninstall_existing.out" 2>&1 || e2_rc=$?
check "uninstall(kept): rc=0" "[ $e2_rc -eq 0 ]"
check "uninstall(kept): pre-existing Vector module kept" "[ -f $UN2/data/adb/modules/zygisk_vector/module.prop ]"
check "uninstall(kept): pre-existing HMA module kept" "[ -f $UN2/data/adb/modules/hma_oss_zygisk/module.prop ]"
check "uninstall(kept): pre-existing HMA config kept byte-identical" "cmp -s $WD/run/existing.config.before $UN2/data/misc/hide_my_applist_phhymx1ud8kxdaqf/config.json"
check "uninstall(kept): lspd kept (Vector was not ours)" "[ -f $UN2/data/adb/lspd/config/keep.txt ]"
check "uninstall(kept): HMA hook kept (HMA was not ours)" "[ -f $UN2/data/adb/boot-completed.d/hmaoss.sh ]"
check "uninstall(kept): kit-owned pending SFS copy removed" "[ ! -e $UN2/data/adb/modules_update/simple_flag_secure_zygisk ]"
check "uninstall(kept): cx state dir removed" "[ ! -e $UN2/data/adb/cx_rootkit ]"

# E3: pre-existing empty HMA dir (not our default name) — the generated config
# gets .cx_rootkit_config; uninstall must delete only config.json, not the dir.
UN3="$WD/run/uninstall_shared_dir"
rm -rf "$UN3"
mkdir -p "$UN3/data/adb/modules" "$UN3/data/adb/modules_update" "$UN3/data/system" "$UN3/data/misc/hide_my_applist_legacy"
cp -a "$KIT" "$UN3/data/adb/modules_update/cx_rootkit"
echo keep > "$UN3/data/misc/hide_my_applist_legacy/user_note.txt"
cp "$WD/packages.list" "$UN3/data/system/packages.list"
e3i_rc=0
( CX_TEST_ROOT="$UN3" STUB_LOG="$WD/run/shared_install.log" STUB_INSTALLED=1; export CX_TEST_ROOT STUB_LOG STUB_INSTALLED; MODPATH="$UN3/data/adb/modules_update/cx_rootkit"; export MODPATH; . "$MODPATH/customize.sh" ) > "$WD/run/shared_install.out" 2>&1 || e3i_rc=$?
check "shared-dir: customize.sh rc=0" "[ $e3i_rc -eq 0 ]"
check "shared-dir: config.json generated in the pre-existing HMA dir" "[ -s $UN3/data/misc/hide_my_applist_legacy/config.json ]"
check "shared-dir: marked .cx_rootkit_config, NOT .cx_rootkit_owned" "[ -f $UN3/data/misc/hide_my_applist_legacy/.cx_rootkit_config ] && [ ! -e $UN3/data/misc/hide_my_applist_legacy/.cx_rootkit_owned ]"
e3_rc=0
CX_TEST_ROOT="$UN3" sh "$UN3/data/adb/modules_update/cx_rootkit/uninstall.sh" > "$WD/run/uninstall_shared.out" 2>&1 || e3_rc=$?
check "shared-dir: uninstall rc=0" "[ $e3_rc -eq 0 ]"
check "shared-dir: uninstall removes only generated config (+marker)" "[ ! -e $UN3/data/misc/hide_my_applist_legacy/config.json ] && [ ! -e $UN3/data/misc/hide_my_applist_legacy/.cx_rootkit_config ] && [ -f $UN3/data/misc/hide_my_applist_legacy/user_note.txt ]"
check "shared-dir: uninstall removes kit-owned companions" "[ ! -e $UN3/data/adb/modules_update/zygisk_vector ] && [ ! -e $UN3/data/adb/modules_update/hma_oss_zygisk ] && [ ! -e $UN3/data/adb/modules_update/simple_flag_secure_zygisk ]"

# ============================================================
# Scenario F — upgrade from a v3.1.0 layout (no ownership markers): adoption (v3.1.2)
# ============================================================
# FR is a fresh install; strip the markers to emulate a phone that got its
# companions from v3.1.0 (which wrote no markers). Reflash must adopt them,
# otherwise uninstall after the upgrade leaves hidden companions behind.
F="$WD/run/upgrade_adopt"
rm -rf "$F"
cp -a "$FR" "$F"
rm -f "$F/data/adb/modules/zygisk_vector/.cx_rootkit_owned" "$F/data/adb/modules/hma_oss_zygisk/.cx_rootkit_owned" "$F/data/adb/modules/simple_flag_secure_zygisk/.cx_rootkit_owned" "$F/data/misc/hide_my_applist_cxkit/.cx_rootkit_owned"
mkdir -p "$F/data/adb/modules_update"
cp -a "$KIT" "$F/data/adb/modules_update/cx_rootkit"
export CX_TEST_ROOT="$F"
export STUB_LOG="$WD/run/upgrade_install.log"
export STUB_INSTALLED=1
: > "$STUB_LOG"
f_rc=0
( MODPATH="$F/data/adb/modules_update/cx_rootkit"; . "$MODPATH/customize.sh" ) > "$WD/run/upgrade_install.out" 2>&1 || f_rc=$?
check "upgrade: customize.sh exit rc=0" "[ $f_rc -eq 0 ]"
check "upgrade: Vector dir adopted as kit-owned" "[ -f $F/data/adb/modules/zygisk_vector/.cx_rootkit_owned ]"
check "upgrade: HMA dir adopted as kit-owned" "[ -f $F/data/adb/modules/hma_oss_zygisk/.cx_rootkit_owned ]"
check "upgrade: SFS dir adopted as kit-owned" "[ -f $F/data/adb/modules/simple_flag_secure_zygisk/.cx_rootkit_owned ]"
check "upgrade: default HMA config dir adopted as kit-owned" "[ -f $F/data/misc/hide_my_applist_cxkit/.cx_rootkit_owned ]"
check "upgrade: HMA slot rebuilt in staged cx_rootkit" "[ -f $F/data/adb/modules_update/cx_rootkit/zygisk/arm64-v8a.so ] && grep -q '^entrypoint=' $F/data/adb/modules_update/cx_rootkit/module.prop"
check "upgrade: install.log reports adoption" "grep -q '已接管 3 个旧版隐藏伴随模块的归属标记' $F/data/adb/cx_rootkit/install.log"
f_un_rc=0
CX_TEST_ROOT="$F" sh "$F/data/adb/modules/cx_rootkit/uninstall.sh" > "$WD/run/upgrade_uninstall.out" 2>&1 || f_un_rc=$?
check "upgrade+uninstall: rc=0" "[ $f_un_rc -eq 0 ]"
check "upgrade+uninstall: adopted companion dirs removed" "[ ! -e $F/data/adb/modules/zygisk_vector ] && [ ! -e $F/data/adb/modules/hma_oss_zygisk ] && [ ! -e $F/data/adb/modules/simple_flag_secure_zygisk ]"
check "upgrade+uninstall: adopted HMA config dir removed" "[ ! -e $F/data/misc/hide_my_applist_cxkit ]"
check "upgrade+uninstall: cx state dir removed" "[ ! -e $F/data/adb/cx_rootkit ]"

# ============================================================
# Scenario G — an empty config.json is treated as missing and re-seeded (v3.1.2)
# ============================================================
G="$WD/run/empty_config"
rm -rf "$G"
cp -a "$FR" "$G"
: > "$G/data/misc/hide_my_applist_cxkit/config.json"
mkdir -p "$G/data/adb/modules_update"
cp -a "$KIT" "$G/data/adb/modules_update/cx_rootkit"
export CX_TEST_ROOT="$G"
export STUB_LOG="$WD/run/empty_install.log"
: > "$STUB_LOG"
g_rc=0
( MODPATH="$G/data/adb/modules_update/cx_rootkit"; . "$MODPATH/customize.sh" ) > "$WD/run/empty_install.out" 2>&1 || g_rc=$?
check "empty-config: customize.sh rc=0" "[ $g_rc -eq 0 ]"
check "empty-config: customize re-seeded non-empty config.json" "[ -s $G/data/misc/hide_my_applist_cxkit/config.json ]"
check "empty-config: default dir still kit-owned" "[ -f $G/data/misc/hide_my_applist_cxkit/.cx_rootkit_owned ]"
G2="$WD/run/empty_config_postfs"
rm -rf "$G2"
cp -a "$FR" "$G2"
: > "$G2/data/misc/hide_my_applist_cxkit/config.json"
CX_TEST_ROOT="$G2" sh "$G2/data/adb/modules/cx_rootkit/post-fs-data.sh" > "$WD/run/empty_postfs.out" 2>&1
check "empty-config: post-fs-data re-seeds non-empty config.json" "[ -s $G2/data/misc/hide_my_applist_cxkit/config.json ]"
check "empty-config: post-fs-data logs seeded" "grep -q 'seeded HMA config' $G2/data/adb/cx_rootkit/post-fs-data.log"

# ============================================================
# Scenario H — stale status.json in another hide dir must not fake hmaMode (v3.1.2)
# ============================================================
H="$WD/run/stale_status"
rm -rf "$H"
cp -a "$FR" "$H"
echo '{"workMode":0,"managerUid":10000}' > "$H/data/misc/hide_my_applist_cxkit/status.json"
mkdir -p "$H/data/misc/hide_my_applist_aaa000"
echo '{"workMode":1,"managerUid":10000}' > "$H/data/misc/hide_my_applist_aaa000/status.json"
export CX_TEST_ROOT="$H"
export STUB_LOG="$WD/run/stale_configure.log"
export CX_HMA_WAIT_SECS=2
: > "$STUB_LOG"
h_rc=0
sh "$H/data/adb/modules/cx_rootkit/scripts/configure.sh" > "$WD/run/stale_configure.out" 2>&1 || h_rc=$?
check "stale-status: workMode=0 in active dir -> rc=1 (stale dir ignored)" "[ $h_rc -eq 1 ]"
check "stale-status: result=FAIL hmaMode=0 (not faked by stale status)" "grep -q 'result=FAIL vector=1 scope=1 hmaMode=0 settings=1 sfs=1' $H/data/adb/cx_rootkit/last-run.txt"
echo '{"workMode":1,"managerUid":10000}' > "$H/data/misc/hide_my_applist_cxkit/status.json"
h2_rc=0
sh "$H/data/adb/modules/cx_rootkit/scripts/configure.sh" > "$WD/run/stale_configure2.out" 2>&1 || h2_rc=$?
check "stale-status: active workMode=1 -> rc=0" "[ $h2_rc -eq 0 ]"
check "stale-status: result=OK hmaMode=1" "grep -q 'result=OK vector=1 scope=1 hmaMode=1 settings=1 sfs=1' $H/data/adb/cx_rootkit/last-run.txt"
rm -f "$H/data/misc/hide_my_applist_cxkit/status.json"
h3_rc=0
sh "$H/data/adb/modules/cx_rootkit/scripts/configure.sh" > "$WD/run/stale_configure3.out" 2>&1 || h3_rc=$?
check "stale-status: missing active status -> rc=1 hmaMode=none" "[ $h3_rc -eq 1 ] && grep -q 'result=FAIL vector=1 scope=1 hmaMode=none settings=1 sfs=1' $H/data/adb/cx_rootkit/last-run.txt"

# ============================================================
# Scenario I — tiny package list (clean AOSP/emulator) still seeds HMA config (v3.1.2)
# ============================================================
printf 'package:com.example.one uid:10100\npackage:com.example.two uid:10101\npackage:com.example.three uid:10102\n' > "$WD/tiny_uids.txt"
printf 'com.example.one 10100 0 /data/user/0/com.example.one default:t=34\ncom.example.two 10101 0 /data/user/0/com.example.two default:t=34\ncom.example.three 10102 0 /data/user/0/com.example.three default:t=34\n' > "$WD/tiny_packages.list"
T="$WD/run/tiny_list"
rm -rf "$T"
mkdir -p "$T/data/adb/modules_update" "$T/data/adb/modules" "$T/data/misc" "$T/data/system"
cp -a "$KIT" "$T/data/adb/modules_update/cx_rootkit"
cp "$WD/tiny_packages.list" "$T/data/system/packages.list"
t_rc=0
( CX_TEST_ROOT="$T" STUB_LOG="$WD/run/tiny_install.log" STUB_PKGLIST="$WD/tiny_uids.txt" STUB_INSTALLED=1; export CX_TEST_ROOT STUB_LOG STUB_PKGLIST STUB_INSTALLED; MODPATH="$T/data/adb/modules_update/cx_rootkit"; export MODPATH; . "$MODPATH/customize.sh" ) > "$WD/run/tiny_install.out" 2>&1 || t_rc=$?
check "tiny-list: customize.sh rc=0" "[ $t_rc -eq 0 ]"
check "tiny-list: 3-app config.json generated" "[ -s $T/data/misc/hide_my_applist_cxkit/config.json ] && grep -q 'scope=3' $T/data/adb/cx_rootkit/install.log"
check "tiny-list: generated config has defaultConfig + app entries" "grep -q '\"defaultConfig\":' $T/data/misc/hide_my_applist_cxkit/config.json && grep -q '\"com.example.one\":' $T/data/misc/hide_my_applist_cxkit/config.json && grep -q '\"com.example.three\":' $T/data/misc/hide_my_applist_cxkit/config.json"
mv "$T/data/adb/modules_update/"* "$T/data/adb/modules/" 2>/dev/null
rmdir "$T/data/adb/modules_update" 2>/dev/null
rm -f "$T/data/misc/hide_my_applist_cxkit/config.json"
CX_TEST_ROOT="$T" sh "$T/data/adb/modules/cx_rootkit/post-fs-data.sh" > "$WD/run/tiny_postfs.out" 2>&1
check "tiny-list: post-fs-data re-seeds from packages.list (3 apps)" "[ -s $T/data/misc/hide_my_applist_cxkit/config.json ] && grep -q 'scope=3' $T/data/adb/cx_rootkit/post-fs-data.log"
Z="$WD/run/zero_list"
rm -rf "$Z"
: > "$WD/zero_uids.txt"
mkdir -p "$Z/data/adb/modules_update" "$Z/data/adb/modules" "$Z/data/misc" "$Z/data/system"
cp -a "$KIT" "$Z/data/adb/modules_update/cx_rootkit"
: > "$Z/data/system/packages.list"
z_rc=0
( CX_TEST_ROOT="$Z" STUB_LOG="$WD/run/zero_install.log" STUB_PKGLIST="$WD/zero_uids.txt" STUB_INSTALLED=1; export CX_TEST_ROOT STUB_LOG STUB_PKGLIST STUB_INSTALLED; MODPATH="$Z/data/adb/modules_update/cx_rootkit"; export MODPATH; . "$MODPATH/customize.sh" ) > "$WD/run/zero_install.out" 2>&1 || z_rc=$?
check "zero-list: customize.sh rc=0 (no crash)" "[ $z_rc -eq 0 ]"
check "zero-list: no config generated, log says empty" "[ ! -e $Z/data/misc/hide_my_applist_cxkit/config.json ] && grep -q '包列表为空（0）' $Z/data/adb/cx_rootkit/install.log"

echo "---------------------------------------------"
echo "SELFTEST SUMMARY: PASS=$PASS FAIL=$FAIL"
[ "$FAIL" -eq 0 ] || exit 1
exit 0
