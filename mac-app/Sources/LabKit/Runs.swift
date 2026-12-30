import Foundation

public enum Verdict: String, Codable, CaseIterable, Identifiable, Sendable {
    /// `partial`: something the finding needs was shown, such as an open way in, but not the flaw itself.
    case validated, partial, notReproduced, inconclusive, notTested
    public var id: String { rawValue }
    public var title: String { ["validated": "Validated", "partial": "Partial", "notReproduced": "Not reproduced", "inconclusive": "Inconclusive", "notTested": "Not tested"][rawValue]! }
}

public struct Outcome: Codable, Equatable, Identifiable, Sendable {
    public var finding: Finding
    public var verdict: Verdict
    public var reason: String
    /// Files in the run's folder that show it.
    public var evidence: [String]
    public var id: String { finding.id }
    public init(finding: Finding, verdict: Verdict, reason: String, evidence: [String] = []) {
        self.finding = finding; self.verdict = verdict; self.reason = reason; self.evidence = evidence
    }
}

public struct TranscriptItem: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable { case system, prompt, model, toolCall, toolResult, note, error }
    public var id: UUID
    public var time: Date, kind: Kind, title: String, text: String
    public init(_ kind: Kind, _ title: String = "", _ text: String, time: Date = Date()) {
        id = UUID(); self.time = time; self.kind = kind; self.title = title; self.text = text
    }
}

public struct RunRecord: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case capture, validation
        public var title: String { self == .capture ? "Traffic capture" : "Finding validation" }
    }
    public var id: UUID
    public var kind: Kind
    public var label: String, app: String, phone: String, driver: String, prompt: String
    public var started: Date
    public var ended: Date?
    /// The folder on the box.
    public var folder: String?
    public var summary = "", problem: String?
    public var outcomes: [Outcome] = []
    public var reports: [String] = []
    /// How it was set up, to run it again. Missing from tests made before this was kept.
    public var setup: RunSetup?
    /// Whether the capture was copied to this Mac.
    public var saved: Bool?
    /// What the model's part took. Missing when you used the phone yourself, and from older tests.
    public var metrics: Metrics?, summaryUsage: Usage?

    public enum Ending: Sendable { case finished, early, failed }
    /// A test that was cut short still leaves a good capture. That's different from one that has nothing to show.
    public var ending: Ending {
        guard let problem else { return .finished }
        return saved ?? (folder != nil && !problem.hasPrefix("The files are still on the box")) ? .early : .failed
    }
    /// Why it ended. Early versions saved a line from the box's log in place of the reason.
    public var problemText: String? {
        problem.map { $0.hasPrefix("Processing request of type") ? "The connection to the box dropped, so the test ended before the model had finished." : $0 }
    }

    public init(kind: Kind, label: String, app: String, phone: String, driver: String, prompt: String) {
        id = UUID(); self.kind = kind; self.label = label; self.app = app; self.phone = phone
        self.driver = driver; self.prompt = prompt; started = Date()
    }
}

extension RunRecord {
    /// For someone comparing models: what each part of the test took.
    public var took: String? { metrics.map { "Driving the phone: \($0.summary)" } }
}

public struct RunSetup: Codable, Equatable, Sendable {
    public var driver: UUID?
    /// What the person typed, without what the app added.
    public var prompt = ""
    public var recordScreen = false, resetApp = false, turnOffAfter = false, uninstallAfter = false
    /// Missing from tests made before there was one.
    public var alter: Bool?, protect: Bool?
    public var skill: UUID?, skillName: String?
    /// The model that was chosen, and the ones that answered.
    public var model: String?, models: [String]?
    public init() {}
}

