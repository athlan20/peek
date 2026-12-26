# 菜单栏显示规格

Peek 在 macOS 菜单栏常驻，通过单张模板 `NSImage` 将 Bento 图形标志与实时指标合并渲染，以规避 SwiftUI `MenuBarExtra` 丢弃多个 `Image` 的限制，并保证自动适配浅色/深色系统菜单栏。

## 1. 持久化设置

| `UserDefaults` 键 | 类型 | 默认值 | 说明 |
|---|---|---|---|
| `app.menuBarMetric` | `String` | `cpu` | 显示指标：`cpu` / `memory` / `network` / `temperature` / `none`；缺失或无效时回退 `cpu`。 |
| `app.menuBarShowIcon` | `Bool` | `true` | 是否显示左侧 15×15 Bento 图形标志；缺失或非布尔值（含旧版数据）时回退 `true`。 |

- 两个配置均由 `MenuBarMetricManager.shared` 管理并实时驱动菜单栏刷新，无需重启应用。
- 设置窗口“通用（GENERAL）”卡片的菜单栏区域同时提供指标切换控件与“显示菜单栏图标”开关（中英文文案见 `Localizable.xcstrings`）。

## 2. 隐藏图标与兜底保护

- 当 `app.menuBarShowIcon` 为 `false` 且当前指标非 `.none`（CPU / 内存 / 网络 / 温度）时，菜单栏仅绘制数字部分，省略左侧 15×15 Bento 图标及其右侧 4pt 间距（总宽度减少 `19pt`）。
- **兜底保护**：当指标为 `.none`（仅图标）时，忽略隐藏图标设置，始终渲染 15×15 Bento 图标，避免菜单栏变成空白。设置页在 `.none` 时禁用该开关并显示提示文案。

## 3. 固定宽度零抖动渲染

画布高度统一为 `18pt`，全部输出模板图（`isTemplate = true`）。

- **仅图标（`.none`）**：15×15 Bento 模板图标。
- **单行指标（CPU / 内存 / 温度）**：
  - 使用等宽数字字体（12pt Regular），分别按 `"99%"` / `"99°C"` 计算固定文字宽度。
  - 显示图标时文字起点为 `15 + 4 = 19pt`，隐藏图标时起点为 `0`。
  - 偶发 3 位数（如 `100%`、`100°C`）自动微缩字号（最低 8.5pt）放入同一固定宽度框内，保持零抖动。
- **网络速率（`network`）**：
  - 双行紧凑堆叠：**上行在上、下行在下**，使用 9pt Medium 等宽数字字体。
  - **不绘制 `↑` / `↓` 箭头图标**，直接按 `rateValueWidth`（`"999K"` 宽度）固定宽度右对齐，节省原箭头与间距宽度并保持零抖动。
  - 显示图标时文字起点为 `19pt`，隐藏图标时起点为 `0`。

## 4. 辅助功能与缓存

- **辅助功能（VoiceOver）**：`MenuBarDisplayValue.accessibilityValue` 继续保留方向语义，网络指标为 `"↑<up> ↓<down>"`；标签格式为 `Peek <value>`（`.none` 为 `Peek`）。
- **图像缓存**：`MenuBarStatusImage` 的缓存键同时包含 `(value, showIcon)`（其中 `showIcon` 为兜底后的有效值），确保切换显示/隐藏图标时立即重绘而不命中旧缓存。上限 128 条。
