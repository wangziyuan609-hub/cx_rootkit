#!/system/bin/sh
# Edge / adversarial probes for cx_rootkit v3.1.1 — sandbox only (CX_TEST_ROOT under /data/local/tmp/cx_edge).
if [ -x /system/bin/mkdir ]; then
    mkdir() { /system/bin/mkdir "$@"; }
fi
WD=/data/local/tmp/cx_edge
KIT=$WD/kit
BB=/data/adb/ksu/bin/busybox
rm -rf "$WD/run" "$KIT" "$WD/stub" "$WD/stub29"
mkdir -p "$WD/run" "$KIT" "$WD/stub" "$WD/stub29"
$BB unzip -q "$WD/kit.zip" -d "$KIT" || { echo 'cannot unzip'; exit 2; }
cat > "$WD/stub/pm" <<'EOF'
#!/system/bin/sh
echo "pm $*" >> "$STUB_LOG"
case "$1" in
  path) if [ "${STUB_INSTALLED:-0}" = "1" ]; then echo 'package:/data/app/fake/base.apk'; exit 0; fi; echo 'Error: package not found'; exit 1 ;;
  install) echo Success; exit 0 ;;
  list) cat "$STUB_PKGLIST"; exit 0 ;;
esac
exit 0
EOF
cat > "$WD/stub/settings" <<'EOF'
#!/system/bin/sh
echo "settings $*" >> "$STUB_LOG"
exit 0
EOF
cat > "$WD/stub/pidof" <<'EOF'
#!/system/bin/sh
exit 1
EOF
cat > "$WD/stub/sleep" <<'EOF'
#!/system/bin/sh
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
cat > "$WD/stub29/getprop" <<'EOF'
#!/system/bin/sh
case "$1" in
  ro.build.version.sdk) echo 28 ;;
  ro.build.version.release) echo 9 ;;
  ro.product.model) echo TESTDEV ;;
  *) echo '' ;;
esac
EOF
chmod 0755 "$WD/stub/"* "$WD/stub29/getprop"
printf 'package:com.example.one uid:10100\npackage:com.example.two uid:10101\npackage:com.example.three uid:10102\n' > "$WD/tiny_uids.txt"
printf 'com.example.one 10100 0 /data/user/0/com.example.one default:t=34\ncom.example.two 10101 0 /data/user/0/com.example.two default:t=34\ncom.example.three 10102 0 /data/user/0/com.example.three default:t=34\n' > "$WD/tiny_packages.list"
export STUB_PKGLIST="$WD/packages_uids.txt"
export STUB_LOG="$WD/run/stub.log"
export STUB_INSTALLED=1
export CX_HMA_WAIT_SECS=2
export PATH="$WD/stub:$PATH"
mkroot() {
  r="$WD/run/$1"
  rm -rf "$r"
  mkdir -p "$r/data/adb/modules" "$r/data/adb/modules_update" "$r/data/misc" "$r/data/system"
  cp -a "$KIT" "$r/data/adb/modules_update/cx_rootkit"
  cp "$WD/packages.list" "$r/data/system/packages.list"
  printf '%s' "$r"
}
customize_in() {
  r="$1"; mp="$2"; out="$3"
  ( CX_TEST_ROOT="$r"; MODPATH="$mp"; . "$mp/customize.sh" ) > "$out" 2>&1
}
boot_move() {
  r="$1"
  mv "$r/data/adb/modules_update/"* "$r/data/adb/modules/" 2>/dev/null
  rmdir "$r/data/adb/modules_update" 2>/dev/null
}

