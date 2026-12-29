import SwiftUI

/// Settings 独立窗口：沿用 Bento 视觉风格，保留核心设置项（外观、语言、刷新间隔、开机启动、完全磁盘访问、在线更新）。
struct SettingsView: View {
    @State private var model = SettingsModel()
    private var updater: UpdateManager = .shared
    private var languageManager: LanguageManager = .shared
    private var appearanceManager: AppearanceManager = .shared
    private var menuBarMetricManager: MenuBarMetricManager = .shared

    private static let sponsorURL = URL(string: "https://peek.yuntianyou.cc/#sponsor")!
    private static let issuesURL = URL(string: "https://github.com/athlan20/peek/issues/new")!

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                generalCard
                featuresCard
                fullDiskAccessCard
                updateCard
                sponsorCard
            }
            .padding(14)
        }
        .frame(minWidth: 460, minHeight: 430)
        .background(PanelPalette.panelBackground)
        .toolbarBackground(PanelPalette.panelBackground, for: .windowToolbar)
        .onAppear {
            model.reloadFullDiskAccess()
            model.reloadAccessibility()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.reloadFullDiskAccess()
            model.reloadAccessibility()
        }
    }

    // MARK: - 通用设置（外观 + 语言 + 刷新间隔 + 开机启动）

    private var generalCard: some View {
        BentoCard(borderColor: PanelPalette.networkAccent, topGlow: PanelPalette.networkGlow) {
            VStack(alignment: .leading, spacing: 12) {
                Text("GENERAL")
                    .font(.system(size: 11, weight: .semibold))
                    .tracking(0.4)
                    .foregroundStyle(PanelPalette.textSecondary)

                // 外观模式
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Appearance")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(PanelPalette.textPrimary)
                        Text("Follow system or choose a theme")
                            .font(.system(size: 10.5))
                            .foregroundStyle(PanelPalette.textMuted)
                    }
                    Spacer()
                    HStack(spacing: 3) {
                        ForEach(AppAppearance.allCases) { option in
                            let active = appearanceManager.appearance == option
                            Button {
                                withAnimation(.easeOut(duration: 0.15)) {
                                    appearanceManager.setAppearance(option)
                                }
                            } label: {
                                Text(option.titleKey)
                                    .font(.system(size: 11, weight: active ? .semibold : .medium))
                                    .foregroundStyle(active ? PanelPalette.textPrimary : PanelPalette.textSecondary)
                                    .padding(.horizontal, 10)
                                    .frame(height: 22)
                                    .background {
                                        if active {
                                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                .fill(PanelPalette.networkAccent.opacity(0.18))
                                                .overlay {
                                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                        .strokeBorder(PanelPalette.networkAccent.opacity(0.48), lineWidth: 1)
                                                }
                                        }
                                    }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(3)
                    .background {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(PanelPalette.segmentedTrack)
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(PanelPalette.pillBorder, lineWidth: 1)
                    }
                }

                Rectangle().fill(PanelPalette.divider).frame(height: 1)

                // 界面语言
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Language")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(PanelPalette.textPrimary)
                        Text("Applies immediately without relaunch")
                            .font(.system(size: 10.5))
                            .foregroundStyle(PanelPalette.textMuted)
                    }
                    Spacer()
                    HStack(spacing: 3) {
                        ForEach(AppLanguage.allCases) { option in
                            let active = languageManager.language == option
                            Button {
                                withAnimation(.easeOut(duration: 0.15)) {
                                    languageManager.setLanguage(option)
                                }
                            } label: {
                                Text(verbatim: option.displayTitle(locale: languageManager.locale))
                                    .font(.system(size: 11, weight: active ? .semibold : .medium))
                                    .foregroundStyle(active ? PanelPalette.textPrimary : PanelPalette.textSecondary)
                                    .padding(.horizontal, 10)
                                    .frame(height: 22)
                                    .background {
                                        if active {
                                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                .fill(PanelPalette.networkAccent.opacity(0.24))
                                                .overlay {
                                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                        .strokeBorder(PanelPalette.networkAccent.opacity(0.55), lineWidth: 1)
                                                }
                                        }
                                    }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(3)
                    .background {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(PanelPalette.segmentedTrack)
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(PanelPalette.pillBorder, lineWidth: 1)
                    }
                }

                Rectangle().fill(PanelPalette.divider).frame(height: 1)

                // 菜单栏显示指标与图标开关
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Menu bar")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(PanelPalette.textPrimary)
                            Text("Metric shown beside the icon")
                                .font(.system(size: 10.5))
                                .foregroundStyle(PanelPalette.textMuted)
                        }
                        Spacer()
                        HStack(spacing: 3) {
                            ForEach(MenuBarMetric.allCases) { option in
                                let active = menuBarMetricManager.metric == option
                                Button {
                                    withAnimation(.easeOut(duration: 0.15)) {
                                        menuBarMetricManager.setMetric(option)
                                    }
                                } label: {
                                    Text(option.titleKey)
                                        .font(.system(size: 11, weight: active ? .semibold : .medium))
                                        .foregroundStyle(active ? PanelPalette.textPrimary : PanelPalette.textSecondary)
                                        .padding(.horizontal, 8)
                                        .frame(height: 22)
                                        .background {
                                            if active {
                                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                    .fill(PanelPalette.networkAccent.opacity(0.24))
                                                    .overlay {
                                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                            .strokeBorder(PanelPalette.networkAccent.opacity(0.55), lineWidth: 1)
                                                    }
                                            }
                                        }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(3)
                        .background {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(PanelPalette.segmentedTrack)
                        }
                        .overlay {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(PanelPalette.pillBorder, lineWidth: 1)
                        }
                    }

                    if menuBarMetricManager.metric == .network {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Rate indicators")
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(PanelPalette.textPrimary)
                                Text("Prefix for upload and download speeds")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(PanelPalette.textMuted)
                            }
                            Spacer()
                            HStack(spacing: 3) {
                                ForEach(MenuBarNetworkIndicator.allCases) { option in
                                    let active = menuBarMetricManager.networkIndicator == option
                                    Button {
                                        withAnimation(.easeOut(duration: 0.15)) {
                                            menuBarMetricManager.setNetworkIndicator(option)
                                        }
                                    } label: {
                                        Text(option.titleKey)
                                            .font(.system(size: 11, weight: active ? .semibold : .medium))
                                            .foregroundStyle(active ? PanelPalette.textPrimary : PanelPalette.textSecondary)
                                            .padding(.horizontal, 10)
                                            .frame(height: 22)
                                            .background {
                                                if active {
                                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                        .fill(PanelPalette.networkAccent.opacity(0.24))
                                                        .overlay {
                                                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                                .strokeBorder(PanelPalette.networkAccent.opacity(0.55), lineWidth: 1)
                                                        }
                                                }
                                            }
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(3)
                            .background {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(PanelPalette.segmentedTrack)
                            }
                            .overlay {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(PanelPalette.pillBorder, lineWidth: 1)
                            }
                        }
                    }

                    Toggle(isOn: menuBarShowIconBinding) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Show menu bar icon")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(PanelPalette.textPrimary)
                            Text(menuBarMetricManager.metric == .none
                                 ? "Always shown when no metric is selected"
                                 : "Hide to show only the number in the menu bar")
                                .font(.system(size: 10.5))
                                .foregroundStyle(PanelPalette.textMuted)
                        }
                    }
                    .toggleStyle(.switch)
                    .tint(PanelPalette.cpuAccent)
                    .disabled(menuBarMetricManager.metric == .none)
                }

                Rectangle().fill(PanelPalette.divider).frame(height: 1)

                // 刷新间隔
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Refresh interval")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(PanelPalette.textPrimary)
                        Text("Panel telemetry sampling rate")
                            .font(.system(size: 10.5))
                            .foregroundStyle(PanelPalette.textMuted)
                    }
                    Spacer()
                    HStack(spacing: 3) {
                        ForEach(SettingsStore.refreshIntervalOptions, id: \.self) { seconds in
                            let active = model.refreshInterval == seconds
                            Button {
                                withAnimation(.easeOut(duration: 0.15)) {
                                    model.setRefreshInterval(seconds)
                                }
                            } label: {
                                Text(intervalShortTitle(seconds))
                                    .font(.system(size: 11, weight: active ? .semibold : .medium).monospacedDigit())
                                    .foregroundStyle(active ? PanelPalette.textPrimary : PanelPalette.textSecondary)
                                    .padding(.horizontal, 10)
                                    .frame(height: 22)
                                    .background {
                                        if active {
                                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                .fill(PanelPalette.networkAccent.opacity(0.24))
                                                .overlay {
                                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                        .strokeBorder(PanelPalette.networkAccent.opacity(0.55), lineWidth: 1)
                                                }
                                        }
                                    }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(3)
                    .background {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(PanelPalette.segmentedTrack)
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(PanelPalette.pillBorder, lineWidth: 1)
                    }
                }

                Rectangle().fill(PanelPalette.divider).frame(height: 1)

                // 开机启动
                VStack(alignment: .leading, spacing: 6) {
                    Toggle(isOn: launchAtLoginSelection) {
                        Text("Launch at login")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(PanelPalette.textPrimary)
                    }
                    .toggleStyle(.switch)
                    .tint(PanelPalette.cpuAccent)

                    if model.launchAtLoginFailed {
                        Text("Couldn’t set launch at login. Add Peek manually in System Settings → Login Items.")
                            .font(.system(size: 10.5))
                            .foregroundStyle(PanelPalette.thermalAccent)
                    }
                }
            }
            .padding(2)
        }
    }


    // MARK: - 功能模块

    private var featuresCard: some View {
        BentoCard(borderColor: PanelPalette.networkAccent, topGlow: PanelPalette.networkGlow) {
            VStack(alignment: .leading, spacing: 12) {
                Text("FEATURES")
                    .font(.system(size: 11, weight: .semibold))
                    .tracking(0.4)
                    .foregroundStyle(PanelPalette.textSecondary)

                VStack(alignment: .leading, spacing: 4) {
                    Toggle(isOn: screenshotEnabledSelection) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Screenshot")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(PanelPalette.textPrimary)
                            Text("Capture a region or window, annotate, copy or save")
                                .font(.system(size: 10.5))
                                .foregroundStyle(PanelPalette.textMuted)
                        }
                    }
                    .toggleStyle(.switch)
                    .tint(PanelPalette.cpuAccent)

                    if model.screenshotEnabled {
                        Text("Screenshots need Screen Recording permission.")
                            .font(.system(size: 10.5))
                            .foregroundStyle(PanelPalette.textMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                if model.screenshotEnabled {
                    Rectangle().fill(PanelPalette.divider).frame(height: 1)

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Shortcut")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(PanelPalette.textPrimary)
                            if model.screenshotHotKeyConflict {
                                Text("That shortcut is already in use. The previous one is kept.")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(PanelPalette.thermalAccent)
                            }
                        }
                        Spacer()
                        ShortcutRecorder(combo: model.screenshotHotKey) { model.setScreenshotHotKey($0) }
                    }
                }

                Rectangle().fill(PanelPalette.divider).frame(height: 1)
                switcherSection

                Rectangle().fill(PanelPalette.divider).frame(height: 1)
                findCursorSection
            }
            .padding(2)
        }
    }

    private var switcherSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Toggle(isOn: switcherEnabledSelection) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("App Switcher")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(PanelPalette.textPrimary)
                        Text("Hold the shortcut and press a letter to jump to an app by its first letter")
                            .font(.system(size: 10.5))
                            .foregroundStyle(PanelPalette.textMuted)
                    }
                }
                .toggleStyle(.switch)
                .tint(PanelPalette.cpuAccent)
            }

            if model.switcherEnabled {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Switcher shortcut")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(PanelPalette.textPrimary)
                        if model.switcherTrigger == .commandTab {
                            Text("Replaces the system ⌘ Tab switcher.")
                                .font(.system(size: 10.5))
                                .foregroundStyle(PanelPalette.textMuted)
                        }
                    }
                    Spacer()
                    Picker("", selection: switcherTriggerSelection) {
                        ForEach(SwitcherTrigger.allCases) { trigger in
                            Text(trigger.displayString).tag(trigger)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 130)
                }

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Auto-expand delay")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(PanelPalette.textPrimary)
                        Text("How long to rest on an app with several windows before its window list opens")
                            .font(.system(size: 10.5))
                            .foregroundStyle(PanelPalette.textMuted)
                    }
                    Spacer()
                    Text(verbatim: "\(model.switcherExpandDelay) ms")
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(PanelPalette.textSecondary)
                    Slider(
                        value: switcherExpandDelaySelection,
                        in: Double(ExpandDelay.range.lowerBound)...Double(ExpandDelay.range.upperBound),
                        step: Double(ExpandDelay.step)
                    )
                    .labelsHidden()
                    .frame(width: 120)
                }

                if !model.accessibilityTrusted {
                    Text("Accessibility permission is not granted yet. The shortcut stays inactive until you allow Peek.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(PanelPalette.thermalAccent)
                        .fixedSize(horizontal: false, vertical: true)
                    SettingsPillButton(title: Text("Open System Settings"), systemName: "lock.open") {
                        model.openAccessibilitySettings()
                    }
                }
            }
        }
    }

    private var findCursorSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: findCursorEnabledSelection) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Find Cursor")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(PanelPalette.textPrimary)
                    Text("Double-press a key or shake the mouse to highlight the pointer")
                        .font(.system(size: 10.5))
                        .foregroundStyle(PanelPalette.textMuted)
                }
            }
            .toggleStyle(.switch)
            .tint(PanelPalette.cpuAccent)

            if model.findCursorEnabled {
                HStack {
                    Text("Effect")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(PanelPalette.textPrimary)
                    Spacer()
                    Picker("", selection: findCursorDurationSelection) {
                        ForEach(FindCursorDuration.options, id: \.self) { seconds in
                            Text(verbatim: FindCursorDuration.label(seconds)).tag(seconds)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .fixedSize()
                    .help(Text("Animation duration"))
                    Picker("", selection: findCursorStyleSelection) {
                        ForEach(FindCursorStyle.allCases) { style in
                            Text(style.title).tag(style)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .fixedSize()
                    SettingsPillButton(title: Text("Try it"), systemName: "cursorarrow.rays") {
                        model.tryFindCursor()
                    }
                }
                HStack {
                    Text("Double-press")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(PanelPalette.textPrimary)
                    Spacer()
                    Picker("", selection: findCursorDoubleTapSelection) {
                        ForEach(DoubleTapKey.allCases) { key in
                            if key == .off { Text("Off").tag(key) } else { Text(verbatim: key.symbol).tag(key) }
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 210)
                }

                if model.findCursorDoubleTap != .off, !model.accessibilityTrusted {
                    Text("Accessibility permission is not granted yet. Double-pressing does nothing until you allow Peek; shaking the mouse still works.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(PanelPalette.thermalAccent)
                        .fixedSize(horizontal: false, vertical: true)
                    SettingsPillButton(title: Text("Open System Settings"), systemName: "lock.open") {
                        model.openAccessibilitySettings()
                    }
                }
            }
        }
    }

    private var findCursorStyleSelection: Binding<FindCursorStyle> {
        Binding(
            get: { model.findCursorStyle },
            set: { model.setFindCursorStyle($0) })
    }

    private var findCursorDurationSelection: Binding<Double> {
        Binding(
            get: { model.findCursorDuration },
            set: { model.setFindCursorDuration($0) })
    }

    private var findCursorDoubleTapSelection: Binding<DoubleTapKey> {
        Binding(
            get: { model.findCursorDoubleTap },
            set: { model.setFindCursorDoubleTap($0) })
    }

    private var findCursorEnabledSelection: Binding<Bool> {
        Binding(
            get: { model.findCursorEnabled },
            set: { model.setFindCursorEnabled($0) })
    }

    private var switcherEnabledSelection: Binding<Bool> {
        Binding(
            get: { model.switcherEnabled },
            set: { model.setSwitcherEnabled($0) })
    }

    private var switcherTriggerSelection: Binding<SwitcherTrigger> {
        Binding(
            get: { model.switcherTrigger },
            set: { model.setSwitcherTrigger($0) })
    }

    private var switcherExpandDelaySelection: Binding<Double> {
        Binding(
            get: { Double(model.switcherExpandDelay) },
            set: { model.setSwitcherExpandDelay(Int($0)) })
    }

    private var screenshotEnabledSelection: Binding<Bool> {
        Binding(
            get: { model.screenshotEnabled },
            set: { model.setScreenshotEnabled($0) })
    }

    private var menuBarShowIconBinding: Binding<Bool> {
        Binding(
            get: { menuBarMetricManager.showIcon },
            set: { menuBarMetricManager.setShowIcon($0) })
    }

    private var launchAtLoginSelection: Binding<Bool> {
        Binding(
            get: { model.launchAtLogin },
            set: { model.setLaunchAtLogin($0) })
    }

    private func intervalShortTitle(_ seconds: Int) -> String {
        "\(seconds)s"
    }

    // MARK: - 完全磁盘访问

    private var fullDiskAccessCard: some View {
        let authorized = model.hasFullDiskAccess
        let border = authorized ? PanelPalette.cpuAccent : PanelPalette.thermalAccent
        let glow = authorized ? PanelPalette.cpuGlow : PanelPalette.thermalGlow

        return BentoCard(borderColor: border, topGlow: glow) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("FULL DISK ACCESS")
                        .font(.system(size: 11, weight: .semibold))
                        .tracking(0.4)
                        .foregroundStyle(PanelPalette.textSecondary)
                    Spacer()
                    HStack(spacing: 5) {
                        Circle()
                            .fill(border)
                            .frame(width: 6, height: 6)
                        Text(authorized ? "Authorized" : "Not Authorized")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(border)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(border.opacity(0.14), in: Capsule())
                }

                if !authorized {
                    Text("With Full Disk Access, Peek can measure protected folders accurately during analysis and uninstall.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(PanelPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    SettingsPillButton(title: Text("Open System Settings"), systemName: "lock.open") {
                        model.openFullDiskAccessSettings()
                    }
                }
            }
            .padding(2)
        }
    }

    // MARK: - 在线更新

    private var updateCard: some View {
        let hasUpdate = updater.availableRelease != nil
        let border = hasUpdate ? PanelPalette.cpuAccent : PanelPalette.storageBorder
        let glow = hasUpdate ? PanelPalette.cpuGlow : PanelPalette.storageGlow

        return BentoCard(borderColor: border, topGlow: glow) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("UPDATES")
                        .font(.system(size: 11, weight: .semibold))
                        .tracking(0.4)
                        .foregroundStyle(PanelPalette.textSecondary)
                    Spacer()
                    Text(verbatim: "v\(updater.currentVersion) · \(UpdateManager.currentArch)")
                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(PanelPalette.textMuted)
                }

                updateStatusContent

                Rectangle().fill(PanelPalette.divider).frame(height: 1)

                Toggle(isOn: autoUpdateBinding) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Check for updates automatically")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(PanelPalette.textPrimary)
                        Text("Silently checks GitHub Releases once per day")
                            .font(.system(size: 10.5))
                            .foregroundStyle(PanelPalette.textMuted)
                    }
                }
                .toggleStyle(.switch)
                .tint(PanelPalette.cpuAccent)

                Rectangle().fill(PanelPalette.divider).frame(height: 1)

                HStack {
                    SettingsLinkButton(title: Text("Report an Issue"), systemName: "arrow.up.right") {
                        NSWorkspace.shared.open(Self.issuesURL)
                    }
                    Spacer()
                }
            }
            .padding(2)
        }
    }

    @ViewBuilder
    private var updateStatusContent: some View {
        switch updater.state {
        case .idle:
            HStack {
                Text("Check GitHub Releases for newer versions.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(PanelPalette.textSecondary)
                Spacer()
                SettingsPillButton(title: Text("Check Now"), systemName: "arrow.clockwise") {
                    updater.checkForUpdates(manual: true)
                }
            }

        case .checking:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Checking for updates…")
                    .font(.system(size: 11.5))
                    .foregroundStyle(PanelPalette.textSecondary)
                Spacer()
            }

        case .upToDate:
            HStack {
                HStack(spacing: 5) {
                    Circle().fill(PanelPalette.cpuAccent).frame(width: 6, height: 6)
                    Text("Peek is up to date.")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(PanelPalette.textPrimary)
                }
                Spacer()
                SettingsPillButton(title: Text("Check Again"), systemName: "arrow.clockwise") {
                    updater.checkForUpdates(manual: true)
                }
            }

        case .available(let release):
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    HStack(spacing: 6) {
                        Circle().fill(PanelPalette.cpuAccent).frame(width: 6, height: 6)
                        Text("v\(release.version) available")
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                            .foregroundStyle(PanelPalette.cpuAccent)
                    }
                    Spacer()
                    SettingsPillButton(title: Text("Release Notes"), systemName: "arrow.up.right") {
                        updater.openReleasePage(release)
                    }
                    SettingsPillButton(title: Text("Update & Relaunch"), systemName: "arrow.down.circle.fill") {
                        updater.downloadAndInstall(release)
                    }
                }
                ReleaseNotesList(rawNotes: release.notes) {
                    updater.openReleasePage(release)
                }
            }

        case .downloading(let release, let progress):
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Downloading v\(release.version)…")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(PanelPalette.textPrimary)
                    Spacer()
                    Text(verbatim: "\(Int((progress * 100).rounded()))%")
                        .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(PanelPalette.cpuAccent)
                }
                ProgressView(value: progress)
                    .tint(PanelPalette.cpuAccent)
            }

        case .verifying:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Verifying signature & checksum…")
                    .font(.system(size: 11.5))
                    .foregroundStyle(PanelPalette.textSecondary)
                Spacer()
            }

        case .relaunching:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Installing update & relaunching…")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(PanelPalette.cpuAccent)
                Spacer()
            }

        case .failed(let message):
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(verbatim: message)
                        .font(.system(size: 11))
                        .foregroundStyle(PanelPalette.thermalAccent)
                        .lineLimit(2)
                    Spacer()
                    SettingsPillButton(title: Text("Download Manually"), systemName: "arrow.up.right") {
                        updater.openLatestReleasePage()
                    }
                    SettingsPillButton(title: Text("Retry"), systemName: "arrow.clockwise") {
                        updater.checkForUpdates(manual: true)
                    }
                }
            }
        }
    }

    private var autoUpdateBinding: Binding<Bool> {
        Binding(
            get: { updater.autoCheckEnabled },
            set: { updater.autoCheckEnabled = $0 }
        )
    }

    // MARK: - 支持作者

    private var sponsorCard: some View {
        BentoCard(borderColor: PanelPalette.thermalAccent.opacity(0.65), topGlow: PanelPalette.thermalGlow) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("SUPPORT PEEK")
                        .font(.system(size: 11, weight: .semibold))
                        .tracking(0.4)
                        .foregroundStyle(PanelPalette.textSecondary)
                    Text("Free, open-source, and built with care.")
                        .font(.system(size: 11))
                        .foregroundStyle(PanelPalette.textMuted)
                }
                Spacer()
                SettingsPillButton(title: Text("Buy the author a coffee ☕"), systemName: "cup.and.saucer") {
                    NSWorkspace.shared.open(Self.sponsorURL)
                }
            }
            .padding(2)
        }
    }
}

private struct SettingsPillButton: View {
    let title: Text
    let systemName: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: systemName)
                    .font(.system(size: 11, weight: .medium))
                title
                    .font(.system(size: 11.5, weight: .medium))
            }
            .foregroundStyle(isHovered ? PanelPalette.textPrimary : PanelPalette.textSecondary)
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isHovered ? PanelPalette.pillHover : PanelPalette.pillBackground)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        isHovered ? PanelPalette.controlBorderHover : PanelPalette.controlBorder,
                        lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

/// 文字链接样式的按钮，用于不需要底色和边框的次要入口（如反馈问题）。
private struct SettingsLinkButton: View {
    let title: Text
    let systemName: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                title
                    .font(.system(size: 11.5, weight: .medium))
                Image(systemName: systemName)
                    .font(.system(size: 9.5, weight: .semibold))
            }
            .foregroundStyle(isHovered ? PanelPalette.textPrimary : PanelPalette.cpuAccent)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}
