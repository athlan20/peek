import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// 导出：按底图原始像素把底图和标注重新绘制一遍，和屏幕上看到的一致。
enum ScreenshotRenderer {
    static func render(base: AnnotationBase, annotations: [any Annotation]) -> CGImage? {
        let w = base.image.width, h = base.image.height
        let space = base.image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = AnnotationBase.makeContext(width: w, height: h, space: space) else { return nil }
        // 变成“原点左上、Y 向下、单位为点”的坐标系。
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: base.scale, y: -base.scale)
        let size = base.logicalSize
        drawImageUpright(base.image, in: CGRect(origin: .zero, size: size), ctx: ctx)
        ctx.setAllowsAntialiasing(true)
        ctx.interpolationQuality = .high
        for item in annotations { item.draw(in: ctx, base: base) }
        return ctx.makeImage()
    }

    /// 把图写入通用剪贴板：PNG 加 TIFF，微信、备忘录等都能直接粘贴。
    @MainActor
    static func copyToPasteboard(_ image: CGImage, png: Data, includeTIFF: Bool = true) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.declareTypes(includeTIFF ? [.png, .tiff] : [.png], owner: nil)
        pasteboard.setData(png, forType: .png)
        // TIFF 不压缩，超长图太占内存，调用方可以只写 PNG。
        if includeTIFF, let tiff = NSBitmapImageRep(cgImage: image).tiffRepresentation {
            pasteboard.setData(tiff, forType: .tiff)
        }
    }

    enum Format { case png, jpeg }

    /// JPG 质量：截图里多是文字和细线，压得太狠会糊边。
    static let jpegQuality: CGFloat = 0.92

    /// PNG 数据，写入 DPI = 72 × scale，让预览里的点尺寸等于逻辑尺寸。
    static func pngData(_ image: CGImage, scale: CGFloat) -> Data? {
        encode(image, scale: scale, format: .png)
    }

    static func encode(_ image: CGImage, scale: CGFloat, format: Format) -> Data? {
        let type: UTType = format == .png ? .png : .jpeg
        // JPG 没有透明通道：窗口截图的透明圆角会变黑，先铺一层白底。
        guard let source = format == .jpeg ? flattenedOnWhite(image) : image else { return nil }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { return nil }
        let dpi = 72 * scale
        var props: [CFString: Any] = [
            kCGImagePropertyDPIWidth: dpi,
            kCGImagePropertyDPIHeight: dpi,
        ]
        if format == .jpeg { props[kCGImageDestinationLossyCompressionQuality] = jpegQuality }
        CGImageDestinationAddImage(dest, source, props as CFDictionary)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }

    /// 把带透明的图铺到白底上，输出不带 alpha 的图。
    static func flattenedOnWhite(_ image: CGImage) -> CGImage? {
        let w = image.width, h = image.height
        let space = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        let rect = CGRect(x: 0, y: 0, width: w, height: h)
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(rect)
        ctx.draw(image, in: rect)
        return ctx.makeImage()
    }
}
