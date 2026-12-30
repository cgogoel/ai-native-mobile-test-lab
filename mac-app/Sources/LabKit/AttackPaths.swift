import Foundation

/// Ways an attacker could get from an outside position to something worth having, from an attack path
/// report. Each path is made of weaknesses, and of hand-offs: what has to be true for one weakness to
/// lead to the next. Both become findings, so they're tested and judged like any other.
public struct AttackMap: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable { case entry, issue, goal }
    public struct Node: Codable, Equatable, Identifiable, Sendable {
        public var id: String, title: String, kind: Kind
        public var zone = ""
        /// What an attacker has once this holds.
        public var gives = ""
        public var number: Int? { title.hasPrefix("#") ? Int(title.dropFirst().prefix { $0.isNumber }) : nil }
        public var name: String { title.hasPrefix("#") ? String(title.drop { $0 != " " }.dropFirst()) : title }
    }
    public struct Edge: Codable, Equatable, Identifiable, Hashable, Sendable {
        public var from: String, to: String
        public var label = ""
        /// The paths it belongs to, when the report says. nil means any path with both its ends.
        public var chains: [String]?
        public var id: String { from + ">" + to }
    }
    /// One thing to show: that a weakness is real, or that a hand-off works.
    public struct Piece: Codable, Equatable, Identifiable, Sendable {
        public var id: String
        /// The weakness it's about, and for a hand-off the path it belongs to.
        public var node: String, chain: String?
        public var title: String
        public var condition = "", source = "", possibleIf = "", holdsIf = ""
        /// What the report says about it. Never counted as a result.
        public var claim = ""
        public var finding: Finding
        /// The report itself said which weakness a hand-off leaves, so it isn't worked out from its words.
        public var placed: Bool?
        public var isHandOff: Bool { chain != nil }
    }
    public struct Chain: Codable, Equatable, Identifiable, Sendable {
        public struct Note: Codable, Equatable, Sendable { public var label: String, text: String }
        public var id: String, title: String
        public var rank = 0, impact = "", feasibility = "", claim = ""
        public var goal: String?
        public var issues: [String] = []
        public var notes: [Note] = []
        public func note(_ label: String) -> String? { notes.first { $0.label.lowercased().hasPrefix(label.lowercased()) }?.text }
    }
    /// A verdict someone reached themselves, for what the lab can't show.
    public struct Manual: Codable, Equatable, Sendable {
        public var verdict: Verdict, note: String, date: Date
        public init(verdict: Verdict, note: String, date: Date = Date()) { self.verdict = verdict; self.note = note; self.date = date }
    }
    public struct File: Codable, Equatable, Sendable { public var name: String, data: Data }

    public var id: String
    public var title: String, app: String, version: String
    public var nodes: [Node], edges: [Edge], chains: [Chain], pieces: [Piece]
    public var manual: [String: Manual] = [:]
    public var files: [File] = []
    public var added = Date()
    /// Only for a report a model wrote here.
    public var made: Made?
    /// Results that came with an imported report. Tests and decisions made on this Mac count before them.
    public var brought: [String: PathState.Result]?
    /// Adds results from another copy of the same report. The newer of two counts.
    mutating func bring(_ new: [String: PathState.Result]?) {
        guard let new, !new.isEmpty else { return }
        brought = (brought ?? [:]).merging(new) { a, b in (b.date ?? .distantPast) > (a.date ?? .distantPast) ? b : a }
    }

    public func node(_ id: String) -> Node? { nodes.first { $0.id == id } }
    public func chain(_ id: String?) -> Chain? { chains.first { $0.id == id } }
    public func pieces(of node: String, in chain: String? = nil) -> [Piece] { pieces.filter { $0.node == node && ($0.chain == nil || chain == nil || $0.chain == chain) } }
    /// Everything that has to hold on a path, in the report's order.
    public func pieces(in chain: Chain) -> [Piece] { pieces.filter { $0.chain == chain.id || ($0.chain == nil && chain.issues.contains($0.node)) } }

    /// Every way through a chain, from an outside position to its objective, using only its weaknesses.
    public func routes(_ c: Chain) -> [[String]] {
        let goals = Set(c.goal.map { [$0] } ?? nodes.filter { $0.kind == .goal }.map(\.id))
        let allowed = Set(c.issues), next = Dictionary(grouping: edges, by: \.from)
        var out: [[String]] = []
        func walk(_ path: [String]) {
            guard out.count < 200, let at = path.last else { return }
            if goals.contains(at) { out.append(path); return }
            for e in next[at] ?? [] where !path.contains(e.to) && e.chains?.contains(c.id) != false && (goals.contains(e.to) || node(e.to)?.kind == .issue && (allowed.isEmpty || allowed.contains(e.to))) { walk(path + [e.to]) }
        }
        for n in nodes where n.kind == .entry { walk([n.id]) }
        return out
    }
}

/// What tests have shown about a map, and what that makes of each path.
public struct PathState: Equatable, Sendable {
    public struct Result: Codable, Equatable, Sendable {
        public var verdict: Verdict, reason: String
        public var evidence: [String] = []
        public var run: UUID?, date: Date?
        public var byHand = false
        /// The test's name, for a result that came with an imported report.
        public var from: String?
    }
    public enum Standing: Equatable, Sendable {
        /// Every weakness and hand-off on the way was validated.
        case valid
        /// Something on the way was tested and didn't hold.
        case blocked(String)
        case open
    }
    public struct Route: Equatable, Identifiable, Sendable {
        public var chain: String, nodes: [String]
        public var standing: Standing
        public var proven: Int, partial: Int, total: Int
        public var id: String { chain + ":" + nodes.joined(separator: ">") }
        public var edges: Set<String> { Set(zip(nodes, nodes.dropFirst()).map { $0 + ">" + $1 }) }
        var score: Double { total == 0 ? 0 : (Double(proven) + Double(partial) / 2) / Double(total) }
    }
    public let map: AttackMap
    public private(set) var results: [String: Result] = [:]
    /// Best first.
    public private(set) var routes: [Route] = []

    /// The newest run that settled a piece counts. One that couldn't tell doesn't undo it.
    public init(_ map: AttackMap, runs: [RunRecord]) {
        self.map = map
        let prefix = map.prefix
        for r in runs.sorted(by: { $0.started > $1.started }) {
            for o in r.outcomes where o.finding.id.hasPrefix(prefix) {
                let id = String(o.finding.id.dropFirst(prefix.count))
                let new = Result(verdict: o.verdict, reason: o.reason, evidence: o.evidence, run: r.id, date: r.started)
                guard let old = results[id] else { results[id] = new; continue }
                if Self.weight(old.verdict) == 0 && Self.weight(new.verdict) > 0 || old.verdict == .notTested && new.verdict != .notTested { results[id] = new }
            }
        }
        for (id, b) in map.brought ?? [:] {
            guard let own = results[id] else { results[id] = b; continue }
            if Self.weight(own.verdict) == 0 && Self.weight(b.verdict) > 0 || own.verdict == .notTested && b.verdict != .notTested { results[id] = b }
        }
        for (id, m) in map.manual { results[id] = Result(verdict: m.verdict, reason: m.note.isEmpty ? "Decided by you." : "Decided by you: \(m.note)", date: m.date, byHand: true) }
        let rank = Dictionary(map.chains.map { ($0.id, $0.rank) }, uniquingKeysWith: { a, _ in a })
        routes = map.chains.flatMap { c in map.routes(c).map { route(c, $0) } }.sorted { a, b in
            func order(_ r: Route) -> Int { switch r.standing { case .valid: return 0; case .open: return 1; case .blocked: return 2 } }
            if order(a) != order(b) { return order(a) < order(b) }
            if a.score != b.score { return a.score > b.score }
            if rank[a.chain] != rank[b.chain] { return (rank[a.chain] ?? 0) < (rank[b.chain] ?? 0) }
            // Of two ways through the same path, the one that needs less
            return (a.nodes.count, a.id) < (b.nodes.count, b.id)
        }
    }
    private static func weight(_ v: Verdict) -> Int { [.validated, .partial, .notReproduced].contains(v) ? 1 : 0 }

