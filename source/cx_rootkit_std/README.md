# 学习通 Root 总包 v3.2.0 · 标准版（多条目，不隐藏其他模块）

这是「不隐藏其他模块」的版本：刷入后 KernelSU 模块列表里会出现 3 个条目 —— cx_rootkit、zygisk_vector（Vector）、hma_oss_zygisk（HMA-OSS），各自可见、可单独禁用。

功能与整合版（单条目）相同：Vector + HMA-OSS + FocusCloak 一次刷入、开机自动配置（FocusCloak 启用 + 作用域加入学习通/SystemUI、HMA 配置、屏幕共享保护开关、settings 等）。区别只在于不隐藏、不合并其他模块。

⚠️ 此版本没有做过像「整合版（单条目）」那样的深度测试与 bug 优化，优先推荐使用整合版。详细说明见 GitHub 仓库 README。
