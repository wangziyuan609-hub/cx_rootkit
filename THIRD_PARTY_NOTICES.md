# 第三方组件声明 / Third-Party Notices

本仓库（cx_rootkit）包含以下第三方作品，均为**原样分发、未修改**（预编译二进制）：

| 组件 | 版本 | 作者 / 上游仓库 | 许可证 | 用途 |
|---|---|---|---|---|
| Vector | v2.2（3120-7afa2b83-JingMatrix-Vector） | JingMatrix — https://github.com/JingMatrix/Vector | GPL-3.0 | Xposed/LSPosed 框架，加载 FocusCloak |
| HMA-OSS | oss-179 | frknkrc44 — https://github.com/frknkrc44/HMA-OSS | AGPL-3.0 | 隐藏应用列表（Zygisk） |

- GPL-3.0 许可证全文见本仓库根目录 `LICENSE`；Vector 的完整对应源码见上游仓库（https://github.com/JingMatrix/Vector）。
- HMA-OSS 的 AGPL-3.0 许可证全文与对应源码见上游仓库（https://github.com/frknkrc44/HMA-OSS）。
- **ReZygisk**（v1.0.0，The PerformanC Organization，GPL-3.0）为前置依赖：本项目**未打包、未分发**其任何文件，仅要求用户自行安装。
- 本项目自写部分（cx_rootkit 安装/配置脚本、FocusCloak Xposed 模块）以 GPL-3.0 发布，版权归 wangziyuan609-hub。
- **v3.2.0 起不再包含 Simple Flag Secure**（上游 `ShivamXD6/Simple-Flag-Secure` 无许可证）：已从包内与仓库中移除；其 `FLAG_SECURE` 绕过功能由自写的 FocusCloak `hookFlagSecure` 实现。
