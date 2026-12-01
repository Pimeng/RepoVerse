# 0003 使用原生 Godot 桌面界面

状态为已接受，适用于 Phase 1。

桌面端选择 Godot 4.6.3 stable、原生 Control、CanvasItem 和 gdext 0.4.5。Godot 4.5 API 绑定能在锁定的 4.6.3 运行时加载，Rust 1.88.0 可构建全部 Workspace。通过 GDExtension 直接调用共享 Rust 应用层，CLI 保留独立入口。

`repoverse-layout` 消费 `CommitGraph`，输出整数行列和可见边索引。`repoverse-application` 持有固定引用快照、仓库会话、选择和任务系统。查询通过专用工作线程执行。取消标志穿透到 Git 的进程等待循环。结果在主线程按任务 ID 和会话代号验证，Godot 只负责状态展示和输入。

会话以 100,000 提交为初始读取上限。Git 后端由固定对象 ID 重走拓扑前缀。这个策略能复用现有后端的限制，并且允许客户端在引用移动后继续观察同一组历史起点。扩大窗口时会重新读前缀，超大型仓库在后续版本评估增量索引。磁盘缓存、Gitoxide 和 3D 渲染留给后续阶段。