    public func verdict(_ p: AttackMap.Piece) -> Verdict { results[p.id]?.verdict ?? .notTested }
    /// A weakness together with its hand-offs. One that failed fails it; validated means all of them were.
    public func verdict(node: String, chain: String? = nil) -> Verdict { Self.together(map.pieces(of: node, in: chain).map(verdict)) }
    static func together(_ v: [Verdict]) -> Verdict {
        if v.isEmpty { return .notTested }
        if v.contains(.notReproduced) { return .notReproduced }
        if v.allSatisfy({ $0 == .validated }) { return .validated }
        if v.contains(.validated) || v.contains(.partial) { return .partial }
        return v.contains(.inconclusive) ? .inconclusive : .notTested
    }
    private func route(_ c: AttackMap.Chain, _ nodes: [String]) -> Route {
        let all = nodes.flatMap { map.pieces(of: $0, in: c.id) }, v = all.map(verdict)
        let stop = all.first { verdict($0) == .notReproduced }
        let proven = v.filter { $0 == .validated }.count
        return Route(chain: c.id, nodes: nodes, standing: stop.map { .blocked($0.title) } ?? (!all.isEmpty && proven == all.count ? .valid : .open),
                     proven: proven, partial: v.filter { $0 == .partial }.count, total: all.count)
    }
    public func best(_ chain: String?) -> Route? { routes.first { chain == nil || $0.chain == chain } }
    /// Chains with their best way through, best first.
    public struct Ranked: Identifiable, Equatable, Sendable { public var chain: AttackMap.Chain, best: Route?; public var id: String { chain.id } }
    public var chains: [Ranked] {
        let at = Dictionary(routes.enumerated().map { ($1.chain, $0) }, uniquingKeysWith: min)
        return map.chains.sorted { (at[$0.id] ?? .max, $0.rank) < (at[$1.id] ?? .max, $1.rank) }.map { Ranked(chain: $0, best: best($0.id)) }
    }
    /// How far an arrow is proven: it leaves a weakness, so it stands for what that weakness hands on.
    /// nil for one that starts at an outside position, which is assumed and not tested.
    public func verdict(edge e: AttackMap.Edge, chain: String? = nil) -> Verdict? {
        map.node(e.from)?.kind == .issue ? verdict(node: e.from, chain: chain) : nil
    }
}

extension PathState.Route {
    public var summary: String {
        switch standing {
        case .valid: return "Valid path"
        case .blocked(let at): return "Blocked at: \(at)"
        case .open: return proven == 0 && partial == 0 ? "Nothing proven yet" : "\(proven) of \(total) proven" + (partial > 0 ? ", \(partial) partly" : "")
        }
    }
}

// MARK: Reading the reports

extension AttackMap {
    var prefix: String { "path:\(id):" }

