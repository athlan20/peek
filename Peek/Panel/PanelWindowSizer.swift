import AppKit
import SwiftUI

/// 让面板窗口跟着内容高度走。`MenuBarExtra(.window)` 打开后内容变高（如展开更新说明）时
/// 不会自己调窗口，内容就在原尺寸窗口里居中，上下两头被裁掉。
/// 放在面板内容的 `.background` 里：它的尺寸就是内容尺寸，变了就改窗口高度，顶边（贴菜单栏）不动。
struct PanelWindowSizer: NSViewRepresentable {
    func makeNSView(context: Context) -> SizingView { SizingView() }
    func updateNSView(_ nsView: SizingView, context: Context) {}

    final class SizingView: NSView {
        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            scheduleResize()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            scheduleResize()
        }

        private func scheduleResize() {
            // 等这一轮布局结束再改窗口，避免在布局过程中递归触发。
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated { self?.resizeWindow() }
            }
        }

        @MainActor private func resizeWindow() {
            guard let window, let contentView = window.contentView else { return }
            let target = bounds.height.rounded(.up)
            let current = contentView.frame.height
            guard target > 0, abs(target - current) >= 1 else { return }
            var frame = window.frame
            let delta = target - current
            frame.size.height += delta
            frame.origin.y -= delta
            window.setFrame(frame, display: true, animate: false)
        }
    }
}
