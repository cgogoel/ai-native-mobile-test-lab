import Foundation

/// Reads scanner reports. Known formats are read exactly; for anything else it looks for a list
/// of issues and works out which columns hold the title, severity and so on.
public enum ScanImport {
    public static func parse(_ data: Data, fileName: String, rules: RuleList? = nil) throws -> [Finding] {
        let found: [Finding]
        if let j = JSONValue.parse(data) {
            if j["runs"]?.array != nil { found = sarif(j) }
            else if j["appsec"] != nil || j["code_analysis"] != nil || j["manifest_analysis"] != nil { found = mobSF(j) }
            else if let rows = issueList(j) { found = generic(rows, source: (fileName as NSString).deletingPathExtension) }
            else { throw LabError("\(fileName) has no list of issues this app can recognize.") }
        } else if let rows = csv(data) { found = generic(rows, source: (fileName as NSString).deletingPathExtension) }
        else { throw LabError("\(fileName) isn't JSON or CSV. Export the report as SARIF, JSON or CSV.") }
        guard !found.isEmpty else { throw LabError("\(fileName) has no findings in it.") }

        var seen: [String: Int] = [:], matched: [String: Check?] = [:]
        let named = found.map { f in
            var f = f
            seen[f.id, default: 0] += 1
            if let n = seen[f.id], n > 1 { f.id += "#\(n)" }
            // Occurrences of one issue type nearly always say the same, so match each text once
            let key = f.typeID + f.title + f.detail
            if let m = matched[key] { f.check = m } else { f.check = Check.match(title: f.title, detail: f.detail, cwes: f.cwes); matched[key] = .some(f.check) }
            if f.check == .appFact { f.fact = Fact.match(title: f.title) }
            return f
        }
        return (rules?.apply(to: named) ?? named).map { f in
            var f = f
            let words = f.title + " " + f.detail + " " + (f.code ?? "")
            f.hosts = hosts(in: words)
            // For plain HTTP, an https address beside it isn't what the finding is about
            if f.check == .cleartext { let p = hosts(in: words, plain: true); if !p.isEmpty { f.hosts = p } }
            f.tags["Tool"] = [f.source]; f.tags["Severity"] = [f.severity.title]
            f.tags["Issue type"] = [f.rule.isEmpty ? f.title : f.rule]
            if let slash = f.rule.firstIndex(of: "/"), slash != f.rule.startIndex { f.tags["Family"] = [String(f.rule[..<slash])] }
            if !f.cwes.isEmpty { f.tags["CWE"] = f.cwes.map { "CWE-\($0)" } }
            return f
        }.sorted { ($0.severity, $1.title) > ($1.severity, $0.title) }
    }

