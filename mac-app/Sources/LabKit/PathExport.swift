import Foundation

/// A report's attack paths and what tests have shown, as files to keep or share: a page for any browser, Markdown with
/// the graph in it, the graph as a picture that can be scaled, and JSON for importing again and for other tools. All
/// say the same, and stand on their own.
public struct PathExport: Sendable {
    let s: PathState, date: Date
    /// The tests behind the results, by id, for their names.
    let tests: [UUID: String]
    public let base: String
    public init(_ s: PathState, runs: [RunRecord] = [], date: Date = Date()) {
        self.s = s; self.date = date; tests = Dictionary(runs.map { ($0.id, $0.label) }, uniquingKeysWith: { a, _ in a })
        let t = s.map.title.replacingOccurrences(of: #"[^\p{L}\p{N}]+"#, with: "-", options: .regularExpression).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        base = (t.isEmpty ? "app" : String(t.prefix(60))) + "-attack-paths"
    }
    public var files: [(name: String, data: Data)] {
        [(base + ".json", json), (base + ".html", Data(html.utf8)), (base + ".md", Data(markdown.utf8)), (base + ".svg", Data(("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n" + svg).utf8))]
    }

    // MARK: Shared

    /// Text that's safe in HTML and in XML, which doesn't allow control characters at all.
    static func esc(_ t: String) -> String {
        var out = ""
        for u in t.unicodeScalars {
            switch u {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "\n", "\t": out.unicodeScalars.append(u)
            default: if u.value >= 0x20, !(0x7F...0x9F).contains(u.value), u.value != 0xFFFE, u.value != 0xFFFF { out.unicodeScalars.append(u) }
            }
        }
        return out
    }
    private var app: String { [s.map.app, s.map.version.isEmpty ? "" : "version " + s.map.version].filter { !$0.isEmpty }.joined(separator: ", ") }
    private var day: String { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "MMMM d, yyyy"; return f.string(from: date) }
    private func count(_ v: Verdict) -> Int { s.map.pieces.filter { s.verdict($0) == v }.count }
    private var valid: Int { s.chains.filter { $0.best?.standing == .valid }.count }
    private var headline: String {
        let n = s.map.chains.count, t = s.map.pieces.count
        return "\(valid) of \(n) path\(n == 1 ? "" : "s") validated from start to finish. \(count(.validated)) of \(t) weaknesses and hand-offs validated, \(count(.partial)) partly."
    }
    private func standing(_ r: PathState.Route?) -> String { r?.summary ?? "Nothing proven yet" }
    private func why(_ p: AttackMap.Piece) -> String { s.results[p.id]?.reason ?? (p.finding.check == nil ? "The lab has no check that can show this." : "Not tested yet.") }
    private func test(_ p: AttackMap.Piece) -> String { s.results[p.id].map(source) ?? "" }
    private func source(_ r: PathState.Result) -> String { r.byHand ? "Decided by a person" : (r.run.flatMap { tests[$0] }.map { "Test: " + $0 } ?? r.from ?? "") }
    /// The map as another Mac gets it: with the results, and without the files it was read from.
    private var carried: AttackMap {
        var m = s.map; m.files = []; m.manual = [:]
        m.brought = s.results.mapValues { r in
            var r = r; r.from = source(r).isEmpty ? nil : source(r)
            if r.byHand { r.reason = r.reason.replacingOccurrences(of: "Decided by you", with: "Decided by a person") }
            return r
        }
        if m.brought?.isEmpty == true { m.brought = nil }
        return m
    }
    private func route(_ r: PathState.Route?) -> String { (r?.nodes ?? []).compactMap { s.map.node($0)?.title }.joined(separator: " → ") }

    // MARK: Picture

    static func color(_ v: Verdict?) -> String {
        switch v { case .validated: return "#c81e1e"; case .partial: return "#b45309"; case .notReproduced: return "#15803d"; case .inconclusive: return "#1d4ed8"; default: return "#5b6472" }
    }
    static func tint(_ v: Verdict?) -> String {
        switch v { case .validated: return "#fdecec"; case .partial: return "#fdf3e1"; case .notReproduced: return "#e9f7ee"; case .inconclusive: return "#e8effd"; default: return "#f4f5f7" }
    }
    /// Roughly how wide a text is at 13 points, a little on the wide side: there's nothing here to measure it with.
    static func width(_ t: String) -> Double {
        t.unicodeScalars.reduce(0) { w, u in
            if u.value > 0x2E7F { return w + 13.5 }
            if "iljtfr.,:;|!'()[] -".unicodeScalars.contains(u) { return w + 4.7 }
            if "mwMW@%".unicodeScalars.contains(u) { return w + 11.8 }
            return w + (CharacterSet.uppercaseLetters.contains(u) ? 9.3 : 7.4)
        }
    }
    static func wrap(_ t: String, _ room: Double, lines most: Int) -> [String] {
        var out: [String] = [], now = ""
        func cut(_ s: String) -> String { var s = s; while !s.isEmpty, width(s + "…") > room { s.removeLast() }; return s.trimmingCharacters(in: .whitespaces) + "…" }
        var words = t.split(whereSeparator: \.isWhitespace).map(String.init)[...]
        while let w = words.first {
            let next = now.isEmpty ? w : now + " " + w
            if width(next) <= room { now = next; words.removeFirst(); continue }
            if out.count == most - 1 { out.append(cut(next)); return out }
            if now.isEmpty {   // one word that's longer than a line, such as a class name
                var head = ""; for c in w { if width(head + String(c)) > room { break }; head.append(c) }
                if head.isEmpty { head = String(w.prefix(1)) }
                out.append(head); words = [String(w.dropFirst(head.count))] + words.dropFirst(); if words.first == "" { words.removeFirst() }
            } else { out.append(now); now = "" }
        }
        if !now.isEmpty { out.append(now) }
        return out
    }
    private static func n(_ d: Double) -> String { let r = (d * 10).rounded() / 10; return r == r.rounded() ? String(Int(r)) : String(r) }

    /// The graph, without an XML heading, so it can also stand inside a page.
    public var svg: String {
        let l = PathLayout(s.map), lead = s.best(nil), on = lead?.edges ?? [], n = Self.n, top = 64.0, bottom = 58.0
        let w = max(l.width, 760), h = l.height + top + bottom
        var o = ["<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 \(n(w)) \(n(h))\" width=\"\(n(w))\" height=\"\(n(h))\" role=\"img\" aria-labelledby=\"graph-title graph-desc\" font-family=\"-apple-system, 'Segoe UI', Roboto, Helvetica, Arial, sans-serif\" font-size=\"13\">",
                 "<title id=\"graph-title\">\(Self.esc(s.map.title)) attack paths</title>", "<desc id=\"graph-desc\">\(Self.esc(headline)) \(Self.esc(s.chains.map { "\($0.chain.id) \($0.chain.title): \(standing($0.best))" }.joined(separator: ". ")))</desc>",
                 "<rect width=\"\(n(w))\" height=\"\(n(h))\" fill=\"#ffffff\"/>",
                 "<text x=\"26\" y=\"30\" font-size=\"18\" font-weight=\"600\" fill=\"#1b2430\">\(Self.esc(Self.wrap(s.map.title + " attack paths", (w - 52) / 1.4, lines: 1).first ?? ""))</text>",
                 "<text x=\"26\" y=\"50\" fill=\"#5b6472\">\(Self.esc(Self.wrap(headline, w - 52, lines: 1).first ?? ""))</text>", "<g transform=\"translate(0 \(n(top)))\">"]
        // The best way through is drawn last, so nothing crosses over it
        for x in l.lines.filter({ !on.contains($0.id) }) + l.lines.filter({ on.contains($0.id) }) {
            guard let a = x.points.first, let b = x.points.last else { continue }
            let strong = on.contains(x.id), done = strong && lead?.standing == .valid
            let v = s.map.edges.first { $0.id == x.id }.flatMap { s.verdict(edge: $0) }, c = done ? Self.color(.validated) : Self.color(v)
            var d = "M\(n(a.x)) \(n(a.y))"
            for (p, q) in zip(x.points, x.points.dropFirst()) { let (i, j) = PathLayout.curve(p, q); d += "C\(n(i.x)) \(n(i.y)) \(n(j.x)) \(n(j.y)) \(n(q.x)) \(n(q.y))" }
            let dash = !done && (v == .notTested || v == .inconclusive) ? " stroke-dasharray=\"\(strong ? "9 7" : "5 4")\"" : "", size = done ? "4.5" : strong ? "3" : "1.5"
            if done { o.append("<path d=\"\(d)\" fill=\"none\" stroke=\"\(c)\" stroke-width=\"13\" stroke-linecap=\"round\" opacity=\"0.18\"/>") }
            o.append("<g fill=\"none\" stroke=\"\(c)\" stroke-width=\"\(size)\" stroke-linecap=\"round\"\(strong ? "" : " opacity=\"0.8\"")><path d=\"\(d)\"\(dash)/><path d=\"M\(n(b.x - 9)) \(n(b.y - 6))L\(n(b.x - 1)) \(n(b.y))L\(n(b.x - 9)) \(n(b.y + 6))\"/></g>")
        }
        let size = PathLayout.box
        for b in l.boxes {
            guard let x = s.map.node(b.id) else { continue }
            let v = x.kind == .issue ? s.verdict(node: x.id) : nil, all = s.map.pieces(of: x.id), reached = x.kind == .goal && s.routes.contains { $0.standing == .valid && $0.nodes.last == x.id }
            let look = reached ? Verdict.validated : v, c = Self.color(look), at = (x: b.x - size.width / 2, y: b.y - size.height / 2), strong = lead?.nodes.contains(x.id) ?? false
            let says = v.map { v in all.count > 1 ? "\(v.title), \(all.filter { s.verdict($0) == .validated }.count) of \(all.count)" : v.title } ?? (x.kind == .entry ? "Starting point, assumed" : reached ? "Objective, reached" : "Objective, not shown")
            o.append("<g transform=\"translate(\(n(at.x)) \(n(at.y)))\"><title>\(Self.esc(x.title + ". " + says))</title><rect width=\"\(n(size.width))\" height=\"\(n(size.height))\" rx=\"\(x.kind == .issue ? 9 : 26)\" fill=\"\(Self.tint(look))\" stroke=\"\(c)\" stroke-width=\"\(strong ? "2.5" : "1.2")\"/>")
            let pad = x.kind == .issue ? 10.0 : 18.0
            for (i, t) in Self.wrap(x.title, size.width - 2 * pad, lines: 2).enumerated() { o.append("<text x=\"\(n(pad))\" y=\"\(22 + i * 17)\" font-weight=\"600\" fill=\"#1b2430\">\(Self.esc(t))</text>") }
            o.append("<circle cx=\"\(n(pad + 4))\" cy=\"\(n(size.height - 14))\" r=\"4\" fill=\"\(c)\"/><text x=\"\(n(pad + 13))\" y=\"\(n(size.height - 10))\" font-size=\"11\" fill=\"\(c)\">\(Self.esc(Self.wrap(says, (size.width - pad - 16) / 0.85, lines: 1).first ?? ""))</text></g>")
        }
        o.append("</g>")
        var x = 26.0
        for v in Verdict.allCases {
            o.append("<circle cx=\"\(n(x + 5))\" cy=\"\(n(h - 26))\" r=\"5\" fill=\"\(Self.color(v))\"/><text x=\"\(n(x + 16))\" y=\"\(n(h - 21.5))\" fill=\"#3b4452\">\(v.title)</text>"); x += Self.width(v.title) + 40
        }
        return o.joined(separator: "\n") + "\n</svg>\n"
    }

