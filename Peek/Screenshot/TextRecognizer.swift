import CoreGraphics
import Foundation
import Vision

/// Vision 识别出的一个文本块。坐标是 Vision 的归一化坐标（原点左下，Y 向上）。
struct OCRTextBlock: Equatable, Sendable {
    var text: String
    var boundingBox: CGRect
}

/// 纯逻辑文字识别：系统 Vision，离线运行，支持中英混排。行为见 `docs/screenshot.md` 第 14 节。
enum TextRecognizer {
    /// 优先语言：简体中文、繁体中文、英文。
    static let recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
    /// 任一边小于这个像素数时，先放大并补白边再交给 Vision。
    static let minimumSide: CGFloat = 32

    /// 识别并拼成纯文本。取消或失败时返回空字符串。
    static func recognize(cgImage: CGImage) async -> String {
        guard let blocks = try? await recognizeBlocks(cgImage: cgImage), !Task.isCancelled else { return "" }
        return assembleLines(blocks).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 识别出原始文本块，供 `assembleLines` 排序合并，也方便单元测试。
    static func recognizeBlocks(cgImage: CGImage) async throws -> [OCRTextBlock] {
        let prepared = prepareImage(cgImage)
        try Task.checkCancellation()
        let imageBox = SendableImage(prepared)
        let requestBox = RequestBox()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    if requestBox.isCancelled {
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    let request = VNRecognizeTextRequest()
                    request.recognitionLevel = .accurate
                    request.usesLanguageCorrection = true
                    request.recognitionLanguages = recognitionLanguages
                    if requestBox.install(request) {
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    let handler = VNImageRequestHandler(cgImage: imageBox.image, options: [:])
                    do {
                        try handler.perform([request])
                        guard !requestBox.isCancelled else {
                            continuation.resume(throwing: CancellationError())
                            return
                        }
                        let observations = request.results ?? []
                        var blocks: [OCRTextBlock] = []
                        blocks.reserveCapacity(observations.count)
                        for observation in observations {
                            guard let candidate = observation.topCandidates(1).first else { continue }
                            let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !text.isEmpty else { continue }
                            blocks.append(OCRTextBlock(text: text, boundingBox: observation.boundingBox))
                        }
                        continuation.resume(returning: blocks)
                    } catch {
                        if requestBox.isCancelled || Task.isCancelled {
                            continuation.resume(throwing: CancellationError())
                        } else {
                            continuation.resume(throwing: error)
                        }
                    }
                }
            }
        } onCancel: {
            requestBox.cancel()
        }
    }

    /// 把识别出的文本块按视觉行合并：同一行从左到右用空格连接，行与行从上到下用换行连接。
    static func assembleLines(_ blocks: [OCRTextBlock]) -> String {
        struct Line {
            var boxes: [OCRTextBlock]
            var minY: CGFloat
            var maxY: CGFloat
            var midY: CGFloat { (minY + maxY) / 2 }
        }

        let cleaned = blocks.compactMap { block -> OCRTextBlock? in
            let text = block.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            return OCRTextBlock(text: text, boundingBox: block.boundingBox)
        }
        guard !cleaned.isEmpty else { return "" }

        // Vision 的 Y 轴向上，midY 越大越靠上。
        let sorted = cleaned.sorted { a, b in
            if abs(a.boundingBox.midY - b.boundingBox.midY) > 0.0001 {
                return a.boundingBox.midY > b.boundingBox.midY
            }
            return a.boundingBox.minX < b.boundingBox.minX
        }

        var lines: [Line] = []
        for block in sorted {
            let box = block.boundingBox
            let height = max(box.height, 0.0001)
            var bestIndex: Int?
            var bestOverlap: CGFloat = 0
            for (index, line) in lines.enumerated() {
                let overlap = min(box.maxY, line.maxY) - max(box.minY, line.minY)
                let lineHeight = max(line.maxY - line.minY, 0.0001)
                let minHeight = min(height, lineHeight)
                let overlapRatio = overlap / minHeight
                let centerDistance = abs(box.midY - line.midY)
                let sameLine = overlapRatio >= 0.5 || (overlap > 0 && centerDistance <= minHeight * 0.35)
                if sameLine, overlap > bestOverlap {
                    bestOverlap = overlap
                    bestIndex = index
                }
            }
            if let bestIndex {
                lines[bestIndex].boxes.append(block)
                lines[bestIndex].minY = min(lines[bestIndex].minY, box.minY)
                lines[bestIndex].maxY = max(lines[bestIndex].maxY, box.maxY)
            } else {
                lines.append(Line(boxes: [block], minY: box.minY, maxY: box.maxY))
            }
        }

        let ordered = lines.sorted { a, b in
            if abs(a.midY - b.midY) > 0.0001 { return a.midY > b.midY }
            return a.minY > b.minY
        }
        return ordered.map { line in
            line.boxes
                .sorted { $0.boundingBox.minX < $1.boundingBox.minX }
                .map(\.text)
                .joined(separator: " ")
        }.joined(separator: "\n")
    }