    private static let cwe = try! NSRegularExpression(pattern: "CWE[-_ :]*([0-9]{1,4})", options: .caseInsensitive)
    private static let plainHost = try! NSRegularExpression(pattern: "\\b(?:http|ws)://([A-Za-z0-9.-]+\\.[A-Za-z]{2,})")
    private static let host = try! NSRegularExpression(pattern: "(?:https?|wss?)://([A-Za-z0-9.-]+\\.[A-Za-z]{2,})")
    static func numbers(_ s: String) -> [Int] {
        guard s.range(of: "cwe", options: .caseInsensitive) != nil else { return [] }
        var out: [Int] = []
        for m in cwe.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
            if let n = Range(m.range(at: 1), in: s).flatMap({ Int(s[$0]) }), !out.contains(n) { out.append(n) }
        }
        return out
    }
    static func hosts(in s: String, plain: Bool = false) -> [String] {
        guard s.contains("://") else { return [] }
        var out: [String] = []
        for m in (plain ? plainHost : host).matches(in: s, range: NSRange(s.startIndex..., in: s)) {
            if let r = Range(m.range(at: 1), in: s) { let h = s[r].lowercased(); if !out.contains(h) { out.append(h) } }
        }
        return out
    }
    static func severity(_ v: JSONValue?) -> Finding.Severity? {
        if let n = v?.string.flatMap(Double.init) ?? v?.double { return n >= 7 ? .high : n >= 4 ? .medium : n > 0 ? .low : .info }
        guard let s = v?.string?.lowercased() else { return nil }
        for (words, sev) in [(["critical", "high", "severe", "error"], Finding.Severity.high), (["medium", "moderate", "warning"], .medium),
                             (["low", "minor", "note"], .low), (["info", "none", "negligible", "hotspot"], .info)] {
            if words.contains(where: { s.hasPrefix($0) }) { return sev }
        }
        return nil
    }

    /// "protectionLevel" -> "Protection level"
    static func label(_ k: String) -> String {
        var out = ""
        for c in k.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ") {
            if c.isUppercase, let l = out.last, l.isLowercase { out += " " + c.lowercased() } else { out.append(c) }
        }
        return out.prefix(1).uppercased() + out.dropFirst()
    }
    /// Short values become tags. Long text, code and nested data don't.
    static func tags(_ bag: JSONValue?, into t: inout [String: [String]], skip: Set<String> = [], rule: Bool = false) {
        for (k, v) in bag?.object ?? [:] where !skip.contains(k.lowercased()) {
            let v0IsScalar = v.array == nil
            func one(_ v: JSONValue) -> String? {
                switch v {
                case .string(let s):
                    if s.isEmpty || s.count > 60 || s.contains("\n") || s.hasPrefix("http") && s.contains("://") || s.range(of: "cwe-", options: .caseInsensitive) != nil { return nil }
                    // "security" -> "Security", but only for the scanner's own labels, never for what it found
                    return rule && v0IsScalar && s.allSatisfy({ $0.isASCII && $0.isLowercase }) ? s.prefix(1).uppercased() + s.dropFirst() : s
                case .bool(let b): return b ? "Yes" : "No"
                case .number(let n): return n == n.rounded() && abs(n) < 1e9 ? String(Int(n)) : String(n)
                default: return nil
                }
            }
            let values = (v.array?.prefix(20).compactMap(one)) ?? one(v).map { [$0] } ?? []
            if !values.isEmpty { let l = label(k); for x in values where t[l]?.contains(x) != true { t[l, default: []].append(x) } }
        }
    }

    /// Fields that are read into something better than a plain tag, or that aren't worth filtering by.
    private static let handled: Set<String> = ["security-severity", "cvss_score", "cvss", "cvss_link", "cwe", "cwe_link", "cweid", "risk", "severity", "references",
                                               "remediation", "test", "index", "connectionindex", "guid", "user_notes", "compliance", "geolocation"]
    /// Fields that hold lists or nested data: scores, compliance standards, review notes, server locations.
    static func nested(_ p: JSONValue?, into t: inout [String: [String]]) {
        guard let p else { return }
        func add(_ k: String, _ v: String) { if !v.isEmpty, t[k]?.contains(v) != true { t[k, default: []].append(v) } }
        if let n = [p["cvss_score"], p["cvss"], p["security-severity"]].lazy.compactMap({ $0?.string.flatMap(Double.init) ?? $0?.double }).first, n >= 0, n <= 10 {
            add("CVSS", n >= 9 ? "9.0 to 10" : n >= 7 ? "7.0 to 8.9" : n >= 4 ? "4.0 to 6.9" : "Below 4.0")
        }
        for c in p["compliance"]?.array ?? [] {
            guard let name = c["name"]?.string?.lowercased() else { continue }
            let version = c["version"]?.string ?? ""
            let title = ["owasp": "OWASP Mobile \(version)", "niap": "NIAP \(version)", "masvs": "MASVS", "gdpr": "GDPR"][name] ?? "\(name.uppercased()) \(version)"
            // Only the requirements the finding fails. The others are listed as passed.
            for i in c["items"]?.array ?? [] where i["fail"]?.bool != false { add(title.trimmingCharacters(in: .whitespaces), i["item"]?.string ?? "") }
        }
        for n in p["user_notes"]?.array ?? [] { if let s = n["reviewStatus"]?.string { add("Review status", s == "default" ? "Not reviewed" : label(s)) } }
        if let c = p["geolocation"]?["data"]?["country_name"]?.string { add("Country", c) }
    }

    static func sarif(_ j: JSONValue) -> [Finding] {
        struct Rule { var title: String?, full: String, level: String?, setsLevel: Bool, severity: Finding.Severity?, cwes: [Int], tags: [String: [String]] }
        return (j["runs"]?.array ?? []).flatMap { run -> [Finding] in
            let driver = run["tool"]?["driver"], tool = driver?["name"]?.string ?? "SARIF"
            var rules: [String: Rule] = [:], order: [String] = []
            for r in (driver?["rules"]?.array ?? []) + (run["tool"]?["extensions"]?.array ?? []).flatMap({ $0["rules"]?.array ?? [] }) {
                guard let id = r["id"]?.string else { continue }
                let p = r["properties"]
                var t: [String: [String]] = [:]
                tags(p, into: &t, skip: handled, rule: true); nested(p, into: &t)
                rules[id] = Rule(title: r["shortDescription"]?["text"]?.string ?? r["name"]?.string, full: r["fullDescription"]?["text"]?.string ?? "",
                                 level: r["defaultConfiguration"]?["level"]?.string, setsLevel: r["defaultConfiguration"] != nil,
                                 severity: severity(p?["security-severity"]) ?? severity(p?["risk"]) ?? severity(p?["severity"]),
                                 cwes: numbers(id + " " + (p ?? .null).line + " " + (r["relationships"] ?? .null).line), tags: t)
                order.append(id)
            }
            return (run["results"]?.array ?? []).compactMap { r in
                if let k = r["kind"]?.string, ["pass", "notApplicable"].contains(k) { return nil }
                let index = r["ruleIndex"]?.int ?? r["rule"]?["index"]?.int
                let id = r["ruleId"]?.string ?? r["rule"]?["id"]?.string ?? index.flatMap { order.indices.contains($0) ? order[$0] : nil } ?? "finding"
                let rule = rules[id], p = r["properties"]
                let message = r["message"]?["text"]?.string ?? ""
                let level = r["level"]?.string ?? rule?.level ?? "warning"
                let byLevel: Finding.Severity? = ["error": .high, "warning": .medium, "note": .low, "none": .info][level]
                // A result with another level than its rule's was rated on its own. ("none" is all a result
                // that isn't a plain failure may say, so there it isn't a rating.)
                let own = rule?.setsLevel == true && (r["kind"]?.string ?? "fail") == "fail" && r["level"]?.string != nil && level != rule?.level ?? "warning"
                let sev = severity(p?["security-severity"]) ?? (own ? byLevel : nil) ?? rule?.severity ?? byLevel ?? .medium
                var t = rule?.tags ?? [:]
                tags(p, into: &t, skip: handled); nested(p, into: &t)
                if let k = r["kind"]?.string { t["Result"] = [["fail": "Issue", "open": "Needs review", "review": "Needs review", "informational": "Information"][k] ?? label(k)] }
                var where_ = (r["locations"]?.array ?? []).compactMap { l -> String? in
                    guard let at = l["physicalLocation"], let u = at["artifactLocation"]?["uri"]?.string else { return nil }
                    return at["region"]?["startLine"]?.int.map { "\(u):\($0)" } ?? u
                }
                    + (r["locations"]?.array ?? []).flatMap { $0["logicalLocations"]?.array ?? [] }.compactMap { $0["fullyQualifiedName"]?.string }
                // Some engines only say where through the call stack
                if where_.isEmpty, let f = r["stacks"]?.array?.first?["frames"]?.array?.first?["location"] {
                    where_ = [f["logicalLocations"]?.array?.first?["fullyQualifiedName"]?.string ?? f["message"]?["text"]?.string].compactMap { $0 }
                }
                if where_.isEmpty, let ip = p?["geolocation"]?["ip_address"]?.string { where_ = [ip] }
                let places = (r["locations"]?.array ?? []).compactMap { $0["physicalLocation"] }
                let code = places.lazy.compactMap { $0["region"]?["snippet"]?["text"]?.string }.first { !$0.isEmpty }
                    ?? places.lazy.compactMap { $0["contextRegion"]?["snippet"]?["text"]?.string }.first { !$0.isEmpty }
                let steps = r["codeFlows"]?.array?.first?["threadFlows"]?.array?.first?["locations"]?.array ?? []
                let flow = steps.prefix(12).compactMap { s -> String? in
                    let l = s["location"], at = l?["physicalLocation"]
                    guard let text = at?["region"]?["snippet"]?["text"]?.string ?? l?["message"]?["text"]?.string else { return nil }
                    return ((at?["artifactLocation"]?["uri"]?.string).map { $0 + ": " } ?? "") + text.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(300)
                }
                let around = steps.isEmpty ? "" : places.compactMap { $0["contextRegion"]?["snippet"]?["text"]?.string }.joined(separator: "\n")
                let full = rule?.full ?? ""
                return Finding(id: id, title: rule?.title ?? (message.isEmpty ? id : String(message.prefix(100))),
                               detail: message.isEmpty ? full : message + (full.isEmpty || full == message ? "" : "\n\n" + full),
                               severity: sev, source: tool, cwes: (rule?.cwes ?? []) + numbers(p.map(\.line) ?? "").filter { rule?.cwes.contains($0) != true },
                               locations: where_, rule: id, tags: t, code: code.map { String($0.prefix(2000)) }, flow: flow, context: around.isEmpty ? nil : String(around.prefix(3000)))
            }
        }
    }

    static func mobSF(_ j: JSONValue) -> [Finding] {
        func sev(_ s: String?) -> Finding.Severity? {
            switch s?.lowercased() { case "high": return .high; case "warning": return .medium; case "info": return .info
            case "good", "secure", "suppressed": return nil; default: return .low }
        }
        var out: [Finding] = []
        for (rule, v) in (j["code_analysis"]?["findings"]?.object ?? [:]).sorted(by: { $0.key < $1.key }) {
            let m = v["metadata"]
            guard let s = sev(m?["severity"]?.string) else { continue }
            var t = ["Section": ["Code"]]
            for k in ["owasp-mobile", "masvs"] { if let x = m?[k]?.string, !x.isEmpty { t[k == "masvs" ? "MASVS" : "OWASP Mobile"] = [x] } }
            out.append(Finding(id: rule, title: rule.replacingOccurrences(of: "_", with: " ").capitalized, detail: m?["description"]?.string ?? rule, severity: s,
                               source: "MobSF", cwes: numbers(m?["cwe"]?.string ?? ""), locations: (v["files"]?.object ?? [:]).keys.sorted(), rule: rule, tags: t))
        }
        for v in j["manifest_analysis"]?["manifest_findings"]?.array ?? [] {
            guard let s = sev(v["severity"]?.string) else { continue }
            let title = (v["title"]?.string ?? v["rule"]?.string ?? "Manifest issue").replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            let rule = v["rule"]?.string ?? title
            out.append(Finding(id: rule, title: title, detail: v["description"]?.string ?? "", severity: s, source: "MobSF",
                               locations: (v["component"]?.array ?? []).compactMap(\.string), rule: rule, tags: ["Section": ["Manifest"]]))
        }
        for v in j["network_security"]?["network_findings"]?.array ?? [] {
            guard let s = sev(v["severity"]?.string) else { continue }
            let d = v["description"]?.string ?? ""
            out.append(Finding(id: "network_security", title: String(d.prefix(100)), detail: d, severity: s, source: "MobSF",
                               locations: (v["scope"]?.array ?? []).compactMap(\.string), rule: "network_security", tags: ["Section": ["Network"]]))
        }
        return out
    }

    // MARK: Any other report

    static let names: [(field: String, words: [String])] = [
        ("title", ["title", "name", "issue", "finding", "vulnerability", "summary", "rulename", "checkname"]), ("severity", ["severity", "risk", "level", "criticality", "priority", "cvss", "cvssscore"]),
        ("detail", ["description", "detail", "details", "message", "evidence", "overview"]), ("rule", ["ruleid", "rule", "checkid", "type", "issuetype", "key", "id"]),
        ("location", ["location", "file", "files", "path", "filename", "component", "class", "url", "host"]), ("tool", ["tool", "scanner", "engine", "source", "analyzer"]), ("cwe", ["cwe", "cweid", "cwes"])]
    private static func plain(_ k: String) -> String { k.lowercased().filter { $0.isLetter || $0.isNumber } }
    /// Which key holds each field, judged from the first rows.
    static func columns(_ rows: [[String: JSONValue]]) -> [String: String] {
        var keys: [String: String] = [:]
        for r in rows.prefix(50) { for k in r.keys.sorted() where keys[plain(k)] == nil { keys[plain(k)] = k } }
        var out: [String: String] = [:]
        for (field, words) in names { if let w = words.first(where: { keys[$0] != nil && !out.values.contains(keys[$0]!) }) { out[field] = keys[w] } }
        return out
    }
    /// A list of the software in an app that isn't in a CycloneDX or SPDX wrapper: every row names a package, on its own or one level down.
    static func softwareParts(_ j: JSONValue) -> [JSONValue]? {
        guard let a = j.array, !a.isEmpty else { return nil }
        let parts = a.compactMap { x -> JSONValue? in
            [x, x["component"], x["component"]?["properties"]].compactMap { $0 }.last { $0["name"]?.string != nil && ($0["purl"]?.string ?? $0["version"]?.string) != nil }
        }
        let marked = a.allSatisfy { $0["bom_ref"] != nil || $0["bom-ref"] != nil || $0["purl"] != nil }
        return marked && parts.count == a.count ? parts : nil
    }
    /// The largest list of objects that look like issues, wherever it is in the file.
    static func issueList(_ j: JSONValue) -> [[String: JSONValue]]? {
        var best: [[String: JSONValue]] = []
        func look(_ v: JSONValue, _ depth: Int) {
            guard depth < 6 else { return }
            if let a = v.array {
                let rows = a.compactMap(\.object)
                if rows.count == a.count, rows.count > best.count, softwareParts(v) == nil {
                    let c = columns(rows)
                    if c["title"] ?? c["detail"] != nil, c["severity"] ?? c["cwe"] ?? c["rule"] != nil { best = rows; return }
                }
                a.prefix(200).forEach { look($0, depth + 1) }
            } else { v.object?.values.forEach { look($0, depth + 1) } }
        }
        look(j, 0)
        return best.isEmpty ? nil : best
    }
    static func generic(_ rows: [[String: JSONValue]], source: String) -> [Finding] {
        let c = columns(rows)
        func text(_ v: JSONValue?) -> String? {
            guard let v, v != .null else { return nil }
            if let s = v.string { return s.isEmpty ? nil : s }
            if let a = v.array { return a.compactMap { text($0) }.joined(separator: ", ") }
            return v.line
        }
        return rows.enumerated().compactMap { i, r in
            func get(_ f: String) -> JSONValue? { c[f].flatMap { r[$0] } }
            guard let title = text(get("title")) ?? text(get("detail")).map({ String($0.prefix(100)) }) else { return nil }
            var t: [String: [String]] = [:]
            tags(.object(r.filter { k, _ in !c.contains { $0.value == k && $0.key != "location" } }), into: &t)
            let rule = text(get("rule")) ?? title
            // An "id" that's different on every row names the row, not the kind of issue
            return Finding(id: rule == title ? "\(title)-\(i + 1)" : rule, title: title, detail: text(get("detail")) ?? "", severity: severity(get("severity")) ?? .medium,
                           source: text(get("tool")) ?? source, cwes: numbers("CWE-" + (text(get("cwe")) ?? "") + " " + (text(get("cwe")) ?? "")),
                           locations: text(get("location")).map { [$0] } ?? [], rule: c["rule"].map(plain) == "id" || c["rule"].map(plain) == "key" ? title : rule, tags: t)
        }
    }
    /// A table that has something like a title or description in it.
    static func csv(_ data: Data) -> [[String: JSONValue]]? {
        guard let out = csvRows(data) else { return nil }
        let c = columns(out)
        return c["title"] ?? c["detail"] == nil ? nil : out
    }
    /// Tables saved from a web page keep its layout: lists come padded with long rows of spaces, after the words of a button.
    static func tidy(_ cell: String) -> String {
        guard cell.contains("    ") else { return cell }
        var parts = cell.replacingOccurrences(of: #"[ \t\r\n\x{00A0}]{4,}"#, with: "\u{1}", options: .regularExpression).split(separator: "\u{1}").map(String.init)
        if parts.count > 1, parts[0].lowercased().hasPrefix("show ") { parts.removeFirst() }
        return parts.joined(separator: ", ")
    }
    static func csvRows(_ data: Data) -> [[String: JSONValue]]? {
        guard let s = String(data: data, encoding: .utf8), let first = s.split(whereSeparator: \.isNewline).first else { return nil }
        let sep: Character = first.filter { $0 == ";" }.count > first.filter { $0 == "," }.count ? ";" : first.contains("\t") ? "\t" : ","
        guard first.contains(sep) else { return nil }
        var rows: [[String]] = [], row: [String] = [], cell = "", quoted = false, it = s.makeIterator(), held: Character?
        while let ch = held ?? it.next() {
            held = nil
            if quoted {
                if ch != "\"" { cell.append(ch); continue }
                let n = it.next()
                if n == "\"" { cell.append("\"") } else { quoted = false; held = n; if n == nil { break } }
            } else if ch == "\"", cell.isEmpty { quoted = true }
            else if ch == sep { row.append(cell); cell = "" }
            else if ch.isNewline { row.append(cell); cell = ""; if row.contains(where: { !$0.isEmpty }) { rows.append(row) }; row = [] }
            else { cell.append(ch) }
        }
        row.append(cell); if row.contains(where: { !$0.isEmpty }) { rows.append(row) }
        guard rows.count > 1 else { return nil }
        rows = rows.map { $0.map(tidy) }
        let head = rows[0].map { $0.trimmingCharacters(in: .whitespaces) }
        return rows.dropFirst().map { r in Dictionary(zip(head, r).map { ($0, JSONValue.string($1)) }, uniquingKeysWith: { a, _ in a }) }
    }
}
