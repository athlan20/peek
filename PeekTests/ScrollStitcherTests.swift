import CoreGraphics
import XCTest
@testable import Peek

/// 滚动截图的拼接逻辑，用合成图像验证（不涉及 ScreenCaptureKit）。
final class ScrollStitcherTests: XCTestCase {
    private let width = 32
    private let frameHeight = 100

    /// 确定性伪随机，每个像素都不同，所以每一行都是独一无二的。
    private func randomRows(_ rows: Int, seed: UInt64) -> [UInt8] {
        var state = seed
        var out = [UInt8](repeating: 255, count: rows * width * 4)
        for i in 0..<(rows * width) {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            out[i * 4] = UInt8(truncatingIfNeeded: state >> 33)
            out[i * 4 + 1] = UInt8(truncatingIfNeeded: state >> 41)
            out[i * 4 + 2] = UInt8(truncatingIfNeeded: state >> 49)
        }
        return out
    }

    private func rowSlice(_ bytes: [UInt8], from: Int, count: Int) -> [UInt8] {
        Array(bytes[(from * width * 4)..<((from + count) * width * 4)])
    }

    private func frame(_ bytes: [UInt8]) -> ScrollFrame {
        ScrollFrame(width: width, height: bytes.count / (width * 4), bytes: bytes)
    }

    /// 取出结果的 BGR 字节（忽略 alpha 和最右 `skipRight` 列）。
    private func pixels(of image: CGImage, skipRight: Int = 0) throws -> [UInt8] {
        let f = try XCTUnwrap(ScrollFrame(cgImage: image))
        var out: [UInt8] = []
        for y in 0..<f.height {
            for x in 0..<(f.width - skipRight) {
                let i = (y * f.width + x) * 4
                out.append(contentsOf: f.bytes[i..<(i + 3)])
            }
        }
        return out
    }

    private func expected(_ bytes: [UInt8], rows: Int, skipRight: Int = 0) -> [UInt8] {
        var out: [UInt8] = []
        for y in 0..<rows {
            for x in 0..<(width - skipRight) {
                let i = (y * width + x) * 4
                out.append(contentsOf: bytes[i..<(i + 3)])
            }
        }
        return out
    }

    func testPlainScrollReconstructsOriginal() throws {
        let tall = randomRows(600, seed: 1)
        var stitcher = ScrollStitcher()
        let positions = [0, 40, 90, 150, 230, 300, 380, 400]
        for (i, y) in positions.enumerated() {
            let r = stitcher.add(frame(rowSlice(tall, from: y, count: frameHeight)))
            if i == 0 { XCTAssertEqual(r, .first) } else { XCTAssertEqual(r, .appended(rows: y - positions[i - 1], offset: y - positions[i - 1])) }
        }
        let total = 400 + frameHeight
        XCTAssertEqual(stitcher.height, total)
        let image = try XCTUnwrap(stitcher.makeImage())
        XCTAssertEqual(image.height, total)
        XCTAssertEqual(try pixels(of: image), expected(tall, rows: total))
    }

    func testFixedHeaderAndFooterAppearOnce() throws {
        let content = randomRows(600, seed: 2)
        let head = randomRows(10, seed: 3)
        let foot = randomRows(8, seed: 4)
        let bodyHeight = frameHeight - 18
        func make(_ y: Int) -> ScrollFrame {
            frame(head + rowSlice(content, from: y, count: bodyHeight) + foot)
        }
        var stitcher = ScrollStitcher()
        for y in [0, 30, 75, 140, 200] { stitcher.add(make(y)) }
        XCTAssertEqual(stitcher.fixedRows.header, 10)
        XCTAssertEqual(stitcher.fixedRows.footer, 8)
        let total = 10 + 200 + bodyHeight + 8
        XCTAssertEqual(stitcher.height, total)
        let image = try XCTUnwrap(stitcher.makeImage())
        let want = head + rowSlice(content, from: 0, count: 200 + bodyHeight) + foot
        XCTAssertEqual(try pixels(of: image), expected(want, rows: total))
    }

    func testZeroOffsetFrameIsDropped() throws {
        let tall = randomRows(300, seed: 5)
        var stitcher = ScrollStitcher()
        stitcher.add(frame(rowSlice(tall, from: 0, count: frameHeight)))
        XCTAssertEqual(stitcher.add(frame(rowSlice(tall, from: 0, count: frameHeight))), .duplicate)
        XCTAssertEqual(stitcher.height, frameHeight)
        stitcher.add(frame(rowSlice(tall, from: 50, count: frameHeight)))
        XCTAssertEqual(stitcher.add(frame(rowSlice(tall, from: 50, count: frameHeight))), .duplicate)
        XCTAssertEqual(stitcher.height, 150)
    }

