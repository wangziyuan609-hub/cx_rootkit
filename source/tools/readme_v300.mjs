import fs from 'node:fs';

const p = 'D:/ScreenMind/cx_rootkit/build/cx_rootkit/README.md';
let s = fs.readFileSync(p, 'utf8');
function rep(a, b) {
  if (!s.includes(a)) throw new Error('NOT FOUND: ' + a.slice(0, 100).replace(/\n/g, '\\n'));
  s = s.replace(a, b);
}

rep('# 学习通 Root 总包 v2.0.0', '# 学习通 Root 总包 v3.0.0');
s = s.split('学习通Root总包-v2.0.0.zip').join('学习通Root总包-v3.0.0.zip');

rep('> **v2.0.0**：把 **Simple Flag Secure v10.1**（Zygisk，FLAG_SECURE 绕过）收进总包——之前清零验证时发现“学习通不允许截屏”，就是因为当时它被当作外围隐藏停用了。现在 4 个核心模块一起一键装、一键配。',
'> **v3.0.0（单条目）**：把 3 个伴随模块（Vector、HMA-OSS、Simple Flag Secure）的 `module.prop` 隐藏（改名 `module.prop.kit_orig`），KernelSU 模块列表里只剩 **`cx_rootkit` 一个条目**。文件仍在 `/data/adb/modules/` 下：ReZygisk 按目录找 `zygisk/*.so`（不读 module.prop），KernelSU 也照常跑它们的脚本；`disable`/`remove` 符号链接到 `cx_rootkit` 的标志，禁用/卸载 cx_rootkit 会一起暂停/移除它们。\n> **v2.0.0**：把 **Simple Flag Secure v10.1**（Zygisk，FLAG_SECURE 绕过）收进总包——之前清零验证时发现“学习通不允许截屏”，就是因为当时它被当作外围隐藏停用了。现在 4 个核心一起一键装、一键配。');

rep('1. **核心模块**：把缺失的核心 KernelSU 模块 payload 复制到 `/data/adb/modules_update/`，重启后成为 `/data/adb/modules/zygisk_vector`（Vector）、`/data/adb/modules/hma_oss_zygisk`（HMA-OSS）、`/data/adb/modules/simple_flag_secure_zygisk`（Simple Flag Secure）。**已有同名模块则原样保留，不覆盖。**（Simple Flag Secure 是 Zygisk 模块，没有 APK 也不需要配置。）',
'1. **核心模块（隐藏伴随目录）**：把缺失的 payload 复制到 `/data/adb/modules_update/`，重启后进入 `/data/adb/modules/zygisk_vector`（Vector）、`/data/adb/modules/hma_oss_zygisk`（HMA-OSS）、`/data/adb/modules/simple_flag_secure_zygisk`（Simple Flag Secure）；**同时把它们的 `module.prop` 改名为 `module.prop.kit_orig`**，并给 `disable`/`remove` 建符号链接指向 `../cx_rootkit/…` → KernelSU 管理器只看到 `cx_rootkit` 一个条目。**已有同名模块则原样保留，不覆盖。**（Simple Flag Secure 是 Zygisk 模块，没有 APK 也不需要配置。）');

rep('- 再写一次屏幕共享保护开关；读 HMA 的 `status.json` 记录 `workMode`；确认 `simple_flag_secure_zygisk` 模块 enabled 并写进 `sfs=` 结果。',
'- 再写一次屏幕共享保护开关；读 HMA 的 `status.json` 记录 `workMode`；确认 `simple_flag_secure_zygisk` 目录存在且没被 disable，并把 `sfs=` 写进 `last-run`。');

rep(`# 四个核心 KernelSU 模块都在，enabled=true
ksud module list | grep -E '"id": "(cx_rootkit|zygisk_vector|hma_oss_zygisk|simple_flag_secure_zygisk)"'`,
`# KernelSU 列表里只有 cx_rootkit 一个新条目（三个伴随模块的 module.prop 已隐藏）
ksud module list | grep -E '"id": "(cx_rootkit|zygisk_vector|hma_oss_zygisk|simple_flag_secure_zygisk)"'
# → 应该只出现 cx_rootkit 一行

# 三个伴随目录仍在（ReZygisk 靠 zygisk/<abi>.so 加载，不需要 module.prop）
ls -d /data/adb/modules/zygisk_vector /data/adb/modules/hma_oss_zygisk /data/adb/modules/simple_flag_secure_zygisk
ls /data/adb/modules/zygisk_vector/module.prop 2>/dev/null || echo "hidden ok"`);

