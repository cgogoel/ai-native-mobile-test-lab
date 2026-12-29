import Foundation

/// Compares models, and what they're given, at writing attack paths: every combination, several times, scored the same way.
public struct Study: Codable, Equatable, Identifiable, Sendable {
    /// What a model is given: the app itself, scan files, or both.
    public struct Context: Codable, Equatable, Identifiable, Sendable {
        /// A copy kept with the study, so the files can't change halfway through.
        public struct Input: Codable, Equatable, Identifiable, Sendable { public var id = UUID(), name: String, kind = ""; init(name: String) { self.name = name } }
        public var id = UUID(), name: String, withApp = false, files: [Input] = []
        /// What it costs to get these files, for each app: a scanner's price and how long its scan takes.
        public var dollars = 0.0, minutes = 0.0
        /// It costs money, but how much is left out. Then no total with it is shown, rather than one that looks free.
        public var unpriced: Bool?
        public init(name: String, withApp: Bool = false, files: [Input] = []) { self.name = name; self.withApp = withApp; self.files = files }
        public var isEmpty: Bool { !withApp && files.isEmpty }
    }
    public struct Model: Codable, Equatable, Identifiable, Sendable {
        public var id = UUID(), driver: UUID, model = "", effort = "", label: String
        /// For a model on your own machine: power, or rent for one like it.
        public var dollarsPerHour = 0.0
        public init(driver: UUID, model: String = "", effort: String = "", label: String) { self.driver = driver; self.model = model; self.effort = effort; self.label = label }
    }
    /// What a person decided about one path in an answer.
    public enum Ruling: Codable, Equatable, Hashable, Sendable {
        case route(String)      // it's this one from the key
        case wrong              // it's not a way through the app at all
    }
    public struct Trial: Codable, Equatable, Identifiable, Sendable {
        public var id = UUID(), context: UUID, model: UUID, round: Int
        public var started: Date?, map: AttackMap?, metrics: Metrics?, problem: String?, notes: [String] = []
        /// Findings in the scan files it was given, and whether some had to be left out.
        public var findings = 0, isCut = false
        /// By path id in its answer. Only what a person decided; the rest is suggested from the key.
        public var rulings: [String: Ruling] = [:]
        init(context: UUID, model: UUID, round: Int) { self.context = context; self.model = model; self.round = round }
        public var isDone: Bool { map != nil || problem != nil }
    }
    public var id = UUID(), name: String, appID = "", appName: String?
    public var contexts: [Context] = [], models: [Model] = [], rounds = 3
    public var prompt = "", skill: Skill?
    public var key: AnswerKey?
    public var trials: [Trial] = []
    public var created = Date()
    public init(name: String) { self.name = name }

    /// Something was run, so what's being compared can't change any more.
    public var isStarted: Bool { trials.contains { $0.isDone } }
    public func context(_ t: Trial) -> Context? { contexts.first { $0.id == t.context } }
    public func model(_ t: Trial) -> Model? { models.first { $0.id == t.model } }

    /// Every combination once per round, in a random order within the round. So a slow afternoon or a change at a
    /// provider doesn't fall on one combination only.
    public mutating func plan(using g: inout some RandomNumberGenerator) {
        var out: [Trial] = []
        for r in 1...max(1, rounds) {
            var round: [Trial] = []
            for c in contexts { for m in models { round.append(trials.first { $0.context == c.id && $0.model == m.id && $0.round == r } ?? Trial(context: c.id, model: m.id, round: r)) } }
            out += round.shuffled(using: &g)
        }
        trials = out
    }
    public mutating func plan() { var g = SystemRandomNumberGenerator(); plan(using: &g) }
    /// What's missing before it can run.
    public var missing: String? {
        if contexts.isEmpty || contexts.contains(where: \.isEmpty) { return "Add what the models are given. Each needs files, the app, or both." }
        if models.isEmpty { return "Add the models to compare." }
        if contexts.contains(where: \.withApp), appName == nil { return "Choose the app file." }
        return nil
    }
}

