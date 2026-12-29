import AppKit
import CoreGraphics
import CoreImage
import Foundation

/// 标注可选颜色。固定色，不随皮肤变化。
enum AnnotationColor: String, CaseIterable, Identifiable {
    case red, green, white, black

    var id: String { rawValue }

    var rgb: (r: CGFloat, g: CGFloat, b: CGFloat) {
        switch self {
        case .red: (1.00, 0.231, 0.188)
        case .green: (0.204, 0.780, 0.349)
        case .white: (1, 1, 1)
        case .black: (0.07, 0.07, 0.07)
        }
    }

    var cgColor: CGColor { CGColor(srgbRed: rgb.r, green: rgb.g, blue: rgb.b, alpha: 1) }
    var nsColor: NSColor { NSColor(srgbRed: rgb.r, green: rgb.g, blue: rgb.b, alpha: 1) }

    /// 画在这个颜色底上的文字该用什么颜色（序号数字）。
    var contrastCGColor: CGColor {
        switch self {
        case .white: CGColor(srgbRed: 0.07, green: 0.07, blue: 0.07, alpha: 1)
        default: CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        }
    }
}

/// 马赛克效果模式：像素块或高斯模糊。
enum MosaicMode: String, CaseIterable, Identifiable {
    case pixelate
    case blur

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .pixelate: "squareshape.split.3x3"
        case .blur: "drop.halffull"
        }
    }
}

/// 粗细档位，0 细、1 中、2 粗。各工具把档位映射成自己的具体尺寸（见 `docs/screenshot.md` 第 7 节）。
struct AnnotationStyle: Equatable {
    var color: AnnotationColor = .red
    var level: Int = 1
    var mosaicMode: MosaicMode = .pixelate

    var clampedLevel: Int { min(max(level, 0), 2) }
    var lineWidth: CGFloat { [2, 4, 6][clampedLevel] }
    var fontSize: CGFloat { [14, 20, 28][clampedLevel] }
    var badgeDiameter: CGFloat { [20, 28, 38][clampedLevel] }
    var mosaicBlock: CGFloat { [8, 14, 22][clampedLevel] }
    var blurRadius: CGFloat { [6, 12, 20][clampedLevel] }
}

/// 绘制标注用的底图。`scale` 是像素和逻辑点的比。马赛克用的像素化/高斯模糊图按参数缓存。
final class AnnotationBase {
    let image: CGImage
    let scale: CGFloat
    private var pixelated: [Int: CGImage] = [:]
    private var blurred: [Int: CGImage] = [:]
    private lazy var ciContext = CIContext(options: [.useSoftwareRenderer: false])

    init(image: CGImage, scale: CGFloat) {
        self.image = image
        self.scale = max(scale, 1)
    }

    var logicalSize: CGSize { CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale) }

    /// 把底图缩到 `block` 个逻辑点一个像素，再由绘制时用最近邻放大，得到马赛克。
    func pixelatedImage(block: CGFloat) -> CGImage? {
        let key = Int(block.rounded())
        if let cached = pixelated[key] { return cached }
        let size = logicalSize
        let sw = max(1, Int((size.width / block).rounded(.up)))
        let sh = max(1, Int((size.height / block).rounded(.up)))
        let space = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = Self.makeContext(width: sw, height: sh, space: space) else { return nil }
        ctx.interpolationQuality = .medium
        // 位图上下文原点在左下，底图贴左下角，上方多出来的部分在绘制时被裁掉。
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: size.width / block, height: size.height / block))
        guard let result = ctx.makeImage() else { return nil }
        pixelated[key] = result
        return result
    }

    /// 对底图做高斯模糊，`radius` 为逻辑点半径。先做边缘延展再裁回原尺寸，避免边缘发黑。
    func blurredImage(radius: CGFloat) -> CGImage? {
        let key = Int(radius.rounded())
        if let cached = blurred[key] { return cached }
        let ciImage = CIImage(cgImage: image)
        guard let filter = CIFilter(name: "CIGaussianBlur") else { return nil }
        filter.setValue(ciImage.clampedToExtent(), forKey: kCIInputImageKey)
        filter.setValue(radius * scale, forKey: kCIInputRadiusKey)
        guard let output = filter.outputImage?.cropped(to: ciImage.extent),
              let result = ciContext.createCGImage(output, from: ciImage.extent)
        else { return nil }
        blurred[key] = result
        return result
    }

    static func makeContext(width: Int, height: Int, space: CGColorSpace) -> CGContext? {
        let info = CGImageAlphaInfo.premultipliedLast.rawValue
        return CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: info)
            ?? CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info)
    }
}

/// 在“原点左上、Y 向下”的上下文里把图画成正向。
func drawImageUpright(_ image: CGImage, in rect: CGRect, ctx: CGContext) {
    ctx.saveGState()
    ctx.translateBy(x: rect.minX, y: rect.maxY)
    ctx.scaleBy(x: 1, y: -1)
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: rect.width, height: rect.height))
    ctx.restoreGState()
}

