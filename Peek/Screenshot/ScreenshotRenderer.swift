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

    /// PNG 数据，写入 DPI = 72 × scale，让预览里的点尺寸等于逻辑尺寸。
    static func pngData(_ image: CGImage, scale: CGFloat) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        let dpi = 72 * scale
        let props: [CFString: Any] = [
            kCGImagePropertyDPIWidth: dpi,
            kCGImagePropertyDPIHeight: dpi,
        ]
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }
}
