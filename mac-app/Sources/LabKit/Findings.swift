import Foundation

/// One issue from a scanner's report.
public struct Finding: Codable, Equatable, Identifiable, Sendable {
    public enum Severity: Int, Codable, Comparable, CaseIterable, Sendable {
        case info, low, medium, high
        public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
        public var title: String { ["Info", "Low", "Medium", "High"][rawValue] }
    }
    public var id: String
    public var title: String, detail: String, severity: Severity, source: String
    public var cwes: [Int] = []
    public var locations: [String] = []
    /// Hosts the finding names, used to match it to captured traffic.
    public var hosts: [String] = []
    public var check: Check?
    /// For the `appFact` check: which one.
    public var fact: Fact?
    public var limit: Int?
    /// For the `trace` check: which calls to look for, such as "cipher:ecb".
    public var watch: String?
    /// What your rule list says about it, if it's on one.
    public enum Ruled: String, Codable, Sendable { case matched, nothing, later }
    public var ruled: Ruled?
    /// What the model said when it sorted the findings.
    public var note: String?
    /// The scanner's own name for this kind of issue. Findings with the same source and rule are one issue type.
    public var rule = ""
    /// Everything filterable that the report says about it: "Severity": ["High"], "Tags": [...].
    public var tags: [String: [String]] = [:]
    /// The code the scanner points at. Often the only place that names a host or a component.
    public var code: String?
    /// The scanner's path through the code, one step per line.
    public var flow: [String] = []
    /// The lines around the flagged ones, for findings that follow data through the code.
    public var context: String?
    /// The check's name, for people.
    public var checkTitle: String { fact?.title ?? check?.title ?? (ruled == .nothing ? "Nothing to test" : "") }
    public var typeID: String { source + "\u{1}" + (rule.isEmpty ? title : rule) }

    public init(id: String, title: String, detail: String, severity: Severity, source: String, cwes: [Int] = [], locations: [String] = [],
                hosts: [String] = [], check: Check? = nil, note: String? = nil, rule: String = "", tags: [String: [String]] = [:], code: String? = nil, fact: Fact? = nil, flow: [String] = [], context: String? = nil) {
        self.id = id; self.title = title; self.detail = detail; self.severity = severity; self.source = source; self.cwes = cwes
        self.locations = locations; self.hosts = hosts; self.check = check; self.note = note; self.rule = rule; self.tags = tags; self.code = code; self.fact = fact; self.flow = flow; self.context = context
    }
    // Written out so that runs saved by older versions still open
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id); title = try c.decode(String.self, forKey: .title)
        detail = try c.decode(String.self, forKey: .detail); severity = try c.decode(Severity.self, forKey: .severity)
        source = try c.decode(String.self, forKey: .source)
        cwes = try c.decodeIfPresent([Int].self, forKey: .cwes) ?? []; locations = try c.decodeIfPresent([String].self, forKey: .locations) ?? []
        hosts = try c.decodeIfPresent([String].self, forKey: .hosts) ?? []; check = try c.decodeIfPresent(Check.self, forKey: .check)
        note = try c.decodeIfPresent(String.self, forKey: .note); rule = try c.decodeIfPresent(String.self, forKey: .rule) ?? ""
        tags = try c.decodeIfPresent([String: [String]].self, forKey: .tags) ?? [:]; code = try c.decodeIfPresent(String.self, forKey: .code)
        fact = (try? c.decodeIfPresent(Fact.self, forKey: .fact)) ?? nil; limit = try c.decodeIfPresent(Int.self, forKey: .limit)
        ruled = (try? c.decodeIfPresent(Ruled.self, forKey: .ruled)) ?? nil; flow = try c.decodeIfPresent([String].self, forKey: .flow) ?? []
        context = try c.decodeIfPresent(String.self, forKey: .context); watch = try c.decodeIfPresent(String.self, forKey: .watch)
    }
}

/// What the box can show about a finding. Each is a fixed procedure that observes whether the
/// weakness is really there. Nothing here attacks a server or uses what it finds.
public enum Check: String, Codable, CaseIterable, Identifiable, Sendable {
    case cleartext, notPinned
    case appFact, intentRedirect
    case rawSocket, httpAddress, codeDownload, codeLoaded, bridge, testDocument, trace, privateData, contacted
    case weakTLS, exportedComponent, deepLink, storage, logs, hardcodedSecret, weakCrypto, debuggable, backup
    public var id: String { rawValue }

