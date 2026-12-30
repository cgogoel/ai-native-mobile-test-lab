import Foundation

/// What an installed app says about itself. Each is read from the app's own files on the phone.
public enum Fact: String, Codable, CaseIterable, Identifiable, Sendable {
    case cleartextAllowed, userCertificates, oldOS, unverifiedLinks, filePaths, coveredTouches, privateKey
    case missingPermission, unusedPermission, unknownPermission, guardPermission
    case taskHijacking, taskReparenting, protectedBroadcast, secretCodes
    case manifestEntry, manifestMissing, manifestRepeated, exportedEntry
    case fileSharing, debugBuild, randomAddresses, stackProtection, referenceCounting, dataProtection, privateFrameworks
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .cleartextAllowed: return "Plain HTTP allowed"
        case .userCertificates: return "Added certificates trusted"
        case .oldOS: return "Old OS versions supported"
        case .unverifiedLinks: return "Unverified links"
        case .filePaths: return "Folders open to file sharing"
        case .coveredTouches: return "Touches accepted while covered"
        case .privateKey: return "Private key in the app"
        case .missingPermission: return "Missing permission"
        case .unusedPermission: return "Unused permission"
        case .unknownPermission: return "Unknown permission"
        case .guardPermission: return "Weak permission on a component"
        case .taskHijacking: return "Task hijacking setting"
        case .taskReparenting: return "Task reparenting setting"
        case .protectedBroadcast: return "Protected broadcast declared"
        case .secretCodes: return "Secret dialer codes"
        case .manifestEntry: return "Manifest entry"
        case .manifestMissing: return "Missing manifest entry"
        case .manifestRepeated: return "Repeated manifest entry"
        case .exportedEntry: return "Component set to exported"
        case .fileSharing: return "File sharing on"
        case .dataProtection: return "Keychain and file protection"
        case .privateFrameworks: return "Private frameworks"
        case .debugBuild: return "Debug build"
        case .randomAddresses: return "Address randomization (ASLR)"
        case .stackProtection: return "Stack protection"
        case .referenceCounting: return "Reference counting (ARC)"
        }
    }
    public var method: String {
        switch self {
        case .missingPermission: return "Read the installed app's permissions, and look in the phone's log for calls refused without one."
        case .unusedPermission: return "Read the installed app's permissions, and Android's own record of which ones it used during the run."
        case .unknownPermission, .guardPermission: return "Read the permission's real protection level on the phone."
        case .unverifiedLinks: return "Read the app's links, and ask Android which of them it verified."
        case .filePaths: return "Read the folders in the installed app's file, and which provider uses it."
        case .coveredTouches: return "Read the screen's layout from the installed app."
        case .privateKey: return "Look for a whole key, not just its header, in the app's files. It's never used."
        case .randomAddresses, .stackProtection, .referenceCounting: return "Read how the program file was built. Needs the .ipa the app was installed from."
        default: return "Read it from the installed app's own files."
        }
    }
    /// nil if it means something on both.
    var onlyOn: String? {
        switch self {
        case .cleartextAllowed, .oldOS, .privateKey, .missingPermission, .unusedPermission: return nil
        case .fileSharing, .debugBuild, .randomAddresses, .stackProtection, .referenceCounting, .dataProtection, .privateFrameworks: return "iPhone"
        default: return "Android phone"
        }
    }
    var needsProbe: Bool { self == .unknownPermission || self == .guardPermission }

    private static let words: [([String], Fact)] = [
        (["tapjacking", "obscured touch", "filtertoucheswhenobscured"], .coveredTouches),
        (["task hijack", "strandhogg"], .taskHijacking), (["reparenting"], .taskReparenting),
        (["protected broadcast"], .protectedBroadcast), (["dialer code", "secret code", "android_secret_code"], .secretCodes),
        (["user-added cert", "user added cert", "user-installed cert", "user installed cert", "trusts user cert", "trust user cert"], .userCertificates),
        (["allows cleartext", "allow cleartext", "cleartext traffic is enabled", "clear text traffic is enabled", "usescleartexttraffic", "cleartexttrafficpermitted",
          "app transport security", "application transport security", "allows arbitrary loads", "nsallowsarbitraryloads"], .cleartextAllowed),
        (["minimum os version", "vulnerable minimum", "minimum sdk", "minsdk", "vulnerable android version", "unpatched android version", "vulnerable, unpatched"], .oldOS),
        (["link without verification", "unverified deep link", "unverified app link", "autoverify"], .unverifiedLinks),
        (["uifilesharingenabled"], .fileSharing), (["get-task-allow"], .debugBuild),
        (["aslr", "position independent", "position-independent"], .randomAddresses),
        (["stack smashing", "stack canar", "stack protection"], .stackProtection), (["arc disabled", "automatic reference counting"], .referenceCounting),
    ]
    /// Only for wording that can't mean anything else.
    static func match(title: String) -> Fact? {
        let t = " " + title.lowercased() + " "
        if let f = words.first(where: { $0.0.contains { t.contains($0) } })?.1 { return f }
        if t.contains("fileprovider") || t.contains("file provider"), ["director", "path", "folder"].contains(where: { t.contains($0) }) { return .filePaths }
        if t.contains("private key"), ["embed", "hard", "contain", "bundled"].contains(where: { t.contains($0) }) { return .privateKey }
        if t.contains("permission") {
            if t.contains("component"), ["normal", "unrecognized", "undefined", "weak"].contains(where: { t.contains($0) }) { return .guardPermission }
            if t.contains("unknown permission") { return .unknownPermission }
        }
        return nil
    }
}

