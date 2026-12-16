import AppKit
import SwiftUI

/// 点击菜单栏图标弹出的主面板：6 张暗色 Bento 监控卡片 + 功能入口 + 底部工具栏。
struct PanelView: View {
    @Environment(\.openWindow) private var openWindow

    /// 系统状态，面板只读它。
    var monitor: SystemMonitor = .shared
    /// 在线更新状态（默认每 24 小时静默检查一次 GitHub Releases）。
    var updater: UpdateManager = .shared
    /// 功能模块开关（底栏的截图图标）。
    var modules: FeatureModules = .shared

    @State private var refreshRotation: Double = 0
    /// 刚开启截图后，图标上方短暂显示的快捷键提示。
    @State private var screenshotHint: String?

    private var snapshot: SystemSnapshot { monitor.snapshot }
    private var open: DestinationOpener { DestinationOpener(openWindow: openWindow) }
    private static let sponsorURL = URL(string: "https://peek.yuntianyou.cc/#sponsor")!

    var body: some View {
        VStack(spacing: 10) {
            // 第一行：CPU + MEM
            HStack(spacing: 10) {
                CPUCard(
                    stats: snapshot.cpu,
                    topProcesses: snapshot.topProcesses
                )
                MemoryCard(
                    stats: snapshot.memory,
                    topMemoryProcesses: snapshot.topMemoryProcesses.isEmpty
                        ? snapshot.topProcesses
                        : snapshot.topMemoryProcesses
                )
            }
            .frame(height: 144)

            // 第二行：STORAGE（含磁盘 R/W 速率）+ NETWORK（含上下行速率与端口占用表）
            HStack(spacing: 10) {
                StorageCard(stats: snapshot.disk) {
                    open(.analyze)
                }
                NetworkPortsCard(
                    stats: snapshot.network,
                    ports: snapshot.listeningPorts
                ) {
                    open(.network)
                }
            }
            .frame(height: 168)

            // 第三行：BATTERY（含整机实时功耗与适配器规格）+ 纯只读 THERMAL（温度趋势柱）
            HStack(spacing: 10) {
                BatteryCard(
                    stats: snapshot.battery,
                    power: snapshot.power
                )
                CompactThermalCard(
                    stats: snapshot.thermal,
                    history: monitor.thermalHistory
                )
            }
            .frame(height: 118)

            // 功能入口：Analyze / Uninstall
            actionsRow
                .padding(.top, 2)

            Rectangle()
                .fill(PanelPalette.divider)
                .frame(height: 1)

            // 底部工具栏：左刷新，右设置与退出
            footerBar
        }
        .padding(.horizontal, 12)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .frame(width: 392)
        .background(PanelPalette.panelBackground)
        .background { PanelWindowSizer() }
        .background {
            PanelVisibilityReader { visible in
                monitor.setMode(visible ? .panelOpen : .background)
                if visible {
                    updater.checkOnLaunchIfNeeded()
                }
            }
        }
    }

    // MARK: - 功能入口与底部工具栏

    private var actionsRow: some View {
        HStack(spacing: 8) {
            PanelActionButton(title: Text("Analyze"), systemName: "chart.pie") {
                open(.analyze)
            }
            PanelActionButton(title: Text("Uninstall"), systemName: "trash") {
                open(.uninstall)
            }
        }
    }

    private var footerBar: some View {
        HStack(spacing: 12) {
            PanelToolbarIconButton(
                systemName: "arrow.clockwise",
                label: Text("Refresh"),
                tooltipAlignment: .leading,
                rotationDegrees: refreshRotation
            ) {
                withAnimation(.easeInOut(duration: 0.45)) {
                    refreshRotation += 360
                }
                monitor.refreshNow()
            }

            PanelToolbarIconButton(
                systemName: "camera.viewfinder",
                label: Text("Screenshot"),
                tooltip: modules.isEnabled(ScreenshotModule.moduleID)
                    ? Text("Screenshot is on (\(SettingsStore().screenshotHotKey.displayString)). Click to turn off.")
                    : Text("Screenshot is off. Click to turn on."),
                hint: screenshotHint.map { Text($0) },
                isOn: modules.isEnabled(ScreenshotModule.moduleID)
            ) {
                let id = ScreenshotModule.moduleID
                let enable = !modules.isEnabled(id)
                modules.setEnabled(id, enable)
                if enable { screenshotEnabled() }
            }

            PanelToolbarIconButton(
                systemName: "command",
                label: Text("App Switcher"),
                tooltip: modules.isEnabled(SwitcherModule.moduleID)
                    ? Text("App switcher is on (\(SettingsStore().switcherTrigger.displayString)). Click to turn off.")
                    : Text("App switcher is off. Click to turn on."),
                isOn: modules.isEnabled(SwitcherModule.moduleID)
            ) {
                let id = SwitcherModule.moduleID
                let enable = !modules.isEnabled(id)
                modules.setEnabled(id, enable)
                if enable { SwitcherModule.shared.promptForPermissionIfNeeded() }
            }

            PanelToolbarIconButton(
                systemName: "cursorarrow.rays",
                label: Text("Find Cursor"),
                tooltip: modules.isEnabled(FindCursorModule.moduleID)
                    ? Text("Find Cursor is on. Click to turn off.")
                    : Text("Find Cursor is off. Click to turn on."),
                isOn: modules.isEnabled(FindCursorModule.moduleID)
            ) {
                let id = FindCursorModule.moduleID
                let enable = !modules.isEnabled(id)
                modules.setEnabled(id, enable)
                if enable { FindCursorModule.shared.promptForPermissionIfNeeded() }
            }

            Spacer()

            if let release = updater.availableRelease {
                Button {
                    open(.settings)
                } label: {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(PanelPalette.cpuAccent)
                            .frame(width: 5, height: 5)
                        Text(verbatim: "v\(release.version)")
                            .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(PanelPalette.cpuAccent)
                    }
                    .padding(.horizontal, 7)
                    .frame(height: 20)
                    .background(PanelPalette.cpuAccent.opacity(0.14), in: Capsule())
                    .overlay {
                        Capsule().strokeBorder(PanelPalette.cpuAccent.opacity(0.45), lineWidth: 0.8)
                    }
                }
                .buttonStyle(.plain)
                .help(Text("Update available: v\(release.version)"))
            }

            PanelToolbarIconButton(
                systemName: "cup.and.saucer",
                label: Text("Buy the author a coffee ☕"),
                tooltipAlignment: .trailing
            ) {
                NSWorkspace.shared.open(Self.sponsorURL)
            }

            PanelToolbarIconButton(
                systemName: "gearshape",
                label: Text("Settings"),
                tooltipAlignment: .trailing
            ) {
                open(.settings)
            }

            PanelToolbarIconButton(
                systemName: "rectangle.portrait.and.arrow.right",
                label: Text("Quit Peek"),
                tooltipAlignment: .trailing
            ) {
                NSApplication.shared.terminate(nil)
            }
        }
        .padding(.horizontal, 2)
        .zIndex(1)
    }

    /// 在面板里刚开启截图：没授权就弹引导；已授权就在截图图标上方短暂提示快捷键。
    private func screenshotEnabled() {
        guard ScreenshotModule.shared.promptForPermissionIfNeeded() else { return }
        guard ScreenshotModule.shared.hotKeyRegistered else { return }
        let message = String(
            format: L10n.text("Screenshot is on. Press %@ to capture."),
            SettingsStore().screenshotHotKey.displayString)
        screenshotHint = message
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.5))
            if screenshotHint == message { screenshotHint = nil }
        }
    }
}