/// What's true about an app: its weaknesses, and the routes that work or only look as if they do.
/// For an app nobody has the answers for, it's filled in from what any model found and a person confirmed.
public struct AnswerKey: Codable, Equatable, Sendable {
    public struct Weakness: Codable, Equatable, Identifiable, Sendable {
        public var id: String, name: String
        /// It's this one when an answer holds every word of any group.
        public var any: [[String]] = []
        public init(id: String, name: String, any: [[String]]) { self.id = id; self.name = name; self.any = any }
    }
    public struct Route: Codable, Equatable, Identifiable, Sendable {
        public var id: String, name: String, works: Bool
        /// The weaknesses it goes through.
        public var needs: [String] = []
        /// It works, but was only known from a study's own answers.
        public var pooled: Bool?
        public init(id: String, name: String, works: Bool, needs: [String] = [], pooled: Bool? = nil) { self.id = id; self.name = name; self.works = works; self.needs = needs; self.pooled = pooled }
    }
    public var app: String, weaknesses: [Weakness] = [], routes: [Route] = []
    public init(app: String) { self.app = app }
    public static func read(_ d: Data) throws -> AnswerKey {
        guard let k = try? JSONDecoder().decode(AnswerKey.self, from: d), !k.routes.isEmpty else { throw LabError("That isn't an answer key. See docs/studies.md for its format.") }
        let ids = Set(k.weaknesses.map(\.id))
        if let r = k.routes.first(where: { !$0.needs.allSatisfy(ids.contains) }) { throw LabError("Route \(r.id) names a weakness that isn't in the key.") }
        guard Set(k.routes.map(\.id)).count == k.routes.count, ids.count == k.weaknesses.count else { throw LabError("Two entries in the key have the same id.") }
        return k
    }

    /// The key's weaknesses that a weakness in an answer is about.
    func matches(_ node: String, in m: AttackMap) -> Set<String> {
        guard let p = m.pieces.first(where: { $0.id == node }) else { return [] }
        let t = [p.title, p.condition, p.source, p.finding.title, p.finding.detail, p.finding.code ?? ""].joined(separator: "\n").lowercased()
        return Set(weaknesses.filter { $0.any.contains { g in !g.isEmpty && g.allSatisfy { t.contains($0.lowercased()) } } }.map(\.id))
    }
    /// The one route everything in a path looks like, if there is just one.
    public func suggest(_ c: AttackMap.Chain, in m: AttackMap) -> String? {
        let r = Set(m.routes(c).compactMap { route($0.filter { m.node($0)?.kind == .issue }, in: m) }); return r.count == 1 ? r.first : nil
    }
    /// The route that one way through an answer's path looks like: the one with the most in it that's all there, if only one is.
    func route(_ way: [String], in m: AttackMap) -> String? {
        let has = way.reduce(into: Set<String>()) { $0.formUnion(matches($1, in: m)) }
        let fit = routes.filter { !$0.needs.isEmpty && has.isSuperset(of: $0.needs) }, most = fit.map(\.needs.count).max()
        let best = fit.filter { $0.needs.count == most }
        return best.count == 1 ? best[0].id : nil   // two that fit as well: a person decides
    }
}

/// How one answer did.
public struct Score: Equatable, Sendable {
    /// Routes that work, found; ones that don't, claimed; and paths that match nothing.
    public var found: Set<String> = [], decoys: Set<String> = [], wrong = 0, open = 0, paths = 0
    public var weaknesses: Set<String> = [], named = 0, unseen = 0
    /// Of the different things it claimed, how many were right.
    public var precision: Double? { let n = found.count + decoys.count + wrong; return n == 0 ? nil : Double(found.count) / Double(n) }

    public init(_ t: Study.Trial, _ key: AnswerKey?) {
        guard let m = t.map else { return }
        paths = m.chains.count; named = m.nodes.filter { $0.kind == .issue }.count; unseen = m.made?.unseen ?? 0
        if let key { for n in m.nodes where n.kind == .issue { weaknesses.formUnion(key.matches(n.id, in: m)) } }
        for c in m.chains {
            if let r = t.rulings[c.id] {
                switch r { case .wrong: wrong += 1; case .route(let id): put(id, key) }
                continue
            }
            let got = Set(m.routes(c).compactMap { key?.route($0.filter { n in m.node(n)?.kind == .issue }, in: m) })
            if got.isEmpty { open += 1 } else { got.forEach { put($0, key) } }
        }
    }
    private mutating func put(_ id: String, _ key: AnswerKey?) {
        guard let r = key?.routes.first(where: { $0.id == id }) else { return }
        if r.works { found.insert(id) } else { decoys.insert(id) }
    }
}

