import Foundation

/// The parts of Markdown that models use in summaries: headings, lists, tables, code and quotes.
/// Text inside a block keeps its inline marks (bold, code) for the view to show.
public enum MarkdownBlock: Equatable, Sendable {
    case heading(Int, String)
    case paragraph(String)
    /// `marker` is nil for a bullet, or the number as written.
    case item(level: Int, marker: String?, text: String)
    case table(header: [String], rows: [[String]])
    case code(String)
    case quote(String)
    case rule

    public static func parse(_ source: String) -> [MarkdownBlock] {
        let lines = source.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var out: [MarkdownBlock] = [], para: [String] = [], i = 0
        func flush() { if !para.isEmpty { out.append(.paragraph(para.joined(separator: "\n"))); para = [] } }

        while i < lines.count {
            let line = lines[i], t = line.trimmingCharacters(in: .whitespaces)
            if t.isEmpty { flush(); i += 1; continue }

            if t.hasPrefix("```") || t.hasPrefix("~~~") {
                flush()
                let fence = String(t.prefix(3)); var body: [String] = []; i += 1
                while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(fence) { body.append(lines[i]); i += 1 }
                i += 1; out.append(.code(body.joined(separator: "\n"))); continue
            }
            if let h = heading(t) { flush(); out.append(h); i += 1; continue }
            if t.count >= 3, let c = t.first, "-*_".contains(c), t.allSatisfy({ $0 == c }) { flush(); out.append(.rule); i += 1; continue }
            if t.contains("|"), i + 1 < lines.count, let columns = delimiter(lines[i + 1]) {
                let header = cells(t)
                if header.count == columns {
                    flush(); i += 2
                    var rows: [[String]] = []
                    while i < lines.count, lines[i].contains("|"), !lines[i].trimmingCharacters(in: .whitespaces).isEmpty { rows.append(fit(cells(lines[i]), columns)); i += 1 }
                    out.append(.table(header: header, rows: rows)); continue
                }
            }
            if t.hasPrefix(">") {
                flush()
                var q: [String] = []
                while i < lines.count, case let l = lines[i].trimmingCharacters(in: .whitespaces), l.hasPrefix(">") { q.append(l.dropFirst().trimmingCharacters(in: .whitespaces)); i += 1 }
                out.append(.quote(q.joined(separator: "\n"))); continue
            }
            if let (level, marker, text) = item(line) {
                flush(); i += 1
                var full = text
                // An indented line that isn't an item of its own carries on this one
                while i < lines.count, lines[i].first == " " || lines[i].first == "\t", item(lines[i]) == nil,
                      case let l = lines[i].trimmingCharacters(in: .whitespaces), !l.isEmpty, !l.hasPrefix("```"), !l.hasPrefix("|") { full += "\n" + l; i += 1 }
                out.append(.item(level: level, marker: marker, text: full)); continue
            }
            para.append(t); i += 1
        }
        flush()
        return out
    }

    private static func heading(_ t: String) -> MarkdownBlock? {
        let n = t.prefix { $0 == "#" }.count
        guard (1...6).contains(n), t.dropFirst(n).first == " " else { return nil }
        var s = t.dropFirst(n).trimmingCharacters(in: .whitespaces)
        if let r = s.range(of: " #+$", options: .regularExpression) { s.removeSubrange(r) }
        return .heading(n, s)
    }
    private static func item(_ line: String) -> (Int, String?, String)? {
        var width = 0, rest = Substring(line)
        while let c = rest.first, c == " " || c == "\t" { width += c == "\t" ? 4 : 1; rest = rest.dropFirst() }
        let level = min(width / 2, 4)
        if let c = rest.first, "-*+•".contains(c), rest.dropFirst().first == " " {
            return (level, nil, rest.dropFirst(2).trimmingCharacters(in: .whitespaces))
        }
        let digits = rest.prefix { $0.isASCII && $0.isNumber }
        guard (1...3).contains(digits.count), let p = rest.dropFirst(digits.count).first, p == "." || p == ")",
              rest.dropFirst(digits.count + 1).first == " " else { return nil }
        return (level, digits + ".", rest.dropFirst(digits.count + 2).trimmingCharacters(in: .whitespaces))
    }
    /// The number of columns if this is the line under a table's header.
    private static func delimiter(_ line: String) -> Int? {
        guard line.contains("|"), line.contains("-") else { return nil }
        let c = cells(line)
        return c.allSatisfy { $0.range(of: "^:?-+:?$", options: .regularExpression) != nil } ? c.count : nil
    }
    /// Splits a table row, leaving escaped bars and bars inside `code` alone.
    static func cells(_ line: String) -> [String] {
        var out: [String] = [], cell = "", code = false, escaped = false
        for c in line.trimmingCharacters(in: .whitespaces) {
            if escaped { if c != "|" { cell.append("\\") }; cell.append(c); escaped = false; continue }
            if c == "\\" { escaped = true; continue }
            if c == "`" { code.toggle() }
            if c == "|", !code { out.append(cell); cell = "" } else { cell.append(c) }
        }
        if escaped { cell.append("\\") }
        out.append(cell)
        if out.first?.trimmingCharacters(in: .whitespaces).isEmpty == true { out.removeFirst() }
        if out.count > 1, out.last!.trimmingCharacters(in: .whitespaces).isEmpty { out.removeLast() }
        return out.map { $0.trimmingCharacters(in: .whitespaces) }
    }
    /// Every row as wide as the header. Nothing is dropped from one that's too long.
    private static func fit(_ r: [String], _ n: Int) -> [String] {
        if r.count > n { return Array(r[..<(n - 1)]) + [r[(n - 1)...].joined(separator: " | ")] }
        return r + Array(repeating: "", count: n - r.count)
    }
}
