import SwiftUI

/// The block structure of an AI answer written in Markdown: SwiftUI's `Text` renders only inline Markdown (bold,
/// links), so headings, lists and tables are split out here and laid out by `ChatMarkdownView`.
enum ChatMarkdown {
    enum Block: Equatable {
        case heading(String)
        case paragraph(String)
        case bullets([String])
        case numbered([String])
        case table(header: [String], rows: [[String]])
        case code(String)
    }

    static func blocks(_ text: String) -> [Block] {
        var blocks: [Block] = []
        var paragraph: [String] = []
        var bullets: [String] = [], numbered: [String] = []
        var table: [[String]] = []
        var code: [String]?

        func flush() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: "\n"))); paragraph = [] }
            if !bullets.isEmpty { blocks.append(.bullets(bullets)); bullets = [] }
            if !numbered.isEmpty { blocks.append(.numbered(numbered)); numbered = [] }
            if !table.isEmpty {
                // A lone row with pipes was no table after all.
                if table.count == 1 { blocks.append(.paragraph(table[0].joined(separator: " | "))) } else {
                    let width = table[0].count
                    let rows = table.dropFirst().map { row in Array((row + Array(repeating: "", count: max(0, width - row.count))).prefix(width)) }
                    blocks.append(.table(header: table[0], rows: rows))
                }
                table = []
            }
        }

        for raw in text.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") {
                if let lines = code { blocks.append(.code(lines.joined(separator: "\n"))); code = nil } else { flush(); code = [] }
                continue
            }
            if code != nil { code?.append(raw); continue }

            if line.isEmpty { flush(); continue }
            if line.hasPrefix("|") {
                let cells = cells(of: line)
                if cells.allSatisfy(isDivider) { continue }   // |---|:---:|
                if table.isEmpty { flush() }
                table.append(cells)
                continue
            }
            if !table.isEmpty { flush() }
            if let heading = heading(line) { flush(); blocks.append(.heading(heading)); continue }
            if let item = bullet(line) {
                if bullets.isEmpty { flush() }
                bullets.append(item)
                continue
            }
            if let item = numberedItem(line) {
                if numbered.isEmpty { flush() }
                numbered.append(item)
                continue
            }
            // A wrapped line continues the list item above it.
            if !bullets.isEmpty { bullets[bullets.count - 1] += " " + line; continue }
            if !numbered.isEmpty { numbered[numbered.count - 1] += " " + line; continue }
            paragraph.append(line)
        }
        if let lines = code { blocks.append(.code(lines.joined(separator: "\n"))) }
        flush()
        return blocks
    }

    private static func cells(of line: String) -> [String] {
        var body = Substring(line)
        if body.hasPrefix("|") { body = body.dropFirst() }
        if body.hasSuffix("|") { body = body.dropLast() }
        return body.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func isDivider(_ cell: String) -> Bool {
        !cell.isEmpty && cell.allSatisfy { $0 == "-" || $0 == ":" } && cell.contains("-")
    }

    private static func heading(_ line: String) -> String? {
        let hashes = line.prefix { $0 == "#" }.count
        guard (1...6).contains(hashes), line.dropFirst(hashes).first == " " else { return nil }
        return line.dropFirst(hashes + 1).trimmingCharacters(in: .whitespaces)
    }

    private static func bullet(_ line: String) -> String? {
        for marker in ["- ", "* ", "• "] where line.hasPrefix(marker) {
            return String(line.dropFirst(marker.count))
        }
        return nil
    }

    private static func numberedItem(_ line: String) -> String? {
        let digits = line.prefix { $0.isNumber }
        guard !digits.isEmpty, digits.count <= 3 else { return nil }
        let rest = line.dropFirst(digits.count)
        guard rest.hasPrefix(". ") || rest.hasPrefix(") ") else { return nil }
        return String(rest.dropFirst(2))
    }

    /// Inline Markdown (bold, italics, code, links) as styled text; plain text when it doesn't parse.
    static func inline(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
    }
}

/// An AI answer laid out from its Markdown: headings, paragraphs, lists, tables and code.
struct ChatMarkdownView: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(ChatMarkdown.blocks(text).enumerated()), id: \.offset) { _, block in
                view(for: block)
            }
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func view(for block: ChatMarkdown.Block) -> some View {
        switch block {
        case .heading(let text):
            Text(ChatMarkdown.inline(text)).font(.headline).padding(.top, 2)
        case .paragraph(let text):
            Text(ChatMarkdown.inline(text)).fixedSize(horizontal: false, vertical: true)
        case .bullets(let items):
            list(items) { _ in "•" }
        case .numbered(let items):
            list(items) { "\($0 + 1)." }
        case .table(let header, let rows):
            Grid(alignment: .topLeading, horizontalSpacing: 10, verticalSpacing: 6) {
                GridRow {
                    ForEach(Array(header.enumerated()), id: \.offset) { _, cell in
                        Text(ChatMarkdown.inline(cell)).fontWeight(.semibold)
                    }
                }
                Divider()
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                            Text(ChatMarkdown.inline(cell)).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .padding(8)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
        case .code(let text):
            Text(text).font(.system(.callout, design: .monospaced))
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
        }
    }

    private func list(_ items: [String], marker: @escaping (Int) -> String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(verbatim: marker(index)).foregroundStyle(.secondary)
                    Text(ChatMarkdown.inline(item)).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}
