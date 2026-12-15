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

/// 把一帧一帧的纵向滚动画面（向下或向上）拼成长图。
///
/// - 同时维护最顶部和最底部两张接受帧：向下滚超过底部时往底部追加，向上滚超过顶部时往顶部追加；内存约等于输出本身。
/// - 页眉页脚（上下始终不动的行）在第二个有效帧到来时确定，结果里各出现一次。
/// - 已拼区域内的回滚、偏移不可靠（并列、重叠太少、不匹配太多）的帧跳过，不会错拼。
struct ScrollStitcher {
    enum Result: Equatable {
        /// 第一帧。
        case first
        /// 向下接受并追加了 `rows` 行新内容，偏移为 `offset` 行。
        case appended(rows: Int, offset: Int)
        /// 向上接受并在顶部插入了 `rows` 行新内容，偏移为 `offset` 行。
        case prepended(rows: Int, offset: Int)
        /// 和最顶部或最底部接受帧一样（偏移 0）：丢弃。
        case duplicate
        /// 在已截区域内回滚或匹配不可靠：丢弃。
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
    /// 每行最大水平分桶数（每桶存 2 字节：桶内所有像素的最小亮度与最大亮度，完整保留 1px 细文字）。
    private static let maxBucketCount = 64
    /// 两帧匹配时单桶 min/max 允许的最大亮度差（容忍亚像素抗锯齿微变，同时保留浅灰气泡/卡片边界）。
    private static let matchTolerance = 8
    /// 两帧匹配时单行允许超出容差的桶数（容忍选区内部约 2 个桶宽的浮动滚动条/光标，不吞没短文字行）。
    private static let maxOutlierBuckets = 2
    /// 相邻行内容变化检测阈值（低至 6 即可捕捉浅灰气泡、代码块与弱对比文字）。
    private static let contentDiffThreshold = 6

    let maxHeight: Int
    /// 比较时忽略的最右侧像素数（浮动滚动条）。
    let ignoreRight: Int

    private(set) var width = 0
    private var frameHeight = 0
    private var rowBytes = 0
    private var bucketCount = 0
    private var rowFeatureStride: Int { bucketCount * 2 }
    private var header = 0
    private var footer = 0
    private var locked = false
    private var limitHit = false
    private var headerBytes: [UInt8] = []
    /// 向上追加的像素段，按追加顺序存放（最新在末尾，出图时逆序拼接）。
    private var topSegments: [[UInt8]] = []
    private var topRowCount = 0
    /// 未锁定时存完整第一帧；锁定后存第一帧活动区及后续向下追加的行。
    private var bottomBody: [UInt8] = []
    private var footerBytes: [UInt8] = []
    /// 最顶部被接受帧的每行特征（`frameHeight * rowFeatureStride` 字节）。
    private var topFeatures: [UInt8] = []
    /// 最底部被接受帧的每行特征（`frameHeight * rowFeatureStride` 字节）。
    private var bottomFeatures: [UInt8] = []
    /// 最顶部被接受帧每行是否相对上一行有内容变化（预计算，避免匹配循环重复扫描）。
    private var topHasChange: [Bool] = []
    /// 最底部被接受帧每行是否相对上一行有内容变化。
    private var bottomHasChange: [Bool] = []

    init(maxHeight: Int = ScrollStitcher.defaultMaxHeight, ignoreRight: Int = 0) {
        self.maxHeight = maxHeight
        self.ignoreRight = max(ignoreRight, 0)
    }

    /// 当前输出高度（像素，含已确定的页眉页脚）。
    var height: Int { rowBytes == 0 ? 0 : header + topRowCount + bottomBody.count / rowBytes + footer }
    var isEmpty: Bool { bottomBody.isEmpty }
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
        if bottomBody.isEmpty {
            width = frame.width
            frameHeight = frame.height
            rowBytes = frame.width * 4
            bucketCount = min(Self.maxBucketCount, max(frame.width - ignoreRight, 1))
            bottomBody = frame.bytes
            let (feats, changes) = extractFeatures(frame)
            topFeatures = feats
            bottomFeatures = feats
            topHasChange = changes
            bottomHasChange = changes
            return .first
        }
        guard frame.width == width, frame.height == frameHeight else { return .skipped }
        let (feats, changes) = extractFeatures(frame)
        let h = frameHeight
        let buckets = bucketCount