/// 所有标注的统一接口：绘制、命中测试、整体移动。标注是值类型，坐标是选区本地坐标（点，原点左上）。
protocol Annotation {
    var id: UUID { get }
    var style: AnnotationStyle { get }
    /// 包围盒，用于选中框。
    var bounds: CGRect { get }
    /// 绘制到“原点左上、Y 向下”的上下文。
    func draw(in ctx: CGContext, base: AnnotationBase)
    func hitTest(_ point: CGPoint, tolerance: CGFloat) -> Bool
    func translated(by delta: CGVector) -> any Annotation
    func restyled(_ style: AnnotationStyle) -> any Annotation
}

// MARK: - 距离工具

enum AnnotationMath {
    static func distance(from p: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let len2 = dx * dx + dy * dy
        guard len2 > 0 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = min(max(((p.x - a.x) * dx + (p.y - a.y) * dy) / len2, 0), 1)
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }

    static func distance(from p: CGPoint, toRectBorder r: CGRect) -> CGFloat {
        let dx = max(r.minX - p.x, 0, p.x - r.maxX)
        let dy = max(r.minY - p.y, 0, p.y - r.maxY)
        if dx > 0 || dy > 0 { return hypot(dx, dy) }
        return min(p.x - r.minX, r.maxX - p.x, p.y - r.minY, r.maxY - p.y)
    }
}

// MARK: - 矩形

struct RectAnnotation: Annotation {
    var id = UUID()
    var style: AnnotationStyle
    var rect: CGRect

    var bounds: CGRect { rect.insetBy(dx: -style.lineWidth / 2, dy: -style.lineWidth / 2) }

    func draw(in ctx: CGContext, base: AnnotationBase) {
        ctx.saveGState()
        ctx.setStrokeColor(style.color.cgColor)
        ctx.setLineWidth(style.lineWidth)
        ctx.setLineJoin(.miter)
        ctx.stroke(rect)
        ctx.restoreGState()
    }

    func hitTest(_ point: CGPoint, tolerance: CGFloat) -> Bool {
        AnnotationMath.distance(from: point, toRectBorder: rect) <= max(tolerance, style.lineWidth / 2 + 3)
    }

    func translated(by d: CGVector) -> any Annotation {
        var c = self; c.rect = rect.offsetBy(dx: d.dx, dy: d.dy); return c
    }

    func restyled(_ s: AnnotationStyle) -> any Annotation { var c = self; c.style = s; return c }
}

// MARK: - 箭头

struct ArrowAnnotation: Annotation {
    var id = UUID()
    var style: AnnotationStyle
    var start: CGPoint
    var end: CGPoint

    var headLength: CGFloat { max(10, style.lineWidth * 4) }

    var bounds: CGRect {
        CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(start.x - end.x), height: abs(start.y - end.y))
            .insetBy(dx: -headLength / 2, dy: -headLength / 2)
    }

    func draw(in ctx: CGContext, base: AnnotationBase) {
        let dx = end.x - start.x, dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length > 0.5 else { return }
        let ux = dx / length, uy = dy / length
        let head = min(headLength, length)
        let shaftEnd = CGPoint(x: end.x - ux * head * 0.8, y: end.y - uy * head * 0.8)
        ctx.saveGState()
        ctx.setStrokeColor(style.color.cgColor)
        ctx.setFillColor(style.color.cgColor)
        ctx.setLineWidth(style.lineWidth)
        ctx.setLineCap(.round)
        ctx.move(to: start)
        ctx.addLine(to: shaftEnd)
        ctx.strokePath()
        let half = head * 0.4
        let nx = -uy, ny = ux
        ctx.move(to: end)
        ctx.addLine(to: CGPoint(x: end.x - ux * head + nx * half, y: end.y - uy * head + ny * half))
        ctx.addLine(to: CGPoint(x: end.x - ux * head - nx * half, y: end.y - uy * head - ny * half))
        ctx.closePath()
        ctx.fillPath()
        ctx.restoreGState()
    }

    func hitTest(_ point: CGPoint, tolerance: CGFloat) -> Bool {
        AnnotationMath.distance(from: point, toSegment: start, end) <= max(tolerance, style.lineWidth / 2 + 3)
    }

    func translated(by d: CGVector) -> any Annotation {
        var c = self
        c.start = CGPoint(x: start.x + d.dx, y: start.y + d.dy)
        c.end = CGPoint(x: end.x + d.dx, y: end.y + d.dy)
        return c
    }

    func restyled(_ s: AnnotationStyle) -> any Annotation { var c = self; c.style = s; return c }
}

// MARK: - 画笔

