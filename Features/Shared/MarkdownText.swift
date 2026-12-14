import SwiftUI

/// Renders markdown the way the Mac app's MarkdownText does: block-level
/// structure parsed by hand (headings, fences, lists, quotes, tables, rules) with
/// inline spans left to AttributedString, which handles bold/italic/code/links.
///
/// Deliberately not a full CommonMark implementation — it covers what a model
/// actually emits in chat and in documents.
struct MarkdownText: View {
    let text: String
    var textColor: Color = JB.ink

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(MarkdownBlock.parse(text).enumerated()), id: \.offset) { pair in
                block(pair.element)
            }
        }
        .font(.jbProse(16.5))      // mono like the rest of the app (replies set no font of their own)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func block(_ block: MarkdownBlock) -> some View {
        switch block {
        case .heading(let level, let content):
            inline(content)
                .font(.jbProse([26, 22, 19, 17, 16, 15][min(level - 1, 5)], level <= 2 ? .bold : .semibold))
                .padding(.top, level <= 2 ? 6 : 2)

        case .paragraph(let content):
            inline(content)

        case .bullet(let items):
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(items.enumerated()), id: \.offset) { pair in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("•").foregroundStyle(JB.ink3)
                        inline(pair.element)
                    }
                }
            }

        case .numbered(let items):
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(items.enumerated()), id: \.offset) { pair in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(pair.offset + 1).")
                            .font(.jbMono(13))
                            .foregroundStyle(JB.ink3)
                        inline(pair.element)
                    }
                }
            }

        case .quote(let content):
            HStack(alignment: .top, spacing: 10) {
                Rectangle().fill(JB.lineStrong).frame(width: 2)
                inline(content).foregroundStyle(JB.ink2)
            }

        case .code(let language, let content):
            VStack(alignment: .leading, spacing: 4) {
                if !language.isEmpty {
                    Text(language).font(.jbMono(10.5)).foregroundStyle(JB.ink3)
                }
                ScrollView(.horizontal) {
                    Text(content)
                        .font(.jbMono(.footnote))
                        .textSelection(.enabled)
                        .padding(10)
                }
                .scrollIndicators(.hidden)
                .background(JB.raised, in: RoundedRectangle(cornerRadius: JB.rCard))
                .overlay(RoundedRectangle(cornerRadius: JB.rCard).strokeBorder(JB.line))
            }

        case .image(let description, let address):
            if let url = URL(string: address) {
                AsyncImage(url: url) { image in
                    image.resizable().scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                } placeholder: {
                    JBSpinner().frame(maxWidth: .infinity, minHeight: 100)
                }
                .accessibilityLabel(description.isEmpty ? "Report image" : description)
            }

        case .table(let table):
            // On narrow screens a wide table reads as one record per row.
            // Every value can wrap, without a nested scroll view borrowing the
            // single-line height SwiftUI measured for the header.
            VStack(alignment: .leading, spacing: 0) {
                if table.header.count < 3 || table.rows.isEmpty {
                    tableRow(table.header, alignments: table.alignments, header: true)
                        .background(JB.raised)
                }
                ForEach(table.rows.indices, id: \.self) { i in
                    if i > 0 || table.header.count < 3 { Divider() }
                    if table.header.count < 3 {
                        tableRow(table.rows[i], alignments: table.alignments, header: false)
                    } else {
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach(table.header.indices, id: \.self) { j in
                                VStack(alignment: .leading, spacing: 3) {
                                    inline(table.header[j]).font(.jb(12, .medium)).foregroundStyle(JB.ink3)
                                    cellText(table.rows[i][j]).font(.jbProse(15, j == 0 ? .medium : .regular))
                                }.fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .background(JB.panelFill)
            .clipShape(RoundedRectangle(cornerRadius: JB.rCard))
            .overlay(RoundedRectangle(cornerRadius: JB.rCard).strokeBorder(JB.line))

        case .rule:
            Rectangle().fill(JB.line).frame(height: 1)
        }
    }

    private func tableRow(_ cells: [String], alignments: [MarkdownTable.Column], header: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ForEach(cells.indices, id: \.self) { index in
                let column = alignments[index]
                cellText(cells[index])
                    .font(.jbProse(14, header ? .semibold : .regular))
                    .multilineTextAlignment(column == .center ? .center : column == .right ? .trailing : .leading)
                    .frame(maxWidth: .infinity, alignment: column == .center ? .center : column == .right ? .trailing : .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
    }

    private func cellText(_ cell: String) -> Text {
        inline(cell.replacingOccurrences(of: #"<br\s*/?>"#, with: "\n",
                                        options: [.regularExpression, .caseInsensitive]))
    }

    private func inline(_ raw: String) -> Text {
        // Inline emphasis, code spans and links are AttributedString's job.
        if let attributed = try? AttributedString(
            markdown: raw,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
            return Text(attributed)
        }
        return Text(raw)
    }
}

enum MarkdownBlock {
    case heading(level: Int, text: String)
    case paragraph(String)
    case bullet([String])
    case numbered([String])
    case quote(String)
    case code(language: String, text: String)
    case image(description: String, url: String)
    case table(MarkdownTable)
    case rule

    static func parse(_ source: String) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        var paragraph: [String] = []
        var bullets: [String] = []
        var numbers: [String] = []
        var quote: [String] = []

        func flushParagraph() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: " "))); paragraph = [] }
        }
        func flushLists() {
            if !bullets.isEmpty { blocks.append(.bullet(bullets)); bullets = [] }
            if !numbers.isEmpty { blocks.append(.numbered(numbers)); numbers = [] }
            if !quote.isEmpty { blocks.append(.quote(quote.joined(separator: " "))); quote = [] }
        }
        func flushAll() { flushParagraph(); flushLists() }

        let normalized = source.replacingOccurrences(of: "\r\n", with: "\n")
        var lines = normalized.components(separatedBy: .newlines)[...]
        while let line = lines.first {
            lines = lines.dropFirst()
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // Fenced code runs to the closing fence, or to the end if the
            // model is still streaming and hasn't closed it yet.
            if trimmed.hasPrefix("```") {
                flushAll()
                let language = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                var body: [String] = []
                while let next = lines.first {
                    lines = lines.dropFirst()
                    if next.trimmingCharacters(in: .whitespaces).hasPrefix("```") { break }
                    body.append(next)
                }
                blocks.append(.code(language: language, text: body.joined(separator: "\n")))
                continue
            }

            if trimmed.isEmpty { flushAll(); continue }

            if let delimiter = lines.first, var table = MarkdownTable(header: trimmed, delimiter: delimiter) {
                flushAll()
                lines = lines.dropFirst()
                while let line = lines.first, table.appendRow(line) {
                    lines = lines.dropFirst()
                }
                blocks.append(.table(table))
                continue
            }

            if trimmed.hasPrefix("!["), let split = trimmed.range(of: "]("),
               trimmed.hasSuffix(")") {
                flushAll()
                blocks.append(.image(
                    description: String(trimmed[trimmed.index(trimmed.startIndex, offsetBy: 2)..<split.lowerBound]),
                    url: String(trimmed[split.upperBound..<trimmed.index(before: trimmed.endIndex)])))
                continue
            }

            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                flushAll(); blocks.append(.rule); continue
            }

            if trimmed.hasPrefix("#") {
                let hashes = trimmed.prefix(while: { $0 == "#" }).count
                if hashes <= 6, trimmed.dropFirst(hashes).hasPrefix(" ") {
                    flushAll()
                    blocks.append(.heading(level: hashes,
                                           text: String(trimmed.dropFirst(hashes + 1))))
                    continue
                }
            }

            if trimmed.hasPrefix("> ") {
                flushParagraph()
                quote.append(String(trimmed.dropFirst(2)))
                continue
            }

            if let marker = ["- ", "* ", "+ "].first(where: { trimmed.hasPrefix($0) }) {
                flushParagraph()
                bullets.append(String(trimmed.dropFirst(marker.count)))
                continue
            }

            if let dot = trimmed.firstIndex(of: "."),
               Int(trimmed[trimmed.startIndex..<dot]) != nil,
               trimmed[dot...].hasPrefix(". ") {
                flushParagraph()
                numbers.append(String(trimmed[trimmed.index(dot, offsetBy: 2)...]))
                continue
            }

            flushLists()
            paragraph.append(trimmed)
        }
        flushAll()
        return blocks
    }
}

