import Foundation
import Observation

/// All findings of one kind from one tool. This is what gets chosen on import, and what a model
/// sorts: one answer covers every occurrence.
public struct IssueType: Identifiable, Equatable, Sendable {
    public let id: String
    public var tool: String, rule: String, title: String, severity: Finding.Severity, count: Int
    public var check: Check?
    public var sample: Finding
    /// A few different places or messages, so a model sees more than one example.
    public var examples: [String]

    public static func group(_ f: [Finding]) -> [IssueType] {
        var at: [String: Int] = [:], out: [IssueType] = []
        for x in f {
            let example = String((x.locations.first.map { $0 + ": " } ?? "") + x.detail.prefix(200))
            if let i = at[x.typeID] {
                out[i].count += 1
                out[i].severity = max(out[i].severity, x.severity)
                if out[i].check == nil { out[i].check = x.check }
                if out[i].examples.count < 3, !out[i].examples.contains(example) { out[i].examples.append(example) }
            } else {
                at[x.typeID] = out.count
                out.append(IssueType(id: x.typeID, tool: x.source, rule: x.rule, title: x.title, severity: x.severity, count: 1, check: x.check, sample: x, examples: [example]))
            }
        }
        return out.sorted { ($0.severity, $0.count, $1.title) > ($1.severity, $1.count, $0.title) }
    }
    /// Worth sorting unless it's only informational and nothing suggests a check for it.
    public var suggested: Bool { sample.ruled != .nothing && (check != nil || severity > .info) }
    /// Worth asking a model about.
    public var open: Bool { check == nil && sample.ruled == nil }
}

/// Reports that have been read but not added yet: the person picks what comes in.
public struct PendingImport: Identifiable, Sendable {
    public let id = UUID()
    public var reports: [(name: String, data: Data)]
    public var findings: [Finding] = []
    public var types: [IssueType] = []
    public var problems: [String]
    /// Which type each finding belongs to, and the filters. Made with the rest, away from the window.
    var typeOf: [Int] = [], filters = FilterIndex()

    public init(reports: [(name: String, data: Data)] = [], findings: [Finding] = [], problems: [String] = [], features: BoxFeatures = BoxFeatures()) {
        self.reports = reports; self.problems = problems; self.findings = findings; organize(features)
    }
    mutating func organize(_ features: BoxFeatures) {
        types = IssueType.group(findings)
        let at = Dictionary(uniqueKeysWithValues: types.enumerated().map { ($1.id, $0) })
        typeOf = findings.map { at[$0.typeID]! }
        filters = FilterIndex(findings, skip: ["Issue type"]) { readiness($0, features) }
    }
}

func readiness(_ x: Finding, _ f: BoxFeatures) -> String {
    guard let c = x.check else { return x.ruled == .nothing ? "Nothing to test" : x.ruled == .later ? "Not built yet" : "No matching check" }
    return c.missing(f) == nil ? "Now" : "After a box update"
}

public struct Facet: Identifiable, Equatable, Sendable {
    public var id: String { name }
    public let name: String
    /// Always in the same order. The counts follow what's picked in the other facets.
    public let values: [(value: String, count: Int)]
    public static func == (a: Facet, b: Facet) -> Bool { a.name == b.name && a.values.elementsEqual(b.values) { $0 == $1 } }
}

/// Filters over a list of findings. The tags are turned into numbers once, so a click on a filter
/// takes no noticeable time with tens of thousands of findings.
struct FilterIndex: Sendable {
    private struct Column: Sendable { var name: String, values: [String], sets: [[Int]], code: [Int32] }   // code: which set of values each finding has
    private var columns: [Column] = []
    private var size = 0
    static let first = ["Severity", "Category", "Can test", "Exploitable", "Confidence", "CVSS", "Tool", "Result", "Family", "Country", "Issue type", "CWE"]