    public var androidOnly: Bool { [.exportedComponent, .deepLink, .debuggable, .backup, .intentRedirect].contains(self) }
    public var title: String {
        switch self {
        case .cleartext: return "Unencrypted traffic"
        case .notPinned: return "Missing certificate pinning"
        case .appFact: return "App setting"
        case .intentRedirect: return "Intent redirect"
        case .rawSocket: return "Readable raw connection"
        case .httpAddress: return "Addresses from plain HTTP"
        case .codeDownload: return "Code named by a server's reply"
        case .codeLoaded: return "Runs downloaded code"
        case .bridge: return "Page script reaching app functions"
        case .testDocument: return "Script in an opened document"
        case .trace: return "Seen while the app runs"
        case .privateData: return "Private data leaving the app"
        case .contacted: return "Server contacted"
        case .weakTLS: return "Accepts an invalid certificate"
        case .exportedComponent: return "Exposed component (IPC)"
        case .deepLink: return "Deep link handling"
        case .storage: return "Sensitive data in storage"
        case .logs: return "Sensitive data in logs"
        case .hardcodedSecret: return "Hard-coded secret"
        case .weakCrypto: return "Weak cryptography in use"
        case .debuggable: return "Debuggable build"
        case .backup: return "Backup allowed"
        }
    }
    public var method: String {
        switch self {
        case .cleartext: return "Use the app while capturing, and look for plain HTTP to the host in the finding."
        case .notPinned: return "Use the app through the lab's proxy. If the host's traffic decrypts, the app didn't pin it."
        case .appFact: return "Read it from the installed app's own files."
        case .rawSocket: return "Record the app's connections that aren't HTTP, and see if what's sent on them can be read."
        case .httpAddress: return "Look for addresses that arrived in an unencrypted reply, and see if the phone then connected to them."
        case .codeDownload: return "Look for downloaded code, and for the earlier reply that gave its address."
        case .codeLoaded: return "Read which files the running app has loaded as code, restart it and read again, and match them to what was downloaded."
        case .bridge: return "Open a harmless page in the app that lists which of its functions a page can see, without calling any."
        case .trace: return "Watch the app's risky calls while it runs, and see whether the flagged code makes them and whether outside data gets there."
        case .privateData: return "Look for the test phone's own identifiers and location, or made-up contacts, calls and messages, in the app's traffic and log."
        case .contacted: return "See whether the phone connected to the address in the finding."
        case .testDocument: return "Open a harmless document in the app, and see if script in it runs."
        case .intentRedirect: return "Hand the app's screen an intent that points at the probe app, and see if it opens it."
        case .weakTLS: return "Repeat with a certificate the phone doesn't trust, and see if the app still connects."
        case .exportedComponent: return "Call the component from a separate, unprivileged probe app, and record what comes back."
        case .deepLink: return "Open the link with harmless markers in its parameters, and see where they end up."
        case .storage: return "Use the app, then look for marker data in its files on a rooted phone."
        case .logs: return "Use the app with marker data while recording the system log."
        case .hardcodedSecret: return "Confirm the value is in the installed app's files. It's never sent anywhere."
        case .weakCrypto: return "Watch the app's crypto calls while it runs, and record the algorithm and where the key comes from."
        case .debuggable, .backup: return "Read the setting from the installed app and confirm the phone honors it."
        }
    }
    /// nil if the box can do it today, otherwise what it still needs.
    public func missing(_ box: BoxFeatures) -> String? {
        switch self {
        case .cleartext, .notPinned: return nil
        case .exportedComponent, .deepLink, .debuggable, .backup: return box.probe ? nil : "the newer lab software"
        case .appFact, .hardcodedSecret: return box.facts ? nil : "the newer lab software"
        case .intentRedirect: return box.redirect ? nil : "the newer lab software"
        case .rawSocket, .httpAddress, .codeDownload, .codeLoaded: return box.handoffs ? nil : "the newer lab software"
        case .bridge, .testDocument: return box.alter ? nil : "the newer lab software"
        case .weakTLS, .storage, .logs, .weakCrypto, .trace, .privateData: return box.trace ? nil : "the newer lab software"
        case .contacted: return box.guarded ? nil : "the newer lab software"
        }
    }