echo '========== T1: upgrade from v3.1.0 layout (no ownership markers) -> reflash -> uninstall =========='
r=$(mkroot t1); customize_in "$r" "$r/data/adb/modules_update/cx_rootkit" "$WD/run/t1_fresh.out"; boot_move "$r"
rm -f "$r/data/adb/modules/zygisk_vector/.cx_rootkit_owned" "$r/data/adb/modules/hma_oss_zygisk/.cx_rootkit_owned" "$r/data/adb/modules/simple_flag_secure_zygisk/.cx_rootkit_owned" "$r/data/misc/hide_my_applist_cxkit/.cx_rootkit_owned"
echo "T1 demoted markers: vec=$(ls -a $r/data/adb/modules/zygisk_vector | grep -c cx_rootkit_owned) hma=$(ls -a $r/data/adb/modules/hma_oss_zygisk | grep -c cx_rootkit_owned) sfs=$(ls -a $r/data/adb/modules/simple_flag_secure_zygisk | grep -c cx_rootkit_owned) cfg=$(ls -a $r/data/misc/hide_my_applist_cxkit | grep -c cx_rootkit_owned)"
mkdir -p "$r/data/adb/modules_update"; cp -a "$KIT" "$r/data/adb/modules_update/cx_rootkit"
customize_in "$r" "$r/data/adb/modules_update/cx_rootkit" "$WD/run/t1_reflash.out"; echo "T1 reflash rc=$?"
echo "T1 after reflash markers: vec=$(ls -a $r/data/adb/modules/zygisk_vector | grep -c cx_rootkit_owned) hma=$(ls -a $r/data/adb/modules/hma_oss_zygisk | grep -c cx_rootkit_owned) sfs=$(ls -a $r/data/adb/modules/simple_flag_secure_zygisk | grep -c cx_rootkit_owned) cfg=$(ls -a $r/data/misc/hide_my_applist_cxkit | grep -c cx_rootkit_owned)"
CX_TEST_ROOT="$r" sh "$r/data/adb/modules/cx_rootkit/uninstall.sh" > "$WD/run/t1_uninstall.out" 2>&1
echo "T1 after uninstall: vec=$([ -d $r/data/adb/modules/zygisk_vector ] && echo LEFT || echo gone) hma=$([ -d $r/data/adb/modules/hma_oss_zygisk ] && echo LEFT || echo gone) sfs=$([ -d $r/data/adb/modules/simple_flag_secure_zygisk ] && echo LEFT || echo gone) cfg=$([ -d $r/data/misc/hide_my_applist_cxkit ] && echo LEFT || echo gone) state=$([ -d $r/data/adb/cx_rootkit ] && echo LEFT || echo gone)"

echo '========== T2: existing EMPTY config.json =========='
r=$(mkroot t2); mkdir -p "$r/data/misc/hide_my_applist_cxkit"; : > "$r/data/misc/hide_my_applist_cxkit/config.json"
customize_in "$r" "$r/data/adb/modules_update/cx_rootkit" "$WD/run/t2.out"
echo "T2 empty-config: size_after=$(wc -c < $r/data/misc/hide_my_applist_cxkit/config.json | tr -d ' ') kept_msg=$(grep -c '检测到已有 HMA 配置' $r/data/adb/cx_rootkit/install.log)"
r2=$(mkroot t2b); customize_in "$r2" "$r2/data/adb/modules_update/cx_rootkit" "$WD/run/t2b.out"; boot_move "$r2"; : > "$r2/data/misc/hide_my_applist_cxkit/config.json"
CX_TEST_ROOT="$r2" sh "$r2/data/adb/modules/cx_rootkit/post-fs-data.sh" > "$WD/run/t2b_postfs.out" 2>&1
echo "T2b post-fs-data empty-config: size_after=$(wc -c < $r2/data/misc/hide_my_applist_cxkit/config.json | tr -d ' ')"

echo '========== T3: stale status.json in another hide dir =========='
r=$(mkroot t3); customize_in "$r" "$r/data/adb/modules_update/cx_rootkit" "$WD/run/t3_fresh.out"; boot_move "$r"; cp "$WD/stub/cli" "$r/data/adb/modules/zygisk_vector/cli"
echo '{"workMode":0,"managerUid":10000}' > "$r/data/misc/hide_my_applist_cxkit/status.json"
mkdir -p "$r/data/misc/hide_my_applist_aaa000"; echo '{"workMode":1,"managerUid":10000}' > "$r/data/misc/hide_my_applist_aaa000/status.json"
CX_TEST_ROOT="$r" sh "$r/data/adb/modules/cx_rootkit/scripts/configure.sh" > "$WD/run/t3_configure.out" 2>&1; rc=$?
echo "T3 stale-status: rc=$rc last=$(tail -1 $r/data/adb/cx_rootkit/last-run.txt)"

echo '========== T4: tiny package list (clean AOSP/emulator, <20 user apps) =========='
r=$(mkroot t4); cp "$WD/tiny_packages.list" "$r/data/system/packages.list"
( STUB_PKGLIST="$WD/tiny_uids.txt"; export STUB_PKGLIST; customize_in "$r" "$r/data/adb/modules_update/cx_rootkit" "$WD/run/t4.out" ); echo "T4 customize rc=$?"
echo "T4 tiny-list: cfg=$([ -e $r/data/misc/hide_my_applist_cxkit/config.json ] && echo yes || echo no) msg=$(grep -o '包列表过短（[0-9]*）' $r/data/adb/cx_rootkit/install.log | tail -1)"
boot_move "$r"; CX_TEST_ROOT="$r" sh "$r/data/adb/modules/cx_rootkit/post-fs-data.sh" > "$WD/run/t4_postfs.out" 2>&1
echo "T4 post-fs-data: cfg=$([ -e $r/data/misc/hide_my_applist_cxkit/config.json ] && echo yes || echo no) log=$(grep -c 'too short' $r/data/adb/cx_rootkit/post-fs-data.log)"
echo "T4 post-fs-data.log tail: $(tail -1 $r/data/adb/cx_rootkit/post-fs-data.log 2>/dev/null)"