    init() {}
    init(_ f: [Finding], skip: Set<String> = [], ready: (Finding) -> String) {
        size = f.count
        var names: [String: Int] = [:], code: [[Int32]] = [], sets: [[[String]: Int32]] = []
        func put(_ name: String, _ v: [String], _ i: Int) {
            let n: Int
            if let x = names[name] { n = x } else { n = code.count; names[name] = n; code.append(Array(repeating: 0, count: size)); sets.append([[]: 0]) }
            if let c = sets[n][v] { code[n][i] = c } else { let c = Int32(sets[n].count); sets[n][v] = c; code[n][i] = c }
        }
        for (i, x) in f.enumerated() {
            for (k, v) in x.tags where !skip.contains(k) { put(k, v, i) }
            put("Can test", [ready(x)], i)
        }
        for (name, n) in names {
            var uses = Array(repeating: 0, count: sets[n].count), count: [String: Int] = [:]
            for c in code[n] { uses[Int(c)] += 1 }
            for (s, c) in sets[n] { for v in s { count[v, default: 0] += uses[Int(c)] } }
            // Worth filtering by: more than one value, but not a different one on every finding
            let all = count.values.reduce(0, +)
            guard count.count > 1 || (count.count == 1 && all < size && Self.first.contains(name)), Self.first.contains(name) || (count.count <= 60 && (count.count <= 8 || count.count * 2 <= all)) else { continue }
            let levels = ["High", "Medium", "Low", "Info", "9.0 to 10", "7.0 to 8.9", "4.0 to 6.9", "Below 4.0"]
            let ranked = Set(count.keys).isSubset(of: levels)
            let values = count.sorted { a, b in
                if ranked { return (levels.firstIndex(of: a.key) ?? 9, b.key) < (levels.firstIndex(of: b.key) ?? 9, a.key) }
                return (a.value, b.key) > (b.value, a.key)
            }.prefix(200).map(\.key)
            let at = Dictionary(uniqueKeysWithValues: values.enumerated().map { ($1, $0) })
            let list = sets[n].sorted { $0.value < $1.value }.map { $0.key.compactMap { at[$0] } }
            columns.append(Column(name: name, values: Array(values), sets: list, code: code[n]))
        }
        columns.sort { (Self.first.firstIndex(of: $0.name) ?? 99, $0.name) < (Self.first.firstIndex(of: $1.name) ?? 99, $1.name) }
    }
    var names: Set<String> { Set(columns.map(\.name)) }

    /// Values of one facet are alternatives; facets narrow each other. Each facet's own counts ignore
    /// what's picked in it, so they say what picking another value would add.
    func apply(_ picked: [String: Set<String>]) -> (keep: [Bool], facets: [Facet]) {
        let allowed: [[Bool]?] = columns.map { c in
            guard let p = picked[c.name], !p.isEmpty else { return nil }
            let yes = c.values.map(p.contains)
            return c.sets.map { $0.contains { yes[$0] } }
        }
        let active = allowed.indices.filter { allowed[$0] != nil }
        var keep = Array(repeating: false, count: size), uses = columns.map { Array(repeating: 0, count: $0.sets.count) }
        for i in 0..<size {
            var missed = 0, only = -1
            for c in active where !allowed[c]![Int(columns[c].code[i])] { missed += 1; only = c; if missed > 1 { break } }
            if missed == 0 { keep[i] = true; for c in columns.indices { uses[c][Int(columns[c].code[i])] += 1 } }
            else if missed == 1 { uses[only][Int(columns[only].code[i])] += 1 }
        }
        return (keep, columns.enumerated().map { n, c in
            var count = Array(repeating: 0, count: c.values.count)
            for (s, u) in zip(c.sets, uses[n]) { for v in s { count[v] += u } }
            return Facet(name: c.name, values: Array(zip(c.values, count)).map { ($0, $1) })
        })
    }
}