/// Which places to look at for a set of findings, and what the answers mean.
public enum Facts {
    static func uses(_ f: Finding) -> Bool { f.check == .appFact || f.check == .hardcodedSecret }

    // MARK: What to ask

    private static func first(_ pattern: String, _ s: String, group: Int = 1) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern), let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return Range(m.range(at: group), in: s).map { String(s[$0]) }
    }
    static func file(_ f: Finding) -> String { f.locations.first { $0.contains("/") || $0.hasSuffix(".xml") }?.replacingOccurrences(of: ":[0-9]+$", with: "", options: .regularExpression) ?? "" }

    /// The text a "hard-coded" finding is about: the longest one in the code it points at.
    static func literal(_ f: Finding) -> String? {
        guard let c = f.code, !isObjectName(c) else { return nil }
        var out: [String] = []
        let quoted = ["\"((?:[^\"\\\\\\n]|\\\\.){6,500})\"", "'((?:[^'\\\\\\n]|\\\\.){6,500})'", ">([^<>\\n]{6,500})<"]
        // In a resource file the value is between the tags, and what's in quotes is its name
        for p in c.drop(while: \.isWhitespace).first == "<" ? quoted.reversed() : quoted {
            guard let re = try? NSRegularExpression(pattern: p) else { continue }
            out += re.matches(in: c, range: NSRange(c.startIndex..., in: c)).compactMap { Range($0.range(at: 1), in: c).map { String(c[$0]) } }
            if !out.isEmpty { break }
        }
        return out.map { $0.replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\n", with: "\n").replacingOccurrences(of: "\\/", with: "/").replacingOccurrences(of: "\\\\", with: "\\") }
            .max { $0.count < $1.count }
    }
    /// "java.security.SecureRandom@1d53773": how Java prints an object. The scanner saw it while the app
    /// ran, and no file holds it.
    static func isObjectName(_ code: String) -> Bool {
        code.trimmingCharacters(in: CharacterSet(charactersIn: "\" \n")).range(of: "^[A-Za-z_][\\w.$]*@[0-9a-f]{4,8}$", options: .regularExpression) != nil
    }
    /// new byte[] {0x32, -1, 7}
    static func bytes(_ f: Finding) -> [UInt8]? {
        guard let c = f.code, let list = first("byte\\s*\\[\\s*\\]\\s*(?:\\w+\\s*=\\s*)?\\{([^}]*)\\}", c) else { return nil }
        let parts = list.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "(byte)", with: "").trimmingCharacters(in: .whitespaces) }
        let out = parts.compactMap { p in (p.lowercased().hasPrefix("0x") ? Int(p.dropFirst(2), radix: 16) : Int(p)).flatMap { (-128...255).contains($0) ? UInt8(truncatingIfNeeded: $0) : nil } }
        return out.count == parts.count && out.count >= 6 ? out : nil
    }
    /// What Android stores for the soft keyboard setting, which files hold as one number.
    static func softInput(_ s: String) -> Int? {
        let v = ["stateUnspecified": 0, "stateUnchanged": 1, "stateHidden": 2, "stateAlwaysHidden": 3, "stateVisible": 4, "stateAlwaysVisible": 5,
                 "adjustUnspecified": 0, "adjustResize": 16, "adjustPan": 32, "adjustNothing": 48]
        let n = s.split(separator: "|").map { v[$0.trimmingCharacters(in: .whitespaces)] }
        return n.contains(nil) || n.isEmpty ? nil : n.reduce(0) { $0 | $1! }
    }
    /// The manifest element and attribute a finding is about.
    static func entry(_ f: Finding) -> (element: String, name: String, attribute: String)? {
        let c = f.code ?? "", d = f.detail
        guard let el = first("<([a-z][a-z0-9-]*)[\\s>/]", c) ?? first("`?<([a-z][a-z0-9-]*)>?`?", d) else { return nil }
        let open = c.range(of: ">").map { String(c[..<$0.lowerBound]) } ?? c   // its own attributes, not those of what's inside
        return (el, first("android:name=\"([^\"]+)\"", open) ?? "", first("\\b((?:android|tools|dist):[A-Za-z]+)", d) ?? "")
    }
    static func permission(_ f: Finding) -> String? {
        f.tags["Permission"]?.first ?? first("`([A-Za-z_][\\w]*(?:\\.[\\w]+)+)`", f.detail) ?? first("<uses-permission[^>]*android:name=\"([^\"]+)\"", f.code ?? "")
            ?? first("\\b([\\w.]+\\.permission\\.[A-Z_0-9]+)\\b", f.detail) ?? first("\\b(NS\\w+UsageDescription)\\b", f.detail + " " + (f.code ?? ""))
    }

    /// One place to look at. The id is made from its content, so the answer can be found again.
    static func look(_ f: Finding) -> [String: JSONValue]? {
        func q(_ kind: String, _ v: [String: String], id: String? = nil) -> [String: JSONValue] {
            var o = v.mapValues { JSONValue.string($0) }
            o["kind"] = .string(kind)
            o["id"] = .string(id ?? ([kind] + v.sorted { $0.key < $1.key }.map(\.value)).joined(separator: "|"))
            return o
        }
        if f.check == .hardcodedSecret {
            // The id is a fingerprint: the text itself isn't repeated in what's kept
            func mark(_ b: some Sequence<UInt8>) -> String { "text|" + String(b.reduce(UInt64(14695981039346656037)) { ($0 ^ UInt64($1)) &* 1099511628211 }, radix: 16) }
            if let b = bytes(f) {
                // Code keeps such a list either as bytes or, if it's readable, as text
                if b.allSatisfy({ (32..<127).contains($0) }) { return q("text", ["text": String(decoding: b, as: UTF8.self)], id: mark(b)) }
                return q("text", ["hex": b.map { String(format: "%02x", $0) }.joined()], id: mark(b))
            }
            return literal(f).map { t in q("text", ["text": t], id: mark(t.utf8)) }
        }
        guard f.check == .appFact, let fact = f.fact else { return nil }
        switch fact {
        case .privateKey: return q("private_key", [:])
        case .filePaths: return file(f).isEmpty ? nil : q("file_paths", ["file": file(f)])
        case .coveredTouches: return file(f).isEmpty ? nil : q("layout", ["file": file(f), "view": first("android:id=\"@\\+?id/([^\"]+)\"", f.code ?? "") ?? ""])
        case .manifestEntry, .manifestMissing, .manifestRepeated:
            return entry(f).map { q("manifest", ["element": $0.element, "name": $0.name, "attribute": fact == .manifestRepeated ? "" : $0.attribute]) }
        case .exportedEntry: return entry(f).map { q("manifest", ["element": $0.element, "name": $0.name, "attribute": "android:exported"]) }
        default: return nil
        }
    }
    /// In batches the box takes. Always at least one if any finding needs the app's facts.
    public static func looks(_ findings: [Finding]) -> [[JSONValue]] {
        let mine = findings.filter(uses)
        guard !mine.isEmpty else { return [] }
        var seen: Set<String> = [], batches: [[JSONValue]] = [[]], texts = 0
        for o in mine.compactMap(look) where seen.insert(o["id"]!.string!).inserted {
            let isText = o["kind"]?.string == "text"
            if batches[batches.count - 1].count >= 500 || (isText && texts >= 90) { batches.append([]); texts = 0 }
            batches[batches.count - 1].append(.object(o))
            if isText { texts += 1 }
        }
        return batches
    }
    /// For the session's log: the same, without the texts that may be secrets.
    static func shown(_ batch: [JSONValue]) -> String {
        JSONValue.array(batch.map { v in
            guard var o = v.object else { return v }
            if let t = o["text"]?.string { o["text"] = .string("(\(t.count) characters, not shown)") }
            if let t = o["hex"]?.string { o["hex"] = .string("(\(t.count / 2) bytes, not shown)") }
            return .object(o)
        }).line
    }

    // MARK: What the answers mean

    private static let versions = [19: "4.4", 21: "5", 22: "5.1", 23: "6", 24: "7", 25: "7.1", 26: "8", 27: "8.1", 28: "9", 29: "10", 30: "11", 31: "12", 32: "12L", 33: "13", 34: "14", 35: "15", 36: "16"]
    private static func names(_ v: JSONValue?, _ n: Int = 6) -> String {
        let a = (v?.array ?? []).compactMap(\.string)
        return a.prefix(n).joined(separator: ", ") + (a.count > n ? " and \(a.count - n) more" : "")
    }

    static func judge(_ f: Finding, _ a: JSONValue, android: Bool) -> Outcome {
        let proof = ["facts/01-facts.json"]
        func out(_ v: Verdict, _ why: String, _ files: [String]? = nil) -> Outcome { Outcome(finding: f, verdict: v, reason: why, evidence: files ?? proof) }
        func yes(_ s: String) -> Outcome { out(.validated, s) }
        func no(_ s: String) -> Outcome { out(.notReproduced, s) }
        func unsure(_ s: String) -> Outcome { out(.inconclusive, s) }

        if let only = f.fact?.onlyOn, f.check == .appFact, (only == "iPhone") == android {
            return out(.notTested, only == "iPhone" ? "This check needs an iPhone." : "This check needs an Android phone.", [])
        }
        if f.check == .appFact, f.fact == .guardPermission { return guardedBy(f, a) }   // asks the phone, not the app's files
        guard let x = a["app_facts"]?["facts"] else { return out(.inconclusive, "The installed app's files couldn't be read. See the session for why.", []) }
        let app = "The installed app" + (x["version"]?.string.flatMap { $0.isEmpty ? nil : " (version \($0))" } ?? "")
        let answer = look(f)?["id"]?.string.flatMap { a["app_facts"]?["answers"]?[$0] }.flatMap { $0 == .null ? nil : $0 }
        let noFile = x["app_file"]?.string

        if f.check == .hardcodedSecret {
            if let c = f.code, isObjectName(c) {
                return unsure("The report shows the name of a Java object from when the scanner ran the app (\(c.trimmingCharacters(in: CharacterSet(charactersIn: "\" \n")).split(separator: "@")[0])), not a value kept in the app."
                    + (c.contains("SecureRandom") ? " That object makes random numbers, so this may be a mistake in the report." : ""))
            }
            guard look(f) != nil else { return unsure("The finding doesn't show the value, so there's nothing to look for in the app.") }
            guard let answer else { return unsure(noFile ?? "The app's files weren't searched for this value.") }
            if answer["found"]?.bool == true {
                return out(.partial, "The value is in \(app.prefix(1).lowercased() + app.dropFirst()), in \(answer["file"]?.string ?? "its files"). Whether it's a working secret wasn't tried, because the lab never uses one.")
            }
            return no("\(app) doesn't hold this value as \(bytes(f) == nil ? "plain text" : "a plain list of bytes or text"). It could still be put together while the app runs.")
        }

        switch f.fact {
        case nil: return out(.notTested, "The finding doesn't say which of the app's settings it's about.", [])
        case .cleartextAllowed:
            let n = android ? x["network"] : x
            guard let on = n?["cleartext"]?.bool, n?["config_unreadable"]?.bool != true else { return unsure("\(app)'s network settings couldn't be read.") }
            if on { return yes("\(app) allows plain HTTP to any server. That it can doesn't mean it does: look at the plain HTTP in this run for that.") }
            let d = names(n?["cleartext_domains"])
            return d.isEmpty ? no("\(app) doesn't allow plain HTTP.") : yes("\(app) allows plain HTTP to \(d), and nowhere else.")
        case .userCertificates:
            guard let n = x["network"], let on = n["user_certificates"]?.bool, n["config_unreadable"]?.bool != true else { return unsure("\(app)'s network settings couldn't be read.") }
            if on { return yes("\(app) trusts certificates a person adds to the phone. That's also why the lab's proxy can read its traffic.") }
            let d = names(n["user_certificate_domains"])
            return d.isEmpty ? no("\(app) only trusts the certificates that come with Android.") : yes("\(app) trusts certificates a person adds to the phone, for \(d).")
        case .oldOS:
            if android {
                guard let low = x["min_sdk"]?.int, low > 0 else { return unsure("\(app) doesn't say which Android versions it supports.") }
                let limit = f.limit ?? 31, name = { (n: Int) in "Android \(versions[n] ?? "API \(n)")" }
                return low < limit ? yes("\(app) can be installed on \(name(low)) and later. The limit used here is \(name(limit)).") : no("\(app) needs \(name(low)) or later.")
            }
            guard let low = x["min_os"]?.string, let n = Int(low.split(separator: ".").first ?? "") else { return unsure("\(app) doesn't say which iOS versions it supports.") }
            guard let limit = f.limit else { return unsure("\(app) can be installed on iOS \(low) and later. The finding doesn't say which version is too old.") }
            return n < limit ? yes("\(app) can be installed on iOS \(low) and later. The limit used here is iOS \(limit).") : no("\(app) needs iOS \(low) or later.")
        case .unverifiedLinks:
            let links = x["links"], web = (links?["web"]?.array ?? []).compactMap(\.string), asks = Set((links?["asks_to_verify"]?.array ?? []).compactMap(\.string))
            let open = web.filter { !asks.contains($0) }
            if !open.isEmpty { return yes("\(app) opens links to \(open.prefix(5).joined(separator: ", ")) without asking Android to verify that it may. Another app can claim the same links.") }
            let state = links?["verified"]?.object ?? [:]
            let failed = web.filter { state[$0] != nil && !["verified", "approved", "always", "system_configured", "restored"].contains(state[$0]!.string ?? "") }
            if !failed.isEmpty { return out(.partial, "\(app) asks Android to verify \(failed.prefix(5).joined(separator: ", ")), but on this phone that hasn't worked. It needs the site's own file, and an internet connection when the app is installed.") }
            return no(web.isEmpty ? "\(app) opens no web links." : "\(app) asks Android to verify all its web links.")
        case .filePaths:
            guard let answer else { return unsure("The finding doesn't name the file.") }
            guard answer["found"]?.bool == true else { return no("\(app) has no such file.") }
            let users = answer["used_by"]?.array ?? [], wide = names(answer["whole_folders"])
            if users.isEmpty { return no("\(app) has the file, but no provider uses it, so nothing is shared through it.") }
            if wide.isEmpty { return no("\(app) shares only named folders in this file.") }
            let who = users.compactMap { $0["provider"]?.string }.joined(separator: ", ")
            if users.contains(where: { $0["exported"]?.bool == true }) { return yes("\(who) shares whole folders (\(wide)) and is open to other apps.") }
            return out(.partial, "The setting is there: \(who) can share anything in \(wide). Another app still only gets a file that this app hands it a link to, and that wasn't shown.")
        case .coveredTouches:
            guard let answer else { return unsure("The finding doesn't name the layout.") }
            guard answer["found"]?.bool == true else { return no("\(app) has no such layout.") }
            if answer["filters_touches"]?.bool == true { return no("\(app) ignores touches here while something covers it.") }
            return out(.partial, "\(app) doesn't ask Android to ignore touches here while something covers it. Android 12 and later block most of these touches anyway, and an overlay wasn't tried.")
        case .privateKey:
            guard let k = x["private_keys"] else { return unsure(noFile ?? "The app's files weren't searched for keys.") }
            if let keys = k["keys"]?.array, !keys.isEmpty {
                return yes("\(app) holds \(keys.prefix(4).map { "a \($0["kind"]?.string ?? "key") in \($0["file"]?.string ?? "")" }.joined(separator: ", ")). It wasn't used for anything, so what it opens isn't known.")
            }
            let h = names(k["only_header_in"])
            return no(h.isEmpty ? "\(app) holds no private key or key store that can be recognized." : "\(app) holds only the header text of a key, in \(h), with no key after it. Code that reads keys has to contain that text.")
        case .missingPermission:
            guard let p = permission(f) else { return unsure("The finding doesn't name the permission.") }
            if !android {
                guard p.hasPrefix("NS") else { return unsure("The finding doesn't name the Info.plist entry.") }
                return x["usage_texts"]?.array?.contains(.string(p)) == true ? no("\(app) has \(p).") : out(.partial, "\(app) has no \(p). Whether it ever reaches code that needs it wasn't shown.")
            }
            if x["requested_permissions"]?.array?.contains(.string(p)) == true { return no("\(app) does ask for \(p).") }
            if p == "android.permission.CHANGE_COMPONENT_ENABLED_STATE", let on = a["components_switched"]?["on"]?.array, let off = a["components_switched"]?["off"]?.array {
                return out(.notReproduced, "The app switched \(on.count + off.count) of its own components on or off during this run without \(p). Android only asks for it when an app changes another app's components.", ["probe/01-info.json"])
            }
            if a["device_log"]?["permissions_refused"]?[p] != nil || a["permission_use"]?["refused"]?[p] != nil {
                return out(.validated, "\(app) doesn't ask for \(p), and the phone's log shows a call refused without it during this run.", proof + ["app.log"])
            }
            return out(.partial, "\(app) doesn't ask for \(p), as the finding says. No refused call showed up in this run, so the code may not have been reached.")
        case .unusedPermission:
            guard let p = permission(f) else { return unsure("The finding doesn't name the permission.") }
            guard android else {
                return x["usage_texts"]?.array?.contains(.string(p)) == false ? no("\(app) has no \(p).") : unsure("\(app) asks for it. iOS keeps no record a computer can read, so whether it's ever used isn't known.")
            }
            if x["requested_permissions"]?.array?.contains(.string(p)) != true { return no("\(app) doesn't ask for \(p).") }
            if a["permission_use"]?["used"]?[p] != nil { return out(.notReproduced, "Android recorded \(p) being used by the app during this run.", ["permissions.json"]) }
            if let kept = a["permission_use"]?["recorded"]?.array, !kept.contains(.string(p)) {
                return out(.partial, "\(app) asks for \(p). Android keeps no record of when this one is used, so only the first half of the finding is shown.")
            }
            return out(.partial, "\(app) asks for \(p), and Android's own record shows no use of it in this run. A part of the app that wasn't opened may use it.", proof + ["permissions.json"])
        case .unknownPermission:
            guard let p = permission(f) else { return unsure("The finding doesn't name the permission.") }
            if x["requested_permissions"]?.array?.contains(.string(p)) != true { return no("\(app) doesn't ask for \(p).") }
            guard let l = a["app_info"]?["permission_levels"]?[p]?.string else { return unsure("\(app) asks for \(p), but the phone wasn't asked about it.") }
            return l == "unknown" ? yes("\(app) asks for \(p), and nothing on this phone defines it. Phones from another maker may.") : no("This phone knows \(p) (\(l)).")
        case .guardPermission: return guardedBy(f, a)
        case .taskHijacking:
            let t = x["target_sdk"]?.int ?? 0, s = names(x["single_task"], 3)
            if t >= 28 || s.isEmpty { return no(s.isEmpty ? "\(app) has no screen set to singleTask." : "\(app) targets \("Android \(versions[t] ?? "API \(t)")"), and the setting only matters below Android 9.") }
            return out(.partial, "\(app) targets Android \(versions[t] ?? "API \(t)") and sets singleTask on \(s), which is what the attack needs. The attack itself wasn't tried.")
        case .taskReparenting:
            let s = names(x["task_reparenting"], 3)
            return s.isEmpty ? no("\(app) doesn't use allowTaskReparenting.") : out(.partial, "\(app) sets allowTaskReparenting on \(s). An attack through it wasn't tried.")
        case .protectedBroadcast:
            let s = names(x["protected_broadcasts"])
            return s.isEmpty ? no("\(app) declares none.") : yes("\(app) declares \(s). Android ignores this unless the app is part of the system.")
        case .secretCodes:
            let s = names(x["secret_codes"], 10)
            return s.isEmpty ? no("\(app) answers no dialer codes.") : yes("\(app) answers the dialer codes \(s). They weren't dialed, so what they open isn't known.")
        case .manifestEntry, .manifestMissing, .manifestRepeated, .exportedEntry:
            guard let answer, let e = entry(f) else { return unsure("The finding doesn't show which part of the manifest it means.") }
            let what = "<\(e.element)>" + (e.name.isEmpty ? "" : " \(e.name)"), n = answer["count"]?.int ?? 0, have = answer["with_attribute"]?.int
            if n == 0 { return no("\(app)'s manifest has no \(what).") }
            switch f.fact {
            case .manifestRepeated: return n > 1 ? yes("\(app)'s manifest has \(what) \(n) times.") : no("\(app)'s manifest has \(what) only once.")
            case .manifestMissing:
                guard let have else { return unsure("The finding doesn't name what's missing.") }
                return have < n ? yes("\(app)'s \(what) has no \(e.attribute).") : no("\(app)'s \(what) does have \(e.attribute).")
            case .exportedEntry:
                return answer["value"]?.string?.lowercased() == "true" ? yes("\(what) is set to exported in the installed app's manifest.") : no("\(what) isn't set to exported in the installed app's manifest.")
            default:
                guard !e.attribute.isEmpty else { return yes("\(app)'s manifest has \(what).") }
                // When the finding is about the value, the same value has to be there
                if (have ?? 0) > 0, let said = first("=\\s*`([^`]+)`", f.detail), let got = answer["value"]?.string {
                    let same = said.lowercased() == got.lowercased() || (e.attribute == "android:windowSoftInputMode" && softInput(said).map(String.init) == got)
                    if same { return yes("\(app)'s \(what) sets \(e.attribute) to \(said), as the finding says. Android decides what it does with it.") }
                    if e.attribute == "android:windowSoftInputMode", softInput(said) != nil { return no("\(app)'s \(what) has \(e.attribute), but set to something else than \(said).") }
                    return out(.partial, "\(app)'s \(what) has \(e.attribute). Its value is stored in another form (\(got.prefix(60))), so it couldn't be compared with \(said.prefix(80)).")
                }
                return (have ?? 0) > 0 ? yes("\(app)'s \(what) has \(e.attribute), as the finding says. Android decides what it does with it.") : no("\(app)'s \(what) has no \(e.attribute).")
            }
        case .dataProtection:
            guard let p = x["protection"] else { return unsure(noFile ?? "\(app)'s program files couldn't be read.") }
            func list(_ k: String) -> [String] { (p[k]?.array ?? []).compactMap(\.string) }
            let r = (f.watch ?? f.title).lowercased()
            if r == "keychain:unused" || r.contains("not use keychain") || r.contains("not use the keychain") {
                return list("uses_keychain").isEmpty ? out(.partial, "\(app) never adds anything to the keychain. Whether it has secrets that belong there isn't shown.") : no("\(app) uses the keychain, in \(list("uses_keychain").prefix(3).joined(separator: ", ")).")
            }
            if r.contains("keychain") {
                if !list("keychain_always").isEmpty { return out(.partial, "\(app) can store keychain items that are readable while the iPhone is locked, in \(list("keychain_always").prefix(3).joined(separator: ", ")). Which items it does that for can't be read from a normal iPhone.") }
                return no("\(app) doesn't use the keychain setting that leaves items readable while the iPhone is locked.")
            }
            let level = x["default_file_protection"]?.string ?? ""
            if level == "NSFileProtectionNone" { return yes("\(app) turns off file protection for everything it stores.") }
            if !list("files_unprotected").isEmpty { return out(.partial, "\(app) can store files without protection, in \(list("files_unprotected").prefix(3).joined(separator: ", ")). Which files can't be read from a normal iPhone.") }
            return level == "NSFileProtectionComplete" ? no("\(app) protects its files whenever the iPhone is locked.") : out(.partial, "\(app) keeps the iPhone's normal file protection: its files are readable from the first unlock after a restart.")
        case .privateFrameworks:
            guard let p = x["protection"] else { return unsure(noFile ?? "\(app)'s program files couldn't be read.") }
            guard let list = p["private_frameworks"]?.array?.compactMap(\.string) else { return unsure("This needs the newer lab software on the box.") }
            return list.isEmpty ? no("Nothing in \(app) names one of Apple's private frameworks.") : yes("\(list.prefix(3).joined(separator: ", ")) names one of Apple's private frameworks. Whether it's used can't be seen on a normal iPhone.")
        case .fileSharing:
            guard let on = x["file_sharing"]?.bool else { return unsure("\(app)'s settings couldn't be read.") }
            return on ? yes("\(app) has file sharing on, so its Documents folder can be copied over a cable from an unlocked iPhone.") : no("\(app) has file sharing off.")
        case .debugBuild:
            guard let on = x["debuggable"]?.bool else { return unsure("The iPhone didn't give the app's entitlements.") }
            return on ? yes("\(app) is signed with get-task-allow, so a computer can attach a debugger. Builds signed for development always are, so check the one you ship.") : no("\(app) is signed without get-task-allow.")
        case .randomAddresses, .stackProtection, .referenceCounting:
            let key = [Fact.randomAddresses: "random_addresses", .stackProtection: "stack_protection", .referenceCounting: "reference_counting"][f.fact!]!
            guard let on = x["program"]?[key]?.bool else { return unsure(noFile ?? "The program file couldn't be read.") }
            let what = f.fact == .randomAddresses ? "address randomization" : f.fact == .stackProtection ? "stack protection" : "automatic reference counting"
            return on ? no("\(app)'s main program was built with \(what). Libraries inside the app weren't looked at.") : yes("\(app)'s main program shows no sign of \(what).")
        }
    }
    /// Can any app get past the permission in front of a component?
    private static func guardedBy(_ f: Finding, _ a: JSONValue) -> Outcome {
        func out(_ v: Verdict, _ why: String) -> Outcome { Outcome(finding: f, verdict: v, reason: why, evidence: ["probe/01-info.json"]) }
        guard let info = a["app_info"] else { return out(.inconclusive, "The probe app couldn't read the installed app.") }
        let hits = Probes.named(f, Probes.components(info))
        guard let c = hits.first(where: { $0.exposed }) else {
            return out(hits.isEmpty ? .inconclusive : .notReproduced, hits.isEmpty ? "The finding doesn't name a component of the installed app." : "Other apps can't reach \(hits[0].name) at all.")
        }
        if let o = Probes.withPermission(f, a, hits.filter(\.exposed)) { return o }
        guard let p = c.permission else { return out(.validated, "\(c.name) is open to other apps with no permission in front of it.") }
        switch info["permission_levels"]?[p]?.string {
        case "normal": return out(.validated, "\(c.name) is behind \(p), which Android gives to every app that asks for it.")
        case "unknown": return out(.validated, "\(c.name) is behind \(p), which nothing on this phone defines. The first app to define it gets to hold it.")
        case "dangerous": return out(.partial, "\(c.name) is behind \(p). An app can get it, but only if the person agrees.")
        case "signature": return out(.notReproduced, "\(c.name) is behind \(p), which only apps from the same developer or the system can hold.")
        default: return out(.inconclusive, "The phone wasn't asked how strong \(p) is.")
        }
    }
}