/// A server the phone wouldn't talk to with the lab in between, and what was done about it.
public struct Refusal: Equatable, Identifiable, Sendable {
    public var host = "", how = "", refused = 0, letThrough = 0, decrypted = 0, background = false
    /// Whether the app went on once it had the server's own certificate. nil when that wasn't recorded.
    public var worked: Bool?
    public var id: String { host }
    var aboutCertificate: Bool { refused > 0 && (how == "refused the certificate" || how == "closed after seeing the certificate") }
    public static func list(_ j: JSONValue?) -> [Refusal] {
        (j?.array ?? []).compactMap { x in
            guard let h = x["host"]?.string else { return nil }
            return Refusal(host: h.lowercased(), how: x["how"]?.string ?? "", refused: x["refused"]?.int ?? 0, letThrough: x["let_through"]?.int ?? 0,
                           decrypted: x["decrypted"]?.int ?? 0, background: x["background"]?.bool ?? false, worked: x["worked"]?.bool)
        }
    }
    public var status: String {
        letThrough > 0 ? "Let through, not read" : decrypted > 0 ? "Refused at times, read at others" : "Refused \(refused == 1 ? "once" : "\(refused) times")"
    }
}
/// Which app opened the connections to each host.
struct Owners {
    enum Who: Equatable { case app, others([String]), unknown }
    let rows: [String: JSONValue]
    init(_ a: JSONValue) { rows = a["app_traffic"]?.object ?? [:] }
    /// `.others` only when every connection has an owner and none is the app: one that was missed could be the app's.
    func who(_ hosts: [String], plain: Bool = false) -> Who {
        let mine = rows.filter { r in hosts.contains { r.key == $0 || r.key.hasSuffix("." + $0) } }.values
        guard !mine.isEmpty else { return .unknown }
        if mine.contains(where: { ($0[plain ? "app_plain_http" : "app"]?.int ?? 0) > 0 }) { return .app }
        let names = Set(mine.flatMap { ($0[plain ? "others_plain_http" : "others"]?.object ?? [:]).keys }).sorted()
        return names.isEmpty || mine.contains { ($0["unknown"]?.int ?? 0) > 0 } ? .unknown : .others(Array(names.prefix(4)))
    }
}
/// What the box is doing with connections that refuse its certificate, during a capture.
public struct Passing: Equatable, Sendable {
    public var automatic = true, asked: [String] = [], kept: [String] = [], connections: [Refusal] = []
    public init(_ j: JSONValue?) {
        automatic = j?["automatic"]?.bool ?? true
        asked = (j?["asked_for"]?.array ?? []).compactMap(\.string); kept = (j?["kept_decrypted"]?.array ?? []).compactMap(\.string)
        connections = Refusal.list(j?["connections"])
    }
    public var everything: Bool { asked.contains("*") }
    public func isPassed(_ h: String) -> Bool {
        !kept.contains(h) && (everything || asked.contains(h) || connections.contains { $0.host == h && $0.letThrough > 0 })
    }
}