/// Anything with filters: the import window and the list of findings share their controls.
@MainActor public protocol Filterable: AnyObject, Observable {
    var facets: [Facet] { get }
    var picked: [String: Set<String>] { get }
    func pick(_ facet: String, _ value: String, _ yes: Bool)
    func clearFilters()
}
extension Filterable {
    public func isPicked(_ facet: String, _ value: String) -> Bool { picked[facet]?.contains(value) ?? false }
}
extension Dictionary where Key == String, Value == Set<String> {
    mutating func pick(_ facet: String, _ value: String, _ yes: Bool) {
        if yes { self[facet, default: []].insert(value) } else { self[facet]?.remove(value); if self[facet]?.isEmpty == true { self[facet] = nil } }
    }
}

/// The choice made in the import window. The filters decide which findings can come in, the ticks
/// which issue types; what's added is what both leave. Searching only finds rows.
@MainActor @Observable public final class ImportChoice: Filterable, Identifiable {
    public nonisolated let id = UUID()
    public struct Row: Identifiable, Equatable, Sendable {
        public let id: String
        public var title: String, rule: String, tool: String, category: String, severity: Finding.Severity
        /// How many the filters leave, and how many there are.
        public var count: Int, total: Int
        public var check: Check?
        public var checkTitle: String
        /// No check yet, and nothing else that settles it.
        public var open: Bool
    }
    public let report: PendingImport
    public private(set) var facets: [Facet] = []
    public private(set) var picked: [String: Set<String>] = [:]
    public private(set) var rows: [Row] = []
    public private(set) var on: Set<String>
    public private(set) var chosenCount = 0
    public var text = "" { didSet { if text != oldValue { list() } } }
    public var order: [KeyPathComparator<Row>] = [] { didSet { list() } }
    @ObservationIgnored private var keep: [Bool] = []
    @ObservationIgnored private var all: [Row] = []   // every type the filters leave

    public init(_ r: PendingImport) { report = r; on = Set(r.types.filter(\.suggested).map(\.id)); refilter() }

    public func pick(_ facet: String, _ value: String, _ yes: Bool) { picked.pick(facet, value, yes); refilter() }
    public func clearFilters() { picked = [:]; refilter() }
    public func set(_ id: String, _ yes: Bool) { if yes { on.insert(id) } else { on.remove(id) }; count() }
    public func setShown(_ yes: Bool) { if yes { on.formUnion(rows.map(\.id)) } else { on.subtract(rows.map(\.id)) }; count() }
    public func setSuggested() { on = Set(report.types.filter(\.suggested).map(\.id)); count() }

    public var chosen: [Finding] { report.findings.indices.filter { keep[$0] && on.contains(report.types[report.typeOf[$0]].id) }.map { report.findings[$0] } }
    /// Types coming in that no check has been matched to.
    public var unmatched: [IssueType] {
        let ids = Set(all.filter { $0.open && on.contains($0.id) }.map(\.id))
        return ids.isEmpty ? [] : IssueType.group(chosen.filter { ids.contains($0.typeID) })
    }
    public var unmatchedCount: Int { all.reduce(0) { $0 + ($1.open && on.contains($1.id) ? 1 : 0) } }
    public var shownOn: Int { rows.reduce(0) { $0 + (on.contains($1.id) ? 1 : 0) } }

