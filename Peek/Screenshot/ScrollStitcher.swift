import CoreGraphics
import Foundation

// 滚动截图的拼接逻辑：只看像素，不依赖 ScreenCaptureKit。行为见 `docs/screenshot.md` 第 13 节。

/// 一帧像素：BGRA（小端 32 位，alpha 忽略），紧密排列，每行 `width * 4` 字节。
struct ScrollFrame {
    static let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue

    let width: Int
    let height: Int
    var bytes: [UInt8]

    init(width: Int, height: Int, bytes: [UInt8]) {
        precondition(bytes.count == width * height * 4)
        self.width = width
        self.height = height
        self.bytes = bytes
    }

    /// 把任意 CGImage 画进固定格式的缓冲。
    init?(cgImage: CGImage) {
        let w = cgImage.width, h = cgImage.height
        guard w > 0, h > 0 else { return nil }
        var data = [UInt8](repeating: 0, count: w * h * 4)
        let ok = data.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(
                data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: Self.bitmapInfo)
            else { return false }
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        self.init(width: w, height: h, bytes: data)
    }
}

/// 把一帧一帧的向下滚动画面拼成长图。
///
/// - 每帧只和“上一张被接受的帧”比较偏移，被接受时只追加底部的新行，内存约等于输出本身。
/// - 页眉页脚（上下始终不动的行）在第二个有效帧到来时确定，结果里各出现一次。
/// - 向上滚动、偏移不可靠（并列、重叠太少、不匹配太多）的帧跳过，不会错拼。
struct ScrollStitcher {
    enum Result: Equatable {
        /// 第一帧。
        case first
        /// 接受并追加了 `rows` 行新内容，偏移为 `offset` 行。
        case appended(rows: Int, offset: Int)
        /// 和上一接受帧一样（偏移 0）：丢弃。
        case duplicate
        /// 向上滚动或匹配不可靠：丢弃。
        case skipped
        /// 到达高度上限：追加了 `rows` 行（可能为 0），之后不再接受。
        case limitReached(rows: Int)
    }

    /// 默认高度上限（像素）。
    static let defaultMaxHeight = 30000
    /// 页眉页脚合计最多占帧高的比例（分子 / 分母）。
    private static let fixedLimit = (2, 3)
    /// 并列检查和重叠要求。
    private static let minContentRows = 3

    let maxHeight: Int
    /// 比较时忽略的最右侧像素数（浮动滚动条）。
    let ignoreRight: Int

    private(set) var width = 0
    private var frameHeight = 0
    private var rowBytes = 0
    private var header = 0
    private var footer = 0
    private var locked = false
    private var limitHit = false
    private var buffer: [UInt8] = []
    private var footerBytes: [UInt8] = []
    /// 上一张被接受的帧每行的指纹。
    private var lastPrints: [UInt64] = []

    init(maxHeight: Int = ScrollStitcher.defaultMaxHeight, ignoreRight: Int = 0) {
        self.maxHeight = maxHeight
        self.ignoreRight = max(ignoreRight, 0)
    }

    /// 当前输出高度（像素，含已确定的页脚）。
    var height: Int { rowBytes == 0 ? 0 : buffer.count / rowBytes + footer }
    var isEmpty: Bool { buffer.isEmpty }
    var hasReachedLimit: Bool { limitHit }
    /// 已确定的页眉、页脚行数（测试用）。
    var fixedRows: (header: Int, footer: Int) { (header, footer) }

    // MARK: - 加帧

    @discardableResult
    mutating func add(_ image: CGImage) -> Result {
        guard let frame = ScrollFrame(cgImage: image) else { return .skipped }
        return add(frame)
    }

    @discardableResult
    mutating func add(_ frame: ScrollFrame) -> Result {
        if limitHit { return .limitReached(rows: 0) }
        if buffer.isEmpty {
            width = frame.width
            frameHeight = frame.height
            rowBytes = frame.width * 4
            buffer = frame.bytes
            lastPrints = fingerprints(frame)
            return .first
        }
        guard frame.width == width, frame.height == frameHeight else { return .skipped }
        let prints = fingerprints(frame)
        let h = frameHeight

        // 整帧几乎一样：没有新内容。
        if Self.mismatches(lastPrints, prints, shift: 0, count: h) <= h / 100 { return .duplicate }

        var top = header, bottom = footer
        if !locked {
            (top, bottom) = detectFixed(prints)
        }
        let n = h - top - bottom
        let minOverlap = max(8, n / 8)
        guard n >= 16, n - minOverlap >= 1 else { return .skipped }
        let previous = Array(lastPrints[top..<(top + n)])
        let current = Array(prints[top..<(top + n)])
        if Self.mismatches(previous, current, shift: 0, count: n) <= n / 100 { return .duplicate }
        guard let offset = Self.bestOffset(previous: previous, current: current, minOverlap: minOverlap) else {
            return .skipped
        }

        if !locked {
            locked = true
            header = top
            footer = bottom
            // 第一帧原样放在缓冲里，页脚此时才从缓冲里拿掉（以后只在出图时追加一次）。
            buffer.removeLast(bottom * rowBytes)
        }
        footerBytes = bottom == 0 ? [] : Array(frame.bytes[((h - bottom) * rowBytes)...])
        lastPrints = prints

        var rows = offset
        let room = maxHeight - (buffer.count / rowBytes + footer)
        var reached = false
        if rows >= room {
            rows = max(room, 0)
            reached = true
        }
        let start = (top + n - offset) * rowBytes
        buffer.append(contentsOf: frame.bytes[start..<(start + rows * rowBytes)])
        if reached {
            limitHit = true
            return .limitReached(rows: rows)
        }
        return .appended(rows: rows, offset: offset)
    }

    // MARK: - 页眉页脚

