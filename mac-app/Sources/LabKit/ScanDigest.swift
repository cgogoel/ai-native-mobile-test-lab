import Foundation

/// A scan file made short enough for a model: what it says about each kind of issue, without repeating it for every place.
/// What a file is gets worked out from what's in it, because tools name and split their exports in many ways.
public struct ScanDigest: Equatable, Sendable {
    public var kind: String, text: String
    var app = "", version = ""
    /// Scanner findings in it, before any shortening.
    public var findings = 0, kinds = 0
    /// Something was left out to make it fit.
    public var isCut = false

    /// Reads several files that belong together. Short ones leave their room to long ones.
    static func read(all files: [(name: String, data: Data)], limit: Int = 120_000) -> [(name: String, digest: ScanDigest)] {
        var out = files.map { (name: $0.name, digest: read($0.data, name: $0.name, limit: limit)) }
        var left = limit, open = Array(out.indices).sorted { out[$0].digest.text.count < out[$1].digest.text.count }
        while !open.isEmpty {
            let share = left / open.count, i = open.removeFirst()
            if out[i].digest.text.count > share { out[i].digest = read(files[i].data, name: files[i].name, limit: max(1500, share)) }
            left = max(0, left - out[i].digest.text.count)
        }
        return out
    }

    public static func read(_ data: Data, name: String, limit: Int) -> ScanDigest {
        if let p = Capture.read(data) { return p.digest(limit) }
        if data.prefix(4) == Data([0x50, 0x4B, 3, 4]) || data.prefix(4) == Data("%PDF".utf8) { return ScanDigest(kind: "a file that can't be read here", text: "(Not text. Export the report as SARIF, JSON or CSV.)") }
        let j = JSONValue.parse(data)
        if let j, let parts = ScanImport.softwareParts(j) {
            // Known flaws are listed with their part here
            let flaws = (j.array ?? []).flatMap { x in (x["component"]?["vulnerabilities"]?.array ?? x["vulnerabilities"]?.array ?? []).map { v in "- Known flaw \((v["id"] ?? v["cve_id"] ?? v["cve"] ?? v["name"])?.string ?? "?") (\((v["severity"] ?? (v["ratings"] ?? v["vulnerability"]?["ratings"])?.array?.first?["severity"])?.string ?? "severity not given")) in \((x["component"]?["properties"]?["name"] ?? x["component"]?["name"] ?? x["name"])?.string ?? "?")" } }
            return cut(flaws.unique + parts.map { x in "- " + [x["group"]?.string, x["name"]?.string, x["version"]?.string].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ") }.unique, limit, "a list of the software in the app, \(parts.count) parts", "parts")
        }
        if let e = j?["log"]?["entries"]?.array, e.isEmpty { return ScanDigest(kind: "recorded web traffic, 0 requests", text: "(No requests were recorded.)") }
        if let e = j?["log"]?["entries"]?.array { return cut(traffic(e), limit, "recorded web traffic, \(e.count) requests", "hosts") }
        if j?["bomFormat"] != nil || j?["spdxVersion"] != nil || (j?["components"]?.array != nil && j?["specVersion"] != nil) { return software(j!, limit) }
        if let j, j["appsec"] != nil || j["code_analysis"] != nil || j["manifest_analysis"] != nil { return mobSF(j, limit) }
        if j == nil, let rows = ScanImport.csvRows(data), !rows.isEmpty, rows[0].count > 1 {
            let c = ScanImport.columns(rows)
            if c["title"] == nil || c["severity"] == nil { return table(rows, String(decoding: data.prefix(4000), as: UTF8.self), limit) }
        }
        if let f = try? ScanImport.parse(data, fileName: name) {
            var d = list(f, limit)
            let run = j?["runs"]?.array?.first
            d.app = [j?["package_name"], j?["bundle_id"], j?["packageName"], run?["properties"]?["packageName"], run?["properties"]?["package"]].compactMap { $0?.string }.first(where: AppSource.isAppID) ?? ""
            d.version = (j?["version_name"] ?? j?["app_version"] ?? run?["properties"]?["version"])?.string ?? ""
            return d
        }
        let s = String(decoding: data.prefix(limit * 4), as: UTF8.self)
        if s.prefix(2000).filter({ $0 == "\u{FFFD}" }).count > 20 { return ScanDigest(kind: "a file that can't be read here", text: "(Not text.)") }
        var d = ScanDigest(kind: "a file of an unknown kind: work out from its contents what it is", text: String(s.prefix(limit)))
        d.isCut = data.count > d.text.utf8.count; if d.isCut { d.text += "\n(the rest is left out)" }
        return d
    }
    private static func cut(_ lines: [String], _ limit: Int, _ kind: String, _ what: String) -> ScanDigest {
        var out: [String] = [], size = 0, d = ScanDigest(kind: kind, text: "")
        for l in lines { size += l.count + 1; if size > limit { out.append("(\(lines.count - out.count) more \(what) left out)"); d.isCut = true; break }; out.append(l) }
        d.text = out.joined(separator: "\n"); return d
    }

    // MARK: Findings

    static func list(_ all: [Finding], _ limit: Int) -> ScanDigest {
        var order: [String] = [], groups: [String: [Finding]] = [:]
        for f in all { if groups[f.typeID] == nil { order.append(f.typeID) }; groups[f.typeID, default: []].append(f) }
        let sorted = order.map { groups[$0]! }.sorted { $0[0].severity > $1[0].severity }
        // Every kind of issue gets a turn before any gets many places
        let places = max(1, min(8, limit / max(1, sorted.count) / 260))
        var d = cut(sorted.map { g in
            let f = g[0]
            var t = "- [\(f.severity.title)] \(f.title)" + (f.rule.isEmpty || f.rule == f.title ? "" : " (\(f.rule.prefix(80)))") + (f.cwes.isEmpty ? "" : " " + f.cwes.map { "CWE-\($0)" }.joined(separator: " ")) + (g.count > 1 ? ", \(g.count) places" : "")
            if !f.detail.isEmpty { t += "\n  " + f.detail.prefix(280).replacingOccurrences(of: "\n", with: " ") }
            for x in g.prefix(places) {
                let code = (x.code ?? "").trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
                t += "\n  at " + (x.locations.isEmpty ? "no place given" : x.locations.prefix(places).joined(separator: ", ")) + (code.isEmpty ? "" : ": " + code.prefix(160))
                if let s = x.flow.first, let e = x.flow.last, x.flow.count > 1 { t += "\n     data from \(s.prefix(120)) to \(e.prefix(120))" }
            }
            return t
        }, limit, "\(all.count) scanner findings of \(sorted.count) kinds", "kinds of issue")
        d.findings = all.count; d.kinds = sorted.count
        if sorted.contains(where: { $0.count > places }) { d.isCut = true }
        return d
    }

    /// MobSF's report says a lot outside its findings: what's exposed, links, addresses and functions used. That counts as its output too.
    static func mobSF(_ j: JSONValue, _ limit: Int) -> ScanDigest {
        let f = (try? ScanImport.parse(Data(j.line.utf8), fileName: "report.json")) ?? []
        var d = f.isEmpty ? ScanDigest(kind: "a MobSF report without findings", text: "") : list(f, limit * 6 / 10)
        d.app = (j["package_name"] ?? j["bundle_id"])?.string.flatMap { AppSource.isAppID($0) ? $0 : nil } ?? ""; d.version = (j["version_name"] ?? j["app_version"])?.string ?? ""
        func names(_ k: String) -> [String] {
            guard let v = j[k] else { return [] }
            if let a = v.array { return a.compactMap { $0.string ?? $0["name"]?.string ?? $0["url"]?.string } }
            if let o = v.object { return o.keys.sorted() }
            return AttackMap.all(#"[A-Za-z_][\w$]*(?:\.[\w$]+)+"#, v.string ?? "", limit: 400)
        }
        var more: [String] = []
        func add(_ title: String, _ items: [String], _ most: Int = 60) { if !items.isEmpty { more.append("\(title) (\(items.count)): " + items.prefix(most).joined(separator: ", ")) } }
        more.append("Android or iOS versions: lowest \((j["min_sdk"] ?? j["min_os_version"])?.string ?? "?"), target \((j["target_sdk"] ?? j["platform_version"])?.string ?? "?")")
        add("Exported activities", names("exported_activities"))
        add("Opened by links", (j["browsable_activities"]?.object ?? [:]).sorted { $0.key < $1.key }.map { k, v in "\(k) [\((v["schemes"]?.array ?? []).compactMap(\.string).joined(separator: " ")) \((v["hosts"]?.array ?? []).compactMap(\.string).prefix(8).joined(separator: " "))]" })
        for k in ["services", "receivers", "providers"] { add(k.capitalized, names(k), 40) }
        let p = j["permissions"]?.object ?? [:]
        add("Dangerous permissions", p.filter { ["dangerous", "signature"].contains($0.value["status"]?.string ?? "") }.keys.sorted()); if p.values.allSatisfy({ $0["status"] == nil }) { add("Permissions", p.keys.sorted()) }
        for (k, v) in (j["android_api"]?["findings"]?.object ?? j["android_api"]?.object ?? [:]).sorted(by: { $0.key < $1.key }) { if let x = v["files"]?.object?.keys.sorted(), !x.isEmpty { add("Uses " + (v["metadata"]?["description"]?.string ?? k.replacingOccurrences(of: "_", with: " ")), x, 8) } }
        for k in ["ats_analysis", "binary_analysis", "certificate_analysis", "macho_analysis"] {
            let rows = (j[k]?["ats_findings"] ?? j[k]?["findings"] ?? j[k]?["certificate_findings"] ?? j[k])
            let said = (rows?.array ?? rows?.object?.values.map { $0 } ?? []).compactMap { x -> String? in
                let t = x["issue"]?.string ?? x["title"]?.string ?? x["detailed_desc"]?.string ?? x["description"]?.string ?? x.array.map { $0.compactMap(\.string).joined(separator: ": ") }
                return t.map { [x["severity"]?.string ?? x["status"]?.string, String($0.prefix(200))].compactMap { $0 }.joined(separator: ": ") } }
            add(k.replacingOccurrences(of: "_", with: " ").capitalized, said, 20)
        }
        add("Addresses", (j["urls"]?.array ?? []).flatMap { u in (u["urls"]?.array ?? []).compactMap(\.string).map { $0.components(separatedBy: "?")[0] + (u["path"]?.string.map { " in \($0)" } ?? "") } }.unique)
        add("Domains", names("domains")); add("Trackers", (j["trackers"]?["trackers"]?.array ?? []).compactMap { $0["name"]?.string ?? $0.object?.keys.first })
        if let n = j["secrets"]?.array?.count, n > 0 { more.append("Possible secrets in the app: \(n). Their values are left out.") }
        let rest = cut(more, max(1500, limit - d.text.count), "", "parts of the report")
        d.text += "\n\nThe rest of the report:\n" + rest.text; d.isCut = d.isCut || rest.isCut; d.kind = "a MobSF report, " + d.kind
        return d
    }
    /// A table that isn't a list of issues, such as permissions, components or domains exported one by one.
    static func table(_ rows: [[String: JSONValue]], _ start: String, _ limit: Int) -> ScanDigest {
        let first = start.components(separatedBy: .newlines).first ?? ""
        let keys = rows[0].keys.sorted { (first.range(of: $0)?.lowerBound ?? first.endIndex) < (first.range(of: $1)?.lowerBound ?? first.endIndex) }
        return cut(rows.map { r in "- " + keys.compactMap { k in
            let v = (r[k]?.string ?? r[k]?.line ?? "").replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
            return v.isEmpty ? nil : "\(k): \(v.prefix(1200))"
        }.joined(separator: "; ") }, limit, "a table of \(rows.count) rows with \(keys.prefix(8).joined(separator: ", "))", "rows")
    }
    static func software(_ j: JSONValue, _ limit: Int) -> ScanDigest {
        let c = (j["components"] ?? j["packages"])?.array ?? []
        var refs: [String: String] = [:]
        for x in c { if let r = x["bom-ref"]?.string, let n = x["name"]?.string { refs[r] = n } }
        let known = (j["vulnerabilities"]?.array ?? []).map { v in "- Known flaw \(v["id"]?.string ?? "?") (\(v["ratings"]?.array?.first?["severity"]?.string ?? "severity not given")) in " + (v["affects"]?.array ?? []).compactMap { $0["ref"]?.string.map { refs[$0] ?? $0 } }.prefix(4).joined(separator: ", ") }
        var d = cut(known + c.compactMap { x in x["name"]?.string.map { "- " + [x["group"]?.string, $0, (x["version"] ?? x["versionInfo"])?.string].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ") } }.unique, limit, "a list of the software in the app, \(c.count) parts", "parts")
        let m = j["metadata"]?["component"]
        d.app = [m?["bom-ref"], m?["name"], m?["group"]].compactMap { $0?.string }.first(where: AppSource.isAppID) ?? ""; d.version = m?["version"]?.string ?? ""
        return d
    }
    /// Hosts and paths only. What was sent, headers and anything after a question mark stay out.
    static func traffic(_ entries: [JSONValue]) -> [String] {
        var order: [String] = [], at: [String: (n: Int, paths: [String])] = [:]
        for e in entries {
            guard let u = e["request"]?["url"]?.string.flatMap({ URLComponents(string: $0) }), let h = u.host else { continue }
            let k = "\(u.scheme ?? "")://\(h)" + (u.port.map { ":\($0)" } ?? "")
            if at[k] == nil { order.append(k); at[k] = (0, []) }
            at[k]!.n += 1
            let type = e["response"]?["content"]?["mimeType"]?.string?.split(separator: ";").first.map(String.init) ?? ""
            let p = "\(e["request"]?["method"]?.string ?? "GET") \(u.path.prefix(90)) \(e["response"]?["status"]?.int ?? 0) \(type)"
            if at[k]!.paths.count < 6, !at[k]!.paths.contains(p) { at[k]!.paths.append(p) }
        }
        return order.sorted { ($0.hasPrefix("http:") ? 0 : 1, -at[$0]!.n) < ($1.hasPrefix("http:") ? 0 : 1, -at[$1]!.n) }.map { "- \($0), \(at[$0]!.n) requests" + at[$0]!.paths.map { "\n  " + $0 }.joined() }
    }
}

/// A packet capture (.pcap or .pcapng): who was contacted, on which port, and whether what was sent can be read.
/// Never keeps what was sent.
struct Capture {
    struct Flow { var name = "", packets = 0, bytes = 0, how = "" }
    var packets = 0, flows: [String: Flow] = [:], lookups: [String] = [], names: [String: String] = [:]

    static func read(_ d: Data) -> Capture? {
        let b = [UInt8](d.prefix(400_000_000))
        guard b.count > 24 else { return nil }
        func u16(_ i: Int, _ little: Bool) -> Int { little ? Int(b[i]) | Int(b[i + 1]) << 8 : Int(b[i]) << 8 | Int(b[i + 1]) }
        func u32(_ i: Int, _ little: Bool) -> Int { little ? u16(i, true) | u16(i + 2, true) << 16 : u16(i, false) << 16 | u16(i + 2, false) }
        var c = Capture()
        let magic = u32(0, true)
        if [0xA1B2C3D4, 0xA1B23C4D, 0xD4C3B2A1, 0x4D3CB2A1].contains(magic) {
            let little = magic == 0xA1B2C3D4 || magic == 0xA1B23C4D, link = u32(20, little) & 0xFFFF
            var i = 24
            while i + 16 <= b.count { let n = u32(i + 8, little); guard n >= 0, i + 16 + n <= b.count else { break }; c.packet(b, i + 16, i + 16 + n, link); i += 16 + n }
            return c
        }
        guard magic == 0x0A0D0D0A else { return nil }
        var i = 0, little = true, links: [Int] = []
        while i + 12 <= b.count {
            if u32(i, true) == 0x0A0D0D0A { little = u32(i + 8, true) == 0x1A2B3C4D; links = [] }
            let type = u32(i, little), n = u32(i + 4, little)
            guard n >= 12, i + n <= b.count else { break }
            if type == 1 { links.append(u16(i + 8, little)) }
            if type == 6, n >= 32 { let k = u32(i + 8, little), size = u32(i + 20, little); if k < links.count, 28 + size <= n { c.packet(b, i + 28, i + 28 + size, links[k]) } }
            i += n
        }
        return c
    }
    private mutating func packet(_ b: [UInt8], _ start: Int, _ end: Int, _ link: Int) {
        func w(_ i: Int) -> Int { Int(b[i]) << 8 | Int(b[i + 1]) }
        var i = start
        switch link {
        case 1: guard i + 14 <= end else { return }; var t = w(i + 12); i += 14; if t == 0x8100, i + 4 <= end { t = w(i + 2); i += 4 }; guard t == 0x0800 || t == 0x86DD else { return }
        case 113: i += 16
        case 276: i += 20
        case 0, 108: i += 4
        case 12, 101, 228, 229: break
        default: return
        }
        guard i + 20 <= end else { return }
        var proto = 0, from = "", to = ""
        if b[i] >> 4 == 4 {
            let h = Int(b[i] & 15) * 4; guard h >= 20, i + h <= end else { return }
            proto = Int(b[i + 9]); from = b[(i + 12)..<(i + 16)].map(String.init).joined(separator: "."); to = b[(i + 16)..<(i + 20)].map(String.init).joined(separator: "."); i += h
        } else if b[i] >> 4 == 6, i + 40 <= end {
            func six(_ s: Int) -> String { stride(from: s, to: s + 16, by: 2).map { String(w($0), radix: 16) }.joined(separator: ":") }
            proto = Int(b[i + 6]); from = six(i + 8); to = six(i + 24); i += 40
        } else { return }
        guard proto == 6 || proto == 17, i + 8 <= end else { return }
        packets += 1
        let sp = w(i), dp = w(i + 2), size = end - i
        let body = proto == 17 ? i + 8 : i + 12 < end ? i + Int(b[i + 12] >> 4) * 4 : end
        if proto == 17, sp == 53 || dp == 53 { if body + 12 < end { dns(b, body, end) }; return }
        // The lower port is the server's, nearly always
        let out = dp <= sp, server = out ? to : from, port = out ? dp : sp, key = "\(proto == 6 ? "TCP" : "UDP") \(server) \(port)"
        var f = flows[key] ?? Flow()
        f.packets += 1; f.bytes += size
        if out, body + 6 < end, f.how.isEmpty {
            let p = Array(b[body..<min(end, body + 1600)])
            if proto == 6, p[0] == 0x16, p[1] == 3 { f.how = "TLS"; f.name = Self.serverName(p) ?? "" }
            else if proto == 17, port == 443 { f.how = "QUIC" }
            else {
                let seen = p.prefix(64), text = seen.filter { $0 >= 32 && $0 < 127 || $0 == 10 || $0 == 13 || $0 == 9 }.count
                f.how = seen.count >= 6 && text * 10 >= seen.count * 9 ? "readable text" : "not readable"
                if f.how == "readable text", let s = String(bytes: p, encoding: .utf8), let r = s.range(of: #"(?i)\r\nhost: *[A-Za-z0-9.-]+"#, options: .regularExpression) { f.how = "readable HTTP"; f.name = s[r].components(separatedBy: ":").last!.trimmingCharacters(in: .whitespaces) }
            }
        }
        flows[key] = f
    }
    /// The host name a TLS client asks for, which is sent in the clear.
    static func serverName(_ p: [UInt8]) -> String? {
        func w(_ i: Int) -> Int? { i + 1 < p.count ? Int(p[i]) << 8 | Int(p[i + 1]) : nil }
        guard p.count > 44, p[5] == 1 else { return nil }
        var i = 43 + 1 + Int(p[43])
        guard let c = w(i) else { return nil }; i += 2 + c
        guard i < p.count else { return nil }; i += 1 + Int(p[i])
        guard let all = w(i) else { return nil }; i += 2
        let end = min(p.count, i + all)
        while i + 4 <= end, let t = w(i), let n = w(i + 2) {
            if t == 0, let m = w(i + 7), i + 9 + m <= p.count { return String(bytes: p[(i + 9)..<(i + 9 + m)], encoding: .ascii) }
            i += 4 + n
        }
        return nil
    }
    private mutating func dns(_ b: [UInt8], _ start: Int, _ end: Int) {
        func w(_ i: Int) -> Int { Int(b[i]) << 8 | Int(b[i + 1]) }
        var i = start + 12, parts: [String] = []
        while i < end, b[i] != 0, b[i] < 64, i + 1 + Int(b[i]) <= end { parts.append(String(decoding: b[(i + 1)..<(i + 1 + Int(b[i]))], as: UTF8.self)); i += 1 + Int(b[i]) }
        let name = parts.joined(separator: ".").lowercased()
        guard !name.isEmpty, name.count < 254 else { return }
        if lookups.count < 2000, !lookups.contains(name) { lookups.append(name) }
        guard b[start + 2] & 0x80 != 0 else { return }
        i += 5
        for _ in 0..<min(40, w(start + 6)) {   // answers: remember which name an address belongs to
            while i < end, b[i] != 0 { if b[i] >= 192 { i += 1; break }; i += 1 + Int(b[i]) }
            i += 1
            guard i + 10 <= end else { return }
            let t = w(i), n = w(i + 8); i += 10
            guard i + n <= end else { return }
            if t == 1, n == 4 { names[b[i..<(i + 4)].map(String.init).joined(separator: ".")] = name }
            i += n
        }
    }
    func digest(_ limit: Int) -> ScanDigest {
        var by: [String: (Flow, Int)] = [:]
        for (k, f) in flows {
            let p = k.split(separator: " ").map(String.init), host = !f.name.isEmpty ? f.name : names[p[1]].map { "\($0) (\(p[1]))" } ?? p[1]
            let line = "\(host), \(p[0]) port \(p[2]): \(f.how.isEmpty ? "nothing sent" : f.how)"
            var x = by[line] ?? (f, 0); x.1 += f.bytes; by[line] = x
        }
        func rank(_ s: String) -> Int { s.contains("readable text") || s.contains("readable HTTP") ? 0 : s.contains("TLS") || s.contains("QUIC") ? 2 : 1 }
        var lines = by.sorted { (rank($0.key), -$0.value.1) < (rank($1.key), -$1.value.1) }.map { "- \($0.key), \($0.value.1 / 1024 + 1) KB" }
        let seen = by.keys.joined(separator: " "), rest = lookups.filter { !seen.contains($0) }
        if !rest.isEmpty { lines.append("Looked up, but no connection by that name: " + rest.prefix(80).joined(separator: ", ")) }
        var size = 0, out: [String] = [], d = ScanDigest(kind: "a packet capture, \(packets) packets", text: "")
        for l in lines { size += l.count + 1; if size > limit { out.append("(\(lines.count - out.count) more connections left out)"); d.isCut = true; break }; out.append(l) }
        d.text = out.isEmpty ? "(No TCP or UDP connections in it.)" : out.joined(separator: "\n")
        return d
    }
}
