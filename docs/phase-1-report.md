# Phase 1 开发报告

RepoVerse Desktop `v0.2.0-alpha` 在 Windows x64 上完成构建、独立运行与真实仓库验证。桌面端通过 Godot GDExtension 直接使用仓库后端，交付二维拓扑、提交详情、历史、引用、历史树和统一 Diff。仓库打开、历史加载、引用检查和各类对象查询在后台执行。切换仓库会取消旧任务并丢弃其过期结果。

## 验收结果

| 检查 | 结果 |
| --- | --- |
| `cargo fmt --all -- --check` | 通过 |
| `cargo clippy --workspace --all-targets -- -D warnings` | 通过 |
| `cargo test --workspace` | 18 项通过，包含固定引用分页、切换、布局、活动 Git 子进程取消和 CLI 回归 |
| `cargo build --workspace --release` | 通过，使用 Rust 1.88.0 |
| Godot Headless 冒烟 | 通过，覆盖真实原生图数据、画布点击同步至历史、目录按需展开、历史版本间恢复文件、Diff 和配置 |
| Windows 独立运行 | 从 ZIP 解压至独立目录，PATH 仅包含系统与 Git。提交图成功读取并绘制 1,000 个提交 |
| Windows 桌面性能 | 覆盖 10 万提交、非线性仓库及 Git 上游的 83,187 提交 |
| Linux、macOS | 已提供原生库映射和导出预设，平台运行验收待完成 |

阶段记录中的 Windows 便携 ZIP 名为 `RepoVerse-v0.2.0-alpha-windows-x86_64.zip`。记录大小为 38,057,281 字节，解压后为 106,908,939 字节。包内有 EXE、原生 DLL 和第三方声明。记录的 SHA-256 值为 `435e5f9221907bb3011649b81f357acccdd888c8a4ffae267ce3f72f75e42f5a`。用户机器需要 Git 2.48 或更新版本。本轮保留历史记录，旧 ZIP 文件未恢复。

实机截图使用 Git 上游仓库和 Windows Desktop 渲染器生成。Diff 取自 Git 上游的真实提交 [`fc1bac6b`](https://github.com/git/git/commit/fc1bac6b57a99cefe2c0febbe57bd19bd3e03ab9)。

- [欢迎界面](screenshots/welcome.png)
- [提交拓扑与详情](screenshots/topology.png)
- [历史列表](screenshots/history.png)
- [统一 Diff](screenshots/diff.png)
- [性能测试过程与完整结果](performance.md)

## 已知限制与后续工作

- 会话初次加载最多 100,000 条提交。加载更多会重读固定起点的拓扑前缀，超长历史适合后续引入增量索引。历史搜索、父子索引和引用可达性覆盖当前已加载的图。
- 桌面预览与显示补丁各限制在 512 KiB，超过该上限时界面会提示。单个目录与变更列表目前最多显示 10,000 项。文本预览识别 UTF-8，其他编码按二进制展示。
- 浅克隆、对象缺失和历史边界都可产生虚线。引用变化会触发刷新提示。Git 自身的对象与路径约束见[架构](architecture.md)。
- 当前提供 Unified Diff 和深色主题。分栏比较和浅色主题仍是后续工作。
- Windows alpha 包未签名。Linux 和 macOS 已有构建及导出配置，本轮未在对应桌面环境实测。正式 macOS 分发还需要签名与公证。

## Phase 2 衔接

三维布局可从同一个 `CommitGraph` 读取全长对象 ID 和父边，在独立结构中生成空间坐标。Godot 的 3D 渲染与拾取可以复用 `AppState` 的选择与查询任务。Commit Inspector、历史树、Diff、字节路径和取消策略仍沿用 Phase 1 的 Rust 应用层。
