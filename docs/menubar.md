# 菜单栏显示规格

Peek 在 macOS 菜单栏常驻，通过单张 `NSImage` 将 Bento 图形标志与实时指标合并渲染，以规避 SwiftUI `MenuBarExtra` 丢弃多个 `Image` 的限制。模板模式（`isTemplate = true`）自动适配浅色/深色系统菜单栏；彩色圆点模式（`dots`）使用非模板图并在绘制回调内通过动态语义色跟随系统菜单栏外观。

## 1. 持久化设置

| `UserDefaults` 键 | 类型 | 默认值 | 说明 |
|---|---|---|---|
| `app.menuBarMetric` | `String` | `cpu` | 显示指标：`cpu` / `memory` / `network` / `temperature` / `none`；缺失或无效时回退 `cpu`。 |
| `app.menuBarShowIcon` | `Bool` | `true` | 是否显示左侧 15×15 Bento 图形标志；缺失或非布尔值（含旧版数据）时回退 `true`。 |
| `app.menuBarNetworkIndicator` | `String` | `arrows` | 网络速率上下行标识样式：`arrows` / `dots` / `none`；缺失或无效（含旧版数据）时回退 `arrows`。 |

- 上述配置均由 `MenuBarMetricManager.shared` 管理并实时驱动菜单栏刷新，无需重启应用。
- 设置窗口“通用（GENERAL）”卡片的菜单栏区域提供指标切换控件、“显示菜单栏图标”开关；**仅当当前指标为 `network` 时**额外展示三选一分段控件（`箭头` / `圆点` / `无`，英文 `Arrows` / `Dots` / `None`），选中其他指标时自动隐藏以保持界面极简（中英文文案见 `Localizable.xcstrings`）。

## 2. 隐藏图标与兜底保护

- 当 `app.menuBarShowIcon` 为 `false` 且当前指标非 `.none`（CPU / 内存 / 网络 / 温度）时，菜单栏仅绘制指标区域，省略左侧 15×15 Bento 图标及其右侧 4pt 间距（总宽度减少 `19pt`）。
- 隐藏图标开关与网速上下行标识相互独立，任意组合（显示/隐藏图标 × 箭头/圆点/无）均能正确排版。
- **兜底保护**：当指标为 `.none`（仅图标）时，忽略隐藏图标设置，始终渲染 15×15 Bento 图标，避免菜单栏变成空白。设置页在 `.none` 时禁用该开关并显示提示文案。

## 3. 固定宽度零抖动渲染

画布高度统一为 `18pt`。除 `dots` 网络模式外全部输出模板图（`isTemplate = true`）。

- **仅图标（`.none`）**：15×15 Bento 模板图标。
- **单行指标（CPU / 内存 / 温度）**：
  - 使用等宽数字字体（12pt Regular），分别按 `"99%"` / `"99°C"` 计算固定文字宽度。
  - 显示图标时文字起点为 `15 + 4 = 19pt`，隐藏图标时起点为 `0`。
  - 偶发 3 位数（如 `100%`、`100°C`）自动微缩字号（最低 8.5pt）放入同一固定宽度框内，保持零抖动。
- **网络速率（`network`）**：
  - 双行紧凑堆叠：**上行在上、下行在下**，使用 9pt Medium 等宽数字字体，数字按 `rateValueWidth`（`"999K"` 宽度）固定宽度右对齐，保持零抖动。
  - 显示图标时内容起点为 `19pt`，隐藏图标时起点为 `0`。
  - **`arrows`（默认，箭头）**：数字左侧绘制紧凑 `↑` / `↓` 箭头（间距 `1pt`，总宽 `arrowWidth + 1 + rateValueWidth`），输出 `isTemplate = true` 单色模板图。
  - **`dots`（彩色圆点）**：数字左侧绘制两个 `4pt` 直径小圆点（间距 `2.5pt`，总宽 `dotSize + 2.5 + rateValueWidth`），上行使用 `NSColor.systemOrange`、下行使用 `NSColor.systemGreen`。为保留颜色必须设为 `isTemplate = false`，并在 `NSImage(size:flipped:drawingHandler:)` 中使用 `NSColor.labelColor` 绘制数字与 Bento 图标，同时设置 `cacheMode = .never`，确保每次重绘都根据 `NSAppearance.currentDrawing()` 动态适配浅色/深色菜单栏与不同壁纸。
  - **`none`（无标识）**：仅绘制双行速率数字（总宽 `rateValueWidth`），最紧凑，输出 `isTemplate = true` 单色模板图。

## 4. 辅助功能与缓存

- **辅助功能（VoiceOver）**：无论选用哪种网速上下行标识，`MenuBarDisplayValue.accessibilityValue` 均保留完整方向语义，网络指标为 `"↑<up> ↓<down>"`；标签格式为 `Peek <value>`（`.none` 为 `Peek`）。
- **图像缓存**：`MenuBarStatusImage` 的缓存键包含 `(value, showIcon, networkIndicator)`（其中 `showIcon` 为兜底后的有效值，非网络指标将 `networkIndicator` 归一化为 `.none`），确保切换图标开关或网速标识样式时立即生效而不命中旧缓存。上限 128 条。对于 `dots` 模式，缓存的是未锁定像素的动态 `NSImage` 对象（`cacheMode = .never`），既避免重复创建对象，又能保证外观变化时实时重绘。
