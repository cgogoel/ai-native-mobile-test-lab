import Foundation

/// What the connected box can do, read from lab-mcp itself, so the app works with older boxes.
public struct BoxFeatures: Equatable, Sendable {
    public var probe = false, recording = false, settings = false, uninstall = false, facts = false, redirect = false, handoffs = false
    /// Can change replies on their way to the phone, and hand the app crafted files.
    public var alter = false
    /// Can watch the app run, look for private data, and use an untrusted certificate.
    public var trace = false
    /// Stops dangerous calls while an app is watched, and can plant made-up personal data.
    public var guarded = false
    /// Lets connections that refuse the lab's certificate through unread, so the app keeps working.
    public var passing = false
    /// Notes screens, sign-in with a finger, and which pages get an app's functions, while it watches.
    public var screens = false
    /// Can watch an iPhone app that's signed for development.
    public var watchesPhone = false
    /// Can build a probe that holds one permission.
    public var permits = false
    /// Stops requests that would change something on a server.
    public var shield = false
    /// Reads a receiver's code before sending it anything.
    public var receivers = false
    /// Can read an app file that isn't installed.
    public var appFiles = false
    public init(probe: Bool = false, recording: Bool = false, settings: Bool = false, uninstall: Bool = false, facts: Bool = false, redirect: Bool = false, handoffs: Bool = false, alter: Bool = false, trace: Bool = false, guarded: Bool = false) {
        self.guarded = guarded; self.alter = alter; self.trace = trace; self.handoffs = handoffs; self.facts = facts; self.redirect = redirect
        self.probe = probe; self.recording = recording; self.settings = settings; self.uninstall = uninstall
    }
    public init(_ tools: [Tool]) {
        probe = tools.contains { $0.name == "probe_app" }
        settings = tools.contains { $0.name == "check_phone" }
        uninstall = tools.contains { $0.name == "uninstall_app" }
        facts = tools.contains { $0.name == "app_facts" }
        redirect = tools.contains { $0.name == "probe_redirect" }
        guarded = tools.contains { $0.name == "plant_entries" }
        screens = tools.first { $0.name == "start_trace" }?.description.contains("biometric") ?? false
        watchesPhone = tools.first { $0.name == "start_trace" }?.description.contains("iPhone app signed") ?? false
        permits = tools.contains { $0.name == "probe_permission" }
        shield = tools.first { $0.name == "start_capture" }?.schema["properties"]?["protect_servers"] != nil
        receivers = tools.first { $0.name == "probe_app" }?.schema["properties"]?["careful"] != nil
        passing = tools.contains { $0.name == "pass_through" }
        appFiles = tools.contains { $0.name == "app_file_overview" }
        trace = tools.contains { $0.name == "start_trace" }
        alter = tools.contains { $0.name == "alter_replies" }
        handoffs = tools.contains { $0.name == "loaded_code" }
        recording = tools.first { $0.name == "start_capture" }?.schema["properties"]?["record_screen"] != nil
    }
}

/// The first try for each finding. A model can follow up with other parameters.
public struct ProbeCall: Hashable, Sendable {
    public var op: String, component = "", uri = ""
    /// Try it without the permission that guards it, and then holding that.
    public var permitted = false
    /// For a redirect: the extras the code reads, and what each holds.
    public var keys: [String: String] = [:]
    public var tool: String { permitted ? "probe_permission" : op == "redirect" ? "probe_redirect" : "probe_app" }
    public func arguments(phone: String, app: String) -> [String: JSONValue] {
        var a: [String: JSONValue] = ["phone_name": .string(phone), "app_id": .string(app)]
        if op == "redirect" { a["keys"] = .object(keys.mapValues { .string($0) }) } else if !permitted { a["op"] = .string(op) }
        if !component.isEmpty { a["component"] = .string(component) }
        if !uri.isEmpty { a["uri"] = .string(uri) }
        if op == "broadcast", !permitted { a["careful"] = .bool(true) }   // the box reads the receiver's code first, and may decide against it
        return a
    }
}

public enum Probes {
    public static let limit = 24
    struct Component: Equatable { var kind = "", name = "", authority = "", permission: String?, exposed = false, off = false }