/// Decides outcomes from the capture itself, not from what a model says happened.
public enum Judge {
    /// Strongest first, so the few that showed something aren't lost among the rest.
    static func sorted(_ o: [Outcome]) -> [Outcome] {
        let rank = Dictionary(uniqueKeysWithValues: Verdict.allCases.enumerated().map { ($1, $0) })
        return o.enumerated().sorted { (rank[$0.element.verdict]!, $0.offset) < (rank[$1.element.verdict]!, $1.offset) }.map(\.element)
    }
    /// One line for all findings with the same outcome and reason.
    static func grouped(_ o: [Outcome]) -> String {
        var order: [String] = [], at: [String: [String]] = [:]
        for x in o {
            let k = "\(x.finding.title): \(x.verdict.title). \(x.reason)"
            if at[k] == nil { order.append(k) }
            at[k, default: []].append(x.finding.locations.first?.split(separator: "/").last.map(String.init) ?? "")
        }
        return order.prefix(200).map { k in
            let w = at[k]!, places = w.filter { !$0.isEmpty }
            return "- \(w.count > 1 ? "(\(w.count) findings) " : "")\(k)" + (places.isEmpty ? "" : " [\(places.prefix(5).joined(separator: ", "))\(places.count > 5 ? " and \(places.count - 5) more" : "")]")
        }.joined(separator: "\n")
    }
    /// The analysis without the long list of components nothing can reach.
    static func forSummary(_ a: JSONValue) -> JSONValue {
        guard var o = a.object else { return a }
        func short(_ v: JSONValue, _ what: String) -> JSONValue { .string("\(v.array?.count ?? v.object?.count ?? 0) \(what), left out here") }
        if var info = o["app_info"]?.object {
            for k in ["not_exposed", "exposed_when_on"] { if let v = info[k] { info[k] = short(v, "components") } }
            if let v = info["permission_levels"] { info["permission_levels"] = short(v, "permissions") }
            if let e = info["exposed"]?.array, e.count > 40 { info["exposed"] = .array(e.prefix(40) + [.string("and \(e.count - 40) more")]) }
            o["app_info"] = .object(info)
        }
        if var f = o["app_facts"]?.object {
            if let v = f["answers"] { f["answers"] = short(v, "answers. The outcomes say what they showed") }
            if var x = f["facts"]?.object {
                for k in ["requested_permissions", "single_task", "file_providers"] { if let v = x[k], (v.array?.count ?? 0) > 20 { x[k] = short(v, "entries") } }
                f["facts"] = .object(x)
            }
            o["app_facts"] = .object(f)
        }
        if let e = o["trace"]?["events"] { o["trace"] = short(e, "watched calls. The outcomes say what they showed") }
        o["untrusted"] = nil
        if let u = o["permission_use"]?.object { o["permission_use"] = .object(u.filter { $0.key != "recorded" }) }
        return .object(o)
    }
    /// `android`: apps there ignore a certificate added by the user unless they opt in, so refusing
    /// the lab's certificate doesn't show pinning. iPhone apps accept one the user has trusted.
    public static func judge(_ f: Finding, analysis a: JSONValue, android: Bool, box: BoxFeatures = BoxFeatures()) -> Outcome {
        func out(_ v: Verdict, _ why: String, _ files: [String] = []) -> Outcome { Outcome(finding: f, verdict: v, reason: why, evidence: files) }
        guard let check = f.check else { return out(.notTested, "The box has no check for this kind of finding.") }
        if let m = check.missing(box) { return out(.notTested, "The box still needs \(m).") }
        if Facts.uses(f) {
            if f.fact?.needsProbe == true, android, !box.probe { return out(.notTested, "The box still needs the newer lab software.") }
            return Facts.judge(f, a, android: android)
        }
        switch check {
        case .trace where Watched.isNew(f) && !box.screens && box.trace: return out(.notTested, "The box still needs the newer lab software.")
        case .trace, .weakCrypto: return Watched.judge(f, a, android: android)
        case .privateData, .storage, .logs: return Watched.judgeData(f, a, android: android)
        case .contacted: return Watched.judgeContact(f, a)
        case .weakTLS: return Watched.judgeCertificate(f, a)
        default: break
        }
        if HandOffs.checks.contains(check) { return HandOffs.judge(f, a, android: android) }
        if check.androidOnly { return android ? Probes.judge(f, a) : out(.notTested, "This check needs an Android phone.") }
        let hosts = Set(((a["hosts"]?.array ?? []) + (a["background_hosts"]?.array ?? [])).compactMap { $0["host"]?.string?.lowercased() })
        let refusals = Refusal.list(a["refusals"])
        let failed = Set((a["tls_failures"]?["client"]?.array ?? []).compactMap { $0.array?.first?.string?.lowercased() } + refusals.filter(\.aboutCertificate).map(\.host))
        let plain = (a["plain_http"]?["examples"]?.array ?? []).compactMap(\.string)
        // Newer boxes list every host. Older ones give a few example addresses.
        let everyPlain = a["plain_http"]?["hosts"]?.object
        let plainHosts = everyPlain.map { Set($0.keys.map { $0.lowercased() }) } ?? Set(plain.map { String($0.split(separator: "/").first ?? "").lowercased() })
        let listed = (a["hosts"]?.array?.count ?? 0) + (a["background_hosts"]?.array?.count ?? 0)
        let unread = f.hosts.filter { h in refusals.contains { $0.letThrough > 0 && ($0.host == h || $0.host.hasSuffix("." + h)) } }
        let unseen = !unread.isEmpty ? "The phone connected to \(unread.joined(separator: ", ")), but it refused the lab's certificate, so what was sent there couldn't be read."
            : (a["hosts_total"]?.int ?? 0) > listed
            ? "\(f.hosts.joined(separator: ", ")) isn't among the busiest hosts of this run. Check traffic.har for it."
            : "The app never contacted \(f.hosts.joined(separator: ", ")) during this run."
        func match(_ s: Set<String>) -> [String] { f.hosts.filter { h in s.contains { $0 == h || $0.hasSuffix("." + h) } } }

        // Newer boxes read from an Android phone which app each connection belongs to
        let owners = Owners(a), covers = " The capture covers the whole phone, so make sure nothing else on it uses that host."
        func seenBy(_ hosts: [String], plain: Bool = false) -> String {
            switch owners.who(hosts, plain: plain) {
            case .app: return " The app itself opened the connection."
            case .others(let n): return " It was opened by \(n.joined(separator: ", ")), not by the app under test."
            case .unknown: return covers
            }
        }
        /// Someone else's traffic says nothing about this app, though a download service may be working for it.
        func elsewhere(_ hosts: [String], _ what: String, plain: Bool = false) -> Outcome? {
            guard case .others(let n) = owners.who(hosts, plain: plain) else { return nil }
            return out(.inconclusive, "\(what) \(hosts.joined(separator: ", ")), but from \(n.joined(separator: ", ")), not from the app under test. If that's a download service, browser or Google Play services, it may have been acting for the app.", ["traffic.har", "owners.json"])
        }

        switch check {
        case .cleartext:
            let hit = match(plainHosts), shared = seenBy(hit, plain: true)
            if !hit.isEmpty, let o = elsewhere(hit, "Plain HTTP went to", plain: true) { return o }
            // A finding that gives a full address is about that address, not everything on the host
            let wanted = Probes.plainAddresses(f), seen = (a["plain_http"]?["urls"]?.array ?? a["plain_http"]?["examples"]?.array ?? []).compactMap(\.string)
            if !hit.isEmpty, !wanted.isEmpty, !wanted.contains(where: { $0.hasSuffix("/") && $0.filter { $0 == "/" }.count == 1 }) {
                if let u = wanted.first(where: { w in seen.contains { $0.hasPrefix(w) || ($0.count >= 120 && w.hasPrefix($0)) } }) {
                    return out(.validated, "The address in the finding was requested over plain HTTP: \(u)." + shared, ["traffic.har", "device.pcap"])
                }
                return out(.partial, "Plain HTTP went to \(hit.joined(separator: ", ")), but not to the address in the finding. The app may not have reached that code." + shared, ["traffic.har", "device.pcap"])
            }
            if !hit.isEmpty { return out(.validated, "Sent over plain HTTP to \(hit.joined(separator: ", ")).\(shared) The match is by host, so other code in the app than the flagged code may have sent it.", ["traffic.har", "device.pcap"]) }
            let count = a["plain_http"]?["count"]?.int ?? 0
            if !f.hosts.isEmpty {
                // The list of examples is capped, so a long one can't rule a host out.
                if everyPlain == nil, count > plain.count { return out(.inconclusive, "There was other plain HTTP traffic (\(count) requests). Check traffic.har for \(f.hosts.joined(separator: ", ")).", ["traffic.har"]) }
                if !match(hosts).isEmpty { return out(.notReproduced, "The app contacted \(match(hosts).joined(separator: ", ")), but only over HTTPS.", ["traffic.har"]) }
                return out(.inconclusive, everyPlain == nil ? unseen : "No plain HTTP went to \(f.hosts.joined(separator: ", ")) in this run. The app may not have reached that code.")
            }
            if count > 0 { return out(.inconclusive, "Plain HTTP was seen (\(plain.prefix(3).joined(separator: ", "))), but the finding names no host, and the capture covers the whole phone. Check which app sent it.", ["traffic.har"]) }
            return out(.inconclusive, "No plain HTTP in this run. The code may not have been reached.")
        case .notPinned:
            guard !f.hosts.isEmpty else { return out(.inconclusive, "The finding names no host, so there's nothing to match. Compare the decrypted hosts in traffic.har with the app's own.", ["traffic.har"]) }
            let refused = match(failed), open = match(hosts.subtracting(plainHosts)), shared = seenBy(open)
            if let o = elsewhere(refused.isEmpty ? open : refused, refused.isEmpty ? "The lab decrypted traffic to" : "The lab's certificate was refused for") { return o }
            if !refused.isEmpty {
                let what = "The lab's certificate was refused for \(refused.joined(separator: ", "))"
                if !open.isEmpty { return out(.inconclusive, what + ", but some of its traffic decrypted too.", ["mitmdump.log", "traffic.har"]) }
                if android {
                    let mine = refusals.filter { r in refused.contains { r.host == $0 || r.host.hasSuffix("." + $0) } }
                    switch a["meta"]?["lab_certificate"]?.string {
                    case "system" where mine.contains(where: { $0.worked == true }):
                        return out(.notReproduced, what + ", which this phone trusts, and then accepted for the server's own. That's what pinning does.", ["mitmdump.log", "device.pcap"])
                    case "system" where mine.contains(where: { $0.how == "refused the certificate" }):
                        return out(.notReproduced, what + ", although this phone trusts it. That's what pinning does. No later connection with the server's own certificate was seen.", ["mitmdump.log"])
                    case "system": return out(.inconclusive, what + ", although this phone trusts it. It only hung up, without saying why, so it could be something else than pinning.", ["mitmdump.log"])
                    case "other": return out(.inconclusive, what + ", but the phone has a different one under the lab's name, from an earlier setup. Install the lab's certificate again, then repeat the test.", ["mitmdump.log"])
                    default: break
                    }
                }
                if android { return out(.inconclusive, what + ". That's either pinning or an app that ignores added certificates, which is the default on Android.", ["mitmdump.log"]) }
                return out(.notReproduced, what + ", which is what pinning does.", ["mitmdump.log"])
            }
            // On an attack path one host of several isn't enough, unless it's the one named first
            if f.source == AttackMap.source, let first = f.hosts.first, !open.isEmpty, !open.contains(first), open.count * 2 < f.hosts.count {
                return out(.partial, "Only \(open.joined(separator: ", ")) was seen, and decrypted, of the \(f.hosts.count) hosts the report names. \(first) wasn't contacted.", ["traffic.har"])
            }
            if !open.isEmpty { return out(.validated, "Traffic to \(open.joined(separator: ", ")) was decrypted by the lab's proxy, so it isn't pinned." + shared, ["traffic.har"]) }
            return out(.inconclusive, unseen)
        default: return out(.notTested, "No check yet.")
        }
    }
}