        // 整帧和最底部或最顶部几乎一样：没有新内容。
        if Self.mismatches(bottomFeatures, feats, startA: 0, startB: 0, count: h, buckets: buckets) <= h / 100
            || Self.mismatches(topFeatures, feats, startA: 0, startB: 0, count: h, buckets: buckets) <= h / 100
        {
            return .duplicate
        }

        var top = header, bottom = footer
        if !locked {
            (top, bottom) = detectFixed(feats)
        }
        let n = h - top - bottom
        let minOverlap = max(8, n / 8)
        guard n >= 16, n - minOverlap >= 1 else { return .skipped }
        if Self.mismatches(bottomFeatures, feats, startA: top, startB: top, count: n, buckets: buckets) <= n / 100
            || Self.mismatches(topFeatures, feats, startA: top, startB: top, count: n, buckets: buckets) <= n / 100
        {
            return .duplicate
        }

        let downMatch = Self.bestMatch(
            previous: bottomFeatures, prevStart: top,
            current: feats, currStart: top, currChanges: changes,
            count: n, minOverlap: minOverlap, buckets: buckets)
        let upMatch = Self.bestMatch(
            previous: feats, prevStart: top,
            current: topFeatures, currStart: top, currChanges: topHasChange,
            count: n, minOverlap: minOverlap, buckets: buckets)

        enum MatchDirection {
            case down(Int)
            case up(Int)
        }
        let direction: MatchDirection
        switch (downMatch, upMatch) {
        case let (d?, nil):
            direction = .down(d.offset)
        case let (nil, u?):
            direction = .up(u.offset)
        case let (d?, u?):
            let downCross = d.mismatches * (n - u.offset)
            let upCross = u.mismatches * (n - d.offset)
            if downCross < upCross {
                direction = .down(d.offset)
            } else if upCross < downCross {
                direction = .up(u.offset)
            } else if d.content > u.content {
                direction = .down(d.offset)
            } else if u.content > d.content {
                direction = .up(u.offset)
            } else {
                return .skipped
            }
        case (nil, nil):
            return .skipped
        }

        if !locked {
            locked = true
            header = top
            footer = bottom
            // 第一帧原样放在 bottomBody 里，此时拆出页眉和页脚。
            let headerLen = top * rowBytes
            let footerLen = bottom * rowBytes
            headerBytes = headerLen == 0 ? [] : Array(bottomBody[..<headerLen])
            footerBytes = footerLen == 0 ? [] : Array(bottomBody[(bottomBody.count - footerLen)...])
            bottomBody = Array(bottomBody[headerLen..<(bottomBody.count - footerLen)])
        }

        let room = maxHeight - height
        switch direction {
        case .down(let offset):
            footerBytes = bottom == 0 ? [] : Array(frame.bytes[((h - bottom) * rowBytes)...])
            bottomFeatures = feats
            bottomHasChange = changes
            var rows = offset
            var reached = false
            if rows >= room {
                rows = max(room, 0)
                reached = true
            }
            let start = (top + n - offset) * rowBytes
            bottomBody.append(contentsOf: frame.bytes[start..<(start + rows * rowBytes)])
            if reached {
                limitHit = true
                return .limitReached(rows: rows)
            }
            return .appended(rows: rows, offset: offset)

        case .up(let offset):
            headerBytes = top == 0 ? [] : Array(frame.bytes[..<(top * rowBytes)])
            topFeatures = feats
            topHasChange = changes
            var rows = offset
            var reached = false
            if rows >= room {
                rows = max(room, 0)
                reached = true
            }
            // 截断时取紧邻原顶部上方的 rows 行，避免出现断层。
            let start = (top + offset - rows) * rowBytes
            if rows > 0 {
                topSegments.append(Array(frame.bytes[start..<(start + rows * rowBytes)]))
                topRowCount += rows
            }
            if reached {
                limitHit = true
                return .limitReached(rows: rows)
            }
            return .prepended(rows: rows, offset: offset)
        }
    }

    // MARK: - 页眉页脚