struct MarkdownTable {
    enum Column { case left, center, right }

    let header: [String]
    let alignments: [Column]
    private(set) var rows: [[String]] = []

    init?(header: String, delimiter: String) {
        guard let headings = Self.cells(header), let markers = Self.cells(delimiter),
              headings.count == markers.count else { return nil }
        let columns = markers.compactMap { marker -> Column? in
            var dashes = marker[...]
            let left = dashes.first == ":"
            let right = dashes.last == ":"
            if left { dashes = dashes.dropFirst() }
            if right { dashes = dashes.dropLast() }
            guard !dashes.isEmpty, dashes.allSatisfy({ $0 == "-" }) else { return nil }
            if right { return left ? .center : .right }
            return .left
        }
        guard columns.count == headings.count else { return nil }
        self.header = headings
        self.alignments = columns
    }

    mutating func appendRow(_ line: String) -> Bool {
        guard let cells = Self.cells(line) else { return false }
        rows.append(header.indices.map { $0 < cells.count ? cells[$0] : "" })
        return true
    }

    private static func cells(_ line: String) -> [String]? {
        let line = line.trimmingCharacters(in: .whitespaces)
        guard line.contains("|") else { return nil }
        var cells: [String] = []
        var cell = ""
        var escaped = false
        var endsWithPipe = false
        var remaining = line[...]
        while let character = remaining.popFirst() {
            endsWithPipe = false
            if escaped {
                if character != "|" { cell.append("\\") }
                cell.append(character)
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else if character == "\u{60}" {
                // Model output often includes shell pipelines in code spans.
                // Only protect a balanced span, so one stray tick cannot eat a row.
                let fence = "\u{60}" + remaining.prefix { $0 == "\u{60}" }
                remaining = remaining.dropFirst(fence.count - 1)
                cell += fence
                if let close = remaining.range(of: fence) {
                    cell += remaining[..<close.lowerBound].replacingOccurrences(of: "\\|", with: "|")
                    cell += fence
                    remaining = remaining[close.upperBound...]
                }
            } else if character == "|" {
                cells.append(cell.trimmingCharacters(in: .whitespaces))
                cell = ""
                endsWithPipe = true
            } else {
                cell.append(character)
            }
        }
        guard !cells.isEmpty else { return nil }
        if escaped { cell.append("\\") }
        if !endsWithPipe { cells.append(cell.trimmingCharacters(in: .whitespaces)) }
        if line.first == "|" { cells.removeFirst() }
        return cells.isEmpty ? nil : cells
    }
}
