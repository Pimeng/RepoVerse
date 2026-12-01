# ADR 0001 · 采用 Git CLI 作为首个后端

**状态** 已采纳

Phase 0 需要支持 bare、worktree、shallow、不同哈希格式、历史树和 Diff。仓库核心契约采用 `Repository`，现阶段由 `GitRepository` 通过 Git plumbing 命令实现。核心库和展示层可共享数据模型，将来可增加 Gitoxide 实现。

Git 命令接受独立参数。Git 生成变更状态、行统计、重命名与 Patch。RepoVerse 负责安全配置、协议解析、资源限制和错误呈现。路径记录以 NUL 分隔，原始对象通过长度边界读取。Git 2.48 包含当前命令所需的 `--attr-source`、`--missing=allow-any` 和 NUL 批量检查支持。 [Git 命令参考](https://git-scm.com/docs/git/2.48.0) [rev-list](https://git-scm.com/docs/git-rev-list/2.48.0) [cat-file](https://git-scm.com/docs/git-cat-file/2.48.0)

进程成本、Git 版本和仓库状态变化仍会影响读操作。Phase 0 的跨命令结果以尽力读取为准。未来可用同一份契约覆盖增量索引和更稳定的仓库快照。
