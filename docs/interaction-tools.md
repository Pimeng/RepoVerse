# 三维交互工具

`Ctrl+6` 打开 3D Explorer。空间工具栏显示当前工具、选择数量、隔离状态和活动工作台。切换工具使用下拉框或 `1`–`4`。滚轮围绕指针缩放，中键拖动平移。相机捕获鼠标期间使用飞行控制，按 `Esc` 释放后可切换到空间编辑。

| 工具 | 快捷键 | 左键 |
| --- | --- | --- |
| Navigate | `1` | 单击选择，双击聚焦。拖动旋转，按住 `Shift` 拖动平移 |
| Select | `2` | 单击选择，拖动框选。无修饰键单击空白处会清空选择 |
| Move | `3` | 从一个提交开始拖动。拖动已选提交时会移动选择集中的可见、未固定节点 |
| Inspect | `4` | 点选提交并打开其局部信息 |

## 选中对象

- 单击提交替换选择。`Ctrl` 或 Command 单击切换该对象的选中状态。Select 工具也接受 `Shift` 单击切换。`Alt` 单击可循环选择重叠候选。
- Select 中的普通框选替换选择。`Shift` 框选追加，`Ctrl` 或 Command 框选逐项切换，`Ctrl+Shift` 框选移除。框选只收录可见细节及编辑批次中落入矩形的前景提交，遮挡、隐藏和时间游标之后的提交会被排除。
- 远景聚合标记表示空间范围。单击可移近并展开，环绕模式下右键可以显式聚焦该聚合。展开后可逐项选中真实提交。
- **Arrange** 可按当前提交的祖先、后代、引用可达历史或 UTC 日期范围选择。先选出相关路径，再用 **Isolate selected** 保留选中提交及其真实父边。**Invert visible selection** 使用当前可见前景提交的范围。

## 移动和整理

在 **Move** 工具使用 **Screen** 沿观察平面拖动。下拉框也可约束到 `X`、`Y`、`Z` 或 `XY`、`XZ`、`YZ`。`Shift` 按住时使用五分之一的移动量。相关父边实时跟随，松手提交一次编辑，`Esc` 取消当前拖动。

通过 **Arrange → Spread or contract** 显示连续预览滑块。拖动后选 **Apply** 提交，选 `×` 或按 `Esc` 取消。**Pin selected** 让选中对象在移动和展开时保持原位。**Restore selected positions** 与 **Restore layout positions** 分别恢复选择和当前布局的位置偏移。

**Arrange** 可把未选中对象淡化到背景，也可隐藏选中对象及工作组。工具栏提示当前隔离状态。用 **Restore visibility** 恢复隔离和隐藏组。用 **Group selected** 为选择集命名并着色，再从 **Manage groups** 选中、展开、隐藏或解散。组成员可以随选择整体移动。

`Ctrl+Z` 撤销工作区编辑，`Ctrl+Shift+Z` 或 `Ctrl+Y` 重做。文本字段接收自身的编辑快捷键。`Alt+Left` 与 `Alt+Right` 用于沿探索历史返回和前进。

## 逐层检查提交

用 **Inspect** 点选一个提交，或点击 `◇` 查看当前提交。**Metadata** 与 **Related commits** 分别显示作者、提交者、引用、父提交和子提交。**Changes** 显示可展开的目录树，**Change map** 提供同一数据的局部空间视图。多父提交先选择父提交，可在字段中查看完整基准 ID。

变化条目使用 `A`、`M`、`D`、`R`、`T` 区分新增、修改、删除、重命名及类型变化，`◇` 表示二进制。展开目录后按需加载首批文件，可用 **Load more** 读取后续页。选中文件后用 **Browse files** 查看历史内容，用 **Open diff** 打开精确差异。变化菜单可固定选中的文件路径、隐藏无关条目或把变化结构加入工作台。

## 比较与保存研究

选中两个提交后，从 **Workbench** 打开 **Compare two selected commits**。也可右键指定比较源，再右键另一个提交发起比较。比较面板显示时间差、Git 拓扑关系和版本变化。用 **Swap** 交换方向，可筛选目录、分页浏览、选中文件并打开同一个 Diff Viewer。

高亮说明区分字节完全一致的路径、Git 检测到的重命名和 **Link selected paths** 建立的手动观察关系。手动关系在当前比较中使用。

用 **Workbench → Extract selection to new workspace** 创建研究工作台。**Marker and notes** 为当前提交记录标题及备注，**Save exploration** 保存当前仓库的研究状态。**Workspace objects and markers** 可显示标记、变化对象和待定位提交。窗口会区分当前图中已有的对象、当前图形窗口之外的本地对象和 Git 无法读取的对象。[工作区操作与恢复](spatial-workspace.md)
