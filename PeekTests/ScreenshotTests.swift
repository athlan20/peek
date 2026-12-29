import UniformTypeIdentifiers
import ImageIO
import XCTest
@testable import Peek

/// 截图模块的纯逻辑：几何换算、文件名、窗口命中、标注撤销栈、导出渲染、设置兼容。
final class ScreenshotTests: XCTestCase {
    // MARK: - 文件名

    func testFileNameFormat() {
        var c = DateComponents()
        c.year = 2026; c.month = 12; c.day = 2; c.hour = 15; c.minute = 30; c.second = 12
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        let date = cal.date(from: c)!
        XCTAssertEqual(
            ScreenshotGeometry.fileName(for: date, timeZone: cal.timeZone), "peekshot_20261202_153012.jpg")
    }

    func testSaveFormatFollowsExtension() {
        XCTAssertEqual(ScreenshotGeometry.saveFormat(for: URL(fileURLWithPath: "/tmp/a.jpg")), .jpeg)
        XCTAssertEqual(ScreenshotGeometry.saveFormat(for: URL(fileURLWithPath: "/tmp/a.JPEG")), .jpeg)
        XCTAssertEqual(ScreenshotGeometry.saveFormat(for: URL(fileURLWithPath: "/tmp/a.PNG")), .png)
        XCTAssertEqual(ScreenshotGeometry.saveFormat(for: URL(fileURLWithPath: "/tmp/a")), .jpeg)
    }