    private func detectFixed(_ new: [UInt8]) -> (Int, Int) {
        let h = frameHeight
        let buckets = bucketCount
        var top = 0
        var bottom = 0
        bottomFeatures.withUnsafeBufferPointer { a in
            new.withUnsafeBufferPointer { b in
                while top < h, Self.rowsMatch(a, rowA: top, b, rowB: top, buckets: buckets) { top += 1 }
                while bottom < h - top, Self.rowsMatch(a, rowA: h - 1 - bottom, b, rowB: h - 1 - bottom, buckets: buckets) { bottom += 1 }
            }
        }
        // 退回紧贴活动区的纯色留白行，避免把空白边距误锁成固定页眉/页脚。
        while top > 0, Self.isUniformRow(bottomFeatures, row: top - 1, buckets: buckets) { top -= 1 }
        while bottom > 0, Self.isUniformRow(bottomFeatures, row: h - bottom, buckets: buckets) { bottom -= 1 }

        let limit = h * Self.fixedLimit.0 / Self.fixedLimit.1
        if top + bottom > limit {
            let scaledTop = top * limit / (top + bottom)
            bottom = limit - scaledTop
            top = scaledTop
        }
        return (top, bottom)
    }

    // MARK: - 偏移匹配

    @inline(__always)
    private static func rowsMatch(
        _ a: UnsafeBufferPointer<UInt8>, rowA: Int,
        _ b: UnsafeBufferPointer<UInt8>, rowB: Int,
        buckets: Int
    ) -> Bool {
        let stride = buckets * 2
        let offA = rowA * stride
        let offB = rowB * stride
        var outliers = 0
        for bIdx in 0..<buckets {
            let k = bIdx * 2
            let dMin = Int(a[offA + k]) - Int(b[offB + k])
            let dMax = Int(a[offA + k + 1]) - Int(b[offB + k + 1])
            if dMin > matchTolerance || dMin < -matchTolerance || dMax > matchTolerance || dMax < -matchTolerance {
                outliers += 1
                if outliers > maxOutlierBuckets { return false }
            }
        }
        return true
    }

    /// 严格检测相邻两行是否存在可见内容差异（哪怕仅占 1 个桶的短字/细线）。
    @inline(__always)
    private static func rowsHaveContentChange(
        _ f: UnsafeBufferPointer<UInt8>, rowA: Int, rowB: Int, buckets: Int
    ) -> Bool {
        let stride = buckets * 2
        let offA = rowA * stride
        let offB = rowB * stride
        for i in 0..<stride {
            let diff = Int(f[offA + i]) - Int(f[offB + i])
            if diff > contentDiffThreshold || diff < -contentDiffThreshold { return true }
        }
        return false
    }

    private static func isUniformRow(_ features: [UInt8], row: Int, buckets: Int) -> Bool {
        let off = row * buckets * 2
        var lo = features[off], hi = features[off + 1]
        for bIdx in 1..<buckets {
            let k = off + bIdx * 2
            if features[k] < lo { lo = features[k] }
            if features[k + 1] > hi { hi = features[k + 1] }
        }
        return Int(hi) - Int(lo) <= 8
    }

    private static func mismatches(_ a: [UInt8], _ b: [UInt8], startA: Int, startB: Int, count: Int, buckets: Int) -> Int {
        a.withUnsafeBufferPointer { pa in
            b.withUnsafeBufferPointer { pb in
                var m = 0
                for i in 0..<count where !rowsMatch(pa, rowA: startA + i, pb, rowB: startB + i, buckets: buckets) { m += 1 }
                return m
            }
        }
    }