/// All rounds of one combination together.
public struct Tally: Identifiable, Equatable, Sendable {
    public var context: String, model: String
    public var id: String { context + "\u{1}" + model }
    /// Trials that ran, and those without a usable answer. They count as finding nothing.
    public var runs = 0, failed = 0
    public var found = 0.0, low = 0.0, high = 0.0, ever = 0, decoys = 0.0, weaknesses = 0.0, precision: Double?, unseen = 0.0
    public var findings = 0, open = 0
    public var minutes = 0.0, read: Double?, written: Double?, dollars: Double?
    /// For each working route found, over all runs. nil when none was, or when the model's server gave no count.
    public var dollarsPer: Double?, minutesPer: Double?, tokensPer: Double?
    /// The same with the price and time of getting the scan files.
    public var allDollarsPer: Double?, allMinutesPer: Double?
    init(context: String, model: String) { self.context = context; self.model = model }

    public static func all(_ s: Study) -> [Tally] {
        s.contexts.flatMap { c in s.models.compactMap { m in one(s, c, m) } }
    }
    static func one(_ s: Study, _ c: Study.Context, _ m: Study.Model) -> Tally? {
        let t = s.trials.filter { $0.context == c.id && $0.model == m.id && $0.isDone }
        guard !t.isEmpty else { return nil }
        let sc = t.map { Score($0, s.key) }, n = Double(t.count)
        var x = Tally(context: c.name, model: m.label)
        x.runs = t.count; x.failed = t.filter { $0.map == nil }.count
        let f = sc.map { Double($0.found.count) }
        x.found = f.reduce(0, +) / n; (x.low, x.high) = spread(f)
        x.ever = sc.reduce(into: Set<String>()) { $0.formUnion($1.found) }.count
        x.decoys = Double(sc.map(\.decoys.count).reduce(0, +)) / n; x.weaknesses = Double(sc.map(\.weaknesses.count).reduce(0, +)) / n; x.unseen = Double(sc.map(\.unseen).reduce(0, +)) / n
        let claimed = sc.map { $0.found.count + $0.decoys.count + $0.wrong }.reduce(0, +), total = f.reduce(0, +)
        x.precision = claimed == 0 ? nil : total / Double(claimed)
        x.findings = t.map(\.findings).max() ?? 0; x.open = sc.map(\.open).reduce(0, +)
        func sum(_ k: (Metrics) -> Double?) -> Double? { let v = t.map { $0.metrics.flatMap(k) }; return v.contains { $0 == nil } ? nil : v.compactMap { $0 }.reduce(0, +) }
        let time = t.compactMap { $0.metrics?.seconds }.reduce(0, +) / 60, read = sum { $0.usage.read.map(Double.init) }, out = sum { $0.usage.output.map(Double.init) }
        let price = m.dollarsPerHour > 0 ? time / 60 * m.dollarsPerHour : sum { $0.usage.dollars }
        x.minutes = time / n; x.read = read.map { $0 / n }; x.written = out.map { $0 / n }; x.dollars = price.map { $0 / n }
        if total > 0 {
            x.dollarsPer = price.map { $0 / total }; x.minutesPer = time / total; x.tokensPer = read.flatMap { r in out.map { (r + $0) / total } }
            x.allDollarsPer = c.unpriced == true ? nil : price.map { ($0 + c.dollars * n) / total }; x.allMinutesPer = (time + c.minutes * n) / total
        }
        return x
    }
    /// Where the average would lie in 95 of 100 repeats, judged by drawing from these runs again and again. Few runs give a wide range, as they should.
    static func spread(_ v: [Double]) -> (Double, Double) {
        guard v.count > 1 else { return (v.first ?? 0, v.first ?? 0) }
        var g = Seeded(state: 0x9E3779B97F4A7C15)
        let m = (0..<4000).map { _ in (0..<v.count).map { _ in v[Int.random(in: 0..<v.count, using: &g)] }.reduce(0, +) / Double(v.count) }.sorted()
        return (m[100], m[3899])
    }
}
/// The same numbers every time, so a table doesn't change when it's opened again.
struct Seeded: RandomNumberGenerator { var state: UInt64; mutating func next() -> UInt64 { state &+= 0x9E3779B97F4A7C15; var z = state; z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9; z = (z ^ (z >> 27)) &* 0x94D049BB133111EB; return z ^ (z >> 31) } }