    func testScrollingUpAndUnmatchableFramesAreSkipped() throws {
        let tall = randomRows(600, seed: 6)
        var stitcher = ScrollStitcher()
        stitcher.add(frame(rowSlice(tall, from: 0, count: frameHeight)))
        stitcher.add(frame(rowSlice(tall, from: 60, count: frameHeight)))
        // 往回滚：跳过。
        XCTAssertEqual(stitcher.add(frame(rowSlice(tall, from: 20, count: frameHeight))), .skipped)
        // 完全无关的内容：跳过。
        XCTAssertEqual(stitcher.add(frame(randomRows(frameHeight, seed: 99))), .skipped)
        XCTAssertEqual(stitcher.height, 160)
        // 滚过原位置之后继续接上。
        XCTAssertEqual(stitcher.add(frame(rowSlice(tall, from: 120, count: frameHeight))), .appended(rows: 60, offset: 60))
        let image = try XCTUnwrap(stitcher.makeImage())
        XCTAssertEqual(try pixels(of: image), expected(tall, rows: 220))
    }

    func testBlankFramesAreNotStitched() {
        var stitcher = ScrollStitcher()
        let blank = frame([UInt8](repeating: 255, count: width * frameHeight * 4))
        stitcher.add(blank)
        XCTAssertEqual(stitcher.add(blank), .duplicate)
        XCTAssertEqual(stitcher.height, frameHeight)
    }

    func testScrollbarStripChangesDoNotBreakMatching() throws {
        let strip = 4
        let tall = randomRows(500, seed: 7)
        var stitcher = ScrollStitcher(ignoreRight: strip)
        let positions = [0, 45, 100, 170]
        for y in positions {
            var bytes = rowSlice(tall, from: y, count: frameHeight)
            // 每一帧最右 4 列都不同（模拟浮动滚动条）。
            let noise = randomRows(frameHeight, seed: UInt64(1000 + y))
            for row in 0..<frameHeight {
                for x in (width - strip)..<width {
                    let i = (row * width + x) * 4
                    bytes[i..<(i + 4)] = noise[i..<(i + 4)]
                }
            }
            XCTAssertNotEqual(stitcher.add(frame(bytes)), .skipped)
        }
        let total = 170 + frameHeight
        XCTAssertEqual(stitcher.height, total)
        let image = try XCTUnwrap(stitcher.makeImage())
        XCTAssertEqual(try pixels(of: image, skipRight: strip), expected(tall, rows: total, skipRight: strip))
    }

    func testHeightCapStopsAndTruncates() throws {
        let tall = randomRows(600, seed: 8)
        var stitcher = ScrollStitcher(maxHeight: 250)
        var last: ScrollStitcher.Result = .first
        for y in [0, 60, 120, 180, 240, 300] {
            last = stitcher.add(frame(rowSlice(tall, from: y, count: frameHeight)))
            if stitcher.hasReachedLimit { break }
        }
        XCTAssertEqual(last, .limitReached(rows: 250 - 220))
        XCTAssertEqual(stitcher.height, 250)
        // 之后不再接受。
        XCTAssertEqual(stitcher.add(frame(rowSlice(tall, from: 300, count: frameHeight))), .limitReached(rows: 0))
        let image = try XCTUnwrap(stitcher.makeImage())
        XCTAssertEqual(try pixels(of: image), expected(tall, rows: 250))
    }

    func testThumbnailKeepsAspectAndDoesNotEnlarge() throws {
        let tall = randomRows(300, seed: 9)
        var stitcher = ScrollStitcher()
        stitcher.add(frame(rowSlice(tall, from: 0, count: frameHeight)))
        stitcher.add(frame(rowSlice(tall, from: 50, count: frameHeight)))
        let thumb = try XCTUnwrap(stitcher.thumbnail(maxWidth: 16, maxHeight: 50))
        XCTAssertEqual(thumb.width, 11)
        XCTAssertEqual(thumb.height, 50)
        let small = try XCTUnwrap(stitcher.thumbnail(maxWidth: 500, maxHeight: 500))
        XCTAssertEqual(small.width, width)
        XCTAssertEqual(small.height, 150)
    }

    func testPanelPlacementAndPinSize() {
        let bounds = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let size = CGSize(width: 176, height: 300)
        // 右侧放得下：贴选区右边，顶端对齐。
        let right = ScrollCaptureRequest.panelOrigin(selection: CGRect(x: 100, y: 200, width: 300, height: 400), size: size, in: bounds)
        XCTAssertEqual(right, CGPoint(x: 412, y: 300))
        // 右侧放不下：放左侧。
        let left = ScrollCaptureRequest.panelOrigin(selection: CGRect(x: 600, y: 200, width: 390, height: 400), size: size, in: bounds)
        XCTAssertEqual(left.x, 600 - 12 - 176)
        // 两边都放不下：放选区内右侧。
        let inside = ScrollCaptureRequest.panelOrigin(selection: CGRect(x: 0, y: 0, width: 1000, height: 800), size: size, in: bounds)
        XCTAssertEqual(inside.x, 1000 - 12 - 176)
        // 贴图：放得下不缩，放不下等比缩到 90% 以内。
        XCTAssertEqual(ScrollCaptureRequest.pinSize(logical: CGSize(width: 300, height: 400), visible: bounds.size), CGSize(width: 300, height: 400))
        XCTAssertEqual(ScrollCaptureRequest.pinSize(logical: CGSize(width: 500, height: 7200), visible: bounds.size), CGSize(width: 50, height: 720))
    }
}
