import fs from 'node:fs';

const p = 'D:/ScreenMind/cx_rootkit/build/cx_rootkit/README.md';
let s = fs.readFileSync(p, 'utf8');
function rep(a, b) {
  if (!s.includes(a)) throw new Error('NOT FOUND: ' + a.slice(0, 100).replace(/\n/g, '\\n'));
  s = s.replace(a, b);
}

rep('# 学习通 Root 总包 v1.0.1', '# 学习通 Root 总包 v2.0.0');
rep(
`一个 KernelSU 模块 ZIP：**Vector + HMA-OSS + FocusCloak** 一次装好，重启后自动配置，不需要逐个打开管理器点选。
**不含 ScreenMind**（音量键 / AI 悬浮窗），也**不含** TEESim、Simple Flag Secure、SUSFS、fgetpriority 等隐藏环境（见文末说明）。

> v1.0.1 修复：全新安装时，脚本在开机早期就启用 FocusCloak + 加 scope；若 SystemUI 已抢先启动，会自动重启一次 SystemUI 让 hooks 立即加载（不需要你手动再重启一次）。`,
`一个 KernelSU 模块 ZIP：**Vector + HMA-OSS + FocusCloak + Simple Flag Secure** 一次装好，重启后自动配置，不需要逐个打开管理器点选。
**核心考试防护**：焦点/切屏防护、考试录屏重定向、黑帧替换、可截屏（FLAG_SECURE 绕过）、应用列表隐藏。
**不含 ScreenMind**（音量键 / AI 悬浮窗），也**不含隐藏环境**（TEESim、SUSFS、fgetpriority、device_faker、Play Integrity Fix 等，见第 8 节）。

> **v2.0.0**：把 **Simple Flag Secure v10.1**（Zygisk，FLAG_SECURE 绕过）收进总包——之前清零验证时发现“学习通不允许截屏”，就是因为当时它被当作外围隐藏停用了。现在 4 个核心模块一起一键装、一键配。
> **v1.0.1** 修复：全新安装时，脚本在开机早期就启用 FocusCloak + 加 scope；若 SystemUI 已抢先启动，会自动重启一次 SystemUI 让 hooks 立即加载。`);

rep(
'1. **伴随模块**：若手机还没有 Vector / HMA-OSS 模块，就把 payload 复制到 `/data/adb/modules_update/`，重启后成为 `/data/adb/modules/zygisk_vector` 与 `/data/adb/modules/hma_oss_zygisk`。**已有同名模块则原样保留，不覆盖。**',
'1. **核心模块**：把缺失的核心 KernelSU 模块 payload 复制到 `/data/adb/modules_update/`，重启后成为 `/data/adb/modules/zygisk_vector`（Vector）、`/data/adb/modules/hma_oss_zygisk`（HMA-OSS）、`/data/adb/modules/simple_flag_secure_zygisk`（Simple Flag Secure）。**已有同名模块则原样保留，不覆盖。**（Simple Flag Secure 是 Zygisk 模块，没有 APK 也不需要配置。）'
);

rep(
'- 再写一次屏幕共享保护开关；读 HMA 的 `status.json` 记录 `workMode`。',
'- 再写一次屏幕共享保护开关；读 HMA 的 `status.json` 记录 `workMode`；确认 `simple_flag_secure_zygisk` 模块 enabled 并写进 `sfs=` 结果。'
);

rep(
'原来的外部方案（旧 FocusCloak/HMA/Vector/ScreenMind）不会被本包删除或替换。要测试本包时不需要卸载它们。',
'已有的同名模块/配置不会被本包删除或替换（`已有保留`）；重复刷包也不会覆盖旧数据。'
);

rep(
'1. **先备份**（已有模块时，见第 6 节）。至少要备：`/data/adb/modules/zygisk_vector`、`/data/adb/modules/hma_oss_zygisk`、`/data/adb/lspd/config/`、`/data/misc/hide_my_applist_*/config.json`。',
'1. **先备份**（已有模块时，见第 7 节）。至少要备：`/data/adb/modules/zygisk_vector`、`/data/adb/modules/hma_oss_zygisk`、`/data/adb/modules/simple_flag_secure_zygisk`、`/data/adb/lspd/config/`、`/data/misc/hide_my_applist_*/config.json`。'
);

s = s.split('学习通Root总包-v1.0.1.zip').join('学习通Root总包-v2.0.0.zip');

rep(
'> 重复刷本包是安全的：已有 `zygisk_vector` / `hma_oss_zygisk` / HMA config / 对应 APK 时全部保留原样（不替换、不升级）。',
'> 重复刷本包是安全的：已有 `zygisk_vector` / `hma_oss_zygisk` / `simple_flag_secure_zygisk` / HMA config / 对应 APK 时全部保留原样（不替换、不升级）。'
);

