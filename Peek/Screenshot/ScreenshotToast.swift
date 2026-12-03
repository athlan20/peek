import AppKit
import SwiftUI

/// 复制完成后的轻提示：截图遮罩关掉以后还要留一会儿，所以用独立的无边框浮层，
/// 不抢焦点、不接鼠标，约 1 秒后淡出。
@MainActor
enum ScreenshotToast {
    private static var panel: NSPanel?
    private static var hideWork: DispatchWorkItem?

    /// 在 `center`（屏幕坐标）处显示提示。
    static func show(_ message: LocalizedStringKey, at center: CGPoint) {
        hideWork?.cancel()
        panel?.orderOut(nil)

        let host = NSHostingView(rootView: ToastView(message: message))
        let size = host.fittingSize
        var frame = CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2,
                           width: size.width, height: size.height)
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(center) }) ?? NSScreen.main {
            let bounds = screen.visibleFrame.insetBy(dx: 8, dy: 8)
            frame.origin.x = min(max(frame.minX, bounds.minX), bounds.maxX - frame.width)
            frame.origin.y = min(max(frame.minY, bounds.minY), bounds.maxY - frame.height)
        }

        let toast = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        toast.isOpaque = false
        toast.backgroundColor = .clear
        toast.hasShadow = true
        toast.level = .statusBar
        toast.ignoresMouseEvents = true
        toast.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle]
        toast.isReleasedWhenClosed = false
        toast.contentView = host
        toast.alphaValue = 1
        toast.orderFrontRegardless()
        panel = toast

        let work = DispatchWorkItem {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.25
                toast.animator().alphaValue = 0
            }, completionHandler: {
                MainActor.assumeIsolated {
                    toast.orderOut(nil)
                    if panel === toast { panel = nil }
                }
            })
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9, execute: work)
    }
}

private struct ToastView: View {
    let message: LocalizedStringKey

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "doc.on.doc")
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(PanelPalette.networkAccent)
            Text(message)
                .font(.system(size: 13))
                .foregroundStyle(PanelPalette.textPrimary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(PanelPalette.overlayBackground)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(PanelPalette.networkAccent.opacity(0.5), lineWidth: 1)
        }
        .fixedSize()
    }
}