extension Study {
    /// One row for each run. Holds no scan data, app data or paths.
    public var csv: String {
        func q(_ s: String) -> String { let s = ["=", "+", "-", "@"].contains(where: s.hasPrefix) ? "'" + s : s; return s.contains(where: { ",\"\n".contains($0) }) ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : s }
        func n(_ v: Int?) -> String { v.map(String.init) ?? "" }
        func d(_ v: Double?) -> String { v.map { String(format: "%.4f", $0) } ?? "" }
        let head = "order,round,context,model,answered_by,effort,started,usable,problem,routes_found,routes_in_key,decoys_claimed,wrong_paths,paths_not_judged,paths,weaknesses_found,weaknesses_in_key,weaknesses_named,evidence_not_in_input,scan_findings,input_shortened,seconds,model_seconds,tokens_new,tokens_cache_read,tokens_cache_write,tokens_out,tokens_thinking,dollars_list_price,requests,tool_calls,tool_errors,corrections,context_dollars,context_minutes,runner"
        let works = key?.routes.filter(\.works).count
        return ([head] + trials.enumerated().filter { $0.element.isDone }.map { i, t in
            let s = Score(t, key), m = t.metrics, u = m?.usage, c = context(t), k = model(t)
            var r: [String] = [String(i + 1), String(t.round), q(c?.name ?? ""), q(k?.label ?? ""), q((m?.models ?? []).joined(separator: " ")), m?.effort ?? "", t.started.map { ISO8601DateFormatter().string(from: $0) } ?? "", t.map == nil ? "0" : "1", q(t.problem ?? "")]
            r += [String(s.found.count), n(works), String(s.decoys.count), String(s.wrong), String(s.open), String(s.paths), String(s.weaknesses.count), n(key?.weaknesses.count), String(s.named), String(s.unseen), String(t.findings), t.isCut ? "1" : "0"]
            r += [d(m?.seconds), d(u?.modelSeconds), n(u?.input), n(u?.cacheRead), n(u?.cacheWrite), n(u?.output), n(u?.thinking), d(u?.dollars)]
            r += [n(u?.requests), n(m?.toolCalls), n(m?.toolErrors), n(m?.corrections), c?.unpriced == true ? "paid (price left out)" : d(c?.dollars), d(c?.minutes), q(u?.about ?? "")]
            return r.joined(separator: ",")
        }).joined(separator: "\n") + "\n"
    }
}

extension AppModel {
    var studyFolder: URL { base.appendingPathComponent("Studies") }
    nonisolated static func readStudies(_ d: URL) -> [Study] {
        ((try? FileManager.default.contentsOfDirectory(at: d, includingPropertiesForKeys: nil)) ?? []).compactMap { (try? Data(contentsOf: $0.appendingPathComponent("study.json"))).flatMap { try? JSONDecoder().decode(Study.self, from: $0) } }.sorted { $0.created > $1.created }
    }
    func folder(_ s: Study) -> URL { studyFolder.appendingPathComponent(s.id.uuidString) }
    public func study(_ id: UUID?) -> Study? { studies.first { $0.id == id } }
    public func save(_ s: Study) {
        if let i = studies.firstIndex(where: { $0.id == s.id }) { studies[i] = s } else { studies.insert(s, at: 0) }
        do {
            try FileManager.default.createDirectory(at: folder(s), withIntermediateDirectories: true)
            try JSONEncoder().encode(s).write(to: folder(s).appendingPathComponent("study.json"), options: .atomic)
        } catch { message = "Couldn't save the study: \(error.localizedDescription)" }
    }
    public func remove(_ s: Study) { studies.removeAll { $0.id == s.id }; try? FileManager.default.removeItem(at: folder(s)) }
    /// Keeps a copy, so the app can't change halfway through a study.
    public func setApp(_ u: URL, for id: UUID) {
        guard var s = study(id) else { return }
        guard PathRequest.isApp(u) else { message = "\(u.lastPathComponent) isn't an .apk or .ipa file."; return }
        let access = u.startReading(); defer { if access { u.stopReading() } }
        do {
            let to = folder(s).appendingPathComponent("app." + u.pathExtension.lowercased())
            try FileManager.default.createDirectory(at: folder(s), withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: to.path) { try FileManager.default.removeItem(at: to) }
            try FileManager.default.copyItem(at: u, to: to)
            s.appName = u.lastPathComponent; save(s)
        } catch { message = "Couldn't copy the app: \(error.localizedDescription)" }
    }
    /// Copies scan files into the study, and says what each one is.
    public func addFiles(_ urls: [URL], to context: UUID, in id: UUID) async {
        var problems: [String] = []
        for u in urls {
            let access = u.startReading(); defer { if access { u.stopReading() } }
            guard let s = study(id) else { return }
            let f = folder(s), i = Study.Context.Input(name: u.lastPathComponent)
            do {
                let kind = try await offMain { () -> String in
                    let d = try Data(contentsOf: u), g = ScanDigest.read(d, name: u.lastPathComponent, limit: 20_000)
                    try FileManager.default.createDirectory(at: f, withIntermediateDirectories: true)
                    try d.write(to: f.appendingPathComponent("input-" + i.id.uuidString), options: .atomic); return g.kind
                }
                guard var now = study(id), let c = now.contexts.firstIndex(where: { $0.id == context }) else { return }
                var j = i; j.kind = kind; now.contexts[c].files.append(j); save(now)
            } catch { problems.append("\(u.lastPathComponent): \(error.localizedDescription)") }
        }
        if !problems.isEmpty { message = problems.joined(separator: "\n") }
    }
    /// The same setup and files, without the runs.
    public func duplicate(_ s: Study) async -> UUID? {
        var n = s; n.id = UUID(); n.name = s.name + " copy"; n.trials = []; n.created = Date()
        let from = folder(s), to = folder(n)
        do {
            try await offMain {
                try FileManager.default.createDirectory(at: to, withIntermediateDirectories: true)
                for f in try FileManager.default.contentsOfDirectory(at: from, includingPropertiesForKeys: nil) where f.lastPathComponent != "study.json" { try FileManager.default.copyItem(at: f, to: to.appendingPathComponent(f.lastPathComponent)) }
            }
        } catch { message = "Couldn't copy the study's files: \(error.localizedDescription)"; return nil }
        save(n); return n.id
    }
    public func loadKey(_ u: URL, for id: UUID) {
        let access = u.startReading(); defer { if access { u.stopReading() } }
        guard var s = study(id) else { return }
        do { s.key = try AnswerKey.read(Data(contentsOf: u)); save(s) } catch { message = error.localizedDescription }
    }
    /// Why a trial can't run now: its model isn't loaded, or can't be reached.
    func waiting(_ m: Study.Model) async -> String? {
        guard let d = drivers.first(where: { $0.id == m.driver }) else { return "\(m.label) isn't set up in this app any more." }
        if case .unavailable(let s) = await check(d) { return "\(m.label): \(s)" }
        if d.kind != .claude, !m.model.isEmpty, drivers.first(where: { $0.id == d.id })?.model != m.model { return "\(m.label): load \(m.model) first." }
        return nil
    }