struct PenAnnotation: Annotation {
    var id = UUID()
    var style: AnnotationStyle
    var points: [CGPoint]

    var bounds: CGRect {
        guard let first = points.first else { return .zero }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for p in points {
            minX = min(minX, p.x); maxX = max(maxX, p.x)
            minY = min(minY, p.y); maxY = max(maxY, p.y)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
            .insetBy(dx: -style.lineWidth / 2, dy: -style.lineWidth / 2)
    }

    func draw(in ctx: CGContext, base: AnnotationBase) {
        guard let first = points.first else { return }
        ctx.saveGState()
        ctx.setStrokeColor(style.color.cgColor)
        ctx.setFillColor(style.color.cgColor)
        ctx.setLineWidth(style.lineWidth)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        if points.count == 1 {
            let r = style.lineWidth / 2
            ctx.fillEllipse(in: CGRect(x: first.x - r, y: first.y - r, width: r * 2, height: r * 2))
        } else {
            ctx.move(to: first)
            for p in points.dropFirst() { ctx.addLine(to: p) }
            ctx.strokePath()
        }
        ctx.restoreGState()
    }

    func hitTest(_ point: CGPoint, tolerance: CGFloat) -> Bool {
        let tol = max(tolerance, style.lineWidth / 2 + 3)
        if points.count == 1 { return hypot(point.x - points[0].x, point.y - points[0].y) <= tol }
        for i in 1..<max(points.count, 1) where AnnotationMath.distance(from: point, toSegment: points[i - 1], points[i]) <= tol {
            return true
        }
        return false
    }

    func translated(by d: CGVector) -> any Annotation {
        var c = self
        c.points = points.map { CGPoint(x: $0.x + d.dx, y: $0.y + d.dy) }
        return c
    }

    func restyled(_ s: AnnotationStyle) -> any Annotation { var c = self; c.style = s; return c }
}

// MARK: - 文字

struct TextAnnotation: Annotation {
    var id = UUID()
    var style: AnnotationStyle
    /// 文字左上角。
    var origin: CGPoint
    var text: String

    static let drawingOptions: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]

    static func font(for fontSize: CGFloat) -> NSFont {
        NSFont.systemFont(ofSize: fontSize, weight: .semibold)
    }

    static func lineHeight(for fontSize: CGFloat) -> CGFloat {
        NSLayoutManager().defaultLineHeight(for: font(for: fontSize))
    }

    /// 固定行高以确保中英文混排时 `NSTextView` 与 `NSString.draw` 的行高、基线完全一致。
    static func paragraphStyle(for fontSize: CGFloat) -> NSParagraphStyle {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .left
        let lh = lineHeight(for: fontSize)
        paragraph.minimumLineHeight = lh
        paragraph.maximumLineHeight = lh
        return paragraph
    }

    static func textAttributes(fontSize: CGFloat, color: NSColor) -> [NSAttributedString.Key: Any] {
        [
            .font: font(for: fontSize),
            .paragraphStyle: paragraphStyle(for: fontSize),
            .foregroundColor: color,
        ]
    }

    static func measureSize(of text: String, fontSize: CGFloat) -> CGSize {
        let attrs = textAttributes(fontSize: fontSize, color: .white)
        let maxSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        let rect = (text as NSString).boundingRect(with: maxSize, options: drawingOptions, attributes: attrs)
        // 尾随换行（如 "\r" 或极端情况）确保高度不少于按换行数计算的理论行高。
        let newlineCount = text.reduce(into: 0) { count, ch in
            if ch.isNewline { count += 1 }
        }
        let minHeight = CGFloat(newlineCount + 1) * lineHeight(for: fontSize)
        return CGSize(width: ceil(rect.width), height: ceil(max(rect.height, minHeight)))
    }

    private var attributes: [NSAttributedString.Key: Any] {
        Self.textAttributes(fontSize: style.fontSize, color: style.color.nsColor)
    }

    var bounds: CGRect {
        let size = Self.measureSize(of: text, fontSize: style.fontSize)
        return CGRect(origin: origin, size: size)
    }

    func draw(in ctx: CGContext, base: AnnotationBase) {
        ctx.saveGState()
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        (text as NSString).draw(with: bounds, options: Self.drawingOptions, attributes: attributes)
        NSGraphicsContext.current = previous
        ctx.restoreGState()
    }

    func hitTest(_ point: CGPoint, tolerance: CGFloat) -> Bool {
        bounds.insetBy(dx: -tolerance / 2, dy: -tolerance / 2).contains(point)
    }

    func translated(by d: CGVector) -> any Annotation {
        var c = self; c.origin = CGPoint(x: origin.x + d.dx, y: origin.y + d.dy); return c
    }

    func restyled(_ s: AnnotationStyle) -> any Annotation { var c = self; c.style = s; return c }
}

// MARK: - 马赛克