rep(
`# 三个 KernelSU 模块都在，enabled=true
ksud module list | grep -E '"id": "(cx_rootkit|zygisk_vector|hma_oss_zygisk)"'`,
`# 四个核心 KernelSU 模块都在，enabled=true
ksud module list | grep -E '"id": "(cx_rootkit|zygisk_vector|hma_oss_zygisk|simple_flag_secure_zygisk)"'`
);

s = s.split('result=OK vector=1 scope=1 hmaMode=1 settings=1').join('result=OK vector=1 scope=1 hmaMode=1 settings=1 sfs=1');

rep(
'- **不是一个 KernelSU 列表条目**：会看到 `cx_rootkit`（本模块）+ `zygisk_vector` + `hma_oss_zygisk` 三个条目。把它们压成一个条目需要重写模块加载，没做。',
'- **不是一个 KernelSU 列表条目**：会看到 `cx_rootkit`（本模块）+ `zygisk_vector` + `hma_oss_zygisk` + `simple_flag_secure_zygisk` 四个条目。把它们压成一个条目需要重写模块加载，没做。'
);

rep(
'- 只有**空环境全新安装**时，才会复制 Vector/HMA payload、生成 HMA 配置、安装 APK；已有同 id 模块或已有配置则保留旧版不动（不升级）。想换成包里版本需先自己移除旧的。',
'- 只有**空环境全新安装**时，才会复制 Vector/HMA/SFS payload、生成 HMA 配置、安装 APK；已有同 id 模块或已有配置则保留旧版不动（不升级）。想换成包里版本需先自己移除旧的。'
);

rep(
'- 本包不包含、也不改动 TEESim、Simple Flag Secure、SUSFS、fgetpriority、Play Integrity Fix 等。',
'- 本包不含、也不改动 TEESim、SUSFS、fgetpriority、device_faker、Play Integrity Fix、auditpatch 等隐藏环境模块。\n- **Simple Flag Secure 的代价**：会全机放开 FLAG_SECURE，银行/隐私界面的截屏限制也会失效，请自行权衡。'
);

rep(
'- **只停用**：KernelSU 管理器禁用 `cx_rootkit` → 开机不再自动配置；Vector/HMA/FocusCloak 保持现状。\n- **卸载本模块**：`ksud module uninstall cx_rootkit` 然后重启。卸载脚本只清 `/data/adb/cx_rootkit` 日志，**不会删** Vector/HMA/FocusCloak 或它们的配置。',
'- **只停用**：KernelSU 管理器禁用 `cx_rootkit` → 开机不再自动配置；Vector/HMA/FocusCloak/SFS 保持现状。\n- **卸载本模块**：`ksud module uninstall cx_rootkit` 然后重启。卸载脚本只清 `/data/adb/cx_rootkit` 日志，**不会删** Vector/HMA/FocusCloak/SFS 或它们的配置。'
);

rep(
'  1. 在 KernelSU 管理器卸载 `cx_rootkit`、`zygisk_vector`、`hma_oss_zygisk`，重启；\n  2. 卸载 `org.matrix.vector.manager`、`org.frknkcc44.hma_oss`、`com.screenmind.focuscloak` 三个 App；'.replace('frknkcc44', 'frknkrc44'),
'  1. 在 KernelSU 管理器卸载 `cx_rootkit`、`zygisk_vector`、`hma_oss_zygisk`、`simple_flag_secure_zygisk`，重启；\n  2. 卸载 `org.matrix.vector.manager`、`org.frknkrc44.hma_oss`、`com.screenmind.focuscloak` 三个 App；'
);

rep(
'- **Zygisk 框架**：ReZygisk 或 Zygisk Next —— Vector 和 HMA-OSS 都依赖它，必须先有。',
'- **Zygisk 框架**：ReZygisk 或 Zygisk Next —— Vector、HMA-OSS、Simple Flag Secure 都依赖它，必须先有。'
);

rep(
'- **Simple Flag Secure (Zygisk) v10.1**：绕过 FLAG_SECURE 的截屏/录屏限制并隐藏截屏检测。会全局放开其他 App 的 FLAG_SECURE（银行等会变弱），自行权衡。本机模块 id：`simple_flag_secure_zygisk`。\n',
''
);

rep(
'module.prop                 模块信息（id=cx_rootkit，v1.0.1）',
'module.prop                 模块信息（id=cx_rootkit，v2.0.0）'
);

rep(
'payload/FocusCloak.apk      自写 FocusCloak 1.0（25043 B）',
'payload/FocusCloak.apk      自写 FocusCloak 1.0（25043 B）\npayload/sfs/                Simple Flag Secure v10.1（simple_flag_secure_zygisk 模块目录，含 arm64/armv7 的 zygisk .so）'
);

fs.writeFileSync(p, s);
fs.writeFileSync('D:/ScreenMind/cx_rootkit/build/cx_rootkit/docs/README.md', s);
console.log('README updated, length', s.length);