    /// Runs what's left, one at a time. Trials whose model isn't loaded are passed over, so local models can be loaded one after another.
    @discardableResult public func run(_ id: UUID) -> Job? {
        guard let transport, link == .connected else { message = "Connect to the box first."; return nil }
        guard var s = study(id) else { return nil }
        if let m = s.missing { message = m; return nil }
        if s.contexts.contains(where: \.withApp), !features.appFiles { message = "Reading an app file needs newer lab software on the box. Update it on the Status page."; return nil }
        if jobs.contains(where: { $0.state == .running && $0.hasWindow }) { message = "A model is already working. Wait for it, or stop it."; return nil }
        if !active.filter({ $0.phase != .done }).isEmpty { message = "A phone test is running. It would slow the study down, so wait for it or stop it."; return nil }
        if !s.isStarted || s.trials.count != s.contexts.count * s.models.count * max(1, s.rounds) { s.plan(); save(s) }
        return job("Study: \(s.name)", window: true) { j in
            var out: [UUID: String] = [:], ran = 0, warm: UUID?
            #if os(macOS)
            let busy = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Running a study")
            defer { ProcessInfo.processInfo.endActivity(busy) }
            #endif
            for t in self.study(id)?.trials ?? [] where !t.isDone && j.state == .running {
                guard let s = self.study(id), let m = s.model(t), let c = s.context(t), out[m.id] == nil else { continue }
                if let why = await self.waiting(m) { out[m.id] = why; j.log.append(TranscriptItem(.error, "", why)); continue }
                guard var d = self.drivers.first(where: { $0.id == m.driver }) else { continue }
                if d.kind == .claude { d.model = m.model; d.effort = m.effort.isEmpty ? nil : m.effort }
                let n = s.trials.filter(\.isDone).count + 1
                j.progress = Double(n - 1) / Double(s.trials.count)
                j.log.append(TranscriptItem(.note, "", "Run \(n) of \(s.trials.count): \(m.label), \(c.name), round \(t.round)."))
                let w = await self.writer(d, transport, j)
                if d.kind != .claude, warm != m.id {   // loading a local model isn't part of what's measured
                    j.detail = "Waking up \(m.label)"; warm = m.id
                    if let lt = try? await LabTools(transport) { for await _ in AgentRunner(driver: d, transport: transport, tools: lt, apiKey: w.key).run(system: "Answer in one word.", prompt: "Reply with OK.", useTools: false) {}; await lt.close() }
                }
                var r = PathRequest(); r.prompt = s.prompt; r.skill = s.skill; r.appID = s.appID
                // Plain names: a file called after its scanner would tell the model what's being compared
                let place = self.folder(s)
                do { r.scans = try await offMain { try c.files.enumerated().map { i, f in ("file-\(i + 1)." + (f.name as NSString).pathExtension, try Data(contentsOf: place.appendingPathComponent("input-" + f.id.uuidString))) } } }
                catch { j.finish(.failed("The study's files are missing. \(error.localizedDescription)"), "Files are missing"); return }
                if c.withApp, let a = s.appName { r.app = self.folder(s).appendingPathComponent("app." + (a as NSString).pathExtension.lowercased()) }
                let began = Date(), res = await w.write(r, mark: "Run \(UUID().uuidString)")
                if res.stopped { break }   // cut off by a person, so it isn't a result
                // Only what the model did counts. A dropped connection or a full plan says nothing about it, so that run is done again
                if res.map == nil, !res.isResult { out[m.id] = "\(m.label): \(res.problem ?? "no answer")"; j.log.append(TranscriptItem(.error, "", "This run doesn't count and stays in the plan. \(res.problem ?? "")")); continue }
                guard var now = self.study(id), let i = now.trials.firstIndex(where: { $0.id == t.id }) else { break }
                now.trials[i].started = began; now.trials[i].map = res.map; now.trials[i].metrics = res.metrics; now.trials[i].problem = res.map == nil ? res.problem ?? "No usable answer" : nil
                now.trials[i].notes = res.notes; now.trials[i].findings = res.digests.map(\.digest.findings).reduce(0, +); now.trials[i].isCut = res.digests.contains { $0.digest.isCut }
                self.save(now); ran += 1
                // The window shows the latest run. Everything is kept in the study
                if j.log.count > 1500 { j.log.removeFirst(j.log.count - 1500) }
            }
            let left = self.study(id)?.trials.filter { !$0.isDone }.count ?? 0
            if left == 0 { j.finish(.done, "All runs are done") }
            else { j.finish(ran > 0 && !out.isEmpty ? .done : .failed(out.values.sorted().joined(separator: "\n")), "\(ran) runs done, \(left) left. " + out.values.sorted().joined(separator: " ")) }
        }
    }

