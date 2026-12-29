# cx_rootkit · 学习通 Root 总包 · 无隐藏版（不含 HMA-OSS）

> 版本 **v3.2.0-nohide** · 仓库 `wangziyuan609-hub/cx_rootkit` · KernelSU 模块 ZIP：**Vector v2.2 + FocusCloak 1.1**，一次装好、重启自动配置。

**无隐藏**：本包**不含 HMA-OSS**，**不做任何应用列表隐藏** —— 学习通等 App 枚举「已安装应用」时看到的是真实列表。想隐藏敏感 App 的应用列表，请改用 Release 里的**整合版 / 标准版 / 全局注入版**（备选，含 HMA-OSS）。

## 包内有什么

| 部件 | 说明 |
|---|---|
| **Vector v2.2**（`zygisk_vector`） | LSPosed 框架，跑 FocusCloak。单条目模式：伴随模块隐藏 `module.prop`，KernelSU 列表只显示 `cx_rootkit` 这一个条目 |
| **FocusCloak 1.1** | 自写 Xposed 模块：焦点/切屏防护 + 考试录屏重定向 + 黑帧替换 + **FLAG_SECURE 清除** + **hookIme 输入法校验绕过**；默认作用域 = 学习通 `com.chaoxing.mobile` + 系统界面 `com.android.systemui`（不全局注入） |
| 安装/配置脚本 | `customize.sh`（安装、复制 Vector、装 APK、screen-share 开关）、`scripts/configure.sh`（开机启用 FocusCloak + 追加 scope + 写 `last-run.txt`）、`service.sh`、`action.sh`、`uninstall.sh` |

**不含**：HMA-OSS（没有 `payload/hma`、没有 `scripts/gen_hma_config.sh`、没有 HMA 配置生成，`module.prop` 不带 HMA entrypoint）；也不含隐藏环境（TEESim / SUSFS / fgetpriority / PIF / device_faker 等需自备）与 ScreenMind。

## 安装

KernelSU 管理器 → 模块 → 从本地安装 → 选 `cx_rootkit-v3.2.0-nohide.zip` → 重启。

**从旧版总包（带 HMA-OSS）升级到本包**：安装时会自动移除旧版总包装在 `/data/adb/modules/hma_oss_zygisk` 的 HMA-OSS 隐藏伴随模块与它的旧 hook；**HMA 管理器 App（`org.frknkrc44.hma_oss`）与旧 HMA 配置目录 `/data/misc/hide_my_applist_*` 不会自动删除**，可自行手动卸载/清理。你自己单独装的 HMA-OSS（带 `module.prop` 的独立模块）不会被删除。

## 验收

开机后等 1~3 分钟（`configure.sh` 会等 `boot_completed`）：

- `cat /data/adb/cx_rootkit/last-run.txt` → `result=OK vector=1 scope=1 settings=1 hide=none`
- 日志：`/data/adb/cx_rootkit/install.log`、`/data/adb/cx_rootkit/service.log`
- KernelSU 模块列表只看到 `cx_rootkit` 一个条目；从旧版升级的，`ls /data/adb/modules` 里应看不到 `hma_oss_zygisk`。

## 版本区别（Release 资产）

| 包 | HMA-OSS（应用列表隐藏） | FocusCloak 全局注入 | KernelSU 列表 |
|---|---|---|---|
| `cx_rootkit-v3.2.0-nohide.zip` ⭐ 主推 | ❌ 没有 | ❌ | 只显示 cx_rootkit |
| `cx_rootkit-v3.2.0-integrated.zip`（备选） | ✅ 全局隐藏 | ❌ | 只显示 cx_rootkit |
| `cx_rootkit-v3.2.0-standard.zip`（备选） | ✅ 全局隐藏 | ❌ | cx_rootkit + zygisk_vector + hma_oss_zygisk |
| `cx_rootkit-v3.2.0-global.zip`（备选·不建议） | ✅ 全局隐藏 | ✅ | 只显示 cx_rootkit |

## 依赖与兼容

- root 管理器：**KernelSU 系**（SukiSU Ultra 实测）+ **ReZygisk**（实测 v1.0.0）；Magisk / APatch 不支持。
- 系统：Android 10+（SDK ≥ 29，脚本门限；实测 ColorOS 16 / Android 16，一加 Ace 3 PJE110）；arm64 实测，armv7 未测。
- 实测案例：ColorOS 16 / 17 ✅；小米 18（最新机型）✅；小米低版本 ❌；华为 ❌（无法 Root）。
- 不含隐藏环境：基础风控（无障碍 / VPN / 远程控制）与 root 痕迹需自备外围（TEESim、SUSFS、fgetpriority 等，不属于本包）。

## 其它文档

完整说明（原理、检测对抗清单、常见问题）见仓库根目录 [README.md](https://github.com/wangziyuan609-hub/cx_rootkit/blob/main/README.md)（正文按含 HMA-OSS 的整合版描述；无隐藏版的差异见上）。

## 六、免责声明

1. 本项目**仅供学习、研究与个人设备兼容性调试使用**，不鼓励也不允许用于任何违反法律法规、学校考试纪律或学术诚信的用途。使用本模块造成的任何后果（包括但不限于被检测、被处分、账号被处理、设备故障、数据丢失）由使用者自行承担。
2. 本模块通过 hook 系统与学习通进程实现功能，属于**高风险操作**：可能造成系统不稳定、耗电增加、其它 App 行为异常。使用前请备份，自行确认风险；不要在他人设备或工作/生产设备上使用。
3. **不承诺绕过任何检测**：检测方（学习通、春秋检测器及其它风控）随时可能更新检测规则；无隐藏版不做应用列表隐藏，相关检测项可能被检测到。
4. 本模块包含第三方作品：Vector（GPL-3.0）；ReZygisk（GPL-3.0）为前置依赖、未随包分发。其版权归各自作者所有，请遵守各自许可证。本项目自写部分（cx_rootkit 整合脚本、FocusCloak）以 GPL-3.0 发布（见仓库 LICENSE）。
5. 本项目按「现状」提供，不附带任何明示或暗示的担保（包括适销性、特定用途适用性）。是否使用、如何使用，由使用者自行判断和负责。

---

*仓库：`https://github.com/wangziyuan609-hub/cx_rootkit`（Private，整理中）。*

> 开发者：**wangziyuan609-hub** · 所有代码由 **DeepSeek（AI）** 编写。