    // MARK: Page

    private func pill(_ t: String, _ v: Verdict?) -> String { "<span class=\"pill\" style=\"color:\(Self.color(v));background:\(Self.tint(v))\">\(Self.esc(t))</span>" }
    private func look(_ r: PathState.Route?) -> Verdict? { switch r?.standing { case .valid: return .validated; case .blocked: return .notReproduced; default: return (r?.proven ?? 0) + (r?.partial ?? 0) > 0 ? .partial : .notTested } }
    private func piece(_ p: AttackMap.Piece) -> String {
        let e = Self.esc, v = s.verdict(p), r = s.results[p.id]
        let more = [("To verify", p.condition), ("Possible if", p.possibleIf), ("The control holds if", p.holdsIf), ("The report's evidence", p.source), ("The report says", p.claim)].filter { !$0.1.isEmpty }
        return "<li>\(pill(v.title, v)) <strong>\(e(p.title))</strong> <span class=\"soft\">\(p.isHandOff ? "Hand-off" : "Weakness")</span><p>\(e(why(p)))</p>"
            + (r.map { r in let t = [test(p)].filter { !$0.isEmpty }.map(e) + r.evidence.map { "<code>\(e($0))</code>" }; return t.isEmpty ? "" : "<p class=\"soft\">\(t.joined(separator: " · "))</p>" } ?? "")
            + (more.isEmpty ? "" : "<details><summary>Details</summary><dl>\(more.map { "<dt>\($0)</dt><dd>\(e($1).replacingOccurrences(of: "\n", with: "<br>"))</dd>" }.joined())</dl></details>") + "</li>"
    }
    var html: String {
        let e = Self.esc, m = s.map
        var o = ["<!DOCTYPE html>", "<html lang=\"en\">", "<head>", "<meta charset=\"utf-8\">", "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">", "<title>\(e(m.title)) attack paths</title>", "<style>\(Self.style)</style>", "</head>", "<body>", "<header>",
                 "<h1>\(e(m.title)) attack paths</h1>", "<p class=\"soft\">\(e([app, day].filter { !$0.isEmpty }.joined(separator: " · ")))</p>", "<p>\(e(headline))</p>"]
        if let made = m.made { o.append("<p class=\"soft\">The paths were written by \(e(made.model)). The results come from tests.</p>") }
        o += ["</header>", "<main>", "<section>", "<h2>Attack graph</h2>", "<div class=\"graph\">", svg, "</div>", "</section>", "<section>", "<h2>Paths</h2>", "<div class=\"wide\">", "<table>", "<thead><tr><th>Path</th><th>Result</th><th>Impact</th><th>Feasibility</th></tr></thead>", "<tbody>"]
        for c in s.chains { o.append("<tr><td><a href=\"#path-\(anchor(c.chain))\">\(e(c.chain.id)) \(e(c.chain.title))</a></td><td>\(pill(standing(c.best), look(c.best)))</td><td>\(e(c.chain.impact))</td><td>\(e(c.chain.feasibility))</td></tr>") }
        o += ["</tbody>", "</table>", "</div>", "</section>"]
        for c in s.chains {
            o += ["<section id=\"path-\(anchor(c.chain))\">", "<h2>\(e(c.chain.id)) \(e(c.chain.title))</h2>", "<p>\(pill(standing(c.best), look(c.best)))</p>"]
            if c.best != nil { o.append("<p class=\"route\">\(e(route(c.best)))</p>") }
            if !c.chain.notes.isEmpty { o.append("<dl>\(c.chain.notes.map { "<dt>\(e($0.label))</dt><dd>\(e($0.text))</dd>" }.joined())</dl>") }
            // The best way first, then what only another way needs
            let first = (c.best?.nodes ?? []).flatMap { m.pieces(of: $0, in: c.chain.id) }, ids = Set(first.map(\.id)), rest = m.pieces(in: c.chain).filter { !ids.contains($0.id) }
            if !first.isEmpty { o += ["<h3>What it needs</h3>", "<ul class=\"pieces\">"] + first.map(piece) + ["</ul>"] }
            if !rest.isEmpty { o += ["<h3>\(first.isEmpty ? "What it needs" : "On other ways through")</h3>", "<ul class=\"pieces\">"] + rest.map(piece) + ["</ul>"] }
            o.append("</section>")
        }
        o += ["</main>", "<footer>", "<p class=\"soft\">Validated means a test showed it on a phone. Attacker positions are assumed, not tested. Made with Test Lab, which can import this page again.</p>", "</footer>"]
        // For importing it again
        if let d = try? JSONEncoder().encode(carried), let j = String(data: d, encoding: .utf8) { o.append("<script type=\"application/json\" id=\"test-lab-map\">\(j.replacingOccurrences(of: "<", with: "\\u003c"))</script>") }
        return (o + ["</body>", "</html>"]).joined(separator: "\n") + "\n"
    }
    private func anchor(_ c: AttackMap.Chain) -> String { String((s.map.chains.firstIndex { $0.id == c.id } ?? 0) + 1) }
    static let style = """

    body{margin:0 auto;max-width:1120px;padding:32px 24px;font:16px/1.55 -apple-system,"Segoe UI",Roboto,Helvetica,Arial,sans-serif;color:#1b2430;background:#fff}
    h1{font-size:28px;margin:0 0 4px}h2{font-size:21px;margin:40px 0 12px}h3{font-size:16px;margin:24px 0 8px}p{margin:6px 0}
    .soft{color:#5b6472;font-size:14px}.graph,.wide{overflow-x:auto}.graph{border:1px solid #dfe3e8;border-radius:10px}.graph svg{display:block;max-width:100%;height:auto;min-width:640px}
    table{border-collapse:collapse;width:100%}th,td{text-align:left;padding:9px 12px 9px 0;border-bottom:1px solid #dfe3e8;vertical-align:top}th{font-size:14px;color:#5b6472}
    .pill{display:inline-block;padding:1px 9px;border-radius:6px;font-size:14px;font-weight:600}.route{font-size:15px}
    .pieces{list-style:none;padding:0;margin:0}.pieces li{padding:12px 0;border-top:1px solid #dfe3e8}dt{font-weight:600;margin-top:8px}dd{margin:0;overflow-wrap:anywhere}
    code{font:13px ui-monospace,Menlo,Consolas,monospace;overflow-wrap:anywhere}summary{cursor:pointer;color:#1d4ed8;font-size:14px}a{color:#1d4ed8}
    @media print{body{max-width:none;padding:0}section{break-inside:auto}.pieces li,tr{break-inside:avoid}}

    """
    // MARK: JSON

