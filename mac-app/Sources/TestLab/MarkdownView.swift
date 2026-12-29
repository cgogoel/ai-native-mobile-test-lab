import SwiftUI
import LabKit

/// Shows a model's Markdown as headings, lists and tables.
struct MarkdownView: View {
    private let blocks: [MarkdownBlock]
    init(_ text: String) { blocks = text.count > 200_000 ? [.code(text)] : MarkdownBlock.parse(text) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { i, b in block(b, first: i == 0) }
        }.textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func block(_ b: MarkdownBlock, first: Bool) -> some View {
        switch b {
        case .heading(let n, let s):
            Text(Self.inline(s)).font(n == 1 ? .title2 : n == 2 ? .title3 : .headline).bold().padding(.top, first ? 0 : n < 3 ? 12 : 6)
        case .paragraph(let s): Text(Self.inline(s))
        case .item(let level, let marker, let s):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(marker ?? "•").foregroundStyle(.secondary).monospacedDigit()
                Text(Self.inline(s))
            }.padding(.leading, CGFloat(level) * 18)
        case .table(let header, let rows): MarkdownTable(header: header, rows: rows)
        case .code(let s):
            Text(s).font(.system(.callout, design: .monospaced)).padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.1)))
        case .quote(let s):
            Text(Self.inline(s)).foregroundStyle(.secondary).padding(.leading, 12)
                .overlay(alignment: .leading) { RoundedRectangle(cornerRadius: 1.5).fill(Color.secondary.opacity(0.4)).frame(width: 3) }
        case .rule: Divider()
        }
    }

    /// Bold, italics and code. Links are shown as text only: the words can come from a tested app or its traffic.
    static func inline(_ s: String) -> AttributedString {
        guard var a = try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) else { return AttributedString(s) }
        for r in a.runs.filter({ $0.link != nil }).map(\.range) { a[r].link = nil }
        return a
    }
}

struct MarkdownTable: View {
    let header: [String]
    let rows: [[String]]
    var body: some View {
        Grid(alignment: .topLeading, horizontalSpacing: 18, verticalSpacing: 8) {
            if header.contains(where: { !$0.isEmpty }) {
                GridRow { ForEach(Array(header.enumerated()), id: \.offset) { _, c in Text(MarkdownView.inline(c)).bold().foregroundStyle(.secondary) } }
                Divider()
            }
            ForEach(Array(rows.enumerated()), id: \.offset) { i, r in
                if i > 0 { Divider().opacity(0.5) }
                GridRow { ForEach(Array(r.enumerated()), id: \.offset) { _, c in Text(MarkdownView.inline(c)) } }
            }
        }
        .font(.callout).padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.card))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.secondary.opacity(0.18)))
    }
}