rep('- **不是一个 KernelSU 列表条目**：会看到 `cx_rootkit`（本模块）+ `zygisk_vector` + `hma_oss_zygisk` + `simple_flag_secure_zygisk` 四个条目。把它们压成一个条目需要重写模块加载，没做。',
'- **单条目实现方式**：三个伴随模块的目录仍在 `/data/adb/modules/` 下（ReZygisk 按目录找 `zygisk/*.so`、KernelSU 照常运行其脚本），只是隐藏了 `module.prop`，`ksud module list` 不会列出它们。`disable`/`remove` 是指向 `cx_rootkit` 标志的符号链接，禁用或卸载 `cx_rootkit` 时它们一起被暂停/清理。\n- **从 v2.x 升级**：v3 不会自动转换已存在的伴生模块（遇到已有目录走“保留原样”）。请先在 KernelSU 管理器卸载旧的 `cx_rootkit`、`zygisk_vector`、`hma_oss_zygisk`、`simple_flag_secure_zygisk`，再安装 v3 并重启；全新安装才是标准的“一个条目”状态。');

rep('- **只停用**：KernelSU 管理器禁用 `cx_rootkit` → 开机不再自动配置；Vector/HMA/FocusCloak/SFS 保持现状。\n- **卸载本模块**：`ksud module uninstall cx_rootkit` 然后重启。卸载脚本只清 `/data/adb/cx_rootkit` 日志，**不会删** Vector/HMA/FocusCloak/SFS 或它们的配置。\n- **全部移除（自行决定）**：\n  1. 在 KernelSU 管理器卸载 `cx_rootkit`、`zygisk_vector`、`hma_oss_zygisk`、`simple_flag_secure_zygisk`，重启；\n  2. 卸载 `org.matrix.vector.manager`、`org.frknkrc44.hma_oss`、`com.screenmind.focuscloak` 三个 App；\n  3. 删 `/data/adb/lspd`、`/data/misc/hide_my_applist_*`、`/data/adb/boot-completed.d/hmaoss.sh`、`/data/adb/cx_rootkit`。',
'- **只停用**：KernelSU 管理器禁用 `cx_rootkit` → 因为伴随模块的 `disable` 是符号链接到 `cx_rootkit/disable`，一禁全停（含 Zygisk 的 Vector/HMA/SFS）。\n- **卸载**：`ksud module uninstall cx_rootkit` 然后重启。v3 的 `uninstall.sh` 会一并清掉隐藏的伴随目录（`/data/adb/modules/{zygisk_vector,hma_oss_zygisk,simple_flag_secure_zygisk}`）、`/data/adb/lspd`、`/data/misc/hide_my_applist_cxkit`、`/data/adb/boot-completed.d/hmaoss.sh`、`/data/adb/cx_rootkit`。\n- **还要卸载 3 个 App 才能算全清**：`org.matrix.vector.manager`、`org.frknkrc44.hma_oss`、`com.screenmind.focuscloak`（卸载脚本不替你卸载 App）。');

rep('module.prop                 模块信息（id=cx_rootkit，v2.0.0）', 'module.prop                 模块信息（id=cx_rootkit，v3.0.0）——KernelSU 列表里唯一的条目');
rep('uninstall.sh                只清自己的日志', 'uninstall.sh                卸载时一并清隐藏伴随目录/lspd/HMA config/cx 状态');
rep('payload/vector/             Vector v2.2（zygisk_vector 模块目录）', 'payload/vector/             Vector v2.2（zygisk_vector；安装后 module.prop 隐藏）');
rep('payload/hma/                HMA-OSS oss-179（hma_oss_zygisk 模块目录，module.prop 用原始版）', 'payload/hma/                HMA-OSS oss-179（hma_oss_zygisk；安装后 module.prop 隐藏）');
rep('payload/sfs/                Simple Flag Secure v10.1（simple_flag_secure_zygisk 模块目录，含 arm64/armv7 的 zygisk .so）', 'payload/sfs/                Simple Flag Secure v10.1（simple_flag_secure_zygisk；安装后 module.prop 隐藏，含 arm64/armv7 的 zygisk .so）');

fs.writeFileSync(p, s);
fs.writeFileSync('D:/ScreenMind/cx_rootkit/build/cx_rootkit/docs/README.md', s);
console.log('README v3 updated, length', s.length);
