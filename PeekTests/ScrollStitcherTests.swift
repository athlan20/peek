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

    func testScrollUpReconstructsOriginal() throws {
        let tall = randomRows(600, seed: 11)
        var stitcher = ScrollStitcher()
        let positions = [400, 350, 290, 220, 160, 100]
        for (i, y) in positions.enumerated() {
            let r = stitcher.add(frame(rowSlice(tall, from: y, count: frameHeight)))
            if i == 0 {
                XCTAssertEqual(r, .first)
            } else {
                XCTAssertEqual(r, .prepended(rows: positions[i - 1] - y, offset: positions[i - 1] - y))
            }
        }
        let total = 400 + frameHeight - 100
        XCTAssertEqual(stitcher.height, total)
        let image = try XCTUnwrap(stitcher.makeImage())
        XCTAssertEqual(image.height, total)
        let want = rowSlice(tall, from: 100, count: total)
        XCTAssertEqual(try pixels(of: image), expected(want, rows: total))
    }

    func testScrollUpWithFixedHeaderAndFooter() throws {
        let content = randomRows(600, seed: 12)
        let head = randomRows(10, seed: 13)
        let foot = randomRows(8, seed: 14)
        let bodyHeight = frameHeight - 18
        func make(_ y: Int) -> ScrollFrame {
            frame(head + rowSlice(content, from: y, count: bodyHeight) + foot)
        }
        var stitcher = ScrollStitcher()
        for y in [300, 250, 190, 120] { stitcher.add(make(y)) }
        XCTAssertEqual(stitcher.fixedRows.header, 10)
        XCTAssertEqual(stitcher.fixedRows.footer, 8)
        let total = 10 + (300 - 120) + bodyHeight + 8
        XCTAssertEqual(stitcher.height, total)
        let image = try XCTUnwrap(stitcher.makeImage())
        let want = head + rowSlice(content, from: 120, count: (300 - 120) + bodyHeight) + foot
        XCTAssertEqual(try pixels(of: image), expected(want, rows: total))
    }

    func testBidirectionalScrollExtendsBothEndsWithoutDuplicatingMiddle() throws {
        let tall = randomRows(600, seed: 15)
        var stitcher = ScrollStitcher()
        // 从中间 y = 200 开始，先向下滚到 260
        XCTAssertEqual(stitcher.add(frame(rowSlice(tall, from: 200, count: frameHeight))), .first)
        XCTAssertEqual(stitcher.add(frame(rowSlice(tall, from: 260, count: frameHeight))), .appended(rows: 60, offset: 60))
        // 在已截区域内回滚（220）：跳过；回到顶部锚点（200）：duplicate
        XCTAssertEqual(stitcher.add(frame(rowSlice(tall, from: 220, count: frameHeight))), .skipped)
        XCTAssertEqual(stitcher.add(frame(rowSlice(tall, from: 200, count: frameHeight))), .duplicate)
        // 继续向上滚超过起点：150、100
        XCTAssertEqual(stitcher.add(frame(rowSlice(tall, from: 150, count: frameHeight))), .prepended(rows: 50, offset: 50))
        XCTAssertEqual(stitcher.add(frame(rowSlice(tall, from: 100, count: frameHeight))), .prepended(rows: 50, offset: 50))
        // 再滚回底部超过原底部锚点（260 -> 320）
        XCTAssertEqual(stitcher.add(frame(rowSlice(tall, from: 260, count: frameHeight))), .duplicate)
        XCTAssertEqual(stitcher.add(frame(rowSlice(tall, from: 320, count: frameHeight))), .appended(rows: 60, offset: 60))

        let total = 320 + frameHeight - 100
        XCTAssertEqual(stitcher.height, total)
        let image = try XCTUnwrap(stitcher.makeImage())
        let want = rowSlice(tall, from: 100, count: total)
        XCTAssertEqual(try pixels(of: image), expected(want, rows: total))
        // 缩略图在双向多段缓冲下也能正常生成
        let thumb = try XCTUnwrap(stitcher.thumbnail(maxWidth: 16, maxHeight: 100))
        XCTAssertEqual(thumb.height, 100)
    }

    func testScrollUpHeightCapTruncatesSeamlessly() throws {
        let tall = randomRows(600, seed: 16)
        var stitcher = ScrollStitcher(maxHeight: 250)
        var last: ScrollStitcher.Result = .first
        for y in [300, 240, 180, 120, 60] {
            last = stitcher.add(frame(rowSlice(tall, from: y, count: frameHeight)))
            if stitcher.hasReachedLimit { break }
        }
        // y=300 (100) -> y=240 (160) -> y=180 (220) -> y=120 需要 60，只剩 30，应取紧邻 180 上方的 30 行（即 150..<180）
        XCTAssertEqual(last, .limitReached(rows: 30))
        XCTAssertEqual(stitcher.height, 250)
        let image = try XCTUnwrap(stitcher.makeImage())
        let want = rowSlice(tall, from: 150, count: 250)
        XCTAssertEqual(try pixels(of: image), expected(want, rows: 250))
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

    func testBorderHitAndAdjustedSelection() {
        // 上边条总长 216（200 宽 + 两侧各 8pt）
        XCTAssertEqual(ScrollBorderHit.action(for: .top, along: 8, length: 216), .resize(.topLeft))
        XCTAssertEqual(ScrollBorderHit.action(for: .top, along: 208, length: 216), .resize(.topRight))
        XCTAssertEqual(ScrollBorderHit.action(for: .top, along: 108, length: 216), .resize(.top))
        XCTAssertEqual(ScrollBorderHit.action(for: .top, along: 50, length: 216), .move)
        // 左边条总长 200
        XCTAssertEqual(ScrollBorderHit.action(for: .left, along: 100, length: 200), .resize(.left))
        XCTAssertEqual(ScrollBorderHit.action(for: .left, along: 30, length: 200), .move)

        let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let initial = CGRect(x: 100, y: 100, width: 300, height: 400)
        // 移动并夹紧在屏幕内
        let moved = ScrollCaptureRequest.adjustedSelection(
            from: initial, action: .move, start: CGPoint(x: 150, y: 100), current: CGPoint(x: 950, y: 50),
            in: screen, scale: 2)
        XCTAssertEqual(moved, CGRect(x: 700, y: 50, width: 300, height: 400))
        // 拖右下角缩到小于 minSize，应保底 40×40
        let shrunk = ScrollCaptureRequest.adjustedSelection(
            from: initial, action: .resize(.bottomRight), start: CGPoint(x: 400, y: 500), current: CGPoint(x: 110, y: 110),
            in: screen, scale: 2)
        XCTAssertEqual(shrunk.width, ScrollCaptureRequest.minSize)
        XCTAssertEqual(shrunk.height, ScrollCaptureRequest.minSize)
    }

    func testUniformMarginsNotLockedAsFixedHeaderOrFooter() throws {
        // 顶部 30 行纯白留白 + 中间 100 行内容 + 底部 80 行纯白留白 + 更多内容
        let topBlank = [UInt8](repeating: 245, count: 30 * width * 4)
        let middle = randomRows(100, seed: 21)
        let bottomBlank = [UInt8](repeating: 245, count: 80 * width * 4)
        let lower = randomRows(200, seed: 22)
        let tall = topBlank + middle + bottomBlank + lower

        var stitcher = ScrollStitcher()
        // 第一帧在 y=0（顶部 30 行纯白），第二帧滚到 y=10（顶部仍有 20 行纯白）
        XCTAssertEqual(stitcher.add(frame(rowSlice(tall, from: 0, count: frameHeight))), .first)
        XCTAssertEqual(stitcher.add(frame(rowSlice(tall, from: 10, count: frameHeight))), .appended(rows: 10, offset: 10))
        // 纯色留白不应被锁成页眉/页脚
        XCTAssertEqual(stitcher.fixedRows.header, 0)
        XCTAssertEqual(stitcher.fixedRows.footer, 0)
        // 继续滚动到下方的真实内容
        for y in [40, 80, 120, 170, 220] {
            let r = stitcher.add(frame(rowSlice(tall, from: y, count: frameHeight)))
            if case .appended = r {} else { XCTFail("Expected appended at y=\(y), got \(r)") }
        }
        XCTAssertEqual(stitcher.height, 220 + frameHeight)
    }

    func testSubpixelJitterAndInnerScrollbarStillStitch() throws {
        let tall = randomRows(500, seed: 23)
        var stitcher = ScrollStitcher()
        let positions = [0, 40, 85, 130, 180]
        for (idx, y) in positions.enumerated() {
            var bytes = rowSlice(tall, from: y, count: frameHeight)
            // 给所有像素加 ±4 的轻微灰度抖动（模拟亚像素滚动抗锯齿）
            let delta = (idx % 2 == 0) ? 4 : -4
            for i in stride(from: 0, to: bytes.count, by: 4) {
                for c in 0..<3 {
                    let v = Int(bytes[i + c]) + delta
                    bytes[i + c] = UInt8(min(max(v, 0), 255))
                }
            }
            // 在选区内部（倒数第 8..7 列，不在 ignoreRight 内）画变化的滚动条
            for row in 0..<frameHeight {
                for x in (width - 8)..<(width - 6) {
                    let i = (row * width + x) * 4
                    let v: UInt8 = (row >= (idx * 15) && row < (idx * 15 + 30)) ? 120 : 240
                    bytes[i] = v; bytes[i + 1] = v; bytes[i + 2] = v
                }
            }
            let r = stitcher.add(frame(bytes))
            if idx == 0 {
                XCTAssertEqual(r, .first)
            } else {
                XCTAssertEqual(r, .appended(rows: y - positions[idx - 1], offset: y - positions[idx - 1]))
            }
        }
        XCTAssertEqual(stitcher.height, 180 + frameHeight)
    }

    func testHoverHighlightBandStillStitches() throws {
        let tall = randomRows(400, seed: 24)
        var stitcher = ScrollStitcher()
        XCTAssertEqual(stitcher.add(frame(rowSlice(tall, from: 0, count: frameHeight))), .first)
        // 第二帧向下滚 30 行（重叠 70 行），其中 10 行（约 14%）被鼠标 hover 染成高亮色
        var second = rowSlice(tall, from: 30, count: frameHeight)
        for row in 20..<30 {
            for x in 0..<width {
                let i = (row * width + x) * 4
                second[i] = 220; second[i + 1] = 230; second[i + 2] = 250
            }
        }
        XCTAssertEqual(stitcher.add(frame(second)), .appended(rows: 30, offset: 30))
        XCTAssertEqual(stitcher.height, 130)
    }

    func testBlankOverlapAtMaxOffsetDoesNotTieRealMatch() throws {
        // 模拟聊天界面：每段内容之间夹着大于 minOverlap 的纯色空白带。
        // 以前在 d = n - minOverlap 处，纯色空白与纯色空白重合得到 0-miss，会和真正的偏移打成 tie 导致跳帧。
        let blank30 = [UInt8](repeating: 250, count: 30 * width * 4)
        let blockA = randomRows(40, seed: 31)
        let blockB = randomRows(40, seed: 32)
        let blockC = randomRows(40, seed: 33)
        let tall = blank30 + blockA + blank30 + blockB + blank30 + blockC + blank30

        var stitcher = ScrollStitcher()
        let positions = [140, 110, 80, 50, 20, 0]
        for (idx, y) in positions.enumerated() {
            let r = stitcher.add(frame(rowSlice(tall, from: y, count: frameHeight)))
            if idx == 0 {
                XCTAssertEqual(r, .first)
            } else {
                XCTAssertEqual(r, .prepended(rows: positions[idx - 1] - y, offset: positions[idx - 1] - y))
            }
        }
        XCTAssertEqual(stitcher.height, 140 + frameHeight)
        let image = try XCTUnwrap(stitcher.makeImage())
        XCTAssertEqual(try pixels(of: image), expected(tall, rows: 140 + frameHeight))
    }

    func testSparseThinTextRowsStillStitch() throws {
        // 模拟 560px 宽的浅色背景聊天界面：每行只有极稀疏的 1-2px 宽细文字笔画，且文字位置随行号变化。
        let w = 560
        let h = 200
        let totalRows = 500
        var tall = [UInt8](repeating: 250, count: totalRows * w * 4)
        for y in 0..<totalRows {
            // 每 12 行放一段 6 行高的稀疏细字（每次仅 4 个 1px 宽的笔画点），模拟短回复如 "好了"
            if (y % 12) < 6 {
                let textStart = 20 + ((y / 12) * 37) % 200
                for k in 0..<4 {
                    let x = textStart + k * 14 + (y % 5)
                    let i = (y * w + x) * 4
                    tall[i] = 35; tall[i + 1] = 35; tall[i + 2] = 35; tall[i + 3] = 255
                }
            }
        }
        var stitcher = ScrollStitcher(ignoreRight: 32)
        let positions = [260, 220, 175, 130, 85, 40]
        for (idx, y) in positions.enumerated() {
            let slice = Array(tall[(y * w * 4)..<((y + h) * w * 4)])
            let r = stitcher.add(ScrollFrame(width: w, height: h, bytes: slice))
            if idx == 0 {
                XCTAssertEqual(r, .first)
            } else {
                XCTAssertEqual(r, .prepended(rows: positions[idx - 1] - y, offset: positions[idx - 1] - y))
            }
        }
        XCTAssertEqual(stitcher.height, 260 + h - 40)
    }

    func testSubtleLowContrastCardsStillStitch() throws {
        // 模拟纯白背景（255）上的浅灰卡片/气泡（亮度 245，仅差 10），中间夹着不等高间距。
        let w = 400
        let h = 160
        let totalRows = 450
        var tall = [UInt8](repeating: 255, count: totalRows * w * 4)
        // 不同高度、不同水平宽度的浅灰卡片（245）
        let cards: [(y: Int, height: Int, x0: Int, x1: Int)] = [
            (20, 22, 30, 320), (65, 18, 80, 350), (110, 26, 20, 280),
            (165, 20, 60, 340), (210, 24, 40, 300), (265, 18, 90, 360),
            (310, 28, 25, 310), (365, 22, 50, 330), (410, 20, 70, 350),
        ]
        for card in cards {
            for y in card.y..<(card.y + card.height) {
                for x in card.x0..<card.x1 {
                    let i = (y * w + x) * 4
                    tall[i] = 245; tall[i + 1] = 245; tall[i + 2] = 245; tall[i + 3] = 255
                }
            }
        }
        var stitcher = ScrollStitcher(ignoreRight: 16)
        let positions = [0, 35, 75, 120, 165, 210, 255]
        for (idx, y) in positions.enumerated() {
            let slice = Array(tall[(y * w * 4)..<((y + h) * w * 4)])
            let r = stitcher.add(ScrollFrame(width: w, height: h, bytes: slice))
            if idx == 0 {
                XCTAssertEqual(r, .first)
            } else {
                XCTAssertEqual(r, .appended(rows: positions[idx] - positions[idx - 1], offset: positions[idx] - positions[idx - 1]))
            }
        }
        XCTAssertEqual(stitcher.height, 255 + h)
    }
}
