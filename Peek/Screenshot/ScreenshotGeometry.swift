import CoreGraphics
import Foundation

/// 截图用到的纯几何和命名逻辑，不依赖 AppKit，方便单元测试。见 `docs/screenshot.md`。
enum ScreenshotGeometry {
    /// 把两个点围成的矩形规范化（宽高非负）。
    static func rect(from a: CGPoint, to b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    /// 把矩形夹到 `bounds` 内（取交集）。完全在外面返回空矩形。
    static func clamp(_ rect: CGRect, to bounds: CGRect) -> CGRect {
        let r = rect.intersection(bounds)
        return r.isNull ? .zero : r
    }

    /// 对齐到物理像素网格：边界按 `scale` 取整，保证像素裁剪不出现半像素。
    static func pixelAligned(_ rect: CGRect, scale: CGFloat) -> CGRect {
        guard scale > 0 else { return rect }
        let minX = (rect.minX * scale).rounded() / scale
        let minY = (rect.minY * scale).rounded() / scale
        let maxX = (rect.maxX * scale).rounded() / scale
        let maxY = (rect.maxY * scale).rounded() / scale
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// 选区（屏幕本地点坐标）对应的像素裁剪矩形，夹在 `pixelSize` 内。
    static func pixelRect(for rect: CGRect, scale: CGFloat, pixelSize: CGSize) -> CGRect {
        let px = CGRect(
            x: (rect.minX * scale).rounded(), y: (rect.minY * scale).rounded(),
            width: (rect.width * scale).rounded(), height: (rect.height * scale).rounded())
        return clamp(px, to: CGRect(origin: .zero, size: pixelSize))
    }

    /// 屏幕本地点 → 全局 CG 坐标（原点在主屏左上角，Y 向下）。`screenOrigin` 是该屏幕的 `CGDisplayBounds` 原点。
    static func globalPoint(local: CGPoint, screenOrigin: CGPoint) -> CGPoint {
        CGPoint(x: local.x + screenOrigin.x, y: local.y + screenOrigin.y)
    }

    /// 全局 CG 矩形 → 屏幕本地矩形。
    static func localRect(global: CGRect, screenOrigin: CGPoint) -> CGRect {
        global.offsetBy(dx: -screenOrigin.x, dy: -screenOrigin.y)
    }

    /// AppKit 屏幕坐标（原点在主屏左下，Y 向上）的矩形 → CG 全局坐标。`primaryHeight` 是主屏高度。
    static func cgRect(fromAppKit rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    /// 选区边框控制点。
    enum Handle: CaseIterable {
        case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left

        func position(in r: CGRect) -> CGPoint {
            switch self {
            case .topLeft: CGPoint(x: r.minX, y: r.minY)
            case .top: CGPoint(x: r.midX, y: r.minY)
            case .topRight: CGPoint(x: r.maxX, y: r.minY)
            case .right: CGPoint(x: r.maxX, y: r.midY)
            case .bottomRight: CGPoint(x: r.maxX, y: r.maxY)
            case .bottom: CGPoint(x: r.midX, y: r.maxY)
            case .bottomLeft: CGPoint(x: r.minX, y: r.maxY)
            case .left: CGPoint(x: r.minX, y: r.midY)
            }
        }
    }

    /// 点在哪个控制点上（容差 `tolerance` 点）。
    static func handle(at point: CGPoint, in rect: CGRect, tolerance: CGFloat = 6) -> Handle? {
        Handle.allCases.first {
            let p = $0.position(in: rect)
            return abs(p.x - point.x) <= tolerance && abs(p.y - point.y) <= tolerance
        }
    }

    /// 拖动控制点后的新选区。拖过对边会翻转，宽高不会为负；不小于 `minSize`。
    static func resize(_ rect: CGRect, handle: Handle, to point: CGPoint, minSize: CGFloat = 8) -> CGRect {
        var left = rect.minX, right = rect.maxX, top = rect.minY, bottom = rect.maxY
        switch handle {
        case .topLeft: left = point.x; top = point.y
        case .top: top = point.y
        case .topRight: right = point.x; top = point.y
        case .right: right = point.x
        case .bottomRight: right = point.x; bottom = point.y
        case .bottom: bottom = point.y
        case .bottomLeft: left = point.x; bottom = point.y
        case .left: left = point.x
        }
        var result = CGRect(x: min(left, right), y: min(top, bottom), width: abs(right - left), height: abs(bottom - top))
        if result.width < minSize { result.size.width = minSize }
        if result.height < minSize { result.size.height = minSize }
        return result
    }

    /// 把 `rect` 平移，使其整体落在 `bounds` 内（尺寸不变；比 `bounds` 大时左上对齐）。
    static func move(_ rect: CGRect, by delta: CGVector, within bounds: CGRect) -> CGRect {
        var r = rect.offsetBy(dx: delta.dx, dy: delta.dy)
        if r.maxX > bounds.maxX { r.origin.x = bounds.maxX - r.width }
        if r.maxY > bounds.maxY { r.origin.y = bounds.maxY - r.height }
        if r.minX < bounds.minX { r.origin.x = bounds.minX }
        if r.minY < bounds.minY { r.origin.y = bounds.minY }
        return r
    }

    /// 工具栏位置：选区下方右对齐；下面放不下放上方；都放不下放选区内底部。始终限制在 `bounds` 内。
    static func toolbarOrigin(selection: CGRect, size: CGSize, in bounds: CGRect, gap: CGFloat = 8) -> CGPoint {
        var y = selection.maxY + gap
        if y + size.height > bounds.maxY {
            y = selection.minY - gap - size.height
            if y < bounds.minY { y = selection.maxY - gap - size.height }
        }
        var x = selection.maxX - size.width
        x = min(max(x, bounds.minX + 4), bounds.maxX - size.width - 4)
        y = min(max(y, bounds.minY + 4), bounds.maxY - size.height - 4)
        return CGPoint(x: x, y: y)
    }

    /// 贴图按钮的直径。
    static let pinButtonDiameter: CGFloat = 28

    /// 贴图按钮位置：默认在选区右上角外侧；右边放不下（离屏幕右边不足 4 点）放选区左上角外侧；
    /// 左边也放不下放选区内右上角。y 始终夹在 `bounds` 内。
    static func pinButtonOrigin(
        selection: CGRect, diameter: CGFloat = pinButtonDiameter, in bounds: CGRect, gap: CGFloat = 8
    ) -> CGPoint {
        var x = selection.maxX + gap
        var y = selection.minY
        if x + diameter > bounds.maxX - 4 {
            x = selection.minX - gap - diameter
            if x < bounds.minX + 4 {
                x = selection.maxX - gap - diameter
                y = selection.minY + gap
            }
        }
        y = min(max(y, bounds.minY), bounds.maxY - diameter)
        return CGPoint(x: x, y: y)
    }

    /// 工具栏下拉菜单位置：默认在按钮正下方左对齐；下方放不下翻到正上方；始终限制在 `bounds` 内。
    static func popoverOrigin(anchor: CGRect, size: CGSize, in bounds: CGRect, gap: CGFloat = 4) -> CGPoint {
        var y = anchor.maxY + gap
        if y + size.height > bounds.maxY - 4 {
            y = anchor.minY - gap - size.height
        }
        let maxX = max(bounds.minX + 4, bounds.maxX - size.width - 4)
        let maxY = max(bounds.minY + 4, bounds.maxY - size.height - 4)
        let x = min(max(anchor.minX, bounds.minX + 4), maxX)
        y = min(max(y, bounds.minY + 4), maxY)
        return CGPoint(x: x, y: y)
    }

    /// 悬停气泡位置：默认在按钮正上方水平居中；上方放不下翻到正下方；始终限制在 `bounds` 内。
    static func tooltipOrigin(anchor: CGRect, size: CGSize, in bounds: CGRect, gap: CGFloat = 6) -> CGPoint {
        var y = anchor.minY - gap - size.height
        if y < bounds.minY + 4 {
            y = anchor.maxY + gap
        }
        let maxX = max(bounds.minX + 4, bounds.maxX - size.width - 4)
        let maxY = max(bounds.minY + 4, bounds.maxY - size.height - 4)
        let x = min(max(anchor.midX - size.width / 2, bounds.minX + 4), maxX)
        y = min(max(y, bounds.minY + 4), maxY)
        return CGPoint(x: x, y: y)
    }

    // MARK: - 文件名

    /// 存储对话框里的默认文件名：`peekshot_20261202_153012.jpg`。
    /// 固定 POSIX 区域和 24 小时制，不随系统语言变化。重名由存储对话框询问是否替换。
    static func fileName(for date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        return "peekshot_\(formatter.string(from: date)).jpg"
    }

    /// 按扩展名决定存成什么格式：.png 存 PNG，其余（.jpg、.jpeg、没写）存 JPG。
    static func saveFormat(for url: URL) -> ScreenshotRenderer.Format {
        url.pathExtension.lowercased() == "png" ? .png : .jpeg
    }
}

/// 一个屏幕上的窗口，用于悬停识别。`bounds` 是全局 CG 坐标。
struct ScreenshotWindowInfo: Equatable {
    var windowID: UInt32
    var ownerPID: Int32
    var bounds: CGRect
    var layer: Int
    var alpha: Double

    /// 过滤规则：layer 为 0、不透明度大于 0、不是 `excludingPID` 的窗口、不小于 20 点。
    static func isCandidate(_ w: ScreenshotWindowInfo, excludingPID: Int32) -> Bool {
        w.layer == 0 && w.alpha > 0 && w.ownerPID != excludingPID
            && w.bounds.width >= 20 && w.bounds.height >= 20
    }

    /// 在从前到后排序的窗口里取鼠标位置命中的第一个。
    static func hit(_ windows: [ScreenshotWindowInfo], at point: CGPoint, excludingPID: Int32) -> ScreenshotWindowInfo? {
        windows.first { isCandidate($0, excludingPID: excludingPID) && $0.bounds.contains(point) }
    }
}