private struct PanelActionButton: View {
    let title: Text
    let systemName: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: systemName)
                    .font(.system(size: 10.5, weight: .medium))
                title
                    .font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(isHovered ? PanelPalette.textPrimary : PanelPalette.textSecondary)
            .frame(maxWidth: .infinity)
            .frame(height: 28)
            .background {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isHovered ? PanelPalette.controlHover : PanelPalette.controlBackground)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        isHovered ? PanelPalette.controlBorderHover : PanelPalette.controlBorder,
                        lineWidth: 1)
            }
            .shadow(color: PanelPalette.cardShadow, radius: 2, x: 0, y: 1)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

private struct PanelToolbarIconButton: View {
    let systemName: String
    let label: Text
    /// 悬停提示的文字；不传就用 label。
    var tooltip: Text? = nil
    /// 提示气泡相对图标的对齐：靠左/靠右的图标用 leading/trailing，避免气泡超出面板。
    var tooltipAlignment: HorizontalAlignment = .leading
    /// 临时提示（如“截图已开启”），非 nil 时不等悬停直接显示。
    var hint: Text? = nil
    var rotationDegrees: Double = 0
    /// 开关类按钮：开启时图标用强调色点亮。普通按钮传 nil。
    var isOn: Bool? = nil
    let action: () -> Void

    @State private var isHovered = false
    @State private var showTip = false
    /// 点击后到鼠标移开之前不再显示悬停提示。
    @State private var tipSuppressed = false

    private var bubbleText: Text? {
        if let hint { return hint }
        return showTip && !tipSuppressed ? (tooltip ?? label) : nil
    }

    private var foreground: Color {
        if isOn == true { return PanelPalette.networkAccent }
        return isHovered ? PanelPalette.textPrimary : PanelPalette.textSecondary
    }

    var body: some View {
        Button {
            tipSuppressed = true
            showTip = false
            action()
        } label: {
            Image(systemName: systemName)
                .font(.system(size: 13.5, weight: .regular))
                .rotationEffect(.degrees(rotationDegrees))
                .foregroundStyle(foreground)
                .frame(width: 26, height: 26)
                .background {
                    if isHovered {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(PanelPalette.pillHover)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isOn == true ? .isSelected : [])
        .onHover { hovering in
            isHovered = hovering
            if !hovering { tipSuppressed = false }
        }
        .task(id: isHovered) {
            guard isHovered else { showTip = false; return }
            try? await Task.sleep(for: PanelTooltipBubble.delay)
            if !Task.isCancelled { showTip = true }
        }
        .overlay(alignment: Alignment(horizontal: tooltipAlignment, vertical: .top)) {
            if let text = bubbleText {
                PanelTooltipBubble(text: text)
                    .offset(y: -32)
                    .transition(.opacity)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .animation(PanelTooltipBubble.fadeAnimation, value: bubbleText == nil)
    }
}

/// 图标上方的小气泡：用面板配色，随皮肤变化；不参与布局，不拦截鼠标。
struct PanelTooltipBubble: View {
    static let delay: Duration = .milliseconds(350)
    static let fadeAnimation: Animation = .easeOut(duration: 0.12)

    let text: Text

    var body: some View {
        text
            .font(.system(size: 11))
            .foregroundStyle(PanelPalette.textPrimary)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(PanelPalette.overlayBackground)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(PanelPalette.controlBorder, lineWidth: 0.8)
            }
            .shadow(color: PanelPalette.cardShadow, radius: 3, x: 0, y: 1)
    }
}

#Preview("Bento Panel") {
    PanelView()
}
