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
