# Phase 0 开发记录 · Git Core & CLI

`v0.1.0` 是核心库和命令行阶段的里程碑名称。现存源码、架构决策和后续阶段记录可用于追溯交付范围。旧版完整源码、对应提交和独立性能原始记录均未恢复。

| 范围 | 现存证据 |
| --- | --- |
| 核心模型 | `Repository` 契约定义只读仓库查询，提交使用完整对象 ID 和有序父列表，引用单独存储，DAG 保留未加载或缺失的父 ID。[原始提交与图模型决策](decisions/0002-raw-commits-and-graph.md) |
| Git 后端 | 使用 Git 子进程读取裸库、工作树、浅历史、引用、历史树和两版本差异。仓库查询保留原始路径字节，读取大对象前检查大小。[后端决策](decisions/0001-git-cli-backend.md) |
| 命令行 | `info`、`refs`、`branches`、`tags`、`commits`、`graph`、`tree`、`show` 和 `diff` 提供核心查询。文本和版本化 JSON 使用同一数据模型，诊断使用标准错误。[JSON 契约](data-model.md) |

当前工作区的 [Git 后端测试](../crates/git/tests/repository.rs) 与 [CLI 测试](../crates/cli/tests/cli.rs) 使用隔离的真实 Git 仓库验证对象和路径、合并、浅克隆、SHA-256 以及 CLI 输出与退出码。Phase 1 和 Phase 2 报告记录了后续门禁中的核心与 CLI 回归。最早可核对的桌面性能采样包含仓库打开、历史读取及 DAG 构建的分项时间。[Phase 1 开发报告](phase-1-report.md) · [Phase 1 性能报告](performance.md) · [Phase 2 开发报告](phase-2-report.md)
