import AppKit
import CoreGraphics
import XCTest
@testable import Peek

/// 文字识别（OCR）：行合并/换行合并纯逻辑，以及 Vision 端到端识别合成图像。
final class TextRecognizerTests: XCTestCase {
    // MARK: - assembleLines

    private func block(
        _ text: String, x: CGFloat, y: CGFloat, width: CGFloat = 0.2, height: CGFloat = 0.08
    ) -> OCRTextBlock {
        OCRTextBlock(text: text, boundingBox: CGRect(x: x, y: y, width: width, height: height))
    }

    func testAssembleSingleLine() {
        let lines = [block("Hello", x: 0.1, y: 0.8)]
        XCTAssertEqual(TextRecognizer.assembleLines(lines), "Hello")
    }

    func testAssembleMultipleLinesTopToBottom() {
        // Vision 的 Y 轴向上：y 大的在上；输入故意打乱顺序。
        let lines = [
            block("Third", x: 0.1, y: 0.15),
            block("First", x: 0.1, y: 0.78),
            block("Second", x: 0.1, y: 0.46),
        ]
        XCTAssertEqual(TextRecognizer.assembleLines(lines), "First\nSecond\nThird")
    }

    func testAssembleSameLineLeftToRight() {
        // 同一视觉行的左右两列：按 X 从左到右合并，输入故意右列在前。
        let blocks = [
            block("Right", x: 0.55, y: 0.5),
            block("Left", x: 0.1, y: 0.505),
        ]
        XCTAssertEqual(TextRecognizer.assembleLines(blocks), "Left Right")
    }

    func testAssembleEmptyInput() {
        XCTAssertEqual(TextRecognizer.assembleLines([]), "")
        XCTAssertEqual(TextRecognizer.assembleLines([block("   ", x: 0.1, y: 0.8)]), "")
    }

    // MARK: - mergeLineBreaks

    func testMergeLineBreaksChineseDoesNotInsertSpace() {
        XCTAssertEqual(TextRecognizer.mergeLineBreaks("第一行\n第二行"), "第一行第二行")
        XCTAssertEqual(TextRecognizer.mergeLineBreaks("这是中文，\n继续第二行"), "这是中文，继续第二行")
    }

    func testMergeLineBreaksEnglishInsertsSpace() {
        XCTAssertEqual(TextRecognizer.mergeLineBreaks("Hello\nworld"), "Hello world")
        XCTAssertEqual(TextRecognizer.mergeLineBreaks("Version\n2026"), "Version 2026")
    }

    func testMergeLineBreaksKeepsBlankLinesAsParagraphs() {
        XCTAssertEqual(
            TextRecognizer.mergeLineBreaks("First line\nsecond line\n\nSecond paragraph"),
            "First line second line\n\nSecond paragraph")
        XCTAssertEqual(
            TextRecognizer.mergeLineBreaks("第一段\n继续\n\n第二段"),
            "第一段继续\n\n第二段")
    }

    // MARK: - Vision 端到端

    private func makeImage(width: Int, height: Int, draw: (CGContext) throws -> Void) throws -> CGImage {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        try draw(context)
        return try XCTUnwrap(context.makeImage())
    }

    private func makeTextImage(_ text: String, width: Int = 1000, height: Int = 180) throws -> CGImage {
        try makeImage(width: width, height: height) { context in
            let nsContext = NSGraphicsContext(cgContext: context, flipped: false)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = nsContext
            defer { NSGraphicsContext.restoreGraphicsState() }
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 64, weight: .bold),
                .foregroundColor: NSColor.black,
            ]
            let string = text as NSString
            let size = string.size(withAttributes: attributes)
            string.draw(
                at: CGPoint(
                    x: (CGFloat(width) - size.width) / 2,
                    y: (CGFloat(height) - size.height) / 2),
                withAttributes: attributes)
        }
    }

    func testRecognizeRenderedTextEndToEnd() async throws {
        let image = try makeTextImage("HELLO PEEK 12345")
        let text = await TextRecognizer.recognize(cgImage: image)
        let upper = text.uppercased()
        XCTAssertTrue(upper.contains("HELLO"), "unexpected OCR result: \(text)")
        XCTAssertTrue(upper.contains("12345"), "OCR did not detect number: \(text)")
    }

    func testRecognizeBlankImageReturnsEmpty() async throws {
        let image = try makeImage(width: 200, height: 120) { _ in }
        let text = await TextRecognizer.recognize(cgImage: image)
        XCTAssertEqual(text, "")
    }

    func testPrepareImageEnlargesSmallImage() throws {
        let image = try makeImage(width: 16, height: 8) { _ in }
        let prepared = TextRecognizer.prepareImage(image)
        XCTAssertGreaterThanOrEqual(prepared.width, Int(TextRecognizer.minimumSide))
        XCTAssertGreaterThanOrEqual(prepared.height, Int(TextRecognizer.minimumSide))
    }
}
