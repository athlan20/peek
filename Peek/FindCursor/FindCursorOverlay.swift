import AppKit
import QuartzCore

/// 找鼠标的显示层：盖住指针所在屏幕的全屏透明窗，不接收鼠标、不抢焦点，在所有桌面和全屏应用上方。
/// 每次触发按设置里的效果新建一个 `CursorEffect`，动画交给 Core Animation，这里每帧只把指针位置交给效果。
@MainActor
final class FindCursorOverlay {
    private var window: NSPanel?
    private var screenFrame: NSRect = .zero
    private var effect: CursorEffect?
    private var followTimer: Timer?
    private var endsAt: CFTimeInterval = 0

    /// 显示（进行中就从头再来）。`duration` 是总时长（秒），效果整体按比例加速或放慢。
    func show(style: FindCursorStyle, duration: CFTimeInterval) {
        close()
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main
        else { return }
        let panel = window ?? makeWindow()
        screenFrame = screen.frame
        panel.setFrame(screen.frame, display: false)
        guard let root = panel.contentView?.layer else { return }
        root.frame = CGRect(origin: .zero, size: screen.frame.size)

        let effect = style.makeEffect()
        let now = CACurrentMediaTime()
        // 中间垫一层“时钟”：本地时间 = now + (t - now) × speed，效果仍按自己的节奏用 now 排动画，
        // 整体在 duration 内播完。
        let speed = duration > 0 ? effect.duration / duration : 1
        let clock = CALayer()
        clock.frame = root.bounds
        clock.speed = Float(speed)
        clock.timeOffset = now - now * speed
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        root.addSublayer(clock)
        effect.install(in: clock)
        effect.move(to: local(mouse), bounds: clock.bounds)
        Self.applyScale(screen.backingScaleFactor, to: root)
        CATransaction.commit()

        panel.orderFrontRegardless()
        effect.start(at: now, reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        self.effect = effect
        endsAt = now + effect.duration / speed

        let timer = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        followTimer = timer
    }

    func close() {
        followTimer?.invalidate()
        followTimer = nil
        effect = nil
        if let root = window?.contentView?.layer {
            root.sublayers?.forEach { $0.removeAllAnimations(); $0.removeFromSuperlayer() }
        }
        window?.orderOut(nil)
    }

    private func tick() {
        guard let effect, let root = window?.contentView?.layer else { return }
        if CACurrentMediaTime() >= endsAt {
            close()
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        effect.move(to: local(NSEvent.mouseLocation), bounds: root.bounds)
        CATransaction.commit()
    }

    private func local(_ p: NSPoint) -> CGPoint {
        CGPoint(x: p.x - screenFrame.minX, y: p.y - screenFrame.minY)
    }

    private func makeWindow() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isReleasedWhenClosed = false
        let view = NSView()
        view.wantsLayer = true
        panel.contentView = view
        window = panel
        return panel
    }

    private static func applyScale(_ scale: CGFloat, to layer: CALayer) {
        layer.contentsScale = scale
        layer.sublayers?.forEach { applyScale(scale, to: $0) }
        if let mask = layer.mask { applyScale(scale, to: mask) }
    }
}