    /// An attack path report in Markdown. docs/attack-paths.md describes the parts it needs.
    public static func read(_ data: Data, fileName: String) throws -> AttackMap {
        guard let text = String(data: data, encoding: .utf8) else { throw LabError("\(fileName) isn't text.") }
        if let j = JSONValue.parse(data) { return try result(j, data, fileName) }
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        // The graph with the most in it is the one of all paths
        let graphs = blocks(lines).map(graph)
        guard let g = graphs.max(by: { $0.edges.count < $1.edges.count }), !g.edges.isEmpty else { throw LabError("\(fileName) has no attack graph in it. It needs a Mermaid flowchart; see docs/attack-paths.md.") }
        let about = first(#"[Pp]ackage `([A-Za-z0-9._-]+)`"#, text) ?? first(#"[Bb]undle(?: ID)? `([A-Za-z0-9._-]+)`"#, text) ?? ""
        let heading = lines.first { $0.hasPrefix("# ") }.map { String($0.dropFirst(2)) } ?? (fileName as NSString).deletingPathExtension
        let name = heading.replacingOccurrences(of: #"\s*[:–—-]?\s*attack (paths?|chains?)\s*$"#, with: "", options: [.regularExpression, .caseInsensitive])
        var m = AttackMap(id: mark(data), title: name.isEmpty ? heading : name, app: about, version: first(#"[Vv]ersion ([0-9]+(?:\.\w+)*)"#, text) ?? "", nodes: g.nodes, edges: g.edges, chains: [], pieces: [])
        m.files = [File(name: fileName, data: data)]

        for row in table(lines, with: ["issue", "gives"]) {
            if let n = row["issue"].flatMap(number), let i = m.nodes.firstIndex(where: { $0.number == n }) { m.nodes[i].gives = row.first { $0.key.hasPrefix("gives") }?.value ?? "" }
        }
        m.readChains(lines)
        for n in m.nodes where n.kind == .issue { m.pieces.append(m.weakness(n, nil)) }
        var count: [String: Int] = [:]
        for row in table(lines, with: ["chain", "condition"]) {
            guard let cell = row["chain"], let c = m.chains.first(where: { cell.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).first.map(String.init) == $0.id }) else { continue }
            count[c.id, default: 0] += 1
            func get(_ k: String) -> String { row.first { $0.key.hasPrefix(k) }?.value ?? "" }
            let title = get("transition").isEmpty ? get("condition") : get("transition")
            m.pieces.append(Piece(id: "\(c.id).\(count[c.id]!)", node: "", chain: c.id, title: title, condition: get("condition"), source: get("evidence"),
                                  possibleIf: get("possible"), holdsIf: get("control"), claim: get("status"), finding: Finding(id: "", title: title, detail: "", severity: .info, source: "")))
        }
        m.settle()
        return m
    }

    private static func mark(_ d: Data) -> String {
        var h: UInt64 = 0xcbf29ce484222325
        for b in d { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return String(h, radix: 16)
    }

    /// The same report as one JSON file: findings, chains and the graph, with everything the two other files hold between them.
    static func result(_ j: JSONValue, _ data: Data, _ fileName: String) throws -> AttackMap {
        guard let found = j["findings"]?.array, let paths = j["chains"]?.array, let drawn = j["graph"]?["nodes"]?.array, let lines = j["graph"]?["edges"]?.array else {
            throw LabError("\(fileName) isn't an attack path result. It needs findings, chains and a graph; see docs/attack-paths.md.")
        }
        func s(_ v: JSONValue?) -> String { v?.string ?? v?.int.map(String.init) ?? v?.array.map { $0.compactMap(\.string).joined(separator: "\n") } ?? "" }
        guard !paths.isEmpty else { let why = s(j["no_chains_reason"]); throw LabError("\(fileName) has no attack paths in it." + (why.isEmpty ? "" : " It says: \(why)")) }
        let app = s(j["app"]?["package"]).isEmpty ? s(j["app"]?["bundle_id"]) : s(j["app"]?["package"]), name = s(j["app"]?["name"])
        var m = AttackMap(id: mark(data), title: name.isEmpty ? (fileName as NSString).deletingPathExtension : name, app: AppSource.isAppID(app) ? app : "",
                          version: first(#"^([0-9]+(?:\.\w+)*)"#, s(j["app"]?["version"])) ?? "", nodes: [], edges: [], chains: [], pieces: [])
        m.files = [File(name: fileName, data: data)]

        let byID = Dictionary(found.map { (s($0["id"]), $0) }, uniquingKeysWith: { a, _ in a })
        var at: [String: String] = [:], rank: [Int: String] = [:]   // a finding's node, by its id and by its number
        for n in drawn.prefix(400) {
            let id = s(n["id"]), look = s(n["kind"]).lowercased(), f = byID[s(n["finding"])]
            guard !id.isEmpty, !m.nodes.contains(where: { $0.id == id }) else { continue }
            let kind: Kind = look == "attacker" || look == "entry" ? .entry : look == "objective" || look == "goal" ? .goal : .issue
            var title = s(n["label"]).isEmpty ? id : s(n["label"])
            if kind == .issue {
                if let r = n["rank"]?.int ?? f?["rank"]?.int { title = "#\(r) \(title)"; rank[r] = id }
                at[s(n["finding"])] = id
            }
            m.nodes.append(Node(id: id, title: title, kind: kind, zone: s(n["zone"]), gives: s(f?["gives"])))
        }
        let known = Set(m.nodes.map(\.id))
        for e in lines.prefix(2000) {
            var x = Edge(from: s(e["from"]), to: s(e["to"]), label: s(e["relationship"])); x.chains = e["chains"]?.array?.compactMap(\.string)
            if x.from != x.to, known.contains(x.from), known.contains(x.to), !m.edges.contains(where: { $0.id == x.id }) { m.edges.append(x) }
        }
        for (i, p) in paths.enumerated() {
            var c = Chain(id: s(p["id"]).isEmpty ? "C\(i + 1)" : s(p["id"]), title: s(p["short"]).isEmpty ? s(p["objective"]) : s(p["short"]))
            guard !m.chains.contains(where: { $0.id == c.id }) else { continue }
            c.rank = p["rank"]?.int ?? i + 1; c.impact = s(p["impact_level"]); c.feasibility = s(p["feasibility"]); c.claim = s(p["status"])
            c.goal = m.node(s(p["objective_node"]))?.id; c.issues = (p["links"]?.array ?? []).compactMap { $0.string.flatMap { at[$0] } }
            c.notes = [("Summary", "summary"), ("Prerequisites", "prerequisites"), ("Attack sequence", "sequence"), ("Final impact", "impact"), ("Still to show", "hand_off"), ("Detection and breaking the path", "detection")]
                .compactMap { t, k in s(p[k]).isEmpty ? nil : Chain.Note(label: t, text: s(p[k])) }
            if !m.routes(c).isEmpty { m.chains.append(c) }
        }
        guard !m.chains.isEmpty else { throw LabError("None of the paths in \(fileName) leads from an attacker to its objective.") }

        for n in m.nodes where n.kind == .issue {
            guard let f = at.first(where: { $0.value == n.id }).flatMap({ byID[$0.key] }) else { m.pieces.append(m.weakness(n, nil)); continue }
            let level = ScanImport.severity(f["severity"]) ?? .medium
            var p = m.weakness(n, .object(["rule": .string(s(f["title"])), "what": .string(s(f["root_cause"])), "loc": .string(s(f["component"])), "evidence": .string(s(f["evidence"]))]))
            p.finding.severity = level; p.finding.tags["Severity"] = [level.title]; p.claim = s(f["validation_status"])
            m.pieces.append(p)
        }
        var count: [String: Int] = [:]
        for row in j["validation_plan"]?.array ?? [] {
            guard let c = m.chain(s(row["chain"])) else { continue }
            count[c.id, default: 0] += 1
            let move = s(row["transition"]), sides = move.components(separatedBy: " to ")
            // "#1 to #6" is what #1 hands on. With several on the left, or an outside position, it's about the one it leads to
            func named(_ t: String?) -> [String] { Self.all(#"#(\d+)"#, t ?? "", group: 1).compactMap { Int($0).flatMap { rank[$0] } }.filter(c.issues.contains) }
            let from = named(sides.first), to = named(sides.count > 1 ? sides.last : nil), node = from.count == 1 ? from[0] : to.first ?? from.first ?? ""
            func words(_ t: String) -> String { rank.sorted { $0.key > $1.key }.reduce(t) { $0.replacingOccurrences(of: "#\($1.key)", with: m.node($1.value)?.name ?? "") } }
            var p = Piece(id: "\(c.id).\(count[c.id]!)", node: node, chain: c.id, title: words(move).isEmpty ? s(row["condition"]) : words(move), condition: s(row["condition"]), source: s(row["evidence_source"]),
                          possibleIf: s(row["possible_if"]), holdsIf: s(row["control_holds_if"]), claim: s(row["status"]), finding: Finding(id: "", title: "", detail: "", severity: .info, source: ""))
            p.placed = node.isEmpty ? nil : true
            m.pieces.append(p)
        }
        m.settle()
        return m
    }

    /// Adds what a triage page says about each numbered weakness: its rule, hosts, code and evidence.
    public mutating func add(triage rows: [JSONValue], file: File) {
        for i in pieces.indices where !pieces[i].isHandOff {
            guard let n = node(pieces[i].node), let k = n.number, rows.indices.contains(k - 1) else { continue }
            let keep = pieces[i].finding.note == Self.chosen ? pieces[i].finding : nil
            pieces[i] = weakness(n, rows[k - 1])
            if let keep { pieces[i].finding.check = keep.check; pieces[i].finding.fact = keep.fact; pieces[i].finding.note = keep.note }
        }
        files.removeAll { $0.name == file.name }; files.append(file)
        settle()
    }
    /// The findings in a triage page, and the app they're about. The page keeps them as a list in its script.
    public static func triage(_ data: Data) -> (app: String, rows: [JSONValue])? {
        guard let s = String(data: data, encoding: .utf8), let a = s.range(of: #"const F\s*=\s*\["#, options: .regularExpression),
              let b = s.range(of: "\n];", range: a.upperBound..<s.endIndex), let rows = JSONValue.parse("[" + String(s[a.upperBound..<b.lowerBound]) + "]")?.array, !rows.isEmpty else { return nil }
        return (first(#"class="mono">\s*([A-Za-z][A-Za-z0-9_-]*(?:\.[A-Za-z0-9_-]+)+)"#, s) ?? "", rows)
    }

    static let source = "Attack paths", chosen = "Chosen by you"

    /// Lets someone correct which check fits.
    public mutating func choose(_ check: Check?, for piece: String) {
        guard let i = pieces.firstIndex(where: { $0.id == piece }) else { return }
        pieces[i].finding.check = check; pieces[i].finding.fact = nil
        pieces[i].finding.ruled = check == nil ? .later : .matched; pieces[i].finding.note = Self.chosen
    }
    public mutating func move(_ piece: String, to node: String) {
        guard let i = pieces.firstIndex(where: { $0.id == piece && $0.isHandOff }) else { return }
        pieces[i].node = node
    }

    private func weakness(_ n: Node, _ row: JSONValue?) -> Piece {
        func s(_ k: String) -> String { row?[k]?.string ?? "" }
        let rule = s("rule"), base = String(rule.components(separatedBy: " (")[0].components(separatedBy: " + ")[0]).trimmingCharacters(in: .whitespaces)
        let severity: Finding.Severity = ["review": .high, "cond": .medium, "low": .low, "fp": .info, "info": .info][s("v")] ?? .medium
        let where_ = Self.all(#"[\w$/.-]+\.(?:java|kt|smali|xml|swift|m|js):\d+"#, s("evidence"))
        var f = Finding(id: prefix + n.id, title: s("what").isEmpty ? n.name : n.name + ": " + s("what"), detail: [s("loc"), s("verdict")].filter { !$0.isEmpty }.joined(separator: "\n\n"),
                        severity: severity, source: Self.source, locations: Array(where_.prefix(6)), rule: "path/" + n.id, code: s("evidence").isEmpty ? nil : s("evidence"))
        f.tags = ["Severity": [severity.title], "Tool": [Self.source], "Issue type": [n.title]]
        // "also decrypted: ..." lists hosts the weakness isn't mainly about. They'd let another SDK's traffic prove it.
        let main = s("evidence").components(separatedBy: "\n").filter { !$0.lowercased().trimmingCharacters(in: .whitespaces).hasPrefix("also ") }.joined(separator: "\n")
        let all = [rule, s("what"), main, s("loc")].joined(separator: "\n")
        f.check = PathChecks.weakness(name: n.name, rule: base, text: all)
        // What names a host best: an address in the evidence, then the rule, then anywhere
        let plain = ScanImport.hosts(in: all, plain: true)
        f.hosts = f.check == .cleartext && !plain.isEmpty ? plain : f.check == .cleartext || f.check == .rawSocket || f.check == .httpAddress ? (PathChecks.hosts(rule) + PathChecks.hosts(main)).unique : PathChecks.hosts(all)
        if f.check == .appFact { f.fact = Fact.match(title: n.name + " " + base + " " + s("what")) }
        f.ruled = f.check == nil ? .later : .matched
        return Piece(id: n.id, node: n.id, chain: nil, title: n.name, condition: s("what"), source: s("evidence"), claim: s("v").isEmpty ? "" : ["review": "Review", "cond": "Conditional", "low": "Low risk", "fp": "False positive", "info": "Hardening"][s("v")] ?? "", finding: f)
    }

    /// Works out which weakness each hand-off belongs to, and what could show it.
    private mutating func settle() {
        let about = Dictionary(uniqueKeysWithValues: nodes.filter { $0.kind == .issue }.map { n -> (String, Set<String>) in
            let f = pieces.first { $0.id == n.id }?.finding
            return (n.id, PathChecks.words([n.title, n.gives, f?.title ?? "", f?.detail ?? "", f?.code ?? ""].joined(separator: " ")))
        })
        let spread = Dictionary(about.values.flatMap { $0 }.map { ($0, 1) }, uniquingKeysWith: +)
        for i in pieces.indices where pieces[i].isHandOff {
            let c = chain(pieces[i].chain), p = pieces[i]
            let words = PathChecks.words([p.title, p.condition, p.source, p.possibleIf, p.holdsIf].joined(separator: " "))
            let options = (c?.issues ?? []).filter { about[$0] != nil }
            // Words that few weaknesses share say the most. A file name or a line in the capture counts for more.
            func fit(_ n: String) -> Double { about[n]!.intersection(words).reduce(0) { $0 + ($1.contains { $0.isNumber || $0 == "." } ? 3 : 1) / Double(spread[$1] ?? 1) } }
            if pieces[i].placed != true, pieces[i].node.isEmpty || pieces[i].finding.note != Self.chosen {
                pieces[i].node = options.max { (fit($0), -options.firstIndex(of: $0)!) < (fit($1), -options.firstIndex(of: $1)!) } ?? options.first ?? ""
            }
            let owner = pieces.first { $0.id == pieces[i].node }?.finding
            var f = Finding(id: prefix + p.id, title: "\(p.chain!): \(p.title)", detail: [p.condition, p.possibleIf.isEmpty ? "" : "Possible if: " + p.possibleIf, p.holdsIf.isEmpty ? "" : "The control holds if: " + p.holdsIf].filter { !$0.isEmpty }.joined(separator: "\n"),
                            severity: owner?.severity ?? .medium, source: Self.source, rule: "path/" + p.id, code: owner?.code)
            f.tags = ["Severity": [f.severity.title], "Tool": [Self.source], "Issue type": [p.title]]
            f.context = c?.note("Prerequisites")
            if p.finding.note == Self.chosen { f.check = p.finding.check; f.fact = p.finding.fact; f.note = p.finding.note }
            // A placed one is titled with the names of the weaknesses beside it. Their words would pick a check that shows those, not this step
            else { f.check = PathChecks.handOff([p.placed == true ? "" : p.title, p.condition, p.possibleIf].joined(separator: ". ")) }
            f.hosts = [.codeDownload, .codeLoaded, .httpAddress, .notPinned, .weakTLS, .rawSocket, .cleartext].contains(f.check) ? (owner?.hosts ?? []) : []
            f.ruled = f.check == nil ? .later : .matched
            pieces[i].finding = f
        }
    }

    // MARK: Markdown

    private static func first(_ pattern: String, _ s: String) -> String? { all(pattern, s, group: 1, limit: 1).first }
    static func all(_ pattern: String, _ s: String, group: Int = 0, limit: Int = 200) -> [String] {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        return re.matches(in: s, range: NSRange(s.startIndex..., in: s)).prefix(limit).compactMap { Range($0.range(at: group), in: s).map { String(s[$0]) } }.unique
    }
    private static func number(_ s: String) -> Int? { s.firstIndex(of: "#").flatMap { Int(s[s.index(after: $0)...].prefix { $0.isNumber }) } }
    private static func blocks(_ lines: [String]) -> [[String]] {
        var out: [[String]] = [], now: [String]?
        for l in lines {
            let t = l.trimmingCharacters(in: .whitespaces)
            if now == nil, t.hasPrefix("```mermaid") { now = [] } else if t.hasPrefix("```"), let b = now { out.append(b); now = nil } else { now?.append(t) }
        }
        return out
    }
    private static let nodeText = try! NSRegularExpression(pattern: #"^([A-Za-z][\w-]*)\s*[\[({>]+"?(.*?)"?[\])}]+\s*(?::::\s*([\w-]+))?$"#)
    private static let arrow = try! NSRegularExpression(pattern: #"^(.+?)\s*(?:-->|==>|-\.->|---)\s*(?:\|([^|]*)\|)?\s*(.+)$"#)
    static func graph(_ lines: [String]) -> (nodes: [Node], edges: [Edge]) {
        var nodes: [Node] = [], edges: [Edge] = [], zones: [String] = []
        func groups(_ re: NSRegularExpression, _ s: String) -> [String?]? {
            re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)).map { m in (0..<m.numberOfRanges).map { Range(m.range(at: $0), in: s).map { String(s[$0]) } } }
        }
        func put(_ s: String) -> String? {
            let s = s.trimmingCharacters(in: .whitespaces)
            guard let g = groups(nodeText, s), let id = g[1] else {
                let id = String(s.prefix { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" })
                if !id.isEmpty, !nodes.contains(where: { $0.id == id }) { nodes.append(Node(id: id, title: id, kind: .issue, zone: zones.last ?? "")) }
                return id.isEmpty ? nil : id
            }
            let look = (g[3] ?? "").lowercased()
            let kind: Kind = look.contains("entry") || look.contains("attacker") ? .entry : look.contains("goal") || look.contains("objective") ? .goal
                : look.isEmpty && id.hasPrefix("E") ? .entry : look.isEmpty && id.hasPrefix("O") ? .goal : .issue
            let title = (g[2] ?? id).replacingOccurrences(of: "<br/>", with: " ").replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&amp;", with: "&")
            if let i = nodes.firstIndex(where: { $0.id == id }) { nodes[i].title = title; nodes[i].kind = kind } else { nodes.append(Node(id: id, title: title, kind: kind, zone: zones.last ?? "")) }
            return id
        }
        for l in lines where nodes.count < 400 && edges.count < 2000 {
            let l = l.hasSuffix(";") ? String(l.dropLast()) : l
            if l.isEmpty || l.hasPrefix("%%") || ["flowchart", "graph ", "classDef", "class ", "style ", "linkStyle", "direction"].contains(where: { l.hasPrefix($0) }) { continue }
            if l.hasPrefix("subgraph") {
                let t = l.dropFirst(8).trimmingCharacters(in: .whitespaces)
                zones.append(t.firstIndex(of: "[").map { String(t[t.index(after: $0)...]).trimmingCharacters(in: CharacterSet(charactersIn: "[]\" ")) } ?? t); continue
            }
            if l == "end" { _ = zones.popLast(); continue }
            if let g = groups(arrow, l), let a = g[1].flatMap(put), let b = g[3].flatMap(put) {
                let e = Edge(from: a, to: b, label: (g[2] ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "\" ")))
                if a != b, !edges.contains(where: { $0.id == e.id }) { edges.append(e) }
            } else if groups(nodeText, l) != nil { _ = put(l) }
        }
        return (nodes, edges)
    }
    /// The first table whose headings start with these words. Keys are the headings, in lower case.
    static func table(_ lines: [String], with want: [String]) -> [[String: String]] {
        func cells(_ l: String) -> [String] {
            var t = l.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("|") { t.removeFirst() }
            if t.hasSuffix("|"), !t.hasSuffix("\\|") { t.removeLast() }
            return t.replacingOccurrences(of: "\\|", with: "\u{1}").components(separatedBy: "|").map { $0.replacingOccurrences(of: "\u{1}", with: "|").trimmingCharacters(in: .whitespaces) }
        }
        for i in lines.indices.dropLast() where lines[i].hasPrefix("|") && lines[i + 1].hasPrefix("|") && lines[i + 1].contains("--") {
            let head = cells(lines[i]).map { $0.lowercased() }
            guard want.allSatisfy({ w in head.contains { $0.hasPrefix(w) } }) else { continue }
            return lines[(i + 2)...].prefix { $0.hasPrefix("|") }.map { Dictionary(zip(head, cells($0)), uniquingKeysWith: { a, _ in a }) }
        }
        return []
    }
    private mutating func readChains(_ lines: [String]) {
        var found: [Chain] = []
        for row in Self.table(lines, with: ["chain", "impact"]) {
            guard let cell = row["chain"], let id = cell.split(separator: " ").first.map(String.init), id.first?.isLetter == true, id.dropFirst().allSatisfy(\.isNumber), id.count > 1 else { continue }
            var c = Chain(id: id, title: String(cell.dropFirst(id.count)).trimmingCharacters(in: .whitespaces))
            c.rank = row["rank"].flatMap { Int($0) } ?? found.count + 1
            c.impact = row["impact"] ?? ""; c.feasibility = row["feasibility"] ?? ""; c.claim = row["status"] ?? ""
            c.issues = nodes(numbered: row["links"] ?? "")
            found.append(c)
        }
        var at: Int?, goals: [String: String] = [:]
        for l in lines {
            if l.hasPrefix("#") {
                at = nil
                let t = l.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces), id = t.split(separator: " ").first.map(String.init) ?? ""
                guard l.hasPrefix("###"), id.first == "C", id.count > 1, id.dropFirst().allSatisfy(\.isNumber) else { continue }
                let title = String(t.dropFirst(id.count)).trimmingCharacters(in: .whitespaces)
                if !found.contains(where: { $0.id == id }) { found.append(Chain(id: id, title: title, rank: found.count + 1)) }
                at = found.firstIndex { $0.id == id }; goals[id] = title
            } else if let i = at, l.hasPrefix("- **"), let end = l.range(of: "**", range: l.index(l.startIndex, offsetBy: 4)..<l.endIndex) {
                let label = l[l.index(l.startIndex, offsetBy: 4)..<end.lowerBound].trimmingCharacters(in: CharacterSet(charactersIn: ".: ")), text = l[end.upperBound...].trimmingCharacters(in: .whitespaces)
                found[i].notes.append(.init(label: label, text: text))
                if label.lowercased().hasPrefix("findings"), found[i].issues.isEmpty { found[i].issues = nodes(numbered: text) }
            }
        }
        for i in found.indices {
            // The heading names the objective. The graph may have cut its name short.
            let t = goals[found[i].id] ?? found[i].title
            found[i].goal = nodes.first { n in n.kind == .goal && (t.hasPrefix(n.title) || n.title.hasSuffix("…") && t.hasPrefix(n.title.dropLast())) }?.id
        }
        chains = found.filter { !routes($0).isEmpty }
        if chains.isEmpty {   // a graph and nothing else: one path for each objective
            chains = nodes.filter { $0.kind == .goal }.enumerated().map { i, g in Chain(id: "C\(i + 1)", title: g.title, rank: i + 1, goal: g.id) }.filter { !routes($0).isEmpty }
            for i in chains.indices { let on = Set(routes(chains[i]).flatMap { $0 }); chains[i].issues = nodes.filter { $0.kind == .issue && on.contains($0.id) }.map(\.id) }
        }
    }
    private func nodes(numbered s: String) -> [String] {
        let n = Set(Self.all(#"#(\d+)"#, s, group: 1).compactMap(Int.init))
        return nodes.filter { $0.number.map(n.contains) == true }.map(\.id)
    }
}

extension Array where Element: Hashable {
    var unique: [Element] { var seen: Set<Element> = []; return filter { seen.insert($0).inserted } }
}

/// Which check fits a weakness or a hand-off, from the words the report uses.
enum PathChecks {
    static func weakness(name: String, rule: String, text: String) -> Check? {
        let r = rule.lowercased(), n = name.lowercased(), t = (rule + " " + name + " " + text).lowercased()
        func has(_ s: String, _ w: String...) -> Bool { w.contains { s.contains($0) } }
        // Words, in any order, so it doesn't depend on how one scanner names things
        func all(_ s: String, _ w: String...) -> Bool { w.allSatisfy { s.contains($0) } }
        let rn = r + " " + n
        if has(rn, "pinning") { return .notPinned }
        if all(rn, "any", "cert") || all(rn, "ignore", "ssl") || has(rn, "trust manager") { return .weakTLS }
        if has(rn, "socket", "push channel", "push-channel"), has(t, "cleartext", "plain", "unencrypted") { return .rawSocket }
        if has(rn, "cleartext", "over http", "plain http") { return .cleartext }
        if has(n, "dex", "librar", "plugin", "code update", "code loading") || all(r, "load", "librar") || all(r, "class", "loader") || all(r, "load", "code") { return has(t, "download", "update", "replies", "remote") && has(t, "har ", "http", "reply") ? .codeDownload : .codeLoaded }
        if has(rn, "bridge") || all(rn, "javascript", "interface") || all(rn, "native", "javascript") || all(rn, "native", "webview") { return .bridge }
        if has(n, "file access", "document") || all(r, "webview", "file") { return .testDocument }
        if all(rn, "hard", "coded", "key") || all(rn, "hardcoded", "iv") || has(n, "constant key") { return .weakCrypto }
        if has(n, "://", "dispatcher", "deep link", "link handler") || all(r, "deep", "link") || all(r, "webview", "script") { return .deepLink }
        return Check.match(title: name + " " + rule.replacingOccurrences(of: "-", with: " "), detail: String(text.prefix(2000)), cwes: [])
    }
    static func handOff(_ text: String) -> Check? {
        let t = text.lowercased()
        func has(_ w: String...) -> Bool { w.contains { t.contains($0) } }
        let code = has("package", "librar", "dex", "plugin", "code loading", "payload")
        if has("push message", "message bod", "notification") && has("signature", "signed", "verif", "body") { return nil }   // needs a changed message, which the lab doesn't send
        if code, has("downloads the", "drives the download", "named in the reply", "to package download", "to download") { return .codeDownload }
        if code, has(" load", "loader") { return .codeLoaded }
        if has("bridge") { return .bridge }
        if has("address"), has("connect", "answer", "resolver", "dns") { return .httpAddress }
        if has("certificate", "chain"), has("not trust", "doesn't trust", "untrusted", "from anyone") { return .weakTLS }
        if has("pin set", "pinning", "pinned", "trusted by the device", "accepts a chain", "accepts a certificate") { return .notPinned }
        if has("document") || has("viewer") && !has("address") { return .testDocument }
        if has("constant key", "key and iv", "hard-coded key") { return .weakCrypto }
        if has("link", "scheme") && has("dispatch", "handler", "opens", "passed") { return .deepLink }
        return Check.match(title: String(text.prefix(300)), detail: "", cwes: [])
    }

    private static let ends: Set<String> = ["com", "cn", "net", "org", "io", "co", "tv", "me", "app", "dev", "info", "biz", "edu", "gov", "uk", "de", "jp", "kr", "ru", "fr", "in", "us", "eu", "ai", "cloud", "xyz", "top", "site", "online", "tech", "cc", "sg", "au", "ca", "br", "test", "example"]
    private static let name = try! NSRegularExpression(pattern: #"(?<![\w@/.-])(?:https?://|wss?://)?((?:[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?\.)+[A-Za-z]{2,})(?![\w(-])"#)
    /// Host names, written with or without the scheme. A class name reads the other way round: com.example.app.
    static func hosts(_ s: String) -> [String] {
        name.matches(in: s, range: NSRange(s.startIndex..., in: s)).compactMap { Range($0.range(at: 1), in: s).map { s[$0].lowercased() } }.filter { h in
            let p = h.split(separator: ".").map(String.init)
            return ends.contains(p.last!) && !(p.count > 2 && ["com", "org", "net", "cn", "io", "android", "androidx", "java", "kotlin"].contains(p[0])) && !(p.count == 2 && ["com", "org", "net"].contains(p[0]))
        }.unique
    }
    private static let common: Set<String> = ["the", "and", "for", "from", "with", "that", "are", "app", "apps", "has", "its", "not", "without", "into", "code", "data", "build", "decompiled", "third", "party", "first", "publisher", "session",
                                             "com", "java", "http", "https", "har", "which", "this", "each", "used", "uses", "only", "any", "all", "can", "needs", "shown", "seen", "one", "two", "host", "hosts", "set", "between", "issue", "sdk"]
    /// Distinctive words, file names, and entries of the capture ("har 242").
    static func words(_ s: String) -> Set<String> {
        let t = s.lowercased()
        var out = Set(AttackMap.all(#"[a-z_$][a-z0-9_$]*\.(?:java|kt|smali|xml|swift|js|json|jar|so|zip)"#, t, limit: 2000))
        for run in AttackMap.all(#"har\s+[\d ,and]+(?:to \d+)?"#, t, limit: 2000) { for n in AttackMap.all(#"\d+"#, run) { out.insert("har " + n) } }
        for w in t.split(whereSeparator: { !$0.isLetter }) where w.count > 2 && !common.contains(String(w)) {
            // "libraries" and "library" are the same word here
            let w = String(w); out.insert(w.hasSuffix("ies") ? w.dropLast(3) + "y" : w.hasSuffix("s") && w.count > 4 ? String(w.dropLast()) : w)
        }
        return out
    }
}

// MARK: Hand-offs seen in a run

/// Decides the checks that follow one step into the next, from the box's own analysis.
enum HandOffs {
    static let checks: Set<Check> = [.codeDownload, .codeLoaded, .httpAddress, .rawSocket, .bridge, .testDocument]
    /// Checks that only need a recording.
    static let passive: Set<Check> = [.codeDownload, .codeLoaded, .httpAddress, .rawSocket, .cleartext, .notPinned, .weakCrypto]
    static func judge(_ f: Finding, _ a: JSONValue, android: Bool) -> Outcome {
        func out(_ v: Verdict, _ why: String, _ files: [String] = []) -> Outcome { Outcome(finding: f, verdict: v, reason: why, evidence: files) }
        func mine(_ h: String?) -> Bool {
            guard let h = h?.lowercased() else { return false }
            return f.hosts.contains { $0 == h || h.hasSuffix("." + $0) }
        }
        let har = ["traffic.har"], anyHost = f.hosts.isEmpty
        // One server can hand out several files. If the finding names its file, another one says nothing about it.
        // A name cut short, as in cdn.example.com/...jar, names no file.
        let names = Set(AttackMap.all(#"/([\w.-]+\.(?:zip|jar|apk|dex|so|js|json))\b"#, (f.code ?? "") + " " + f.detail, group: 1).map { $0.lowercased() }.filter { !$0.contains("..") })
        func theFile(_ place: String?) -> Bool {
            guard let p = place?.lowercased(), mine(p.split(separator: "/").first.map(String.init)) else { return false }
            return names.isEmpty || names.contains(p.split(separator: "/").last.map(String.init) ?? "")
        }
        let shared = " The capture covers the whole phone, so make sure no other app did this."
        switch f.check {
        case .codeDownload:
            let all = a["handoffs"]?["downloaded_code"]?.array ?? []
            let hit = all.filter { d in names.isEmpty ? mine(d["host"]?.string) || mine(d["named_by"]?["host"]?.string) : theFile(d["from"]?.string) }, use = hit.isEmpty && anyHost ? all : hit
            if let d = use.first(where: { $0["named_by"]?["from"]?.string != nil }) {
                let by = d["named_by"]!, plain = d["plain_http"]?.bool == true || by["plain_http"]?.bool == true
                let text = "\(d["from"]?.string ?? "") (\(d["kind"]?.string ?? "code")) was downloaded after \(by["from"]?.string ?? "") gave its address."
                    + (by["gives_its_hash"]?.bool == true ? " The same reply gave the file's hash, so whoever can change the reply can change both." : "") + (plain ? " Part of this went over plain HTTP." : "")
                return hit.isEmpty ? out(.partial, text + " The report names no host, so check that this is the code it means." + shared, har) : out(.validated, text, har)
            }
            if let d = use.first { return out(.partial, "\(d["kind"]?.string ?? "Code") was downloaded from \(d["from"]?.string ?? ""), but no earlier reply in this run named it.", har) }
            if !all.isEmpty { return out(.inconclusive, "Code was downloaded in this run, but not from \(f.hosts.prefix(4).joined(separator: ", ")).", har) }
            return out(.inconclusive, "No code was downloaded in this run. Many apps only do it when there's an update, so clear the app's data first and use the feature it belongs to.")
        case .codeLoaded:
            if !android {
                // An iPhone doesn't show what an app runs. The app itself may say which file it took.
                guard let s = (a["altered"]?.array ?? []).first(where: { $0["kind"]?.string == "download" && (anyHost || theFile($0["place"]?.string)) }), !anyHost else {
                    return out(.notTested, "On an iPhone this needs a run in which the lab changed this script on its way to the app.")
                }
                let to = (s["reported_to"]?.array ?? []).compactMap(\.string)
                return to.isEmpty ? out(.inconclusive, "The lab served a changed \(s["place"]?.string ?? "file"). An iPhone doesn't show whether the app used it.", ["altered.jsonl"])
                    : out(.partial, "The lab served a changed \(s["place"]?.string ?? "file"), and the app then reported that version to \(to.joined(separator: ", ")). So it was accepted. That it also ran can't be seen on an iPhone.", ["altered.jsonl", "traffic.har"])
            }
            // The lab watches the app with a library of its own
            guard let files = a["loaded_code"]?.array?.filter({ $0["path"]?.string?.hasPrefix("/memfd:frida-agent") != true }) else { return out(.inconclusive, "What the app had loaded wasn't read in this run. Choose this check in a test on the rooted phone.") }
            // Served by the lab with other bytes: running that copy shows nothing stopped it
            let served = (a["altered"]?.array ?? []).filter { $0["kind"]?.string == "download" }, log = ["altered.jsonl"]
            if let s = served.first(where: { s in files.contains { $0["md5"]?.string == s["md5"]?.string } && (anyHost || theFile(s["place"]?.string)) }) {
                if anyHost { return out(.partial, "The app ran a copy of \(s["place"]?.string ?? "a download") that the lab had changed. The report names no host, so check that this is the code it means.", log) }
                let how = "The lab changed the bytes of \(s["place"]?.string ?? "the download") without changing its code" + (s["hash_updated"]?.bool == true ? ", and put the new hash in the reply that names it" : ", and left the old hash in the reply") + ". The app ran the changed file."
                let seen = files.compactMap { $0["seen_in"]?.string }.unique + log
                return s["signed"]?.bool == true ? out(.partial, how + " But the file carries a signature that this change doesn't break, so the app may still check it.", seen) : out(.validated, how + " So it doesn't check who made it.", seen)
            }
            let refused = !served.contains { anyHost || theFile($0["place"]?.string) } ? "" : " The lab served a changed copy, and it wasn't among what the app ran. That can mean it was refused, or not used yet."
            func name(_ x: JSONValue) -> String { x["path"]?.string?.split(separator: "/").last.map(String.init) ?? "?" }
            let proof = files.compactMap { $0["seen_in"]?.string }.unique + har
            let down = files.filter { x in x["downloaded_from"]?.string.map { from in anyHost || theFile(from) } ?? false }
            if let x = down.first {
                let text = "The app ran \(name(x)), byte for byte what it downloaded from \(x["downloaded_from"]!.string!)."
                let t = (f.title + " " + f.detail).lowercased()
                // Seeing it load doesn't show what would happen to a file that isn't the vendor's
                if ["signature", "signed", "verif", "hash", "checksum", "md5"].contains(where: { t.contains($0) }) {
                    return out(.partial, text + " Whether it would refuse a changed file isn't shown." + (refused.isEmpty ? " Test again with changed replies turned on." : refused), proof)
                }
                return anyHost ? out(.partial, text + " The report names no host, so check that this is the code it means.", proof) : out(.validated, text, proof)
            }
            if !files.isEmpty {
                let text = "The app was running code that didn't come with it: \(files.prefix(4).map(name).joined(separator: ", "))."
                // Other code says nothing about the file this finding means
                return anyHost ? out(.partial, text + " It wasn't downloaded in this run, so where it came from isn't shown.", proof)
                    : out(.inconclusive, text + " None of it is what this finding is about." + refused, proof)
            }
            return out(.inconclusive, "Only code that came with the app was running, also after a restart. The feature that loads more may not have been used.")
        case .bridge:
            let seen = (a["altered"]?.array ?? []), log = ["altered.jsonl"]
            func functions(_ from: String) -> [String] { seen.filter { $0["from"]?.string == from }.flatMap { $0["objects"]?.array ?? [] }.map { o in "\(o["name"]?.string ?? "?") (\((o["functions"]?.array ?? []).compactMap(\.string).prefix(6).joined(separator: ", ")))" }.unique }
            let own = functions("lab page"), changed = functions("changed page")
            // One page sees the objects of one web view. A finding about another object isn't shown by it
            if f.source != AttackMap.source, !f.locations.isEmpty, !(own + changed).isEmpty {
                let objects = seen.filter { ["lab page", "changed page"].contains($0["from"]?.string ?? "") }.flatMap { $0["objects"]?.array ?? [] }.compactMap { $0["name"]?.string }.unique
                let code = f.code ?? "", named = AttackMap.all(#"addJavascriptInterface\([^;]*?"([^"]+)"\s*\)"#, code, group: 1), classes = Probes.classes(f)
                let added = (a["trace"]?["events"]?.array ?? []).filter { $0["name"]?.string.map(objects.contains) ?? false }.compactMap { $0["object"]?.string }
                let mine = !named.isEmpty ? named.contains(where: objects.contains) : added.contains { o in let c = String(o.prefix { $0 != "$" }); return classes.contains { $0 == c || $0.hasSuffix("." + c) } }
                if !mine {
                    let list = objects.prefix(5).joined(separator: ", ")
                    if let n = named.first { return out(.inconclusive, "A page got into one of the app's web views, but that one had \(list), not \(n). The web view this finding is about wasn't reached.", log) }
                    return code.contains("addJavascriptInterface(") ? out(.inconclusive, "A page got into one of the app's web views and could see \(list). The finding doesn't say which object it means, so it may or may not be one of these.", log)
                        : out(.inconclusive, "A page got into one of the app's web views and could see \(list). Nothing shows that the flagged code belongs to one of these.", log)
                }
            }
            // Which pages a watched app gave its functions to
            let pages = (a["trace"]?["events"]?.array ?? []).filter { $0["kind"]?.string == "bridge_page" && !($0["flags"]?.array ?? []).contains { $0.string == "lab_page" } }
            let mineOnly = pages.filter { e in let c = Probes.classes(f); return c.isEmpty || (e["at"]?.array ?? []).compactMap(\.string).contains { at in c.contains { at.hasPrefix($0 + ".") || at.contains("." + $0 + ".") || at.hasPrefix($0 + "$") } } }
            func from(_ e: [JSONValue]) -> String { e.compactMap { $0["name"]?.string }.unique.prefix(5).joined(separator: ", ") }
            func names(_ e: [JSONValue]) -> String { e.flatMap { ($0["functions"]?.array ?? []).compactMap(\.string) }.unique.prefix(5).joined(separator: ", ") }
            if !own.isEmpty { return out(.validated, "A page from outside the app opened inside it and could see these app functions: \(own.prefix(5).joined(separator: "; ")). None was called.", log) }
            if seen.contains(where: { $0["from"]?.string == "lab page" }) {
                return seen.contains { $0["in_app"]?.bool == true } ? out(.notReproduced, "A page from outside opened inside the app, and its script ran, but it saw none of the app's functions.", log)
                    : out(.inconclusive, "The test page opened, but it looks like a browser showed it and not the app.", log)
            }
            if !changed.isEmpty, let p = seen.first(where: { $0["kind"]?.string == "page" && $0["plain_http"]?.bool == true }) {
                return out(.validated, "\(p["place"]?.string ?? "A page") arrives over plain HTTP, so anyone on the network can change it. Script added on the way could see these app functions: \(changed.prefix(5).joined(separator: "; ")). None was called.", log + har)
            }
            if !changed.isEmpty { return out(.partial, "Script added to one of the app's own pages could see these app functions: \(changed.prefix(5).joined(separator: "; ")). Whether a page from elsewhere can too wasn't shown.", log) }
            if let e = mineOnly.first(where: { ($0["flags"]?.array ?? []).contains { $0.string == "plain_http" } }) {
                return out(.validated, "While the app ran, a page from \(e["name"]?.string ?? "?") could see the app's \(names([e])). It arrives over plain HTTP, so anyone on the network can change it.", ["trace.log"] + har)
            }
            if !mineOnly.isEmpty { return out(.partial, "While the app ran, pages from \(from(mineOnly)) could see the app's \(names(mineOnly)). Whether a page from elsewhere can get there wasn't shown.", ["trace.log"]) }
            return out(.inconclusive, seen.contains { $0["kind"]?.string == "page_opened" } ? "The test page opened, but its script didn't run." : "No test page opened in the app. This needs changed replies turned on, and a link or screen that opens web pages.")
        case .testDocument:
            guard android else { return out(.notTested, "This check needs an Android phone.") }
            let reports = (a["altered"]?.array ?? []).filter { $0["from"]?.string?.hasSuffix("document") == true }, tries = (a["probes"]?.array ?? []).filter { $0["request"]?["op"]?.string == "document" }
            let proof = tries.compactMap { $0["file"]?.string } + (reports.isEmpty ? [] : ["altered.jsonl"]), files = (f.title + " " + f.detail).lowercased().contains("file")
            if ["function", "bridge"].contains(where: { (f.title + " " + f.detail).lowercased().contains($0) }), let r = reports.first(where: { $0["objects"] != nil }) {
                let seen = (r["objects"]?.array ?? []).compactMap { $0["name"]?.string }
                return seen.isEmpty ? out(.notReproduced, "Script in a \(r["from"]?.string ?? "document") from another app ran, but it could see none of the app's functions.", proof)
                    : out(.validated, "Script in a \(r["from"]?.string ?? "document") from another app ran and could see these app functions: \(seen.prefix(5).joined(separator: ", ")). None was called.", proof)
            }
            if reports.contains(where: { $0["file_read"]?.bool == true }) { return out(.validated, "Script in a document from another app ran, and read a decoy file from the app's private storage.", proof) }
            if files, let r = reports.first(where: { $0["file_read"]?.bool == false }) {
                return out(.notReproduced, "Script in a \(r["from"]?.string ?? "document") from another app ran, but it couldn't read the decoy file in the app's private storage.", proof)
            }
            if let r = reports.first(where: { $0["ran"]?.bool == true }) {
                return out(files ? .partial : .validated, "Script in a \(r["from"]?.string ?? "document") from another app ran in this one." + (files ? " Whether it can read the app's files wasn't tried." : ""), proof)
            }
            if tries.contains(where: { $0["document_opened"]?.bool == true }) { return out(.inconclusive, "The app read the test document, but no script in it ran. See the screenshots for how it was shown.", proof) }
            return out(.inconclusive, tries.isEmpty ? "No test document was opened. This needs changed replies and crafted files turned on." : "The app didn't open the test document from another app.", proof)
        case .httpAddress:
            let all = a["handoffs"]?["http_addresses"]?.array ?? [], hit = anyHost ? all : all.filter { mine($0["host"]?.string) }
            for d in hit {
                let used = d["used_for"]?.array ?? [], only = used.filter { $0["also_in_dns"]?.bool != true }.compactMap { $0["host"]?.string }
                let from = d["from"]?.string ?? ""
                if !only.isEmpty { return out(.validated, "\(from) answered over plain HTTP with addresses the phone then connected to for \(only.prefix(4).joined(separator: ", ")). Its ordinary lookups didn't give them." + (anyHost ? shared : ""), har + ["device.pcap"]) }
                if let h = used.first?["host"]?.string { return out(.partial, "\(from) answered over plain HTTP with an address the phone then used for \(h), but an ordinary lookup gave the same one.", har + ["device.pcap"]) }
            }
            return out(.inconclusive, hit.isEmpty ? "No reply over plain HTTP held addresses\(anyHost ? "" : " from \(f.hosts.prefix(4).joined(separator: ", "))") in this run." : "Addresses arrived over plain HTTP, but nothing connected to them in this run.", hit.isEmpty ? [] : har)
        case .rawSocket:
            let all = (a["long_connections"]?.array ?? []).filter { $0["encrypted"]?.bool == false }
            func host(_ x: JSONValue) -> String { x["kind"]?.string == "tcp" ? String((x["host"]?.string ?? "").split(separator: ":").first ?? "") : x["host"]?.string ?? "" }
            func clear(_ x: JSONValue) -> Bool { x["kind"]?.string == "websocket" || x["readable"]?.bool == true }
            let hit = all.filter { mine(host($0)) }, flows = ["flows.mitm", "device.pcap"]
            if let x = hit.first(where: clear) { return out(.validated, "The connection to \(x["host"]?.string ?? "") isn't encrypted, and what's sent on it can be read (\((x["sent"]?.int ?? 0) + (x["received"]?.int ?? 0)) messages).", flows) }
            if let x = hit.first(where: { $0["readable"]?.bool == false }) { return out(.notReproduced, "The connection to \(x["host"]?.string ?? "") doesn't use TLS, but what's sent on it isn't readable. It looks like the app encrypts it itself.", flows) }
            if let x = all.first(where: clear) { return out(.partial, "There was a readable connection to \(x["host"]?.string ?? ""), which the report doesn't name." + shared, flows) }
            return out(.inconclusive, "No unencrypted connection\(anyHost ? "" : " to \(f.hosts.prefix(4).joined(separator: ", "))") was seen in this run.")
        default: return out(.notTested, "No check yet.")
        }
    }
}
