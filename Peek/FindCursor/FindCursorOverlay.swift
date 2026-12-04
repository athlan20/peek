import AppKit
import QuartzCore

/// 指针周围的收缩光圈。一个跟着指针走的透明小窗，不接收鼠标、不抢焦点，在所有桌面和全屏应用上方。
@MainActor
final class FindCursorOverlay {
    static let duration: TimeInterval = 1.0
    private static let maxRadius: CGFloat = 170
    private static let side: CGFloat = maxRadius * 2 + 24

    private var window: NSPanel?
    private var ringView: RingView?
    private var timer: Timer?
    private var startedAt: TimeInterval = 0

    /// 显示（进行中就从头再来）。
    func show() {
        let panel = window ?? makeWindow()
        startedAt = ProcessInfo.processInfo.systemUptime
        ringView?.reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        tick()
        panel.orderFrontRegardless()
        timer?.invalidate()
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func close() {
        timer?.invalidate()
        timer = nil
        window?.orderOut(nil)
    }

    private func tick() {
        let elapsed = ProcessInfo.processInfo.systemUptime - startedAt
        guard elapsed < Self.duration, let window, let ringView else {
            close()
            return
        }
        let p = NSEvent.mouseLocation
        window.setFrameOrigin(NSPoint(x: p.x - Self.side / 2, y: p.y - Self.side / 2))
        ringView.progress = elapsed / Self.duration
        ringView.needsDisplay = true
    }

    private func makeWindow() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: Self.side, height: Self.side),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isReleasedWhenClosed = false
        let view = RingView(frame: NSRect(x: 0, y: 0, width: Self.side, height: Self.side))
        view.maxRadius = Self.maxRadius
        panel.contentView = view
        window = panel
        ringView = view
        return panel
    }
}

/// 画光圈：前 60% 时间从大圈收缩到指针大小，后 40% 淡出。减弱动态效果时不收缩，只淡入淡出。
private final class RingView: NSView {
    var progress: Double = 0
    var maxRadius: CGFloat = 170
    var reduceMotion = false

    private static let minRadius: CGFloat = 22
    private static let color = NSColor(srgbRed: 1.0, green: 0.62, blue: 0.04, alpha: 1)  // 醒目的橙色

    override var isFlipped: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        let t = min(max(progress, 0), 1)
        let radius: CGFloat
        let alpha: CGFloat
        if reduceMotion {
            radius = 44
            alpha = CGFloat(t < 0.2 ? t / 0.2 : (t > 0.7 ? (1 - t) / 0.3 : 1))
        } else {
            let shrink = min(t / 0.6, 1)
            let eased = 1 - pow(1 - shrink, 3)  // easeOutCubic
            radius = maxRadius - (maxRadius - Self.minRadius) * CGFloat(eased)
            alpha = CGFloat(t < 0.6 ? 1 : (1 - t) / 0.4)
        }
        let center = NSPoint(x: bounds.midX, y: bounds.midY)
        let rect = NSRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)

        // 浅色内填充，深浅背景上都能看出范围。
        Self.color.withAlphaComponent(0.18 * alpha).setFill()
        NSBezierPath(ovalIn: rect).fill()

        // 白色外描边 + 橙色主描边：任何背景上都清楚。
        let outline = NSBezierPath(ovalIn: rect)
        outline.lineWidth = 9
        NSColor.white.withAlphaComponent(0.85 * alpha).setStroke()
        outline.stroke()
        let ring = NSBezierPath(ovalIn: rect)
        ring.lineWidth = 5
        Self.color.withAlphaComponent(alpha).setStroke()
        ring.stroke()
    }
}