public struct RunFilter: Equatable, Sendable {
    public var text = "", app: String?, kind: RunRecord.Kind?, verdict: Verdict?
    public init() {}
    public func matches(_ r: RunRecord) -> Bool {
        if let app, r.app != app { return false }
        if let kind, r.kind != kind { return false }
        if let verdict, !r.outcomes.contains(where: { $0.verdict == verdict }) { return false }
        let t = text.trimmingCharacters(in: .whitespaces).lowercased()
        return t.isEmpty || ([r.label, r.app, r.phone, r.driver, r.summary, r.prompt] + r.outcomes.map(\.finding.title)).contains { $0.lowercased().contains(t) }
    }
}

/// Runs live in ordinary folders, so they can be opened, zipped or shared without the app.
public struct RunStore: Sendable {
    public let root: URL
    public init(_ root: URL) { self.root = root }
    public func folder(_ r: RunRecord) -> URL { root.appendingPathComponent(r.id.uuidString) }
    public func files(_ r: RunRecord) -> URL { folder(r).appendingPathComponent("files") }

    private static var encoder: JSONEncoder {
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]; e.dateEncodingStrategy = .iso8601; return e
    }
    private static var decoder: JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }

    public func save(_ r: RunRecord, transcript: [TranscriptItem]) throws {
        try FileManager.default.createDirectory(at: files(r), withIntermediateDirectories: true)
        try Self.encoder.encode(r).write(to: folder(r).appendingPathComponent("run.json"), options: .atomic)
        try Self.encoder.encode(transcript).write(to: folder(r).appendingPathComponent("transcript.json"), options: .atomic)
    }
    public func list() -> [RunRecord] {
        let dirs = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return dirs.compactMap { d in
            (try? Data(contentsOf: d.appendingPathComponent("run.json"))).flatMap { try? Self.decoder.decode(RunRecord.self, from: $0) }
        }.sorted { $0.started > $1.started }
    }
    public func transcript(_ r: RunRecord) -> [TranscriptItem] {
        (try? Data(contentsOf: folder(r).appendingPathComponent("transcript.json"))).flatMap { try? Self.decoder.decode([TranscriptItem].self, from: $0) } ?? []
    }
    public func fileList(_ r: RunRecord) -> [URL] {
        let base = files(r).standardizedFileURL
        let e = FileManager.default.enumerator(at: base, includingPropertiesForKeys: [.isRegularFileKey])
        return (e?.allObjects as? [URL] ?? []).filter {
            (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true && $0.pathExtension != "pid"
        }.sorted { $0.path < $1.path }
    }
    public func reports(_ r: RunRecord) -> [(name: String, data: Data)] {
        let d = folder(r).appendingPathComponent("reports")
        return r.reports.compactMap { n in
            let name = (n as NSString).lastPathComponent
            return (try? Data(contentsOf: d.appendingPathComponent(name))).map { (name, $0) }
        }
    }
    /// The settings of a past test, for running it again.
    public func spec(_ r: RunRecord) -> RunSpec {
        var s = RunSpec()
        s.kind = r.kind; s.phone = r.phone; s.app = r.app; s.label = r.label
        s.findings = r.outcomes.map(\.finding); s.reports = reports(r)
        if let u = r.setup {
            s.prompt = u.prompt; s.recordScreen = u.recordScreen; s.resetApp = u.resetApp
            s.turnOffAfter = u.turnOffAfter; s.uninstallAfter = u.uninstallAfter; s.alter = u.alter ?? false; s.protect = u.protect ?? true
        } else {
            // From before settings were kept: what can be told from the run itself
            let mark = "\n\nFrom the person: "
            s.prompt = r.kind == .capture ? r.prompt : r.prompt.range(of: mark).map { String(r.prompt[$0.upperBound...]) } ?? ""
            s.recordScreen = FileManager.default.fileExists(atPath: files(r).appendingPathComponent("screen.mp4").path)
        }
        return s
    }
    /// Keep a copy of the scanner report with the run that used it.
    public func addReport(_ data: Data, name: String, to r: RunRecord) throws {
        let d = folder(r).appendingPathComponent("reports")
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        try data.write(to: d.appendingPathComponent((name as NSString).lastPathComponent))
    }
}