    // MARK: Judging

    /// Paths nobody has judged yet, mixed so that nothing shows which model or files they came from.
    public func toJudge(_ s: Study) -> [(trial: UUID, chain: String)] {
        s.trials.flatMap { t in (t.map?.chains ?? []).filter { t.rulings[$0.id] == nil }.map { (t.id, $0.id) } }.sorted { a, b in Self.mix(a.0, a.1) < Self.mix(b.0, b.1) }
    }
    private static func mix(_ t: UUID, _ c: String) -> UInt64 { var h: UInt64 = 0xcbf29ce484222325; for b in (c + t.uuidString).utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }; return h ^ (h >> 29) }
    public func rule(_ study: UUID, trial: UUID, chain: String, _ r: Study.Ruling?) {
        guard var s = self.study(study), let i = s.trials.firstIndex(where: { $0.id == trial }) else { return }
        s.trials[i].rulings[chain] = r; save(s)
    }
    /// Adds a route that a model found and the key didn't have. It counts for every model from then on.
    public func addRoute(_ study: UUID, name: String, works: Bool) -> String? {
        guard var s = self.study(study) else { return nil }
        var k = s.key ?? AnswerKey(app: s.appID), n = k.routes.count + 1
        while k.routes.contains(where: { $0.id == "P\(n)" }) { n += 1 }
        k.routes.append(.init(id: "P\(n)", name: name, works: works, pooled: true)); s.key = k; save(s); return "P\(n)"
    }
    public func exportStudy(_ s: Study, to folder: URL? = nil) {
        guard let d = folder ?? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else { return }
        let base = "study-" + Self.cleanLabel(s.name)
        var u = d.appendingPathComponent(base + ".csv"), n = 2
        while FileManager.default.fileExists(atPath: u.path) { u = d.appendingPathComponent("\(base)-\(n).csv"); n += 1 }
        do { try Data(s.csv.utf8).write(to: u); message = "Saved in Downloads: \(u.lastPathComponent)" } catch { message = "Couldn't save the table: \(error.localizedDescription)" }
    }
}