/// Your scanner's rules, and which check each one gets. It's a file you load, kept on this Mac only.
public struct RuleList: Codable, Equatable, Sendable {
    public struct Rule: Codable, Equatable, Sendable {
        public var rule: String
        /// Only for this tool's findings. Leave it out when the rule's name is enough.
        public var tool: String?
        /// A check's name, "none" when there's nothing to test, or a name this version doesn't know yet.
        public var check: String
        public var fact: String?
        /// For old OS versions: the oldest one that's fine (an API level, or an iOS version).
        public var limit: Int?
        /// With "trace": the calls to look for, such as "cipher:ecb".
        public var watch: String?
    }
    public var name: String
    public var rules: [Rule]

    public static func read(_ d: Data) throws -> RuleList {
        guard let r = try? JSONDecoder().decode(RuleList.self, from: d), !r.rules.isEmpty else { throw LabError("This isn't a rule list. See docs/rule-lists.md for what one looks like.") }
        return r
    }
    private var index: [String: [Rule]] { Dictionary(grouping: rules, by: \.rule) }

    /// Rules on the list replace whatever was matched from a finding's words.
    public func apply(to findings: [Finding]) -> [Finding] {
        let at = index
        return findings.map { f in
            guard let all = at[f.rule], let r = all.first(where: { $0.tool == f.source }) ?? all.first(where: { $0.tool == nil }) else { return f }
            var f = f
            f.check = Check(rawValue: r.check); f.fact = r.fact.flatMap(Fact.init(rawValue:)); f.limit = r.limit; f.watch = r.watch
            // A check that needs to know which fact, and doesn't recognize it, is from a newer list
            if f.check == .appFact, f.fact == nil { f.check = nil }
            f.ruled = f.check != nil ? .matched : r.check == "none" ? .nothing : .later
            return f
        }
    }
}