    /// The layout docs/attack-paths.md describes, with the results added, and under "test_lab" the whole map as this app keeps it.
    var json: Data {
        let m = s.map, day = ISO8601DateFormatter()
        func result(_ p: AttackMap.Piece) -> [String: Any] {
            let r = s.results[p.id]; var o: [String: Any] = ["verdict": s.verdict(p).rawValue, "reason": why(p), "evidence": r?.evidence ?? []]
            if let d = r?.date { o["date"] = day.string(from: d) }
            if !test(p).isEmpty { o["source"] = test(p) }
            return o
        }
        var used = Set(m.nodes.compactMap(\.number)), rank: [String: Int] = [:]
        for x in m.nodes where x.kind == .issue {
            let k = x.number.flatMap { n in rank.values.contains(n) ? nil : n } ?? (1...).first { !used.contains($0) }!
            used.insert(k); rank[x.id] = k
        }
        var o: [String: Any] = ["app": ["name": m.title, "package": m.app, "version": m.version], "exported": day.string(from: date),
                                "summary": ["paths": m.chains.count, "paths_validated": valid, "pieces": m.pieces.count, "validated": count(.validated), "partial": count(.partial), "not_reproduced": count(.notReproduced), "inconclusive": count(.inconclusive), "not_tested": count(.notTested)]]
        o["findings"] = m.nodes.filter { $0.kind == .issue }.map { x -> [String: Any] in
            let p = m.pieces.first { $0.id == x.id }
            var f: [String: Any] = ["id": x.id, "rank": rank[x.id]!, "title": x.name, "gives": x.gives, "validation_status": s.verdict(node: x.id).title]
            if let p { f["root_cause"] = p.condition; f["evidence"] = p.source; f["component"] = p.finding.locations.first ?? ""; f["severity"] = p.finding.severity.title; f["result"] = result(p) }
            return f
        }
        o["graph"] = ["nodes": m.nodes.map { x -> [String: Any] in
            var n: [String: Any] = ["id": x.id, "kind": ["entry": "attacker", "issue": "finding", "goal": "objective"][x.kind.rawValue]!, "label": x.name, "zone": x.zone]
            if x.kind == .issue { n["finding"] = x.id; n["rank"] = rank[x.id]! }
            return n
        }, "edges": m.edges.map { e -> [String: Any] in
            var x: [String: Any] = ["from": e.from, "to": e.to, "relationship": e.label]; if let c = e.chains { x["chains"] = c }; return x
        }]
        o["chains"] = m.chains.map { c -> [String: Any] in
            let best = s.best(c.id)
            var x: [String: Any] = ["id": c.id, "rank": c.rank, "short": c.title, "links": c.issues, "impact_level": c.impact, "feasibility": c.feasibility, "status": standing(best), "best_way": best?.nodes ?? []]
            if let g = c.goal { x["objective_node"] = g }
            for (label, key) in [("Summary", "summary"), ("Prerequisites", "prerequisites"), ("Attack sequence", "sequence"), ("Final impact", "impact"), ("Still to show", "hand_off"), ("Detection", "detection")] { if let t = c.note(label) { x[key] = t } }
            return x
        }
        o["validation_plan"] = m.pieces.filter(\.isHandOff).map { p -> [String: Any] in
            ["chain": p.chain ?? "", "transition": p.title, "condition": p.condition, "evidence_source": p.source, "possible_if": p.possibleIf, "control_holds_if": p.holdsIf, "status": s.verdict(p).title, "finding": p.node, "result": result(p)]
        }
        if let d = try? JSONEncoder().encode(carried), let whole = try? JSONSerialization.jsonObject(with: d) { o["test_lab"] = ["format": 1, "map": whole] }
        return (try? JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys])) ?? Data()
    }

    /// The map inside a page or JSON file this app exported.
    static func embedded(_ d: Data) -> AttackMap? {
        if let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] {
            guard let whole = (o["test_lab"] as? [String: Any])?["map"], let m = try? JSONSerialization.data(withJSONObject: whole) else { return nil }
            return try? JSONDecoder().decode(AttackMap.self, from: m)
        }
        guard let t = String(data: d, encoding: .utf8), let a = t.range(of: "id=\"test-lab-map\">"), let b = t.range(of: "</script>", range: a.upperBound..<t.endIndex) else { return nil }
        return try? JSONDecoder().decode(AttackMap.self, from: Data(t[a.upperBound..<b.lowerBound].utf8))
    }

    // MARK: Markdown

    /// Which map a Markdown file came from.
    static func origin(_ d: Data) -> String? { String(data: d, encoding: .utf8).flatMap { AttackMap.all(#"<!-- test-lab-map: ([0-9a-f]{4,16}) -->"#, $0, group: 1).first } }

    /// Ordinary Markdown that GitHub and most editors draw, and that this app can read as a report again.
    var markdown: String {
        let m = s.map
        func line(_ t: String) -> String {
            var o = ""
            for c in t.components(separatedBy: .whitespacesAndNewlines).filter({ !$0.isEmpty }).joined(separator: " ") { if "\\`*<[]".contains(c) { o.append("\\") }; o.append(c) }
            return o
        }
        func cell(_ t: String) -> String { let l = line(t).replacingOccurrences(of: "|", with: "\\|"); return l.isEmpty ? " " : l }
        func code(_ t: String) -> String { "`" + t.replacingOccurrences(of: "`", with: "'").replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "|", with: "\\|") + "`" }
        // Inside a quoted Mermaid label only these would end it or be taken for markup
        func label(_ t: String) -> String { t.components(separatedBy: .newlines).joined(separator: " ").replacingOccurrences(of: "\"", with: "'").replacingOccurrences(of: "`", with: "'").replacingOccurrences(of: "<", with: "‹").replacingOccurrences(of: ">", with: "›").replacingOccurrences(of: "|", with: "/").replacingOccurrences(of: "#(?=[a-z0-9]+;)", with: "", options: .regularExpression) }
        var ids: [String: String] = [:], numbers: [String: Int] = [:], used = Set(m.nodes.compactMap(\.number)), at = (e: 0, o: 0)
        for x in m.nodes {
            switch x.kind {
            case .entry: at.e += 1; ids[x.id] = "E\(at.e)"
            case .goal: at.o += 1; ids[x.id] = "O\(at.o)"
            case .issue:
                let k = x.number.flatMap { n in numbers.values.contains(n) ? nil : n } ?? (1...).first { !used.contains($0) }!
                used.insert(k); numbers[x.id] = k; ids[x.id] = "I\(k)"
            }
        }
        func number(_ id: String) -> String { numbers[id].map { "#\($0)" } ?? m.node(id)?.title ?? id }
        let chain = Dictionary(m.chains.enumerated().map { ($1.id, "C\($0 + 1)") }, uniquingKeysWith: { a, _ in a })
        var o = ["# \(line(m.title)) attack paths", "", (m.app.isEmpty ? "" : "Package `\(m.app)`" + (m.version.isEmpty ? "" : ", version \(m.version)") + ". ") + "\(day).", "", line(headline), ""]
        if let made = m.made { o += ["The paths were written by \(line(made.model)). The results come from tests.", ""] }
        o += ["![Attack graph](\(base.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? base).svg)", "", "## Attack graph", "", "```mermaid", "flowchart LR"]
        var zones: [String] = []
        for x in m.nodes where !zones.contains(x.zone) { zones.append(x.zone) }
        for (i, z) in zones.enumerated() {
            let inside = z.isEmpty ? "  " : "    "
            if !z.isEmpty { o.append("  subgraph Z\(i)[\"\(label(z))\"]") }
            for x in m.nodes where x.zone == z {
                switch x.kind {
                case .entry: o.append("\(inside)\(ids[x.id]!)([\"\(label(x.title))\"]):::entry")
                case .goal: o.append("\(inside)\(ids[x.id]!)([\"\(label(x.title))\"]):::goal")
                case .issue: o.append("\(inside)\(ids[x.id]!)[\"#\(numbers[x.id]!) \(label(x.name))\"]:::\(["validated": "yes", "partial": "part", "notReproduced": "no"][s.verdict(node: x.id).rawValue] ?? "open")") }
            }
            if !z.isEmpty { o.append("  end") }
        }
        for x in m.edges { if let a = ids[x.from], let b = ids[x.to] { let t = label(x.label); o.append("  \(a) -->\(t.isEmpty ? "" : "|\"\(t)\"|") \(b)") } }
        for (k, v) in [("yes", Verdict.validated), ("part", .partial), ("no", .notReproduced), ("open", .notTested)] { o.append("  classDef \(k) fill:\(Self.tint(v)),stroke:\(Self.color(v)),color:#1b2430") }
        o += ["  classDef entry fill:#ffffff,stroke:#5b6472,color:#1b2430", "  classDef goal fill:#ffffff,stroke:#1b2430,color:#1b2430", "```", "", "Red was validated, orange partly, and green was tested and didn't hold.", "",
              "## Chain ranking", "", "| Rank | Chain | Links | Impact | Feasibility | Status |", "|---|---|---|---|---|---|"]
        for (i, c) in s.chains.enumerated() { o.append("| \(i + 1) | \(chain[c.id]!) \(cell(c.chain.title)) | \(c.chain.issues.map(number).joined(separator: ", ")) | \(cell(c.chain.impact)) | \(cell(c.chain.feasibility)) | \(cell(standing(c.best))) |") }
        o += ["", "## Chain details"]
        for c in s.chains {
            o += ["", "### \(chain[c.id]!) \(line(c.chain.goal.flatMap { m.node($0)?.title } ?? c.chain.title))", "", "- **Result.** \(line(standing(c.best)))"]
            if c.best != nil { o.append("- **Best way through.** \(line(route(c.best)))") }
            o += c.chain.notes.map { "- **\(line($0.label)).** \(line($0.text))" }
        }
        o += ["", "## Test results", "", "| Part | Kind | Result | Reason | Evidence |", "|---|---|---|---|---|"]
        for p in m.pieces { o.append("| \(p.chain.flatMap { chain[$0] }.map { $0 + ": " } ?? number(p.node) + " ")\(cell(p.title)) | \(p.isHandOff ? "Hand-off" : "Weakness") | \(s.verdict(p).title) | \(cell(why(p))) | \((s.results[p.id]?.evidence ?? []).map(code).joined(separator: ", ")) |") }
        let gives = m.nodes.filter { $0.kind == .issue && !$0.gives.isEmpty }, steps = m.pieces.filter(\.isHandOff)
        if !gives.isEmpty { o += ["", "## Relationship matrix", "", "| Issue | Gives attacker |", "|---|---|"] + gives.map { "| \(number($0.id)) | \(cell($0.gives)) |" } }
        if !steps.isEmpty {
            o += ["", "## Validation plan", "", "| Chain | Transition | Condition to verify | Evidence source | Possible if | Control holds if | Status |", "|---|---|---|---|---|---|---|"]
            o += steps.map { "| \(chain[$0.chain ?? ""] ?? "") | \([$0.title, $0.condition, $0.source, $0.possibleIf, $0.holdsIf, s.verdict($0).title].map(cell).joined(separator: " | ")) |" }
        }
        return (o + ["", "Validated means a test showed it on a phone. Attacker positions are assumed, not tested.", "", "<!-- test-lab-map: \(m.id) -->"]).joined(separator: "\n") + "\n"
    }
}