    /// Only weaknesses that mean one thing. 311, 276 and 927 don't: they also cover unencrypted files,
    /// intents that leave the app, and file permissions, which these checks say nothing about.
    static let byCWE: [Int: Check] = [319: .cleartext, 295: .weakTLS, 297: .weakTLS, 296: .weakTLS,
        926: .exportedComponent, 925: .exportedComponent, 939: .deepLink, 489: .debuggable, 530: .backup,
        312: .storage, 921: .storage, 532: .logs, 798: .hardcodedSecret, 321: .hardcodedSecret, 259: .hardcodedSecret,
        327: .weakCrypto, 326: .weakCrypto, 328: .weakCrypto, 330: .weakCrypto, 338: .weakCrypto, 329: .weakCrypto]
    static let byWords: [([String], Check)] = [
        (["pinning", "pinned"], .notPinned),
        (["cleartext", "clear text", "plain http", "insecure http", "unencrypted traffic", "unencrypted communication"], .cleartext),
        (["trustmanager", "trust manager", "hostname verif", "hostnameverifier", "certificate validation", "accepts all cert", "sslerrorhandler"], .weakTLS),
        (["is exported", "are exported", "exported activit", "exported service", "exported receiver", "exported broadcast", "exported provider",
          "exported content provider", "exported component", "exported=true", "exported=\"true\"", "is not protected", "exposed component"], .exportedComponent),
        (["intent redirect", "redirects incoming intent"], .intentRedirect),
        (["deep link", "deeplink", "url scheme", "app link", "universal link"], .deepLink),
        (["debuggable"], .debuggable), (["allowbackup", "backup"], .backup),
        (["logcat", "logged", "logging", "nslog"], .logs),
        (["cryptographic iv", "initialization vector"], .weakCrypto),
        (["hardcoded", "hard-coded", "hard coded", "api key", "secret"], .hardcodedSecret),
        (["md5", "sha-1", "sha1", "ecb", "weak crypto", "weak cipher", "insecure random", " des "], .weakCrypto),
        (["external storage", "sharedpreferences", "shared preferences", "unencrypted database", "sqlite", "world-readable", "world readable", "world-writable", "insecure storage", "nsuserdefaults"], .storage),
    ]
    /// Everyday words that say something in a title and nothing in a paragraph.
    static let titleOnly: Set<String> = ["pinned", "backup", "logged", "logging", "secret", "api key", "sqlite", " des ", "is not protected"]
    /// Keeping a phone in one app is also called pinning.
    static func aboutPinning(_ t: String) -> Bool { (t.contains("pinning") || t.contains("pinned")) && !["task", "screen", "app pin"].contains { t.contains($0) } }
    /// Pinning is checked first because scanners file it under the same CWE as broken validation.
    public static func match(title: String, detail: String, cwes: [Int]) -> Check? {
        let t = " " + title.lowercased() + " "
        if aboutPinning(t) { return .notPinned }
        if t.contains("pinning") { return nil }
        if t.contains("intent redirect") || t.contains("redirects incoming intent") { return .intentRedirect }
        if Fact.match(title: title) != nil { return .appFact }
        if Watched.onScreen(t) != nil { return .trace }
        // Debugging of web pages is a different switch from a debuggable app
        if t.contains("webview") && t.contains("debug") { return nil }
        if t.contains("cryptographic iv") || t.contains("initialization vector") { return .weakCrypto }
        if let c = cwes.compactMap({ byCWE[$0] }).first { return c }
        if t.contains("export"), ["activit", "service", "receiver", "provider", "component"].contains(where: { t.contains($0) }) { return .exportedComponent }
        if let hit = byWords.first(where: { $0.0.contains { t.contains($0) } }) { return hit.1 }
        let d = " " + detail.lowercased() + " "
        return byWords.first { $0.0.contains { !titleOnly.contains($0) && d.contains($0) } }?.1
    }
}