    private func refilter() {
        (keep, facets) = report.filters.apply(picked)
        var n = Array(repeating: 0, count: report.types.count), worst = Array(repeating: Finding.Severity.info, count: report.types.count)
        for (i, t) in report.typeOf.enumerated() where keep[i] { n[t] += 1; worst[t] = max(worst[t], report.findings[i].severity) }
        all = report.types.enumerated().compactMap { i, t in
            n[i] == 0 ? nil : Row(id: t.id, title: t.title, rule: t.rule, tool: t.tool, category: t.sample.tags["Category"]?.first ?? "", severity: worst[i],
                                  count: n[i], total: t.count, check: t.check, checkTitle: t.sample.checkTitle.isEmpty ? (t.sample.ruled == .later ? "Not built yet" : "None yet") : t.sample.checkTitle, open: t.open)
        }.sorted { ($0.severity, $0.count, $1.title) > ($1.severity, $1.count, $0.title) }
        list()
    }
    private func list() {
        let t = text.trimmingCharacters(in: .whitespaces).lowercased()
        var out = t.isEmpty ? all : all.filter { r in [r.title, r.rule, r.tool, r.category].contains { $0.lowercased().contains(t) } }
        if !order.isEmpty { out.sort(using: order) }
        rows = out
        count()
    }
    private func count() { chosenCount = all.reduce(0) { $0 + (on.contains($1.id) ? $1.count : 0) } }
}

/// The findings being prepared for a test. It belongs to the app, not to a page, so it's still
/// there after visiting another page, and sorting carries on meanwhile.
@MainActor @Observable public final class Workbench: Filterable {
    public private(set) var findings: [Finding] = []
    public private(set) var reports: [(name: String, data: Data)] = []
    public private(set) var log: [TranscriptItem] = []
    public private(set) var on: Set<String> = []
    public private(set) var facets: [Facet] = []
    /// What the current search and filters leave.
    public private(set) var shown: [Finding] = []
    public private(set) var shownOn = 0
    public var text = "" { didSet { if text != oldValue { refilter() } } }
    public private(set) var picked: [String: Set<String>] = [:]
    public var order: [KeyPathComparator<Finding>] = [] { didSet { refilter() } }
    var features = BoxFeatures() { didSet { if features != oldValue { rebuild() } } }
    @ObservationIgnored private var filters = FilterIndex()
    public init() {}

    public func readiness(_ f: Finding) -> String { LabKit.readiness(f, features) }
    private func ready(_ f: Finding) -> Bool { f.check.map { $0.missing(features) == nil } ?? false }

    public func add(_ p: PendingImport, _ chosen: [Finding]) {
        let have = Set(findings.map(\.id))
        let tag = p.reports.first?.name ?? "report"
        // More of a report that's already here: its findings keep their ids, so none is added twice
        let again = p.reports.allSatisfy { r in reports.contains { $0.name == r.name && $0.data == r.data } }
        let new = again ? chosen.filter { !have.contains($0.id) } : chosen.map { f -> Finding in
            guard have.contains(f.id) else { return f }
            var f = f; f.id = "\(tag):\(f.id)"; return f
        }.filter { !have.contains($0.id) }
        findings += new
        for r in p.reports where !reports.contains(where: { $0.name == r.name && $0.data == r.data }) { reports.append(r) }
        on.formUnion(new.filter(ready).map(\.id))
        rebuild()
    }
    /// Brings these in, or up to date, and leaves only the ones the box can test turned on.
    func put(_ new: [Finding], reports r: [(name: String, data: Data)]) {
        let ids = Set(new.map(\.id))
        findings = new + findings.filter { !ids.contains($0.id) }
        for x in r where !reports.contains(where: { $0.name == x.name && $0.data == x.data }) { reports.append(x) }
        on = Set(new.filter(ready).map(\.id)); picked = [:]; text = ""
        rebuild()
    }
    public func clear() { findings = []; reports = []; log = []; on = []; picked = [:]; text = ""; rebuild() }

    public func set(_ id: String, _ value: Bool) { if value { on.insert(id) } else { on.remove(id) }; count() }
    public func setShown(_ value: Bool) { let ids = shown.map(\.id); if value { on.formUnion(ids) } else { on.subtract(ids) }; count() }
    public var chosen: [Finding] { findings.filter { on.contains($0.id) } }

    public func pick(_ facet: String, _ value: String, _ yes: Bool) { picked.pick(facet, value, yes); refilter() }
    public func clearFilters() { picked = [:]; text = ""; refilter() }