    private static func bestMatch(
        previous: [UInt8], prevStart: Int,
        current: [UInt8], currStart: Int, currChanges: [Bool],
        count n: Int, minOverlap: Int, buckets: Int
    ) -> (offset: Int, mismatches: Int, content: Int)? {
        guard n > minOverlap else { return nil }

        // 收集活动区内有内容变化的行索引，作为粗搜锚点（最多取 32 个均匀锚点）。
        var changeRows: [Int] = []
        changeRows.reserveCapacity(n)
        for i in 1..<n where currChanges[currStart + i] {
            changeRows.append(i)
        }
        guard changeRows.count >= minContentRows else { return nil }

        let maxAnchors = 32
        let anchors: [Int]
        if changeRows.count <= maxAnchors {
            anchors = changeRows
        } else {
            var sampled: [Int] = []
            sampled.reserveCapacity(maxAnchors)
            for k in 0..<maxAnchors {
                sampled.append(changeRows[k * (changeRows.count - 1) / (maxAnchors - 1)])
            }
            anchors = sampled
        }

        // 阶段 1：用锚点行做快速粗搜，选出不匹配率最低的前 8 个候选偏移 d。
        struct CoarseCandidate {
            let d: Int
            let miss: Int
            let checked: Int
        }
        var topCandidates: [CoarseCandidate] = []
        topCandidates.reserveCapacity(9)
        let maxCandidates = 8

        previous.withUnsafeBufferPointer { p in
            current.withUnsafeBufferPointer { q in
                for d in 1...(n - minOverlap) {
                    let overlap = n - d
                    var checked = 0
                    var miss = 0
                    var limit = 2
                    for a in anchors {
                        if a >= overlap { break }
                        checked += 1
                        limit = checked / 3 + 2
                        if !rowsMatch(p, rowA: prevStart + a + d, q, rowB: currStart + a, buckets: buckets) {
                            miss += 1
                            if miss > limit { break }
                        }
                    }
                    guard checked >= minContentRows, miss <= limit else { continue }
                    let cand = CoarseCandidate(d: d, miss: miss, checked: checked)
                    if topCandidates.count < maxCandidates {
                        topCandidates.append(cand)
                        topCandidates.sort {
                            let l = $0.miss * $1.checked
                            let r = $1.miss * $0.checked
                            return l != r ? l < r : $0.checked > $1.checked
                        }
                    } else if let worst = topCandidates.last {
                        let l = cand.miss * worst.checked
                        let r = worst.miss * cand.checked
                        if l < r || (l == r && cand.checked > worst.checked) {
                            topCandidates[maxCandidates - 1] = cand
                            topCandidates.sort {
                                let a = $0.miss * $1.checked
                                let b = $1.miss * $0.checked
                                return a != b ? a < b : $0.checked > $1.checked
                            }
                        }
                    }
                }
            }
        }
        guard !topCandidates.isEmpty else { return nil }

        // 阶段 2：对粗搜胜出的候选偏移做完整逐行精确验证。
        var bestD = -1
        var bestMiss = Int.max
        var bestOverlap = 1
        var bestContent = 0
        var tie = false

        previous.withUnsafeBufferPointer { p in
            current.withUnsafeBufferPointer { q in
                for cand in topCandidates {
                    let d = cand.d
                    let overlap = n - d
                    let cutoff = overlap / 5
                    var miss = 0
                    var content = 0
                    var i = 0
                    while i < overlap {
                        if rowsMatch(p, rowA: prevStart + i + d, q, rowB: currStart + i, buckets: buckets) {
                            if i > 0, currChanges[currStart + i] {
                                content += 1
                            }
                        } else {
                            miss += 1
                            if miss > cutoff { break }
                        }
                        i += 1
                    }
                    guard miss <= cutoff, content >= minContentRows, miss <= content else { continue }

                    if bestD < 0 {
                        bestD = d
                        bestMiss = miss
                        bestOverlap = overlap
                        bestContent = content
                        tie = false
                    } else {
                        let lhs = miss * bestOverlap
                        let rhs = bestMiss * overlap
                        if lhs < rhs || (lhs == rhs && content > bestContent) {
                            bestD = d
                            bestMiss = miss
                            bestOverlap = overlap
                            bestContent = content
                            tie = false
                        } else if lhs == rhs && content == bestContent {
                            tie = true
                        }
                    }
                }
            }
        }
        guard bestD > 0, !tie else { return nil }
        return (bestD, bestMiss, bestContent)
    }

    // MARK: - 行特征提取

    private func extractFeatures(_ frame: ScrollFrame) -> ([UInt8], [Bool]) {
        let w = frame.width
        let h = frame.height
        let used = max(w - ignoreRight, 1)
        let buckets = bucketCount
        let stride = rowFeatureStride
        var out = [UInt8](repeating: 0, count: h * stride)

        // 预先算好每个桶的像素起止列，扫描全像素保留 1px 细文字极值。
        var startX = [Int](repeating: 0, count: buckets)
        var endX = [Int](repeating: 0, count: buckets)
        for b in 0..<buckets {
            let x0 = b * used / buckets
            let x1 = max(x0 + 1, (b + 1) * used / buckets)
            startX[b] = min(x0, used - 1)
            endX[b] = min(x1, used)
        }

        frame.bytes.withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            for y in 0..<h {
                let rowOff = y * w * 4
                let outOff = y * stride
                for b in 0..<buckets {
                    let x0 = startX[b]
                    let x1 = endX[b]
                    var lo: UInt8 = 255
                    var hi: UInt8 = 0
                    var x = x0
                    while x < x1 {
                        let p = rowOff + x * 4
                        let luma = UInt8((Int(bytes[p]) + (Int(bytes[p + 1]) << 1) + Int(bytes[p + 2])) >> 2)
                        if luma < lo { lo = luma }
                        if luma > hi { hi = luma }
                        x += 1
                    }
                    out[outOff + b * 2] = lo
                    out[outOff + b * 2 + 1] = hi
                }
            }
        }