echo '========== T5: module.prop without trailing newline / keys =========='
r=$(mkroot t5); mp="$r/data/adb/modules_update/cx_rootkit"
grep -v -E '^(entrypoint|attachNativeLibs)=' "$mp/module.prop" > "$mp/module.prop.tmp"; mv "$mp/module.prop.tmp" "$mp/module.prop"
printf '%s' "$(cat $mp/module.prop)" > "$mp/module.prop"
customize_in "$r" "$mp" "$WD/run/t5.out"
echo "T5 no-newline: entry=$(grep -c '^entrypoint=org.frknkrc44.hma_oss.zygote.ZygoteEntry$' $mp/module.prop) attach=$(grep -c '^attachNativeLibs=false$' $mp/module.prop) glued=$(grep -c 'entrypoint=.*attachNativeLibs' $mp/module.prop) ends_nl=$(tail -c 1 $mp/module.prop | wc -l | tr -d ' ') last2=$(tail -2 $mp/module.prop | tr '\n' '|')"

echo '========== T6: run customize twice on the same staging dir =========='
r=$(mkroot t6); mp="$r/data/adb/modules_update/cx_rootkit"
customize_in "$r" "$mp" "$WD/run/t6_a.out"; rc1=$?; customize_in "$r" "$mp" "$WD/run/t6_b.out"; rc2=$?
echo "T6 idempotent: rc1=$rc1 rc2=$rc2 entry=$(grep -c '^entrypoint=' $mp/module.prop) attach=$(grep -c '^attachNativeLibs=' $mp/module.prop) nested_packages=$([ -e $mp/packages/packages ] && echo yes || echo no) attach_count=$(grep -c '^attachNativeLibs=false$' $mp/module.prop) log2_hma=$(grep -c '重刷：HMA Zygisk 槽已重建' $r/data/adb/cx_rootkit/install.log)"

echo '========== T7: missing companion dir on reflash =========='
r=$(mkroot t7); customize_in "$r" "$r/data/adb/modules_update/cx_rootkit" "$WD/run/t7_fresh.out"; boot_move "$r"
rm -rf "$r/data/adb/modules/simple_flag_secure_zygisk"
mkdir -p "$r/data/adb/modules_update"; cp -a "$KIT" "$r/data/adb/modules_update/cx_rootkit"
customize_in "$r" "$r/data/adb/modules_update/cx_rootkit" "$WD/run/t7_reflash.out"; echo "T7 reflash rc=$?"
echo "T7 missing-sfs: recreated=$([ -f $r/data/adb/modules_update/simple_flag_secure_zygisk/module.prop.kit_orig ] && [ -f $r/data/adb/modules_update/simple_flag_secure_zygisk/.cx_rootkit_owned ] && [ ! -e $r/data/adb/modules_update/simple_flag_secure_zygisk/module.prop ] && echo ok || echo BAD) vec_kept=$([ -f $r/data/adb/modules/zygisk_vector/module.prop.kit_orig ] && echo yes || echo no) slot=$([ -f $r/data/adb/modules_update/cx_rootkit/zygisk/arm64-v8a.so ] && echo yes || echo no)"

echo '========== T8: HMA companion has BOTH zygisk/ and zygisk.merged_into_cx_rootkit/ =========='
r=$(mkroot t8); customize_in "$r" "$r/data/adb/modules_update/cx_rootkit" "$WD/run/t8_fresh.out"; boot_move "$r"
cp -a "$r/data/adb/modules/hma_oss_zygisk/zygisk.merged_into_cx_rootkit" "$r/data/adb/modules/hma_oss_zygisk/zygisk"
mkdir -p "$r/data/adb/modules_update"; cp -a "$KIT" "$r/data/adb/modules_update/cx_rootkit"
customize_in "$r" "$r/data/adb/modules_update/cx_rootkit" "$WD/run/t8_reflash.out"
echo "T8 dual-zygisk: zygisk_left=$([ -e $r/data/adb/modules/hma_oss_zygisk/zygisk ] && echo yes || echo no) merged_left=$([ -d $r/data/adb/modules/hma_oss_zygisk/zygisk.merged_into_cx_rootkit ] && echo yes || echo no) slot=$([ -f $r/data/adb/modules_update/cx_rootkit/zygisk/arm64-v8a.so ] && echo yes || echo no)"