    /// One model answer, applied to every occurrence of those issue types.
    func apply(_ answers: [String: Triage.Answer], by name: String) {
        guard !answers.isEmpty else { return }
        for i in findings.indices {
            guard let a = answers[findings[i].typeID] else { continue }
            if findings[i].check == nil, findings[i].ruled == nil, let c = a.check {
                findings[i].check = c; findings[i].fact = a.fact
                // One answer covers the whole type, but another app can only call code that's in a component
                if ready(findings[i]), c != .exportedComponent || Probes.looksReachable(findings[i]) { on.insert(findings[i].id) }
            }
            if !a.why.isEmpty { findings[i].note = "\(name): \(a.why)" }
        }
        rebuild()
    }
    /// After loading a rule list. What a model matched stays, unless the list says otherwise.
    func apply(_ rules: RuleList) {
        let had = Dictionary(findings.map { ($0.id, $0.check) }, uniquingKeysWith: { a, _ in a })
        findings = rules.apply(to: findings)
        for f in findings where f.check != had[f.id]! { if ready(f) { on.insert(f.id) } else { on.remove(f.id) } }
        rebuild()
    }
    func logged(_ items: [TranscriptItem]) { log += items }

    private func rebuild() {
        filters = FilterIndex(findings) { readiness($0) }
        let names = filters.names
        picked = picked.filter { names.contains($0.key) }
        refilter()
    }
    private func refilter() {
        let t = text.trimmingCharacters(in: .whitespaces).lowercased()
        let r = filters.apply(picked)
        facets = r.facets
        var out = zip(findings, r.keep).compactMap { f, keep in
            keep && (t.isEmpty || f.title.lowercased().contains(t) || f.rule.lowercased().contains(t) || f.detail.lowercased().contains(t)
                     || f.locations.contains { $0.lowercased().contains(t) } || f.code?.lowercased().contains(t) == true) ? f : nil
        }
        if !order.isEmpty { out.sort(using: order) }
        shown = out
        count()
    }
    private func count() { shownOn = shown.reduce(0) { $0 + (on.contains($1.id) ? 1 : 0) } }
}

/// Work that goes on in the background. Anything that takes time is one of these, or a LiveRun.
@MainActor @Observable public final class Job: Identifiable {
    public enum State: Equatable, Sendable { case running, done, stopped, failed(String) }
    public nonisolated let id = UUID()
    public let title: String
    public internal(set) var detail = ""
    /// 0 to 1, or nil when there's no telling.
    public internal(set) var progress: Double?
    public internal(set) var state: State = .running
    public internal(set) var log: [TranscriptItem] = []
    /// Text the model is writing right now.
    public let writing = LiveText()
    public let started = Date()
    public internal(set) var ended: Date?
    /// Has output worth a window of its own.
    public let hasWindow: Bool
    var task: Task<Void, Never>?
    init(_ title: String, window: Bool = false) { self.title = title; hasWindow = window }
    public func stop() { guard state == .running else { return }; state = .stopped; ended = Date(); detail = "Stopped"; writing.clear(); task?.cancel() }
    func finish(_ s: State, _ text: String) { guard state == .running else { return }; state = s; detail = text; ended = Date(); writing.clear() }
}

/// Text that arrives in small pieces, passed on a few times a second so the window keeps up.
@MainActor @Observable public final class LiveText {
    public private(set) var text = ""
    @ObservationIgnored private var held = ""
    @ObservationIgnored private var waiting = false
    /// Characters that ever came in. The text itself is only there for a moment.
    @ObservationIgnored private(set) var received = 0
    func add(_ s: String) {
        held += s; received += s.count
        guard !waiting else { return }
        waiting = true
        Task {
            try? await Task.sleep(nanoseconds: 150_000_000)
            waiting = false
            guard !held.isEmpty else { return }
            text = String((text + held).suffix(6000)); held = ""
        }
    }
    func clear() { held = ""; text = "" }
}
