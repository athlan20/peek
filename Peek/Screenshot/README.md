# Screenshot

截图模块，见 PEEK-25。行为规格在 `docs/screenshot.md`，改行为先改规格。

文件分工：

- `ScreenshotGeometry.swift`：纯几何、文件名、窗口命中，无 AppKit 依赖，有单元测试。
- `Annotation.swift`：标注协议、六种标注、编辑文档（撤销/重做栈）。
- `ScreenshotRenderer.swift`：按原始像素把底图和标注重绘，导出 PNG。
- `ScreenCapture.swift`：屏幕录制权限、ScreenCaptureKit 抓取、窗口列表。
- `HotKey.swift`：`KeyCombo` 和 Carbon 全局快捷键。
- `FeatureModules.swift`：功能模块开关（启用/停用两个入口）。
- `ScreenshotModule.swift`：截图模块入口、菜单项、权限引导。
- `ScreenshotSession.swift`：一次截图会话的状态机。
- `ScreenshotOverlay.swift`：遮罩窗口、遮罩视图、文字输入。
- `ScreenshotToolbar.swift`：选区旁的 SwiftUI 工具栏。