    func testJPEGFlattensTransparencyOnWhite() throws {
        // 2×2 全透明图：存成 JPG 后应是白色，不是黑色。
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = try XCTUnwrap(CGContext(
            data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let transparent = try XCTUnwrap(ctx.makeImage())
        let data = try XCTUnwrap(ScreenshotRenderer.encode(transparent, scale: 2, format: .jpeg))
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        XCTAssertEqual(CGImageSourceGetType(source) as String?, UTType.jpeg.identifier)
        let decoded = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let out = try XCTUnwrap(CGContext(
            data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        out.draw(decoded, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let px = try XCTUnwrap(out.data).assumingMemoryBound(to: UInt8.self)
        XCTAssertGreaterThan(px[0], 240)
        XCTAssertGreaterThan(px[1], 240)
        XCTAssertGreaterThan(px[2], 240)
    }

    // MARK: - 坐标

    func testRectFromPointsNormalizes() {
        let r = ScreenshotGeometry.rect(from: CGPoint(x: 50, y: 40), to: CGPoint(x: 10, y: 90))
        XCTAssertEqual(r, CGRect(x: 10, y: 40, width: 40, height: 50))
    }

    func testPixelAlignedOnRetina() {
        let r = ScreenshotGeometry.pixelAligned(CGRect(x: 10.2, y: 5.7, width: 20.3, height: 10.1), scale: 2)
        XCTAssertEqual(r.minX, 10.0, accuracy: 1e-9)
        XCTAssertEqual(r.minY, 5.5, accuracy: 1e-9)
        XCTAssertEqual(r.maxX, 30.5, accuracy: 1e-9)
        XCTAssertEqual(r.maxY, 16.0, accuracy: 1e-9)
    }

    func testPixelRectUsesScaleAndClamps() {
        let px = ScreenshotGeometry.pixelRect(
            for: CGRect(x: 10, y: 20, width: 100, height: 50), scale: 2, pixelSize: CGSize(width: 150, height: 200))
        XCTAssertEqual(px, CGRect(x: 20, y: 40, width: 130, height: 100))
    }

    func testSecondaryDisplayOriginConversion() {
        // 副屏在主屏左侧，原点是负数。
        let origin = CGPoint(x: -1920, y: 100)
        let global = ScreenshotGeometry.globalPoint(local: CGPoint(x: 30, y: 40), screenOrigin: origin)
        XCTAssertEqual(global, CGPoint(x: -1890, y: 140))
        let local = ScreenshotGeometry.localRect(
            global: CGRect(x: -1900, y: 120, width: 200, height: 100), screenOrigin: origin)
        XCTAssertEqual(local, CGRect(x: 20, y: 20, width: 200, height: 100))
    }

    func testAppKitToCGFlip() {
        // 主屏高 1000，AppKit 里底边 y=0 的 200 高窗口，在 CG 里顶边是 800。
        let cg = ScreenshotGeometry.cgRect(fromAppKit: CGRect(x: 5, y: 0, width: 100, height: 200), primaryHeight: 1000)
        XCTAssertEqual(cg, CGRect(x: 5, y: 800, width: 100, height: 200))
    }

    // MARK: - 选区操作

    func testResizeFlipsAcrossOppositeEdge() {
        let r = ScreenshotGeometry.resize(
            CGRect(x: 100, y: 100, width: 50, height: 50), handle: .right, to: CGPoint(x: 60, y: 120))
        XCTAssertEqual(r.minX, 60)
        XCTAssertEqual(r.maxX, 100)
        XCTAssertEqual(r.height, 50)
    }

    func testResizeKeepsMinimumSize() {
        let r = ScreenshotGeometry.resize(
            CGRect(x: 100, y: 100, width: 50, height: 50), handle: .bottomRight, to: CGPoint(x: 101, y: 101))
        XCTAssertGreaterThanOrEqual(r.width, 8)
        XCTAssertGreaterThanOrEqual(r.height, 8)
    }

    func testMoveStaysInsideBounds() {
        let bounds = CGRect(x: 0, y: 0, width: 200, height: 100)
        let r = ScreenshotGeometry.move(
            CGRect(x: 150, y: 80, width: 40, height: 40), by: CGVector(dx: 100, dy: 100), within: bounds)
        XCTAssertEqual(r, CGRect(x: 160, y: 60, width: 40, height: 40))
    }

    func testHandleHitTest() {
        let rect = CGRect(x: 10, y: 10, width: 100, height: 60)
        XCTAssertEqual(ScreenshotGeometry.handle(at: CGPoint(x: 11, y: 9), in: rect), .topLeft)
        XCTAssertEqual(ScreenshotGeometry.handle(at: CGPoint(x: 110, y: 40), in: rect), .right)
        XCTAssertNil(ScreenshotGeometry.handle(at: CGPoint(x: 60, y: 40), in: rect))
    }

    func testToolbarPlacement() {
        let bounds = CGRect(x: 0, y: 0, width: 1000, height: 600)
        let size = CGSize(width: 400, height: 36)
        // 下方放得下：在选区下面右对齐。
        var o = ScreenshotGeometry.toolbarOrigin(selection: CGRect(x: 500, y: 100, width: 300, height: 200), size: size, in: bounds)
        XCTAssertEqual(o.y, 308)
        XCTAssertEqual(o.x, 400)
        // 下方放不下：放上方。
        o = ScreenshotGeometry.toolbarOrigin(selection: CGRect(x: 500, y: 300, width: 300, height: 290), size: size, in: bounds)
        XCTAssertEqual(o.y, 300 - 8 - 36)
        // 全屏：放选区内底部，并在屏幕内。
        o = ScreenshotGeometry.toolbarOrigin(selection: bounds, size: size, in: bounds)
        XCTAssertLessThanOrEqual(o.y + size.height, bounds.maxY)
        XCTAssertGreaterThanOrEqual(o.x, 0)
    }

    func testPinButtonPlacement() {
        let bounds = CGRect(x: 0, y: 0, width: 1000, height: 600)
        let d = ScreenshotGeometry.pinButtonDiameter
        // 默认：选区右上角外侧。
        var o = ScreenshotGeometry.pinButtonOrigin(selection: CGRect(x: 100, y: 100, width: 300, height: 200), in: bounds)
        XCTAssertEqual(o, CGPoint(x: 408, y: 100))
        // 右边放不下：选区左上角外侧。
        o = ScreenshotGeometry.pinButtonOrigin(selection: CGRect(x: 500, y: 100, width: 480, height: 200), in: bounds)
        XCTAssertEqual(o, CGPoint(x: 500 - 8 - d, y: 100))
        // 右边刚好离屏幕右边 4 点：仍放得下。
        o = ScreenshotGeometry.pinButtonOrigin(selection: CGRect(x: 100, y: 100, width: 1000 - 4 - d - 8 - 100, height: 200), in: bounds)
        XCTAssertEqual(o.x, 1000 - 4 - d)
        // 左右都放不下（全屏）：选区内右上角。
        o = ScreenshotGeometry.pinButtonOrigin(selection: bounds, in: bounds)
        XCTAssertEqual(o, CGPoint(x: 1000 - 8 - d, y: 8))
        // y 夹在屏幕内。
        o = ScreenshotGeometry.pinButtonOrigin(selection: CGRect(x: 100, y: -20, width: 300, height: 200), in: bounds)
        XCTAssertEqual(o.y, 0)
    }

    func testPopoverAndTooltipPlacement() {
        let bounds = CGRect(x: 0, y: 0, width: 1000, height: 600)
        // 下拉菜单默认在按钮下方左对齐；下方放不下翻到上方。
        let menuSize = CGSize(width: 148, height: 64)
        let normalMenu = ScreenshotGeometry.popoverOrigin(
            anchor: CGRect(x: 200, y: 100, width: 36, height: 36), size: menuSize, in: bounds)
        XCTAssertEqual(normalMenu, CGPoint(x: 200, y: 140))
        let flippedMenu = ScreenshotGeometry.popoverOrigin(
            anchor: CGRect(x: 200, y: 550, width: 36, height: 36), size: menuSize, in: bounds)
        XCTAssertEqual(flippedMenu, CGPoint(x: 200, y: 550 - 4 - 64))

        // Tooltip 默认在按钮正上方水平居中；上方放不下翻到正下方；靠左/靠右时夹在边界内。
        let tipSize = CGSize(width: 100, height: 24)
        let normalTip = ScreenshotGeometry.tooltipOrigin(
            anchor: CGRect(x: 200, y: 100, width: 26, height: 36), size: tipSize, in: bounds)
        XCTAssertEqual(normalTip, CGPoint(x: 163, y: 70))
        let flippedTip = ScreenshotGeometry.tooltipOrigin(
            anchor: CGRect(x: 200, y: 10, width: 26, height: 36), size: tipSize, in: bounds)
        XCTAssertEqual(flippedTip, CGPoint(x: 163, y: 52))
        let clampedLeftTip = ScreenshotGeometry.tooltipOrigin(
            anchor: CGRect(x: 2, y: 100, width: 26, height: 36), size: tipSize, in: bounds)
        XCTAssertEqual(clampedLeftTip.x, 4)
    }

    // MARK: - 窗口命中

    func testWindowHitPicksFrontmostAndFilters() {
        let me: Int32 = 100
        let windows = [
            ScreenshotWindowInfo(windowID: 1, ownerPID: me, bounds: CGRect(x: 0, y: 0, width: 500, height: 500), layer: 0, alpha: 1),
            ScreenshotWindowInfo(windowID: 2, ownerPID: 7, bounds: CGRect(x: 0, y: 0, width: 500, height: 30), layer: 25, alpha: 1),
            ScreenshotWindowInfo(windowID: 3, ownerPID: 7, bounds: CGRect(x: 0, y: 0, width: 500, height: 500), layer: 0, alpha: 0),
            ScreenshotWindowInfo(windowID: 4, ownerPID: 8, bounds: CGRect(x: 50, y: 50, width: 300, height: 300), layer: 0, alpha: 1),
            ScreenshotWindowInfo(windowID: 5, ownerPID: 9, bounds: CGRect(x: 0, y: 0, width: 600, height: 600), layer: 0, alpha: 1),
        ]
        XCTAssertEqual(ScreenshotWindowInfo.hit(windows, at: CGPoint(x: 100, y: 100), excludingPID: me)?.windowID, 4)
        XCTAssertEqual(ScreenshotWindowInfo.hit(windows, at: CGPoint(x: 10, y: 10), excludingPID: me)?.windowID, 5)
        XCTAssertNil(ScreenshotWindowInfo.hit(windows, at: CGPoint(x: 700, y: 700), excludingPID: me))
    }

    // MARK: - 标注撤销栈

    func testUndoRedoStack() {
        var doc = AnnotationDocument()
        XCTAssertFalse(doc.canUndo)
        let a = RectAnnotation(style: AnnotationStyle(), rect: CGRect(x: 0, y: 0, width: 10, height: 10))
        let b = ArrowAnnotation(style: AnnotationStyle(), start: .zero, end: CGPoint(x: 20, y: 20))
        doc.add(a)
        doc.add(b)
        XCTAssertEqual(doc.items.count, 2)
        doc.undo()
        XCTAssertEqual(doc.items.count, 1)
        XCTAssertTrue(doc.canRedo)
        doc.redo()
        XCTAssertEqual(doc.items.count, 2)
        doc.undo()
        // 新提交清空重做栈。
        doc.add(RectAnnotation(style: AnnotationStyle(), rect: .zero))
        XCTAssertFalse(doc.canRedo)
        XCTAssertEqual(doc.items.count, 2)
    }

    func testMoveAndRemoveAreUndoable() {
        var doc = AnnotationDocument()
        let a = RectAnnotation(style: AnnotationStyle(), rect: CGRect(x: 0, y: 0, width: 10, height: 10))
        doc.add(a)
        doc.replace(id: a.id, with: a.translated(by: CGVector(dx: 5, dy: 5)))
        XCTAssertEqual(doc.items[0].bounds.minX, a.bounds.minX + 5, accuracy: 1e-9)
        doc.remove(id: a.id)
        XCTAssertTrue(doc.items.isEmpty)
        doc.undo()
        doc.undo()
        XCTAssertEqual(doc.items[0].bounds, a.bounds)
    }

    func testNumberAutoIncrement() {
        var doc = AnnotationDocument()
        XCTAssertEqual(doc.nextNumber, 1)
        doc.add(NumberAnnotation(style: AnnotationStyle(), center: .zero, number: 1))
        doc.add(NumberAnnotation(style: AnnotationStyle(), center: .zero, number: 2))
        XCTAssertEqual(doc.nextNumber, 3)
    }

    func testHitTests() {
        let style = AnnotationStyle()
        let rect = RectAnnotation(style: style, rect: CGRect(x: 10, y: 10, width: 100, height: 60))
        XCTAssertTrue(rect.hitTest(CGPoint(x: 10, y: 40), tolerance: 6))
        XCTAssertFalse(rect.hitTest(CGPoint(x: 60, y: 40), tolerance: 6))
        let arrow = ArrowAnnotation(style: style, start: .zero, end: CGPoint(x: 100, y: 0))
        XCTAssertTrue(arrow.hitTest(CGPoint(x: 50, y: 4), tolerance: 6))
        XCTAssertFalse(arrow.hitTest(CGPoint(x: 50, y: 30), tolerance: 6))
        let mosaic = MosaicAnnotation(style: style, rect: CGRect(x: 0, y: 0, width: 50, height: 50))
        XCTAssertTrue(mosaic.hitTest(CGPoint(x: 25, y: 25), tolerance: 6))
        let number = NumberAnnotation(style: style, center: CGPoint(x: 100, y: 100), number: 1)
        XCTAssertTrue(number.hitTest(CGPoint(x: 105, y: 100), tolerance: 6))
    }

    // MARK: - 多行文字标注

    func testMultilineTextBoundsGrowWithLinesAndMatchLongestLine() {
        let style = AnnotationStyle(color: .red, level: 1)
        let origin = CGPoint(x: 20, y: 30)
        let oneLine = TextAnnotation(style: style, origin: origin, text: "Short")
        let twoLines = TextAnnotation(style: style, origin: origin, text: "Short\nMuch longer second line")
        let trailingNewline = TextAnnotation(style: style, origin: origin, text: "Short\n")
        let doubleTrailingNewline = TextAnnotation(style: style, origin: origin, text: "Short\n\n")
        let longestOnly = TextAnnotation(style: style, origin: origin, text: "Much longer second line")

        XCTAssertEqual(oneLine.bounds.origin, origin)
        XCTAssertEqual(twoLines.bounds.width, longestOnly.bounds.width, accuracy: 0.01)
        XCTAssertEqual(twoLines.bounds.height, oneLine.bounds.height * 2, accuracy: 1)
        // 尾随空行高度不能被截断。
        XCTAssertEqual(trailingNewline.bounds.height, oneLine.bounds.height * 2, accuracy: 1)
        XCTAssertEqual(trailingNewline.bounds.width, oneLine.bounds.width, accuracy: 0.01)
        XCTAssertEqual(doubleTrailingNewline.bounds.height, oneLine.bounds.height * 3, accuracy: 1)

        // 中英文混排也应与固定行高一致。
        let cjk = TextAnnotation(style: style, origin: origin, text: "你好\n世界")
        XCTAssertEqual(cjk.bounds.height, oneLine.bounds.height * 2, accuracy: 1)
    }

    func testMultilineTextHitTestTranslateAndRestyle() {
        let baseStyle = AnnotationStyle(color: .red, level: 0)
        let text = TextAnnotation(style: baseStyle, origin: CGPoint(x: 10, y: 20), text: "Line 1\nLine 2\nLine 3")
        let b = text.bounds

        // 首行、末行均命中；包围盒外不命中。
        XCTAssertTrue(text.hitTest(CGPoint(x: b.minX + 5, y: b.minY + 4), tolerance: 4))
        XCTAssertTrue(text.hitTest(CGPoint(x: b.midX, y: b.maxY - 4), tolerance: 4))
        XCTAssertFalse(text.hitTest(CGPoint(x: b.midX, y: b.maxY + 20), tolerance: 4))

        // 平移。
        let moved = text.translated(by: CGVector(dx: 30, dy: 40))
        XCTAssertEqual(moved.bounds.origin, CGPoint(x: 40, y: 60))
        XCTAssertEqual(moved.bounds.size, b.size)
        XCTAssertTrue(moved.hitTest(CGPoint(x: 45, y: 64), tolerance: 4))
        XCTAssertFalse(moved.hitTest(CGPoint(x: 15, y: 24), tolerance: 4))

        // 改颜色与字号。
        let largerStyle = AnnotationStyle(color: .green, level: 2)
        let restyled = text.restyled(largerStyle)
        XCTAssertEqual(restyled.style.color, .green)
        XCTAssertEqual(restyled.style.level, 2)
        XCTAssertGreaterThan(restyled.bounds.width, b.width)
        XCTAssertGreaterThan(restyled.bounds.height, b.height)
    }

    @MainActor
    func testFinishTextIgnoresWhitespaceOnlyAndPreservesInteriorNewlines() throws {
        let (session, defaults, name) = try makeSession()
        defer { defaults.removePersistentDomain(forName: name) }
        dragSelection(on: session, from: CGPoint(x: 100, y: 100), to: CGPoint(x: 500, y: 400))
        let style = AnnotationStyle(color: .red, level: 1)

        session.finishText("", at: CGPoint(x: 120, y: 120), style: style)
        session.finishText("   \t  ", at: CGPoint(x: 120, y: 120), style: style)
        session.finishText("\n\n", at: CGPoint(x: 120, y: 120), style: style)
        session.finishText("  \n \t\n ", at: CGPoint(x: 120, y: 120), style: style)
        XCTAssertTrue(session.document.items.isEmpty)

        let multiline = "  indented\n\nline 3"
        session.finishText(multiline, at: CGPoint(x: 120, y: 130), style: style)
        XCTAssertEqual(session.document.items.count, 1)
        let added = try XCTUnwrap(session.document.items.first as? TextAnnotation)
        XCTAssertEqual(added.text, multiline)
        XCTAssertEqual(added.origin, CGPoint(x: 20, y: 30))
    }

    func testRenderMultilineTextDrawsOnMultipleLines() throws {
        let base = AnnotationBase(image: solidImage(width: 240, height: 160, gray: 255), scale: 2)
        let style = AnnotationStyle(color: .red, level: 1)
        let item = TextAnnotation(style: style, origin: CGPoint(x: 10, y: 10), text: "MMMM\n\nMMMM")
        let out = try XCTUnwrap(ScreenshotRenderer.render(base: base, annotations: [item]))
        XCTAssertEqual(out.width, 240)
        XCTAssertEqual(out.height, 160)

        let lineHeight = TextAnnotation.lineHeight(for: style.fontSize)
        func hasRedPixel(inLogicalY range: Range<Int>) -> Bool {
            for ly in range {
                let py = ly * 2
                guard py >= 0 && py < out.height else { continue }
                for px in 20..<220 {
                    let p = pixel(out, x: px, y: py)
                    if p.r > 200 && p.g < 120 { return true }
                }
            }
            return false
        }
        // 第一行和第三行有红色像素，中间空行没有红色像素。
        XCTAssertTrue(hasRedPixel(inLogicalY: 10..<(10 + Int(lineHeight))))
        XCTAssertFalse(hasRedPixel(inLogicalY: (10 + Int(lineHeight) + 2)..<(10 + Int(lineHeight * 2) - 2)))
        XCTAssertTrue(hasRedPixel(inLogicalY: (10 + Int(lineHeight * 2))..<(10 + Int(lineHeight * 3))))
    }

    func testTextEditorBorderHitZoneSeparatesBorderFromTextAndOutside() {
        let editor = CGRect(x: 100, y: 100, width: 120, height: 46)
        // 默认 outset = 3 -> 虚线框在 (97, 97, 126, 52)；halfWidth = 4 -> 外扩到 (93, 93, 134, 60)，内缩到 (101, 101, 118, 44)。
        XCTAssertTrue(ScreenshotGeometry.isOnTextEditorBorder(CGPoint(x: 97, y: 120), editorFrame: editor))   // 左虚线
        XCTAssertTrue(ScreenshotGeometry.isOnTextEditorBorder(CGPoint(x: 160, y: 97), editorFrame: editor))  // 上虚线
        XCTAssertTrue(ScreenshotGeometry.isOnTextEditorBorder(CGPoint(x: 223, y: 120), editorFrame: editor)) // 右虚线
        XCTAssertTrue(ScreenshotGeometry.isOnTextEditorBorder(CGPoint(x: 160, y: 149), editorFrame: editor)) // 下虚线
        XCTAssertTrue(ScreenshotGeometry.isOnTextEditorBorder(CGPoint(x: 94, y: 94), editorFrame: editor))   // 左上外侧热区
        XCTAssertTrue(ScreenshotGeometry.isOnTextEditorBorder(CGPoint(x: 100, y: 120), editorFrame: editor)) // 框边内侧 1pt

        // 内部文本编辑区不命中边框热区。
        XCTAssertFalse(ScreenshotGeometry.isOnTextEditorBorder(CGPoint(x: 160, y: 123), editorFrame: editor))
        XCTAssertFalse(ScreenshotGeometry.isOnTextEditorBorder(CGPoint(x: 105, y: 105), editorFrame: editor))
        XCTAssertFalse(ScreenshotGeometry.isOnTextEditorBorder(CGPoint(x: 215, y: 140), editorFrame: editor))

        // 虚线框外侧远离热区的点不命中边框热区（点击应提交）。
        XCTAssertFalse(ScreenshotGeometry.isOnTextEditorBorder(CGPoint(x: 80, y: 120), editorFrame: editor))
        XCTAssertFalse(ScreenshotGeometry.isOnTextEditorBorder(CGPoint(x: 160, y: 80), editorFrame: editor))
        XCTAssertFalse(ScreenshotGeometry.isOnTextEditorBorder(CGPoint(x: 240, y: 120), editorFrame: editor))
        XCTAssertFalse(ScreenshotGeometry.isOnTextEditorBorder(CGPoint(x: 160, y: 165), editorFrame: editor))
    }

    func testMoveTextEditorClampsWithinContainerMargin() {
        let container = CGRect(x: 0, y: 0, width: 400, height: 300)
        let editor = CGRect(x: 100, y: 80, width: 100, height: 40)

        let moved = ScreenshotGeometry.moveTextEditor(editor, by: CGVector(dx: 25, dy: -30), within: container, margin: 4)
        XCTAssertEqual(moved, CGRect(x: 125, y: 50, width: 100, height: 40))

        let clampedTopLeft = ScreenshotGeometry.moveTextEditor(editor, by: CGVector(dx: -500, dy: -500), within: container, margin: 4)
        XCTAssertEqual(clampedTopLeft, CGRect(x: 4, y: 4, width: 100, height: 40))

        let clampedBottomRight = ScreenshotGeometry.moveTextEditor(editor, by: CGVector(dx: 500, dy: 500), within: container, margin: 4)
        XCTAssertEqual(clampedBottomRight, CGRect(x: 296, y: 256, width: 100, height: 40))
    }

    @MainActor
    func testTextEditingUpdatesColorAndFontSizeLiveAndPreservesSelection() throws {
        let (session, defaults, name) = try makeSession()
        defer { defaults.removePersistentDomain(forName: name) }
        let snapshot = session.screens[0].snapshot
        let actions = ScreenshotToolbarActions(
            selectTool: { _ in }, setColor: { _ in }, setLevel: { _ in }, setMosaicMode: { _ in },
            toggleMosaicMenu: {}, showTooltip: { _ in }, hideTooltip: { _ in },
            undo: {}, redo: {}, cancel: {}, save: {}, copy: {}, pin: {}, scrollCapture: {}, recognizeText: {})
        let view = OverlayView(session: session, index: 0, snapshot: snapshot, toolbarActions: actions)
        view.frame = CGRect(origin: .zero, size: snapshot.bounds.size)

        dragSelection(on: session, from: CGPoint(x: 50, y: 50), to: CGPoint(x: 600, y: 400))
        view.beginTextEditing(at: CGPoint(x: 100, y: 100), style: AnnotationStyle(color: .red, level: 0))
        let editor = try XCTUnwrap(view.textEditorForTesting)
        editor.string = "Hello\nWorld"
        let selectedRange = NSRange(location: 0, length: 5)
        editor.selectedRange = selectedRange
        view.textDidChange(Notification(name: NSText.didChangeNotification, object: editor))
        let initialSize = editor.frame.size

        // 编辑态切换颜色与字号：即时更新 typingAttributes、全文 textStorage、尺寸，且保留选区。
        let updatedStyle = AnnotationStyle(color: .green, level: 2)
        view.updateTextEditingStyle(updatedStyle)

        XCTAssertEqual(editor.selectedRange, selectedRange)
        XCTAssertEqual(editor.font?.pointSize, updatedStyle.fontSize)
        XCTAssertEqual(editor.textColor, updatedStyle.color.nsColor)
        XCTAssertEqual((editor.typingAttributes[.font] as? NSFont)?.pointSize, updatedStyle.fontSize)
        XCTAssertEqual(editor.typingAttributes[.foregroundColor] as? NSColor, updatedStyle.color.nsColor)

        let storage = try XCTUnwrap(editor.textStorage)
        let firstCharAttrs = storage.attributes(at: 0, effectiveRange: nil)
        let lastCharAttrs = storage.attributes(at: storage.length - 1, effectiveRange: nil)
        XCTAssertEqual((firstCharAttrs[.font] as? NSFont)?.pointSize, updatedStyle.fontSize)
        XCTAssertEqual(firstCharAttrs[.foregroundColor] as? NSColor, updatedStyle.color.nsColor)
        XCTAssertEqual((lastCharAttrs[.font] as? NSFont)?.pointSize, updatedStyle.fontSize)
        XCTAssertEqual(lastCharAttrs[.foregroundColor] as? NSColor, updatedStyle.color.nsColor)
        XCTAssertGreaterThan(editor.frame.width, initialSize.width)
        XCTAssertGreaterThan(editor.frame.height, initialSize.height)

        // 提交后生成的新标注使用最新样式。
        view.endTextEditing(commit: true)
        let added = try XCTUnwrap(session.document.items.first as? TextAnnotation)
        XCTAssertEqual(added.style.color, .green)
        XCTAssertEqual(added.style.level, 2)
        XCTAssertEqual(added.text, "Hello\nWorld")
    }

    @MainActor
    func testSelectedCommittedTextUpdatesColorAndLevel() throws {
        let (session, defaults, name) = try makeSession()
        defer { defaults.removePersistentDomain(forName: name) }
        dragSelection(on: session, from: CGPoint(x: 100, y: 100), to: CGPoint(x: 600, y: 400))
        session.finishText("Sample\nText", at: CGPoint(x: 150, y: 150), style: AnnotationStyle(color: .red, level: 0))
        let original = try XCTUnwrap(session.document.items.first as? TextAnnotation)

        // 未选工具状态下点击已提交文字标注选中，再切换颜色和字号。
        session.selectTool(nil)
        session.mouseDown(screen: 0, point: CGPoint(x: 160, y: 160), clickCount: 1)
        session.mouseUp(screen: 0, point: CGPoint(x: 160, y: 160))
        XCTAssertEqual(session.selectedID, original.id)

        session.setColor(.white)
        session.setLevel(2)

        let updated = try XCTUnwrap(session.document.items.first as? TextAnnotation)
        XCTAssertEqual(updated.id, original.id)
        XCTAssertEqual(updated.style.color, .white)
        XCTAssertEqual(updated.style.level, 2)
        XCTAssertGreaterThan(updated.bounds.height, original.bounds.height)
        XCTAssertGreaterThan(updated.bounds.width, original.bounds.width)
    }

    func testTopmostHitPrefersLastDrawn() {
        var doc = AnnotationDocument()
        let bottom = MosaicAnnotation(style: AnnotationStyle(), rect: CGRect(x: 0, y: 0, width: 100, height: 100))
        let top = MosaicAnnotation(style: AnnotationStyle(), rect: CGRect(x: 0, y: 0, width: 100, height: 100))
        doc.add(bottom)
        doc.add(top)
        XCTAssertEqual(doc.topmostHit(at: CGPoint(x: 50, y: 50))?.id, top.id)
    }

    // MARK: - 导出渲染

    private func solidImage(width: Int, height: Int, gray: UInt8) -> CGImage {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = AnnotationBase.makeContext(width: width, height: height, space: space)!
        ctx.setFillColor(CGColor(srgbRed: CGFloat(gray) / 255, green: CGFloat(gray) / 255, blue: CGFloat(gray) / 255, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()!
    }

    /// 读取 (x, y)（原点左上）处的 RGBA。
    private func pixel(_ image: CGImage, x: Int, y: Int) -> (r: UInt8, g: UInt8, b: UInt8) {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        var data = [UInt8](repeating: 0, count: 4)
        let ctx = CGContext(
            data: &data, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
        return (data[0], data[1], data[2])
    }

    func testRenderKeepsPixelSizeAndDrawsAnnotationAtScale() throws {
        // 200×100 像素、scale 2 → 逻辑 100×50。在逻辑 (10,10)-(30,30) 画红色实心马赛克以外的矩形线。
        let base = AnnotationBase(image: solidImage(width: 200, height: 100, gray: 255), scale: 2)
        XCTAssertEqual(base.logicalSize, CGSize(width: 100, height: 50))
        var style = AnnotationStyle()
        style.color = .red
        style.level = 2  // 线宽 6
        let rect = RectAnnotation(style: style, rect: CGRect(x: 10, y: 10, width: 20, height: 20))
        let out = try XCTUnwrap(ScreenshotRenderer.render(base: base, annotations: [rect]))
        XCTAssertEqual(out.width, 200)
        XCTAssertEqual(out.height, 100)
        // 矩形左边线中心在逻辑 x=10 → 像素 x=20，y=20 逻辑 → 像素 40..
        let onLine = pixel(out, x: 20, y: 50)
        XCTAssertGreaterThan(onLine.r, 200)
        XCTAssertLessThan(onLine.g, 100)
        // 矩形内部和外部仍是白色。
        let inside = pixel(out, x: 40, y: 50)
        XCTAssertEqual(inside.g, 255)
        let outside = pixel(out, x: 150, y: 80)
        XCTAssertEqual(outside.g, 255)
    }

    func testRenderPlacesAnnotationsOrientedTopLeft() throws {
        // 上半白、下半黑；在上半（y 小）画实心序号，确认没有上下颠倒。
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = try XCTUnwrap(AnnotationBase.makeContext(width: 100, height: 100, space: space))
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 50, width: 100, height: 50))  // 位图坐标 y 向上：这是上半
        ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 100, height: 50))
        let img = try XCTUnwrap(ctx.makeImage())
        let base = AnnotationBase(image: img, scale: 1)
        let out = try XCTUnwrap(ScreenshotRenderer.render(base: base, annotations: []))
        XCTAssertEqual(pixel(out, x: 50, y: 10).r, 255)
        XCTAssertEqual(pixel(out, x: 50, y: 90).r, 0)
        let marker = NumberAnnotation(style: AnnotationStyle(), center: CGPoint(x: 80, y: 20), number: 1)
        let withMarker = try XCTUnwrap(ScreenshotRenderer.render(base: base, annotations: [marker]))
        let p = pixel(withMarker, x: 72, y: 20)  // 圆内、数字外
        XCTAssertGreaterThan(p.r, 200)
        XCTAssertLessThan(p.g, 100)
    }

    func testMosaicChangesPixelsInsideOnly() throws {
        // 左半黑右半白的条纹图，马赛克块覆盖后内部应变成块均值（不再是纯黑/白交替）。
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = try XCTUnwrap(AnnotationBase.makeContext(width: 64, height: 64, space: space))
        for i in 0..<64 where i % 2 == 0 {
            ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
            ctx.fill(CGRect(x: i, y: 0, width: 1, height: 64))
            ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
            ctx.fill(CGRect(x: i + 1, y: 0, width: 1, height: 64))
        }
        let base = AnnotationBase(image: try XCTUnwrap(ctx.makeImage()), scale: 1)
        let before = try XCTUnwrap(ScreenshotRenderer.render(base: base, annotations: []))
        let mosaic = MosaicAnnotation(style: AnnotationStyle(color: .red, level: 0), rect: CGRect(x: 0, y: 0, width: 32, height: 32))
        let after = try XCTUnwrap(ScreenshotRenderer.render(base: base, annotations: [mosaic]))
        let b = pixel(before, x: 4, y: 4), a = pixel(after, x: 4, y: 4)
        XCTAssertNotEqual(b.r, a.r)
        XCTAssertEqual(pixel(before, x: 50, y: 50).r, pixel(after, x: 50, y: 50).r)
    }

    func testGaussianBlurChangesPixelsInsideOnlyAndKeepsUniformEdges() throws {
        // 1. 黑白交替条纹：高斯模糊只改变标注矩形内部，外部不受影响。
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = try XCTUnwrap(AnnotationBase.makeContext(width: 64, height: 64, space: space))
        for i in 0..<64 where i % 2 == 0 {
            ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
            ctx.fill(CGRect(x: i, y: 0, width: 1, height: 64))
            ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
            ctx.fill(CGRect(x: i + 1, y: 0, width: 1, height: 64))
        }
        let base = AnnotationBase(image: try XCTUnwrap(ctx.makeImage()), scale: 1)
        let before = try XCTUnwrap(ScreenshotRenderer.render(base: base, annotations: []))
        let style = AnnotationStyle(color: .red, level: 1, mosaicMode: .blur)
        let blur = MosaicAnnotation(style: style, rect: CGRect(x: 0, y: 0, width: 32, height: 32))
        let after = try XCTUnwrap(ScreenshotRenderer.render(base: base, annotations: [blur]))
        let inside = pixel(after, x: 16, y: 16)
        // 黑白条纹模糊后接近中灰，不再是纯黑(0)或纯白(255)。
        XCTAssertGreaterThan(inside.r, 80)
        XCTAssertLessThan(inside.r, 180)
        XCTAssertEqual(pixel(before, x: 50, y: 50).r, pixel(after, x: 50, y: 50).r)

        // 2. 纯白图边缘做高斯模糊不应发黑（clampedToExtent）。
        let whiteBase = AnnotationBase(image: solidImage(width: 40, height: 40, gray: 255), scale: 1)
        let edgeBlur = MosaicAnnotation(style: style, rect: CGRect(x: 0, y: 0, width: 40, height: 40))
        let blurredWhite = try XCTUnwrap(ScreenshotRenderer.render(base: whiteBase, annotations: [edgeBlur]))
        XCTAssertGreaterThan(pixel(blurredWhite, x: 0, y: 0).r, 250)
        XCTAssertGreaterThan(pixel(blurredWhite, x: 39, y: 39).r, 250)
    }

    func testPNGDataIsValidAndCarriesDPI() throws {
        let img = solidImage(width: 20, height: 10, gray: 128)
        let data = try XCTUnwrap(ScreenshotRenderer.pngData(img, scale: 2))
        XCTAssertEqual(Array(data.prefix(4)), [0x89, 0x50, 0x4E, 0x47])
        let rep = try XCTUnwrap(NSBitmapImageRep(data: data))
        XCTAssertEqual(rep.pixelsWide, 20)
        XCTAssertEqual(rep.size.width, 10, accuracy: 0.01)
    }

    // MARK: - 设置

    private func makeDefaults() throws -> (UserDefaults, String) {
        let name = "cc.yuntianyou.peek.tests.shot-\(UUID().uuidString)"
        return (try XCTUnwrap(UserDefaults(suiteName: name)), name)
    }

    func testModuleDefaultsToOffForOldData() throws {
        let (defaults, name) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        // 模拟旧版本数据：只有别的键。
        defaults.set(5, forKey: SettingsStore.refreshIntervalKey)
        let store = SettingsStore(defaults: defaults)
        XCTAssertFalse(store.isModuleEnabled("screenshot"))
        XCTAssertEqual(store.screenshotHotKey, .screenshotDefault)
        XCTAssertNil(store.screenshotSaveDirectoryPath)
        store.setModule("screenshot", enabled: true)
        XCTAssertTrue(store.isModuleEnabled("screenshot"))
        XCTAssertFalse(store.isModuleEnabled("other"))
    }

    func testHotKeyPersistsAndRejectsInvalid() throws {
        let (defaults, name) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let store = SettingsStore(defaults: defaults)
        let combo = KeyCombo(keyCode: 0x14, modifiers: KeyCombo.screenshotDefault.modifiers)
        store.screenshotHotKey = combo
        XCTAssertEqual(store.screenshotHotKey, combo)
        // 不含 ⌘⌃⌥ 的无效组合不写入。
        store.screenshotHotKey = KeyCombo(keyCode: 0x14, modifiers: 512)
        XCTAssertEqual(store.screenshotHotKey, combo)
        // 存储里的无效值回退默认。
        defaults.set(0, forKey: SettingsStore.screenshotHotKeyModifiersKey)
        XCTAssertEqual(store.screenshotHotKey, .screenshotDefault)
    }

    func testDefaultHotKeyDisplay() {
        XCTAssertEqual(KeyCombo.screenshotDefault.displayString, "⇧⌘2")
        XCTAssertTrue(KeyCombo.screenshotDefault.isValid)
    }

    func testSaveDirectoryFallsBackToDesktop() throws {
        let (defaults, name) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let store = SettingsStore(defaults: defaults)
        let desktop = store.screenshotSaveDirectory()
        XCTAssertEqual(desktop.lastPathComponent, "Desktop")
        store.screenshotSaveDirectoryPath = "/definitely/not/here"
        XCTAssertEqual(store.screenshotSaveDirectory(), desktop)
        store.screenshotSaveDirectoryPath = NSTemporaryDirectory()
        XCTAssertEqual(
            store.screenshotSaveDirectory().standardizedFileURL.path,
            URL(fileURLWithPath: NSTemporaryDirectory()).standardizedFileURL.path)
    }

    func testMosaicModePersistsAndFallsBackToPixelate() throws {
        let (defaults, name) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let store = SettingsStore(defaults: defaults)
        XCTAssertEqual(store.screenshotMosaicMode, .pixelate)
        store.screenshotMosaicMode = .blur
        XCTAssertEqual(store.screenshotMosaicMode, .blur)
        defaults.set("invalid", forKey: SettingsStore.screenshotMosaicModeKey)
        XCTAssertEqual(store.screenshotMosaicMode, .pixelate)
    }

    // MARK: - 会话右键与重选状态流转

    @MainActor
    private func makeSession(
        snapshots: [ScreenSnapshot]? = nil,
        windows: [ScreenshotWindowInfo] = [],
        onClose: @escaping () -> Void = {}
    ) throws -> (ScreenshotSession, UserDefaults, String) {
        let (defaults, name) = try makeDefaults()
        let store = SettingsStore(defaults: defaults)
        let snaps = snapshots ?? [
            ScreenSnapshot(
                displayID: 1,
                bounds: CGRect(x: 0, y: 0, width: 1000, height: 600),
                image: solidImage(width: 1000, height: 600, gray: 128),
                scale: 1),
        ]
        let context = CaptureContext(snapshots: snaps, scWindows: [:])
        let session = ScreenshotSession(
            context: context, windows: windows, store: store, onPin: { _, _, _ in },
            onOCR: { _, _ in }, onScrollCapture: { _ in }, onClose: onClose)
        session.loadScreensForTesting(snaps)
        return (session, defaults, name)
    }

    @MainActor
    private func dragSelection(on session: ScreenshotSession, screen: Int = 0, from start: CGPoint, to end: CGPoint) {
        session.mouseDown(screen: screen, point: start, clickCount: 1)
        session.mouseDragged(screen: screen, point: end)
        session.mouseUp(screen: screen, point: end)
    }

    @MainActor
    func testRightClickWithoutSelectionCancelsSession() throws {
        var closeCount = 0
        let (session, defaults, name) = try makeSession(onClose: { closeCount += 1 })
        defer { defaults.removePersistentDomain(forName: name) }

        session.rightMouseDown(screen: 0, point: CGPoint(x: 100, y: 100))
        XCTAssertEqual(closeCount, 1)
    }

    @MainActor
    func testRightClickInsideSelectionDoesNothing() throws {
        var closeCount = 0
        let (session, defaults, name) = try makeSession(onClose: { closeCount += 1 })
        defer { defaults.removePersistentDomain(forName: name) }

        dragSelection(on: session, from: CGPoint(x: 100, y: 100), to: CGPoint(x: 300, y: 260))
        let original = session.selection
        XCTAssertNotNil(original)

        session.rightMouseDown(screen: 0, point: CGPoint(x: 200, y: 180))
        XCTAssertEqual(closeCount, 0)
        XCTAssertEqual(session.selection, original)
        XCTAssertEqual(session.selectionScreen, 0)
        XCTAssertNil(session.hoverRect)
    }

    @MainActor
    func testRightClickOutsideSelectionResetsAndRefreshesHover() throws {
        var closeCount = 0
        let targetWindow = ScreenshotWindowInfo(
            windowID: 42, ownerPID: ProcessInfo.processInfo.processIdentifier + 1,
            bounds: CGRect(x: 400, y: 100, width: 300, height: 200), layer: 0, alpha: 1)
        let (session, defaults, name) = try makeSession(windows: [targetWindow], onClose: { closeCount += 1 })
        defer { defaults.removePersistentDomain(forName: name) }

        dragSelection(on: session, from: CGPoint(x: 50, y: 50), to: CGPoint(x: 200, y: 200))
        session.selectTool(.pen)
        session.mouseDown(screen: 0, point: CGPoint(x: 100, y: 100), clickCount: 1)
        session.mouseDragged(screen: 0, point: CGPoint(x: 140, y: 140))
        XCTAssertNotNil(session.preview)

        session.rightMouseDown(screen: 0, point: CGPoint(x: 450, y: 150))
        XCTAssertEqual(closeCount, 0)
        XCTAssertNil(session.selection)
        XCTAssertNil(session.selectionScreen)
        XCTAssertNil(session.preview)
        XCTAssertTrue(session.document.items.isEmpty)
        if case .none = session.interaction {} else { XCTFail("Expected interaction reset to .none") }
        XCTAssertEqual(session.hoverScreen, 0)
        XCTAssertEqual(session.hoverRect, targetWindow.bounds)
    }

    @MainActor
    func testRightClickOnOtherScreenRefreshesHoverOnThatScreen() throws {
        let secondaryWindow = ScreenshotWindowInfo(
            windowID: 99, ownerPID: ProcessInfo.processInfo.processIdentifier + 1,
            bounds: CGRect(x: 1100, y: 120, width: 250, height: 180), layer: 0, alpha: 1)
        let snapshots = [
            ScreenSnapshot(
                displayID: 1, bounds: CGRect(x: 0, y: 0, width: 1000, height: 600),
                image: solidImage(width: 1000, height: 600, gray: 128), scale: 1),
            ScreenSnapshot(
                displayID: 2, bounds: CGRect(x: 1000, y: 0, width: 800, height: 600),
                image: solidImage(width: 800, height: 600, gray: 128), scale: 1),
        ]
        var closeCount = 0
        let (session, defaults, name) = try makeSession(
            snapshots: snapshots, windows: [secondaryWindow], onClose: { closeCount += 1 })
        defer { defaults.removePersistentDomain(forName: name) }

        dragSelection(on: session, screen: 0, from: CGPoint(x: 100, y: 100), to: CGPoint(x: 300, y: 260))
        session.rightMouseDown(screen: 1, point: CGPoint(x: 150, y: 150))

        XCTAssertEqual(closeCount, 0)
        XCTAssertNil(session.selection)
        XCTAssertEqual(session.hoverScreen, 1)
        XCTAssertEqual(session.hoverRect, CGRect(x: 100, y: 120, width: 250, height: 180))
    }

    @MainActor
    func testLeftMouseDownOutsideSelectionKeepsHoverRectNil() throws {
        let targetWindow = ScreenshotWindowInfo(
            windowID: 77, ownerPID: ProcessInfo.processInfo.processIdentifier + 1,
            bounds: CGRect(x: 400, y: 100, width: 300, height: 200), layer: 0, alpha: 1)
        let (session, defaults, name) = try makeSession(windows: [targetWindow])
        defer { defaults.removePersistentDomain(forName: name) }

        dragSelection(on: session, from: CGPoint(x: 50, y: 50), to: CGPoint(x: 200, y: 200))
        XCTAssertNotNil(session.selection)

        // 左键在选区外按下重选：清空旧选区但不恢复 hoverRect，防止闪屏。
        session.mouseDown(screen: 0, point: CGPoint(x: 450, y: 150), clickCount: 1)
        XCTAssertNil(session.selection)
        XCTAssertNil(session.hoverRect)
        XCTAssertNil(session.highlight(forScreen: 0))
        if case .pending = session.interaction {} else { XCTFail("Expected interaction to be .pending") }

        // 小幅移动（≤ 3pt）和意外 mouseMoved 都不应恢复悬停高亮。
        session.mouseMoved(screen: 0, point: CGPoint(x: 452, y: 150))
        session.mouseDragged(screen: 0, point: CGPoint(x: 452, y: 150))
        XCTAssertNil(session.hoverRect)

        // 直接松手仍按单击选中鼠标下的窗口。
        session.mouseUp(screen: 0, point: CGPoint(x: 452, y: 150))
        XCTAssertEqual(session.selection, targetWindow.bounds)
        XCTAssertNil(session.hoverRect)
    }

    @MainActor
    func testTooSmallSelectionReleaseRefreshesHoverAtReleasePoint() throws {
        let targetWindow = ScreenshotWindowInfo(
            windowID: 88, ownerPID: ProcessInfo.processInfo.processIdentifier + 1,
            bounds: CGRect(x: 300, y: 200, width: 250, height: 200), layer: 0, alpha: 1)
        let (session, defaults, name) = try makeSession(windows: [targetWindow])
        defer { defaults.removePersistentDomain(forName: name) }

        dragSelection(on: session, from: CGPoint(x: 320, y: 220), to: CGPoint(x: 325, y: 224))
        XCTAssertNil(session.selection)
        XCTAssertEqual(session.hoverScreen, 0)
        XCTAssertEqual(session.hoverRect, targetWindow.bounds)
    }
}