    private func detectFixed(_ new: [UInt64]) -> (Int, Int) {
        let h = frameHeight
        var top = 0
        while top < h, lastPrints[top] == new[top] { top += 1 }
        var bottom = 0
        while bottom < h - top, lastPrints[h - 1 - bottom] == new[h - 1 - bottom] { bottom += 1 }
        let limit = h * Self.fixedLimit.0 / Self.fixedLimit.1
        if top + bottom > limit {
            let scaledTop = top * limit / (top + bottom)
            bottom = limit - scaledTop
            top = scaledTop
        }
        return (top, bottom)
    }

    // MARK: - 偏移匹配

    /// 数 `a[i + shift] != b[i]` 的行数（i 取 0..<count）。
    static func mismatches(_ a: [UInt64], _ b: [UInt64], shift: Int, count: Int) -> Int {
        var m = 0
        for i in 0..<count where a[i + shift] != b[i] { m += 1 }
        return m
    }

    /// 在 1...(n - minOverlap) 里找新帧相对上一帧向下滚动的行数。找不到或有并列返回 nil。
    static func bestOffset(previous: [UInt64], current: [UInt64], minOverlap: Int) -> Int? {
        let n = previous.count
        guard n == current.count, n > minOverlap else { return nil }
        var best = -1
        var bestMiss = Int.max
        var tie = false
        previous.withUnsafeBufferPointer { p in
            current.withUnsafeBufferPointer { q in
                for d in 1...(n - minOverlap) {
                    let overlap = n - d
                    let cutoff = min(overlap / 10, bestMiss)
                    var miss = 0
                    var i = 0
                    while i < overlap {
                        if p[i + d] != q[i] {
                            miss += 1
                            if miss > cutoff { break }
                        }
                        i += 1
                    }
                    guard miss <= cutoff else { continue }
                    if miss < bestMiss {
                        bestMiss = miss
                        best = d
                        tie = false
                    } else if miss == bestMiss {
                        tie = true
                    }
                }
            }
        }
        guard best > 0, !tie else { return nil }
        // 重叠里要有足够多“有内容变化”的匹配行，纯色区域不算数。
        var content = 0
        for i in 1..<(n - best) where current[i] != current[i - 1] && previous[i + best] == current[i] { content += 1 }
        return content >= minContentRows ? best : nil
    }

    // MARK: - 指纹

    private func fingerprints(_ frame: ScrollFrame) -> [UInt64] {
        let w = frame.width
        let used = max(w - ignoreRight, 1)
        var out = [UInt64](repeating: 0, count: frame.height)
        frame.bytes.withUnsafeBytes { raw in
            let pixels = raw.bindMemory(to: UInt32.self)
            for y in 0..<frame.height {
                var hash: UInt64 = 0xcbf2_9ce4_8422_2325
                let base = y * w
                for x in 0..<used {
                    // 丢掉每通道低 2 位（含忽略的 alpha），容忍轻微色阶抖动。
                    hash = (hash ^ UInt64(pixels[base + x] & 0x00FC_FCFC)) &* 0x100_0000_01b3
                }
                out[y] = hash
            }
        }
        return out
    }

    // MARK: - 输出

    /// 最终长图：缓冲加页脚。
    func makeImage() -> CGImage? {
        guard !buffer.isEmpty else { return nil }
        var data = buffer
        data.append(contentsOf: footerBytes)
        return Self.image(from: data, width: width, height: height)
    }

    private static func image(from data: [UInt8], width: Int, height: Int) -> CGImage? {
        guard let provider = CGDataProvider(data: Data(data) as CFData) else { return nil }
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: ScrollFrame.bitmapInfo),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// 缩略图：直接从缓冲采样（2×2 取平均），不复制整张图。等比缩放到 `maxWidth × maxHeight` 内，不放大。
    func thumbnail(maxWidth: Int, maxHeight: Int) -> CGImage? {
        let total = height
        guard total > 0, width > 0, maxWidth > 0, maxHeight > 0 else { return nil }
        let scale = min(1, min(Double(maxWidth) / Double(width), Double(maxHeight) / Double(total)))
        let tw = max(1, Int((Double(width) * scale).rounded()))
        let th = max(1, Int((Double(total) * scale).rounded()))
        var out = [UInt8](repeating: 0, count: tw * th * 4)
        let bufferRows = buffer.count / rowBytes
        buffer.withUnsafeBytes { body in
            footerBytes.withUnsafeBytes { foot in
                func pixel(_ x: Int, _ row: Int) -> (Int, Int, Int) {
                    let r = min(row, total - 1)
                    let c = min(x, width - 1)
                    let src = r < bufferRows ? body : foot
                    let index = (r < bufferRows ? r : r - bufferRows) * rowBytes + c * 4
                    return (Int(src[index]), Int(src[index + 1]), Int(src[index + 2]))
                }
                for ty in 0..<th {
                    let y0 = Int(Double(ty) / scale), y1 = Int(Double(ty) / scale + 0.5 / scale)
                    for tx in 0..<tw {
                        let x0 = Int(Double(tx) / scale), x1 = Int(Double(tx) / scale + 0.5 / scale)
                        var sum = (0, 0, 0)
                        for (x, y) in [(x0, y0), (x1, y0), (x0, y1), (x1, y1)] {
                            let p = pixel(x, y)
                            sum = (sum.0 + p.0, sum.1 + p.1, sum.2 + p.2)
                        }
                        let o = (ty * tw + tx) * 4
                        out[o] = UInt8(sum.0 / 4)
                        out[o + 1] = UInt8(sum.1 / 4)
                        out[o + 2] = UInt8(sum.2 / 4)
                        out[o + 3] = 255
                    }
                }
            }
        }
        return Self.image(from: out, width: tw, height: th)
    }
}
