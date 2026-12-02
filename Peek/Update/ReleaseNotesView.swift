import SwiftUI

/// 更新说明列表：只显示当前语言那一段，最多 `limit` 条，多了给“查看全部”。
/// 说明为空时只显示“查看更新内容”链接。设置页的“有新版本”和面板的“已更新”提示共用。
struct ReleaseNotesList: View {
    let rawNotes: String
    var limit = 5
    let openReleasePage: () -> Void

    /// 读它是为了界面语言切换后重新取段。
    private var language: AppLanguage { LanguageManager.shared.language }

    private var notes: ReleaseNotes {
        ReleaseNotes.parse(rawNotes, language: ReleaseNotes.currentLanguage(locale: language.locale))
    }

    var body: some View {
        let items = notes.items
        VStack(alignment: .leading, spacing: 4) {
            if items.isEmpty {
                linkButton(Text("See what's new"))
            } else {
                ForEach(Array(items.prefix(limit).enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(verbatim: "•")
                            .foregroundStyle(PanelPalette.textSecondary)
                        Text(Self.rendered(item))
                            .foregroundStyle(PanelPalette.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.system(size: 11))
                }
                if items.count > limit {
                    linkButton(Text("See all \(items.count) changes"))
                }
            }
        }
    }

    private func linkButton(_ title: Text) -> some View {
        Button(action: openReleasePage) {
            HStack(spacing: 3) {
                title
                Image(systemName: "arrow.up.right").font(.system(size: 8.5, weight: .semibold))
            }
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(PanelPalette.cpuAccent)
        }
        .buttonStyle(.plain)
    }

    /// 行内 Markdown（粗体、代码、链接）；解析失败就按原文显示。
    static func rendered(_ item: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: item, options: options)) ?? AttributedString(item)
    }
}

/// 面板顶部的“已更新到 vX.Y.Z”提示：一行，点开看这版改了什么，关掉后不再出现。
struct WhatsNewBanner: View {
    let whatsNew: UpdateManager.WhatsNew
    let openReleasePage: () -> Void
    let dismiss: () -> Void

    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(PanelPalette.cpuAccent)
                Text("Updated to v\(whatsNew.version)")
                    .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(PanelPalette.textPrimary)
                Spacer()
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() }
                } label: {
                    HStack(spacing: 3) {
                        Text(expanded ? "Hide" : "What's new")
                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 8.5, weight: .semibold))
                    }
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(PanelPalette.cpuAccent)
                }
                .buttonStyle(.plain)
                Button(action: dismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(PanelPalette.textSecondary)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(Text("Dismiss"))
            }
            if expanded {
                ReleaseNotesList(rawNotes: whatsNew.notes, openReleasePage: openReleasePage)
                    .padding(.leading, 17)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(PanelPalette.cpuAccent.opacity(0.10))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(PanelPalette.cpuAccent.opacity(0.35), lineWidth: 0.8)
        }
    }
}