echo '========== T9: status.json with spaces =========='
r=$(mkroot t9); customize_in "$r" "$r/data/adb/modules_update/cx_rootkit" "$WD/run/t9_fresh.out"; boot_move "$r"; cp "$WD/stub/cli" "$r/data/adb/modules/zygisk_vector/cli"
echo '{"workMode": 1, "managerUid": 10412}' > "$r/data/misc/hide_my_applist_cxkit/status.json"
CX_TEST_ROOT="$r" sh "$r/data/adb/modules/cx_rootkit/scripts/configure.sh" > "$WD/run/t9_configure.out" 2>&1; rc=$?
echo "T9 spaced-json: rc=$rc last=$(tail -1 $r/data/adb/cx_rootkit/last-run.txt)"

echo '========== T10: SDK 28 must abort before any copy =========='
r=$(mkroot t10)
( CX_TEST_ROOT="$r"; MODPATH="$r/data/adb/modules_update/cx_rootkit"; abort() { echo "ABORT_CALLED $*"; exit 99; }; PATH="$WD/stub29:$PATH"; export PATH; . "$MODPATH/customize.sh" ) > "$WD/run/t10.out" 2>&1; rc=$?
echo "T10 sdk28: rc=$rc abort=$(grep -c ABORT_CALLED $WD/run/t10.out) children=$(ls $r/data/adb/modules_update 2>/dev/null | tr '\n' ',') sdk_msg=$(grep -c 'SDK 28 < 29' $r/data/adb/cx_rootkit/install.log)"

echo '========== T11: module.prop has entrypoint (no newline) but no attachNativeLibs =========='
r=$(mkroot t11); mp="$r/data/adb/modules_update/cx_rootkit"
grep -v -E '^(entrypoint|attachNativeLibs)=' "$mp/module.prop" > "$mp/module.prop.tmp"; mv "$mp/module.prop.tmp" "$mp/module.prop"
printf '%s' "$(cat $mp/module.prop)" > "$mp/module.prop"
printf '\nentrypoint=org.frknkrc44.hma_oss.zygote.ZygoteEntry' >> "$mp/module.prop"
customize_in "$r" "$mp" "$WD/run/t11.out"
echo "T11 partial-key: entry=$(grep -c '^entrypoint=' $mp/module.prop) attach_exact=$(grep -c '^attachNativeLibs=false$' $mp/module.prop) glued=$(grep -c 'entrypoint=.*attachNativeLibs' $mp/module.prop) last2=$(tail -2 $mp/module.prop | tr '\n' '|')"

echo '========== T12: uninstall with only Vector marker (granular ownership) =========='
r=$(mkroot t12); customize_in "$r" "$r/data/adb/modules_update/cx_rootkit" "$WD/run/t12_fresh.out"; boot_move "$r"
rm -f "$r/data/adb/modules/hma_oss_zygisk/.cx_rootkit_owned" "$r/data/adb/modules/simple_flag_secure_zygisk/.cx_rootkit_owned" "$r/data/misc/hide_my_applist_cxkit/.cx_rootkit_owned"
mkdir -p "$r/data/adb/lspd/x"; echo x > "$r/data/adb/lspd/x/a"
CX_TEST_ROOT="$r" sh "$r/data/adb/modules/cx_rootkit/uninstall.sh" > "$WD/run/t12_uninstall.out" 2>&1
echo "T12 partial: vec=$([ -d $r/data/adb/modules/zygisk_vector ] && echo LEFT || echo gone) lspd=$([ -d $r/data/adb/lspd ] && echo LEFT || echo gone) hma=$([ -d $r/data/adb/modules/hma_oss_zygisk ] && echo kept || echo gone) sfs=$([ -d $r/data/adb/modules/simple_flag_secure_zygisk ] && echo kept || echo gone) cfg=$([ -d $r/data/misc/hide_my_applist_cxkit ] && echo kept || echo gone) state=$([ -d $r/data/adb/cx_rootkit ] && echo LEFT || echo gone)"

echo '========== T13: post-fs-data reseed in default cxkit dir (no marker yet) =========='
r=$(mkroot t13); customize_in "$r" "$r/data/adb/modules_update/cx_rootkit" "$WD/run/t13_fresh.out"; boot_move "$r"
rm -f "$r/data/misc/hide_my_applist_cxkit/config.json" "$r/data/misc/hide_my_applist_cxkit/.cx_rootkit_owned"
CX_TEST_ROOT="$r" sh "$r/data/adb/modules/cx_rootkit/post-fs-data.sh" > "$WD/run/t13_postfs.out" 2>&1
echo "T13 postfs: cfg_size=$(wc -c < $r/data/misc/hide_my_applist_cxkit/config.json 2>/dev/null | tr -d ' ') owned=$([ -f $r/data/misc/hide_my_applist_cxkit/.cx_rootkit_owned ] && echo yes || echo no)"

echo '========== EDGE PROBE DONE =========='
