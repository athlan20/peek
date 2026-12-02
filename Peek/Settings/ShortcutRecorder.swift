import AppKit
import SwiftUI

/// 快捷键录制按钮：点一下进入录制，按下新组合保存，Esc 取消。
struct ShortcutRecorder: View {
    let combo: KeyCombo
    let onChange: (KeyCombo) -> Void

    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        Button {
            recording ? stop() : start()
        } label: {
            label
                .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                .foregroundStyle(recording ? PanelPalette.networkAccent : PanelPalette.textPrimary)
                .padding(.horizontal, 12)
                .frame(minWidth: 84, minHeight: 26)
                .background {
                    RoundedRectangle(cornerRadius: 7, style: .continuous).fill(PanelPalette.segmentedTrack)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(recording ? PanelPalette.networkAccent : PanelPalette.pillBorder, lineWidth: 1)
                }
        }
        .buttonStyle(.plain)
        .onDisappear { stop() }
    }

    @ViewBuilder private var label: some View {
        if recording { Text("Press shortcut…") } else { Text(verbatim: combo.displayString) }
    }

    private func start() {
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 {  // Esc
                stop()
                return nil
            }
            let candidate = KeyCombo(
                keyCode: UInt32(event.keyCode),
                modifiers: KeyCombo.carbonModifiers(from: event.modifierFlags.intersection(.deviceIndependentFlagsMask)))
            if candidate.isValid {
                onChange(candidate)
                stop()
            }
            return nil  // 录制期间吞掉按键，避免触发别的东西
        }
    }

    private func stop() {
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}