        var changes = [Bool](repeating: false, count: h)
        if h > 1 {
            out.withUnsafeBufferPointer { buf in
                for y in 1..<h {
                    changes[y] = Self.rowsHaveContentChange(buf, rowA: y, rowB: y - 1, buckets: buckets)
                }
            }
        }
        return (out, changes)
    }

    // MARK: - 输出

    /// 最终长图：页眉 + 顶部追加段 + 主体 + 页脚。
    func makeImage() -> CGImage? {
        guard !bottomBody.isEmpty else { return nil }
        var data = [UInt8]()
        data.reserveCapacity(height * rowBytes)
        data.append(contentsOf: headerBytes)
        for seg in topSegments.reversed() {
            data.append(contentsOf: seg)
        }
        data.append(contentsOf: bottomBody)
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

    /// 缩略图：直接从各段缓冲采样（2×2 取平均），不复制整张图。等比缩放到 `maxWidth × maxHeight` 内，不放大。
    func thumbnail(maxWidth: Int, maxHeight: Int) -> CGImage? {
        let total = height
        guard total > 0, width > 0, maxWidth > 0, maxHeight > 0 else { return nil }
        let scale = min(1, min(Double(maxWidth) / Double(width), Double(maxHeight) / Double(total)))
        let tw = max(1, Int((Double(width) * scale).rounded()))
        let th = max(1, Int((Double(total) * scale).rounded()))

        // 按从上到下收集非空段及各自结束行号，便于二分定位。
        var segments: [[UInt8]] = []
        var endRows: [Int] = []
        var cursor = 0
        func appendSegment(_ seg: [UInt8]) {
            guard !seg.isEmpty else { return }
            segments.append(seg)
            cursor += seg.count / rowBytes
            endRows.append(cursor)
        }
        appendSegment(headerBytes)
        for seg in topSegments.reversed() { appendSegment(seg) }
        appendSegment(bottomBody)
        appendSegment(footerBytes)
        guard !segments.isEmpty else { return nil }

        func locate(_ row: Int) -> (seg: Int, localRow: Int) {
            let r = min(row, total - 1)
            var lo = 0, hi = endRows.count - 1
            while lo < hi {
                let mid = (lo + hi) / 2
                if r < endRows[mid] { hi = mid } else { lo = mid + 1 }
            }
            let start = lo == 0 ? 0 : endRows[lo - 1]
            return (lo, r - start)
        }

        var out = [UInt8](repeating: 0, count: tw * th * 4)
        for ty in 0..<th {
            let y0 = Int(Double(ty) / scale), y1 = Int(Double(ty) / scale + 0.5 / scale)
            let loc0 = locate(y0), loc1 = locate(y1)
            let seg0 = segments[loc0.seg], seg1 = segments[loc1.seg]
            let row0Base = loc0.localRow * rowBytes
            let row1Base = loc1.localRow * rowBytes
            for tx in 0..<tw {
                let x0 = min(Int(Double(tx) / scale), width - 1) * 4
                let x1 = min(Int(Double(tx) / scale + 0.5 / scale), width - 1) * 4
                let i00 = row0Base + x0, i10 = row0Base + x1
                let i01 = row1Base + x0, i11 = row1Base + x1
                let b = Int(seg0[i00]) + Int(seg0[i10]) + Int(seg1[i01]) + Int(seg1[i11])
                let g = Int(seg0[i00 + 1]) + Int(seg0[i10 + 1]) + Int(seg1[i01 + 1]) + Int(seg1[i11 + 1])
                let r = Int(seg0[i00 + 2]) + Int(seg0[i10 + 2]) + Int(seg1[i01 + 2]) + Int(seg1[i11 + 2])
                let o = (ty * tw + tx) * 4
                out[o] = UInt8(b / 4)
                out[o + 1] = UInt8(g / 4)
                out[o + 2] = UInt8(r / 4)
                out[o + 3] = 255
            }
        }
        return Self.image(from: out, width: tw, height: th)
    }
}