    /// 合并单换行：中文相邻不插空格，英文/数字相邻插空格，空行保留为段落分隔。
    static func mergeLineBreaks(_ text: String) -> String {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let rawLines = normalized.split(separator: "\n", omittingEmptySubsequences: false)

        var paragraphs: [String] = []
        var current = ""
        for rawLine in rawLines {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                if !current.isEmpty {
                    paragraphs.append(current)
                    current = ""
                }
                continue
            }
            if current.isEmpty {
                current = line
            } else if needsSpace(between: current.last, and: line.first) {
                current += " " + line
            } else {
                current += line
            }
        }
        if !current.isEmpty { paragraphs.append(current) }
        return paragraphs.joined(separator: "\n\n")
    }

    // MARK: - 图像预处理

    /// 极小图先等比放大并补一圈白色/中性边框，减少小字漏识别。
    static func prepareImage(_ image: CGImage) -> CGImage {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0 else { return image }
        guard CGFloat(width) < minimumSide || CGFloat(height) < minimumSide else { return image }

        let rawScale = max(minimumSide / CGFloat(width), minimumSide / CGFloat(height))
        let scale = min(max(rawScale, 1), 4)
        let scaledWidth = max(1, Int((CGFloat(width) * scale).rounded(.up)))
        let scaledHeight = max(1, Int((CGFloat(height) * scale).rounded(.up)))
        let padding = 16
        let outWidth = scaledWidth + padding * 2
        let outHeight = scaledHeight + padding * 2
        let space = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let context = CGContext(
            data: nil, width: outWidth, height: outHeight, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return image }
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: outWidth, height: outHeight))
        context.interpolationQuality = .high
        context.draw(
            image,
            in: CGRect(x: padding, y: padding, width: scaledWidth, height: scaledHeight))
        return context.makeImage() ?? image
    }

    // MARK: - 合并换行辅助

    private static func needsSpace(between left: Character?, and right: Character?) -> Bool {
        guard let left, let right else { return false }
        if left.isWhitespace || right.isWhitespace { return false }
        if isCJK(left) || isCJK(right) { return false }
        return true
    }

    private static func isCJK(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first else { return false }
        switch scalar.value {
        case 0x2E80...0x9FFF, 0xF900...0xFAFF, 0xFF00...0xFFEF, 0x20000...0x2FA1F:
            return true
        default:
            return false
        }
    }
}

/// Vision 请求跨线程安装和取消用的锁保护盒子。
private final class RequestBox: @unchecked Sendable {
    private let lock = NSLock()
    private var request: VNRecognizeTextRequest?
    private var cancelled = false

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    /// 返回 true 表示已经取消，不需要再执行请求。
    func install(_ request: VNRecognizeTextRequest) -> Bool {
        lock.lock()
        self.request = request
        let alreadyCancelled = cancelled
        lock.unlock()
        if alreadyCancelled { request.cancel() }
        return alreadyCancelled
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let active = request
        lock.unlock()
        active?.cancel()
    }
}

private struct SendableImage: @unchecked Sendable {
    let image: CGImage

    init(_ image: CGImage) { self.image = image }
}