struct MosaicAnnotation: Annotation {
    var id = UUID()
    var style: AnnotationStyle
    var rect: CGRect

    var bounds: CGRect { rect }

    func draw(in ctx: CGContext, base: AnnotationBase) {
        let size = base.logicalSize
        switch style.mosaicMode {
        case .pixelate:
            let block = style.mosaicBlock
            guard let small = base.pixelatedImage(block: block) else { return }
            ctx.saveGState()
            ctx.clip(to: rect)
            ctx.interpolationQuality = .none
            // 像素化图贴底图左下角，所以在 Y 向下的坐标里它的顶边会在 `size.height - 高` 处。
            let h = CGFloat(small.height) * block
            let w = CGFloat(small.width) * block
            drawImageUpright(small, in: CGRect(x: 0, y: size.height - h, width: w, height: h), ctx: ctx)
            ctx.restoreGState()
        case .blur:
            guard let blurred = base.blurredImage(radius: style.blurRadius) else { return }
            ctx.saveGState()
            ctx.clip(to: rect)
            ctx.interpolationQuality = .high
            drawImageUpright(blurred, in: CGRect(origin: .zero, size: size), ctx: ctx)
            ctx.restoreGState()
        }
    }

    func hitTest(_ point: CGPoint, tolerance: CGFloat) -> Bool {
        rect.insetBy(dx: -tolerance / 2, dy: -tolerance / 2).contains(point)
    }

    func translated(by d: CGVector) -> any Annotation {
        var c = self; c.rect = rect.offsetBy(dx: d.dx, dy: d.dy); return c
    }

    func restyled(_ s: AnnotationStyle) -> any Annotation {
        // 马赛克只有块大小受档位影响，颜色无意义。
        var c = self; c.style = s; return c
    }
}

// MARK: - 序号

struct NumberAnnotation: Annotation {
    var id = UUID()
    var style: AnnotationStyle
    var center: CGPoint
    var number: Int

    var bounds: CGRect {
        let d = style.badgeDiameter
        return CGRect(x: center.x - d / 2, y: center.y - d / 2, width: d, height: d)
    }

    func draw(in ctx: CGContext, base: AnnotationBase) {
        ctx.saveGState()
        ctx.setFillColor(style.color.cgColor)
        ctx.fillEllipse(in: bounds)
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        let digits = String(number)
        let fontSize = style.badgeDiameter * (digits.count > 2 ? 0.4 : digits.count > 1 ? 0.5 : 0.58)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .bold),
            .foregroundColor: NSColor(cgColor: style.color.contrastCGColor) ?? NSColor.white,
        ]
        let size = (digits as NSString).size(withAttributes: attrs)
        (digits as NSString).draw(
            at: CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2), withAttributes: attrs)
        NSGraphicsContext.current = previous
        ctx.restoreGState()
    }

    func hitTest(_ point: CGPoint, tolerance: CGFloat) -> Bool {
        hypot(point.x - center.x, point.y - center.y) <= style.badgeDiameter / 2 + tolerance / 2
    }

    func translated(by d: CGVector) -> any Annotation {
        var c = self; c.center = CGPoint(x: center.x + d.dx, y: center.y + d.dy); return c
    }

    func restyled(_ s: AnnotationStyle) -> any Annotation { var c = self; c.style = s; return c }
}

// MARK: - 编辑文档（标注数组 + 撤销/重做栈）

struct AnnotationDocument {
    private(set) var items: [any Annotation] = []
    private var undoStack: [[any Annotation]] = []
    private var redoStack: [[any Annotation]] = []

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    /// 提交一次修改：压入撤销栈，清空重做栈。
    mutating func commit(_ newItems: [any Annotation]) {
        undoStack.append(items)
        redoStack.removeAll()
        items = newItems
    }

    mutating func add(_ item: any Annotation) { commit(items + [item]) }

    mutating func replace(id: UUID, with item: any Annotation) {
        commit(items.map { $0.id == id ? item : $0 })
    }

    mutating func remove(id: UUID) { commit(items.filter { $0.id != id }) }

    @discardableResult
    mutating func undo() -> Bool {
        guard let previous = undoStack.popLast() else { return false }
        redoStack.append(items)
        items = previous
        return true
    }

    @discardableResult
    mutating func redo() -> Bool {
        guard let next = redoStack.popLast() else { return false }
        undoStack.append(items)
        items = next
        return true
    }

    /// 最上层（最后画的）命中的标注。
    func topmostHit(at point: CGPoint, tolerance: CGFloat = 6) -> (any Annotation)? {
        items.last { $0.hitTest(point, tolerance: tolerance) }
    }

    /// 下一个序号 = 现有最大序号 + 1。
    var nextNumber: Int {
        (items.compactMap { ($0 as? NumberAnnotation)?.number }.max() ?? 0) + 1
    }
}