    static func components(_ info: JSONValue) -> [Component] {
        (info["exposed"]?.array ?? []).compactMap { c in
            c["name"]?.string.map { Component(kind: c["kind"]?.string ?? "", name: $0, authority: c["authority"]?.string ?? "", permission: c["permission"]?.string, exposed: true) }
        } + (info["not_exposed"]?.array ?? []).compactMap { $0.string.map { Component(name: $0) } }
            + (info["exposed_when_on"]?.array ?? []).compactMap { $0.string.map { Component(name: $0, off: true) } }
    }
    static func text(_ f: Finding) -> String { ([f.title, f.detail] + f.locations).joined(separator: "\n") }

    /// "src/com/x/Pay.java:12" -> "src.com.x.Pay"
    static func classes(_ f: Finding) -> [String] {
        f.locations.compactMap { l in
            // com.x.Shop.pay(SourceFile:3), as some scanners write it
            if !l.contains("/") {
                guard let p = l.firstIndex(of: "("), let dot = l[..<p].lastIndex(of: "."), l[..<dot].contains(".") else { return nil }
                return String(l[..<dot])
            }
            var p = l.split(separator: ":").first.map(String.init) ?? l
            if let dot = p.lastIndex(of: "."), let slash = p.lastIndex(of: "/"), dot > slash { p = String(p[..<dot]) }
            return p.replacingOccurrences(of: "/", with: ".")
        }
    }
    /// Is the finding itself that something is open to other apps? Then reaching it proves it. For any
    /// other kind of flaw, reaching the component only shows the way in.
    static func claimsExposure(_ f: Finding) -> Bool {
        let t = f.title.lowercased()
        return f.cwes.contains { $0 == 926 || $0 == 925 } || ["export", "expose", "is not protected", "unprotected"].contains { t.contains($0) }
            || ["is exported", "are exported", "exported=true", "exported=\"true\""].contains { f.detail.lowercased().contains($0) }
    }
    /// Looks like code in a screen, service, receiver or provider, judged by its name alone.
    static func looksReachable(_ f: Finding) -> Bool {
        claimsExposure(f) || classes(f).contains { c in ["Activity", "Service", "Receiver", "Provider"].contains { c.hasSuffix($0) } }
    }
    private static let plainURL = try! NSRegularExpression(pattern: "\\bhttp://([A-Za-z0-9.-]+)(/[^\\s\"'<>?#)\\\\]*)?", options: .caseInsensitive)
    /// http addresses in the finding, as host/path.
    static func plainAddresses(_ f: Finding) -> [String] {
        let t = text(f) + "\n" + (f.code ?? "")
        return plainURL.matches(in: t, range: NSRange(t.startIndex..., in: t)).compactMap { m in
            guard let h = Range(m.range(at: 1), in: t) else { return nil }
            return t[h].lowercased() + (Range(m.range(at: 2), in: t).map { String(t[$0]) } ?? "/")
        }
    }

    static func aboutReceiver(_ f: Finding) -> Bool { let t = text(f).lowercased() + (f.code ?? "").lowercased(); return t.contains("receiver") || t.contains("broadcast") }
    /// Components the finding names, in full or by a distinctive last part.
    static func named(_ f: Finding, _ all: [Component]) -> [Component] {
        let t = text(f), files = classes(f)
        let inFile = all.filter { c in files.contains { $0 == c.name || $0.hasSuffix("." + c.name) } }
        if !inFile.isEmpty { return inFile }
        let full = all.filter { !t.ranges(ofWord: $0.name).isEmpty || (!$0.authority.isEmpty && !t.ranges(ofWord: $0.authority).isEmpty) }
        if !full.isEmpty { return full }
        // A finding about the manifest often names the component only in the lines it shows
        if let n = Facts.entry(f)?.name, !n.isEmpty {
            let hit = all.filter { $0.name == n || (n.hasPrefix(".") && $0.name.hasSuffix(n)) }
            if !hit.isEmpty { return hit }
        }
        return all.filter { c in
            let last = String(c.name.split(separator: ".").last ?? "")
            return last.count >= 6 && !t.ranges(ofWord: last).isEmpty
        }
    }
    static func links(_ f: Finding, content: Bool) -> [String] {
        guard let re = try? NSRegularExpression(pattern: "\\b[A-Za-z][A-Za-z0-9+.-]{1,40}://[^\\s\"'<>`)\\]]+") else { return [] }
        let t = text(f)
        return re.matches(in: t, range: NSRange(t.startIndex..., in: t)).compactMap { Range($0.range, in: t).map { String(t[$0]).trimmingCharacters(in: CharacterSet(charactersIn: ".,;")) } }
            .filter { u in
                let s = u.prefix { $0 != ":" }.lowercased()
                return content ? s == "content" : !["http", "https", "content", "file", "javascript", "intent", "data"].contains(s)
            }
    }

