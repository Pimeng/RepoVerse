# Phase 1 Windows 性能实测

测试日期为 2026-12-02。环境为 Windows 11 Pro x64、Intel Core i5-12400、约 32 GiB RAM、NVIDIA GeForce RTX 5060 Ti，Godot 4.6.3 的 OpenGL Compatibility 渲染器，200 Hz 屏幕，1440 × 900 窗口。原生库用 Rust 1.88.0 Release 构建，Git 版本为 2.55.0.windows.5。

数据集包括四个线性仓库、一个由 160 组主题和审核分支组成的非线性仓库，以及 Git 上游仓库单分支完整克隆 [`566b6997`](https://github.com/git/git/tree/566b6997dd4710b625c0882cf10a7443bf52d183)。非线性夹具包含普通合并、八爪合并和标签。所有数据集均由真实 Git 仓库读取。

## 打开与绘制

耗时单位为毫秒。仓库打开包含 Git 版本检查、仓库发现与引用捕获。首个可用界面从发出打开请求到可交互快照安装。应用启动到可用还计入 Godot 初始化。首绘为 CanvasItem 一次生成绘制命令的 CPU 耗时。

| 数据集 | 提交 | 通道 | 仓库打开 | 读取历史 | 构建 DAG | 布局 | 首个可用界面 | 应用启动到可用 | 首绘 CPU |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 线性 | 100 | 1 | 301.9 | 63.9 | 0.06 | 0.06 | 485.3 | 1,336.9 | 0.067 |
| 线性 | 1,000 | 1 | 338.1 | 71.5 | 0.32 | 0.38 | 533.8 | 1,433.6 | 0.062 |
| 线性 | 10,000 | 1 | 297.3 | 160.0 | 3.38 | 4.39 | 585.4 | 1,419.5 | 0.060 |
| 线性 | 100,000 | 1 | 284.5 | 1,098.9 | 70.93 | 77.38 | 1,653.3 | 2,470.0 | 0.061 |
| 多分支与合并 | 12,000 | 6 | 293.1 | 174.4 | 4.09 | 5.13 | 606.5 | 1,393.1 | 0.070 |
| Git 上游 | 83,187 | 157 | 279.4 | 1,568.5 | 54.50 | 70.26 | 2,094.5 | 2,845.6 | 0.064 |

## 交互、内存与取消

每个用例采集 180 个持续缩放和平移的画面帧。帧时间按相邻帧的单调时钟差计算。启用显示器同步，交互期间没有自定义帧率上限。内存取 Windows 进程工作集，包含 Godot 及原生扩展。Git 子进程和 GPU 分配是独立资源。切换目标为单提交本地仓库。切换后在固定的 500 ms 观察点采样。取消测量从发出取消请求到 UI 收到取消结果。

| 数据集 | FPS | 中位帧 ms | P95 帧 ms | 峰值工作集 MiB | 切换前 → 后 MiB | 切换耗时 ms | 取消耗时 ms |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 100 | 201.1 | 5.001 | 5.119 | 234.08 | 233.21 → 234.06 | 533.7 | — |
| 1,000 | 201.0 | 5.002 | 5.084 | 234.43 | 234.38 → 234.39 | 440.2 | — |
| 10,000 | 201.0 | 4.998 | 5.113 | 241.95 | 241.94 → 233.87 | 463.7 | 9.930 |
| 100,000 | 200.8 | 5.000 | 5.113 | 308.06 | 308.06 → 234.07 | 520.7 | 10.021 |
| 12,000 非线性 | 200.1 | 5.004 | 5.134 | 246.87 | 246.86 → 237.71 | 537.8 | 9.931 |
| Git 上游 | 200.2 | 4.995 | 5.118 | 305.24 | 305.19 → 234.69 | 528.4 | 9.836 |

本机交互帧率贴近显示器 200 Hz。大型用例的打开时间主要来自 Git 遍历和读取。10 万提交的原生布局耗时 77.38 ms，切换仓库后工作集下降约 74 MiB。本次为单次实机采样，依赖该机器的文件系统缓存、驱动及显示模式。冷缓存、GPU 时间、其他硬件及多个高刷新率档位需独立测量。

## 复现

```powershell
py -3 scripts/fixtures.py target/bench-100 100
py -3 scripts/fixtures.py target/bench-1000 1000
py -3 scripts/fixtures.py target/bench-10000 10000
py -3 scripts/fixtures.py target/bench-100000 100000
py -3 scripts/fixtures.py target/bench-nonlinear 12000 --branches 160
py -3 scripts/fixtures.py target/bench-switch 1
git clone --bare --single-branch --no-tags https://github.com/git/git.git target/git-upstream.git
py -3 scripts/benchmark.py --godot $env:REPOVERSE_GODOT --switch-to target/bench-switch `
  --output target/windows-benchmark.json target/bench-100 target/bench-1000 target/bench-10000 `
  target/bench-100000 target/bench-nonlinear target/git-upstream.git
```

Git 上游默认分支会继续更新。固定同一提交时，在本地测试克隆中将测量分支固定到表中的对象 ID。完整原始记录见 [Windows JSON](benchmarks/windows.json)。
