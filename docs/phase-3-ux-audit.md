# Phase 3 图形交互验收

2026 年 12 月 2 日在 Windows 11 和 RTX 5060 Ti 上进行。源码实例用 Godot 4.6.3 的 Compatibility ANGLE 驱动。最终便携程序用默认 NVIDIA OpenGL 3.3 驱动。下表的动作通过 Windows 图形窗口中的鼠标和键盘完成。性能脚本和 Headless 测试在发布报告及性能报告中单独统计。

## 操作场景

| 场景 | 复现步骤与观察 |
| --- | --- |
| A 空间整理 | 对 95 提交的多分支仓库先用 **Move** 拖开 HEAD。只移动被选的节点，真实父边跟随。用 Ctrl+Z 和 Ctrl+Shift+Z 恢复和重做。用 **Select** 框选分叉附近 11 个前景提交，通过 **Arrange → Spread or contract** 连续预览，应用后再撤销。 |
| B 提交拆解 | 在同一仓库通过 ◇ 打开 HEAD 的 245 个变化。依次展开 `docs/` 和 `core/`，双击 `entry-0.txt`。Diff 仅显示该文件的真实补丁。按 **Return to 3D** 返回后，树仍展开且文件仍选中。另从最终便携包打开三父合并，检查选择基准前的提示，选择二号父对象并核对完整哈希与相对差异。 |
| C 研究工作台 | 将 11 个提交提取为 **Release investigation**。整体拖动，建立 **Release candidates** 分组，固定 HEAD 并隔离。尝试拖动固定对象时位置保持，撤销隔离恢复其余成员。 |
| D 历史比较 | 在工作台比较 HEAD 与另一分叉的 `review/009`。确认界面报告分叉及共同祖先，显示 245 个变化。分别选中 `docs/core/entry-0.txt` 和 `README.md`，建立手动观察关联，再打开后者的精确 Diff。返回三维后关联仍显示。交换方向后时间差符号和增删统计反向。 |
| E 现场恢复 | 为 HEAD 建立 **Release fixture anchor** 并填写备注。保存现场，改变布局，退出并重新启动。自动进入保存的 Temporal River 工作台，11 个对象保持编辑后的位置。清单显示标记，分组菜单显示此前名称，保存记录中核对了备注。 |
| F 播放、扩展与切换 | 在百万提交仓库的 100,000 行窗口中，搜索最早的完整 ID `f4706b3f468f1ad4dc29a1872961d6430481fe4b` 并发起扩展。扩展仍显示 **Locating commit** 时，回到 3D，开启播放、撤销先前的移动并切换 Branch Tree。布局切换期间事件游标继续前进。替换为完整的百万行时间索引时暂停并保留当前事件位置。 |
| G 大型仓库 | 在同一便携实例的 100,000 行窗口移动 HEAD，观察真实父边后撤销。收到 1,000,000 行快照后，定位根提交，框选四个真实提交并提取。拖动这四个成员，关闭工作台后回到百万行仓库视图。独立图形基准记录了完整帧时间和关闭后的资源释放。 |

![实际拖动提交后父边仍连接原父节点](screenshots/phase-3/moved-parent-edge.png)

![框选后在工具栏连续预览展开](screenshots/phase-3/spread-preview.png)

![按目录展开 245 个变化文件的提交](screenshots/phase-3/deep-inspection.png)

![分叉比较、路径与手动观察关联](screenshots/phase-3/spatial-comparison.png)

![重启后恢复研究工作台与观察位置](screenshots/phase-3/restored-workbench.png)

鼠标键盘实录由真实窗口录制，剪去部分等待并对片段提速。图形证据另含十万行局部移动、播放与扩展期间切换布局和百万行工作台。[Phase 3 鼠标键盘实录](https://github.com/Pimeng/RepoVerse/releases/download/v0.4.0-alpha/phase-3-interactions.mp4) · [十万行局部移动](screenshots/phase-3/portable-100000-move.png) · [播放与扩展期间切换布局](screenshots/phase-3/playback-during-expansion.png) · [百万行工作台](screenshots/phase-3/portable-million-workbench.png)

[独立解压后的便携版显示合并提交的第二父基准](screenshots/phase-3/portable-merge-basis.png)

## 实操中修复的问题

| 可复现现象 | 修复与复验 |
| --- | --- |
| 在嵌入式展开对话框拖动滑块时，窗口占满视口高度。 | 滑块移入三维工具栏。复验时能完整看到移动的节点与父边，确认后 Ctrl+Z 能还原一次展开。工作台表单使用有界窗口大小。 |
| 在非原点桌面窗口右击，菜单向右下偏移。 | 嵌入菜单使用父视口坐标。最终便携版在百万行工作台右击，菜单从点击位置打开。 |
| 工作台内相距很远的原布局父边在 Branch Tree 切换后形成长折角。 | 工作台内部按两端渲染真实父边。百万行工作台实测四个成员移动后，边仍连接对应端点。仓库视图沿用基础布局的路径。 |
| 初次便携校验发现 Windows 文件属性仍为 0.3.1。 | 同步导出预设的文件版本和产品版本。重新打包后从独立目录核验 0.4.0.0 及 2D、3D 入口。 |

本次源码初启遇到过原生 OpenGL 调试进程崩溃，使用 ANGLE 后完成调试图形复核。两次最终便携场景均用默认 NVIDIA OpenGL 驱动通过。大规模编辑与密集框选的长帧保留在[性能报告](phase-3-performance.md)中。