    /// Links to open: the ones the finding names, or one the code builds, with a harmless marker as the rest.
    static func deepLinks(_ f: Finding) -> [String] {
        let named = links(f, content: false)
        return named.isEmpty ? ownLink(f).map { [$0 + "LABTEST1"] } ?? [] : named
    }

    private static let extra = try! NSRegularExpression(pattern: "\\b(getParcelableExtra|getParcelable|getStringExtra|getString|get)\\(\\s*\"([^\"]{1,200})\"")
    /// The start of a link the code writes itself, when outside text only fills in the rest: Uri.parse("shop://page/" + x)
    static func ownLink(_ f: Finding) -> String? {
        let t = ([f.code ?? "", f.context ?? ""] + f.flow).joined(separator: "\n")
        guard let re = try? NSRegularExpression(pattern: "\"([A-Za-z][A-Za-z0-9+.-]{1,40}://[^\"\\s]*)\"\\s*\\+"), let m = re.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) else { return nil }
        return Range(m.range(at: 1), in: t).map { String(t[$0]) }
    }
    /// The extras the flagged code reads, and what it most likely does with each.
    static func redirectKeys(_ f: Finding) -> [String: String] {
        let t = ([f.code ?? "", f.context ?? ""] + f.flow).joined(separator: "\n"), parses = t.contains("parseUri") || t.contains("Intent.getIntent(")
        var out: [String: String] = [:]
        let link = ownLink(f) != nil
        for m in extra.matches(in: t, range: NSRange(t.startIndex..., in: t)) where out.count < 12 {
            guard let how = Range(m.range(at: 1), in: t).map({ t[$0] }), let key = Range(m.range(at: 2), in: t).map({ String(t[$0]) }), out[key] == nil else { continue }
            let k = key.lowercased()
            if !how.contains("String") { out[key] = "intent" }
            else if link { out[key] = "text" }
            else if parses { out[key] = "intent_text" }
            else if k.contains("package") || k.contains("pkg") { out[key] = "package" }
            else if k.contains("component") { out[key] = "component" }
            else if k.contains("action") { out[key] = "action" }
            else if k.contains("class") || k.contains("cls") || k.contains("activity") || k.contains("target") { out[key] = "class" }
            else { out[key] = "intent_text" }
        }
        return out
    }
    /// Names many apps use, for when the finding doesn't show the code.
    static let usualKeys = Dictionary(uniqueKeysWithValues: ["intent", "extra_intent", "target_intent", "next_intent", "forward_intent", "redirect", "android.intent.extra.INTENT"].map { ($0, "intent") })

    /// What `plan` may use.
    public struct Means: Equatable, Sendable {
        /// The app is watched with its dangerous calls stopped, and the person allowed crafted input.
        public var receivers = false
        /// The box can build a probe that holds the permission in front of a component.
        public var permits = false
        public init(receivers: Bool = false, permits: Bool = false) { self.receivers = receivers; self.permits = permits }
    }
    /// A permission an app can get, that another app defined. Android's own aren't tried, and one for the same developer only can't be had.
    static func canHold(_ c: Component, _ info: JSONValue) -> Bool {
        guard let p = c.permission, !["android.", "androidx.", "com.android.", "com.google.android."].contains(where: { p.hasPrefix($0) }) else { return false }
        return ["normal", "dangerous", "unknown"].contains(info["permission_levels"]?[p]?.string ?? "")
    }
    /// The ordinary way to try a component.
    private static func tries(_ c: Component, _ f: Finding, _ info: JSONValue, _ means: Means) -> [ProbeCall] {
        var out: [ProbeCall]
        switch c.kind {
        case "activity", "service": out = [ProbeCall(op: c.kind, component: c.name)]
        case "provider":
            let names = c.authority.split(separator: ";").map(String.init)
            let given = links(f, content: true).filter { u in names.contains { u.hasPrefix("content://\($0)/") || u == "content://\($0)" } }
            out = given.isEmpty ? names.prefix(1).map { ProbeCall(op: "query", uri: "content://\($0)") } : given.prefix(3).map { ProbeCall(op: "query", uri: $0) }
        case "receiver" where means.receivers: out = [ProbeCall(op: "broadcast", component: c.name)]
        default: return []   // sending to a receiver can change the app's data
        }
        if means.permits, canHold(c, info) { for i in out.indices { out[i].permitted = true } }
        return out
    }
    static func plan(_ f: Finding, info: JSONValue, means: Means = Means()) -> [ProbeCall] {
        switch f.check {
        case .intentRedirect:
            let keys = redirectKeys(f)
            return named(f, components(info)).filter { $0.exposed && $0.kind == "activity" }.prefix(3)
                .map { ProbeCall(op: "redirect", component: $0.name, keys: keys.isEmpty ? usualKeys : keys) }
        case .deepLink: return deepLinks(f).prefix(3).map { ProbeCall(op: "deeplink", uri: $0) }
        case .exportedComponent: return named(f, components(info)).filter(\.exposed).flatMap { tries($0, f, info, means) }
        // A finding about the permission itself is only worth a try when it can be held
        case .appFact where f.fact == .guardPermission && means.permits:
            return named(f, components(info)).filter { $0.exposed && canHold($0, info) }.prefix(3).flatMap { tries($0, f, info, means) }
        default: return []
        }
    }
    /// Did this try show what it could? If not, it's worth another once the app has been used: many apps
    /// do nothing until their welcome screens are done, and only then switch some components on.
    static func settled(_ c: ProbeCall, _ r: JSONValue) -> Bool {
        let s = r["status"]?.string
        return c.op == "redirect" ? s == "redirected" : ["reached", "denied", "not_sent", "not_possible", "no_permission_needed"].contains(s)
    }
    static func again(_ findings: [Finding], info: JSONValue, tries: [(call: ProbeCall, result: JSONValue)], means: Means = Means()) -> [ProbeCall] {
        plan(findings, info: info, means: means).calls.filter { c in !tries.contains { $0.call == c && settled(c, $0.result) } }
    }
    public static func plan(_ findings: [Finding], info: JSONValue, means: Means = Means()) -> (calls: [ProbeCall], all: Int) {
        var out: [ProbeCall] = [], seen: Set<ProbeCall> = []
        for c in findings.flatMap({ plan($0, info: info, means: means) }) where seen.insert(c).inserted { out.append(c) }
        return (Array(out.prefix(limit)), out.count)
    }

    /// What the model is asked to follow up: what's known about each finding's way in, and what the
    /// first tries gave. Findings nothing more can be tried on are only counted.
    static func followUp(_ findings: [Finding], info: JSONValue, tries: [(call: ProbeCall, result: JSONValue)]) -> String {
        let all = components(info), known = !all.isEmpty
        var open: [String] = [], closed: [String] = [], none = 0, count: [String: Int] = [:]
        func add(_ s: String) { count[s, default: 0] += 1; if count[s] == 1 { open.append(s) } }
        for f in findings {
            let code = f.code.map { " Code: " + $0.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(200) } ?? ""
            if f.check == .deepLink { add("\(f.title): \(f.detail.prefix(300)) \(deepLinks(f).prefix(3).joined(separator: " "))\(code)"); continue }
            let hits = named(f, all), reach = hits.filter(\.exposed)
            if !reach.isEmpty {
                let first = tries.filter { t in reach.contains { $0.name == t.call.component || (!t.call.uri.isEmpty && !$0.authority.isEmpty && t.call.uri.contains($0.authority)) } }
                    .map { "\($0.call.op) \($0.result["status"]?.string ?? "failed")" + ($0.result["error"]?.string.map { " (\($0.prefix(120)))" } ?? "") }
                add("\(f.title), in \(reach.map { "\($0.kind) \($0.name)" }.joined(separator: ", ")), which other apps can reach. First try: \(first.isEmpty ? "none" : first.joined(separator: ", ")).\(code)")
            } else if !hits.isEmpty { for h in hits where !closed.contains(h.name) { closed.append(h.name) } }
            else if known { none += 1 }
            else { add("\(f.title): \(f.detail.prefix(300)) [\(f.locations.prefix(2).joined(separator: ", "))]\(code)") }
        }
        var out = open.prefix(30).map { "- \($0)" + (count[$0]! > 1 ? " (\(count[$0]!) findings)" : "") }
        if open.count > 30 { out.append("- And \(open.count - 30) more, left out here.") }
        if out.isEmpty { out.append("- None of the findings has a way in for another app that can be tried.") }
        if !closed.isEmpty { out.append("Android refuses other apps these, so don't probe them: \(closed.prefix(40).joined(separator: ", ")).") }
        if none > 0 { out.append("\(none) other findings are in code no other app can call directly. Skip them.") }
        return out.joined(separator: "\n")
    }

    // MARK: Outcomes

    static func judge(_ f: Finding, _ a: JSONValue) -> Outcome {
        func out(_ v: Verdict, _ why: String, _ files: [String] = []) -> Outcome { Outcome(finding: f, verdict: v, reason: why, evidence: files) }
        guard let info = a["app_info"] else { return out(.inconclusive, "The probe app couldn't read the installed app. See the session for why.") }
        let version = info["version"]?.string.map { " (version \($0))" } ?? ""
        let tries = a["probes"]?.array ?? []
        func files(_ p: JSONValue) -> [String] { [p["file"]?.string, p["screenshot"]?.string].compactMap { $0 } }

        switch f.check {
        case .debuggable:
            guard let on = info["debuggable"]?.bool else { break }
            return on ? out(.validated, "The installed app\(version) is debuggable, as Android reports it.", ["probe/01-info.json"])
                : out(.notReproduced, "The installed app\(version) isn't debuggable.", ["probe/01-info.json"])
        case .backup:
            guard let on = info["allow_backup"]?.bool else { break }
            if !on { return out(.notReproduced, "The installed app\(version) doesn't allow backup.", ["probe/01-info.json"]) }
            let modern = (info["target_sdk"]?.int ?? 0) >= 31 && info["debuggable"]?.bool != true
            return out(.validated, "The installed app\(version) allows backup." + (modern ? " It targets Android 12 or later, so adb backup leaves its data out on those versions. Cloud and device-to-device backup still apply." : ""), ["probe/01-info.json"])
        case .deepLink:
            let urls = deepLinks(f)
            let mine = tries.filter { $0["request"]?["op"]?.string == "deeplink" && (urls.isEmpty || urls.contains($0["request"]?["uri"]?.string ?? "")) }
            if let p = mine.first(where: { $0["status"]?.string == "reached" }) {
                // On an attack path that's the way in. For a finding of its own it says little.
                return out(f.source == AttackMap.source ? .partial : .inconclusive, "Another app can open \(p["request"]?["uri"]?.string ?? "the link") in this one. Whether it handles the link safely needs a person to look at the screenshot.", mine.flatMap(files))
            }
            if urls.isEmpty, mine.isEmpty { return out(.inconclusive, "The finding gives no link to open. Name one in the prompt.") }
            return out(.inconclusive, "The app didn't open the link.", mine.flatMap(files))
        case .exportedComponent, .intentRedirect:
            let all = components(info), hits = named(f, all)
            if hits.isEmpty {
                if !claimsExposure(f) {
                    return out(.inconclusive, "The flagged code isn't itself a screen, service, receiver or provider of the installed app\(version), so another app has nothing to call directly. Finding out whether outside data gets there means tracing the code.", ["probe/01-info.json"])
                }
                let open = all.filter { $0.exposed && $0.permission == nil }.count
                return out(.inconclusive, "The finding doesn't name a component that's in the installed app\(version). The app exposes \(open) without a permission.", ["probe/01-info.json"])
            }
            let exposed = hits.filter(\.exposed)
            if exposed.isEmpty, let c = hits.first(where: \.off) {
                return out(.inconclusive, "\(c.name) is open to other apps, but the app had it switched off, so there was nothing to try. The app can switch it on, for example after signing in.", ["probe/01-info.json"])
            }
            if exposed.isEmpty {
                return out(.notReproduced, "Other apps can't reach \(list(hits)) in the installed app\(version)."
                    + (claimsExposure(f) ? "" : " That closes the direct way in. The app's own screens could still pass outside data to it."), ["probe/01-info.json"])
            }
            let mine = tries.filter { p in
                let c = p["request"]?["component"]?.string, u = p["request"]?["uri"]?.string ?? ""
                return exposed.contains { h in h.name == c || h.authority.split(separator: ";").contains { u == "content://\($0)" || u.hasPrefix("content://\($0)/") } }
            }
            if f.check == .intentRedirect {
                let mine = mine.filter { $0["request"]?["op"]?.string == "redirect" }
                if let p = mine.first(where: { $0["status"]?.string == "redirected" }) {
                    return out(.validated, "An app with no permissions handed \(p["request"]?["component"]?.string ?? "the screen") an intent of its own choice, and the app opened it. What else can be opened this way, such as the app's private screens, wasn't tried.", files(p))
                }
                if let own = ownLink(f), !mine.isEmpty {
                    let limit = "The code only adds outside text to a link that starts with \(own). So another app could choose which of this app's pages opens, but not send it anywhere else."
                    let opened = mine.first { ($0["then_started"]?.array ?? []).contains { s in (s["dat"]?.string).map { own.hasPrefix($0.replacingOccurrences(of: "...", with: "")) || $0.hasPrefix(own) } ?? false } }
                    if let opened { return out(.partial, "Outside text reached the link: \(list(exposed)) went on to open one starting with \(own). " + limit, files(opened)) }
                    return out(.inconclusive, limit + " \(list(exposed)) opened, but no such link followed in this run.", mine.flatMap(files))
                }
                if mine.isEmpty { return out(.inconclusive, "The installed app exposes \(list(exposed)), but no redirect was tried on it.", ["probe/01-info.json"]) }
                if mine.allSatisfy({ $0["status"]?.string == "denied" }) { return out(.notReproduced, "Android refused the probe app access to \(list(exposed)).", mine.flatMap(files)) }
                let guessed = redirectKeys(f).isEmpty ? " The finding doesn't show which extra the code reads, so common names were tried." : ""
                let newer = (mine.first?["android_sdk"]?.int ?? 0) >= 36 ? " Android 16 blocks many redirects by itself, so an older phone may show more." : ""
                return out(.inconclusive, "\(list(exposed)) opened, but didn't pass on the intent it was given. It may need a signed-in account or another extra." + guessed + newer, mine.flatMap(files))
            }
            if let o = withPermission(f, a, exposed) { return o }
            let reached = mine.filter { $0["status"]?.string == "reached" }
            if !reached.isEmpty {
                let what = reached.map { p -> String in
                    switch p["request"]?["op"]?.string {
                    case "query":
                        let cols = (p["columns"]?.array ?? []).compactMap(\.string)
                        return "read \(p["row_count"]?.int ?? 0) rows from \(p["request"]?["uri"]?.string ?? "")" + (cols.isEmpty ? "" : " (\(cols.prefix(8).joined(separator: ", ")))")
                    case "read": return "read \(p["bytes_read"]?.int ?? 0) bytes from \(p["request"]?["uri"]?.string ?? "")"
                    case "service": return "connected to \(p["request"]?["component"]?.string ?? "")"
                    case "broadcast": return "sent to \(p["request"]?["component"]?.string ?? "")"
                    default: return "opened \(p["request"]?["component"]?.string ?? "")"
                    }
                }
                if !claimsExposure(f) {
                    return out(.partial, "An app with no permissions \(what.prefix(3).joined(separator: "; ")). So the way in is open, but the flaw this finding describes wasn't shown.", reached.flatMap(files))
                }
                return out(.validated, "An app with no permissions \(what.prefix(3).joined(separator: "; ")). This shows it can be reached, not how much harm that does.", reached.flatMap(files))
            }
            if let c = exposed.first(where: { $0.permission != nil }), let l = info["permission_levels"]?[c.permission!]?.string, l == "normal" || l == "unknown" {
                return out(.partial, "The probe app was refused \(c.name), because it doesn't hold \(c.permission!). But " + (l == "normal" ? "Android gives that one to every app that asks for it." : "nothing on this phone defines that one, so the first app to define it gets to hold it."), mine.flatMap(files) + ["probe/01-info.json"])
            }
            if mine.contains(where: { $0["status"]?.string == "denied" }) { return out(.notReproduced, "Android refused the probe app access to \(list(exposed)).", mine.flatMap(files)) }
            if let p = mine.first(where: { $0["status"]?.string == "not_sent" }) {
                return out(.inconclusive, "The installed app exposes \(list(exposed)). Nothing was sent to it: \((p["why"]?.array ?? []).compactMap(\.string).prefix(3).joined(separator: "; ")). If that's fine for this app, ask for it in the prompt.", mine.flatMap(files))
            }
            if !mine.isEmpty { return out(.inconclusive, "The probe reached no result: \(mine.compactMap { $0["error"]?.string }.first ?? "unknown error")", mine.flatMap(files)) }
            if exposed.contains(where: { $0.kind == "receiver" }) {
                return out(.inconclusive, "The installed app exposes \(list(exposed)). Nothing was sent to it, because that can change the app's data. With \"Change replies and craft input\" on, a rooted phone tries the ones whose code is harmless. Or ask for it in the prompt.", ["probe/01-info.json"])
            }
            return out(.inconclusive, "The installed app exposes \(list(exposed)), but it wasn't tried in this run.", ["probe/01-info.json"])
        default: break
        }
        return out(.inconclusive, "The probe's answer didn't cover this.", ["probe/01-info.json"])
    }
    /// What a probe that held the permission in front of a component got. nil when that wasn't tried, or said nothing.
    static func withPermission(_ f: Finding, _ a: JSONValue, _ exposed: [Component]) -> Outcome? {
        let all = (a["permission_tries"]?.array ?? []).filter { p in
            let c = p["request"]?["component"]?.string, u = p["request"]?["uri"]?.string ?? ""
            return exposed.contains { h in h.name == c || h.authority.split(separator: ";").contains { u == "content://\($0)" || u.hasPrefix("content://\($0)/") } }
        }
        func pick(_ s: String) -> JSONValue? { all.first { $0["status"]?.string == s } }
        guard let t = pick("reached") ?? pick("denied"), let name = t["permission"]?["name"]?.string else { return nil }
        func out(_ v: Verdict, _ why: String) -> Outcome { Outcome(finding: f, verdict: v, reason: why, evidence: [t["file"]?.string, t["screenshot"]?.string].compactMap { $0 }) }
        let what = t["request"]?["component"]?.string ?? t["request"]?["uri"]?.string ?? "the component"
        guard t["status"]?.string == "reached" else { return out(.notReproduced, "The probe was refused \(what) without \(name), and also when it held it. So something besides the permission keeps other apps out.") }
        let start = "The probe was refused \(what) without \(name), and got in when it held it.", harm = " This shows it can be reached, not how much harm that does."
        let about = f.fact == .guardPermission || claimsExposure(f)
        switch t["permission"]?["level"]?.string {
        case "dangerous": return out(.partial, start + " An app can get that permission, but only if the person allows it." + (about ? harm : ""))
        case "unknown": return out(about ? .validated : .partial, start + " No app on this phone defined it, so the probe did, as any app could. That works as long as the app that should define it isn't installed." + (about ? harm : " The flaw this finding describes wasn't shown."))
        default: return out(about ? .validated : .partial, start + " Android gives that permission to every app that asks for it, so it keeps nobody out." + (about ? harm : " The flaw this finding describes wasn't shown."))
        }
    }
    private static func list(_ c: [Component]) -> String { c.prefix(3).map(\.name).joined(separator: ", ") + (c.count > 3 ? " and \(c.count - 3) more" : "") }
}

extension String {
    /// Matches that aren't part of a longer name.
    func ranges(ofWord w: String) -> [Range<String.Index>] {
        guard !w.isEmpty else { return [] }
        func part(_ c: Character) -> Bool { c.isLetter || c.isNumber || c == "_" || c == "$" }
        var out: [Range<String.Index>] = [], from = startIndex
        while let r = range(of: w, range: from..<endIndex) {
            let before = r.lowerBound > startIndex ? self[index(before: r.lowerBound)] : " ", after = r.upperBound < endIndex ? self[r.upperBound] : " "
            if !part(before), !part(after) { out.append(r) }
            from = r.upperBound
        }
        return out
    }
}
