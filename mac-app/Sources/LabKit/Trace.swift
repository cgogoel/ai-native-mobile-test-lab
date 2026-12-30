import Foundation

/// Checks that follow from watching the app run, and from looking for the phone's own data afterwards.
enum Watched {
    /// "cipher:ecb": the kind of call, and what's wrong with it. Without the second part the call itself is
    /// ordinary, and what matters is whether outside data gets to it.
    static func split(_ w: String) -> (kind: String, flag: String?) {
        let p = w.split(separator: ":", maxSplits: 1).map(String.init)
        return (p.first ?? "", p.count > 1 ? p[1] : nil)
    }
    static let calls = ["cipher": "encryption", "hash": "hashing", "mac": "message authentication", "random": "random numbers", "pbe": "key derivation", "keygen": "key generation", "tls": "TLS setup",
                        "web": "a web view", "cookie": "a cookie", "page": "a web page", "send": "an intent", "pending": "a pending intent", "notify": "a notification", "sql": "a database statement", "query": "a content query",
                        "prefs": "saved settings", "file": "a file", "deserialize": "deserialization", "xml": "XML parsing", "clipboard": "the clipboard", "log": "the log", "exec": "a system command",
                        "load": "code loading", "memory": "memory for code", "pending_send": "sending a pending intent", "result": "a result receiver", "fragment": "which screen part to open", "view": "a screen", "provider": "sharing a file", "ldap": "an LDAP sign-in", "biometric": "a biometric prompt", "bridge_page": "a page that can see the app's functions", "screen": "a screen", "field": "a text field", "keychain": "a keychain item", "record": "a recording", "property": "a Java property", "keystore": "a key store",
                        "sms": "sending a text message", "call": "a phone call", "reset": "a restart or reset of the phone", "install": "installing an app", "uninstall": "removing an app", "erase": "erasing an app's data",
                        "settings": "a phone setting", "prop": "a system property", "kill": "stopping another app", "component": "switching app components on or off", "telephony": "the mobile network settings", "wireless": "the Wi-Fi or Bluetooth settings",
                        "update": "a system update", "pin": "pinning the screen", "input": "taps or keys sent to the phone", "at": "a command to the modem", "store": "the phone's messages, calls or contacts"]
    /// Calls the box stops before Android acts on them.
    static let guarded: Set<String> = ["sms", "call", "reset", "install", "uninstall", "erase", "settings", "prop", "kill", "component", "telephony", "wireless", "update", "pin", "input", "at", "store"]
    static func isGuarded(_ f: Finding) -> Bool { f.check == .trace && f.watch.map { guarded.contains(split($0).kind) } ?? false }
    static let flaws = ["cipher:ecb": "encryption in ECB mode", "cipher:weak": "a weak cipher", "cipher:no_integrity": "encryption without an integrity check", "cipher:cbc_padding": "CBC encryption with padding", "cipher:short_key": "a key under 128 bits",
                        "cipher:zero_iv": "an IV of only zeros", "cipher:repeat_iv": "the same IV more than once", "cipher:text_key": "a key made of plain text", "cipher:null": "a cipher that doesn't encrypt", "cipher:rsa_nopad": "RSA without padding",
                        "hash:weak": "MD5 or SHA-1", "mac:weak": "a MAC with MD5 or SHA-1", "random:weak": "a predictable random generator", "pbe:few": "under 210,000 rounds", "pbe:very_few": "under 10,000 rounds", "pbe:short_key": "a short derived key",
                        "pbe:short_salt": "a salt under 128 bits", "pbe:no_salt": "no real salt", "pbe:no_password": "an empty password", "keygen:short_rsa": "an RSA key under 2048 bits", "keygen:short_curve": "a curve under 224 bits",
                        "tls:old": "an old TLS version", "tls:verifier": "a host name check for all its connections", "web:debug": "web debugging", "web:ssl_proceed": "a page despite a certificate error", "web:mixed": "mixed content in web pages",
                        "web:unsafe": "Safe Browsing turned off", "web:file_access": "file access for pages", "web:bridge": "app functions for web pages", "web:message": "a message channel to a page", "cookie:no_secure": "a cookie without Secure",
                        "cookie:no_httponly": "a cookie without HttpOnly", "send:implicit": "an intent any app can receive", "send:sticky": "a sticky broadcast", "pending:implicit": "a pending intent without a fixed target", "pending:mutable": "a pending intent others can change",
                        "pending:not_once": "a pending intent that can be used again", "file:external": "a file in shared storage", "file:world": "a file open to every app", "clipboard:not_sensitive": "clipboard text not marked as sensitive",
                        "load:external": "code from shared storage", "load:package": "code from another app's package", "load:ignore_security": "another app's code with its checks off", "exec:logcat": "a command that copies the phone's log", "record:external": "shared storage for a recording", "record:camera": "the camera", "record:screen": "a recording of the screen", "record:screenshot": "a picture of its screen", "record:other_apps": "a picture of other apps' screens",
                        "memory:write_exec": "memory it can both write and run", "memory:explicit": "memory at an address it chose", "pending_send:foreign": "a pending intent made by another app", "view:touch_covered": "a button that accepts touches while covered",
                        "deserialize:any_type": "deserialization that lets the data choose the class", "fragment:allowed": "a check that let a screen part through", "ldap:anonymous": "an LDAP sign-in without a name or password",
                        "query:messages": "the phone's text messages", "keystore:install_cert": "a request to install a certificate", "settings:listener": "access to all notifications",
                        "biometric:weak": "weak biometrics", "biometric:credential": "the device PIN in place of biometrics", "biometric:no_key": "a biometric check that unlocks no key", "biometric:new_prints": "a key that still works after a new finger or face is added",
                        "bridge_page:plain_http": "app functions for a page over plain HTTP", "bridge_page:lab_page": "app functions for a page from outside", "screen:not_secure": "a screen that can be captured", "screen:recents": "a screen that shows in the app switcher",
                        "field:learned": "a text field the keyboard learns from", "field:autofill": "a text field offered to autofill",
                        "keychain:always": "a keychain item that can be read while the phone is locked", "keychain:leaves_phone": "a keychain item that goes into backups and to other phones", "file:no_protection": "a file without data protection"]
    /// What's watched on an iPhone too.
    static let onPhone: Set<String> = ["cipher", "hash", "mac", "random", "pbe", "web", "page", "send", "sql", "prefs", "file", "clipboard", "log", "load", "biometric", "bridge_page", "field", "keychain"]
    /// Calls only a newer box looks for.
    static func isNew(_ f: Finding) -> Bool { f.check == .trace && ["screen", "field", "bridge_page", "keychain", "file:no_protection", "biometric:no_key", "biometric:new_prints"].contains { (f.watch ?? guess(f)).hasPrefix($0) } }

    /// What a title says about sign-in with a finger or face, pictures of the screen, or text fields. nil when it's about something else.
    static func onScreen(_ t: String) -> String? {
        func has(_ w: String...) -> Bool { w.contains { t.contains($0) } }
        if has("biometric", "fingerprint auth", "face auth") {
            if has("enrol", "invalidat", "new finger") { return "biometric:new_prints" }
            if has("credential", "passcode", "device pin") { return "biometric:credential" }
            return has("weak biometric", "class 1", "class 2") ? "biometric:weak" : "biometric:no_key"
        }
        if has("app switcher", "task switcher", "recent apps", "recents", "background screen", "backgrounding") { return "screen:recents" }
        if has("flag_secure") || (has("screenshot", "screen capture") && !has("takes", "taking", "other apps")) { return "screen:not_secure" }
        if has("ksecattraccessiblealways", "keychain item accessible when", "keychain accessib", "insecure keychain") { return "keychain:always" }
        if has("autofill") { return "field:autofill" }
        if has("keyboard cache", "keyboard caching", "keyboard learn", "text suggestion", "autocorrect", "keyboard suggestion") { return "field:learned" }
        return nil
    }
    /// For a finding no rule list covers.
    static func guess(_ f: Finding) -> String {
        let t = " " + (f.title + " " + f.rule).lowercased() + " "
        func has(_ w: String...) -> Bool { w.contains { t.contains($0) } }
        if let s = onScreen(t) { return s }
        if has("ecb") { return "cipher:ecb" }
        if has("constant key", "hardcoded key", "hard-coded key", "hardcoded cryptographic key") { return "cipher:text_key" }
        if has(" iv", "initialization vector") { return has("zero", "null") ? "cipher:zero_iv" : "cipher:repeat_iv" }
        if has("hmac") { return "mac:weak" }
        if has("random", "prng") { return "random:weak" }
        if has("md5", "sha-1", "sha1", "weak hash") { return "hash:weak" }
        if has("padding oracle") { return "cipher:cbc_padding" }
        if has("integrity") { return "cipher:no_integrity" }
        if has("iteration") { return "pbe:few" }
        return "cipher:weak"
    }
    private static func bare(_ c: String) -> String { String(c.prefix { $0 != "$" }) }

    static func judge(_ f: Finding, _ a: JSONValue, android: Bool) -> Outcome {
        var o = decide(f, a, android: android)
        // Not seeing something means little if nobody was looking
        if o.verdict == .inconclusive, a["trace"]?["main_watched"]?.bool == false, f.watch != "ldap:anonymous" {
            o.reason = "The app restarted itself, and its main part wasn't watched after that. So this run says nothing about the flagged code."
        }
        return o
    }
    private static func decide(_ f: Finding, _ a: JSONValue, android: Bool) -> Outcome {
        func out(_ v: Verdict, _ why: String, _ files: [String] = ["trace.log"]) -> Outcome { Outcome(finding: f, verdict: v, reason: why, evidence: files) }
        let kindHere = split(f.watch ?? guess(f)).kind
        if !android {
            guard a["trace"] != nil else { return out(.notTested, "Watching an app run needs the rooted Android phone, or on an iPhone your own build signed for development.", []) }
            guard onPhone.contains(kindHere) else { return out(.notTested, "The lab doesn't watch for \(calls[kindHere] ?? kindHere) on an iPhone.", []) }
        }
        if f.watch == "ldap:anonymous" {   // seen in the traffic, not in the app
            guard let all = a["long_connections"]?.array else { return out(.inconclusive, "The box couldn't read the connections in this run.", []) }
            let c = all.filter { $0["anonymous_ldap"]?.bool == true }.compactMap { $0["host"]?.string }
            return c.isEmpty ? out(.inconclusive, "No LDAP sign-in without a name or password was seen in this run.", []) : out(.validated, "An LDAP sign-in with no name or password went to \(c.prefix(3).joined(separator: ", ")). The capture covers the whole phone, so make sure it was this app.", ["device.pcap"])
        }
        // Java can't choose the address, so only native code can have this flaw
        if f.watch == "memory:explicit", f.locations.contains(where: { $0.range(of: "\\.(java|kt)(:|$)", options: .regularExpression) != nil }) {
            return out(.notReproduced, "The flagged code is Java, which maps files through Android and can't choose the address.", [])
        }
        guard let events = a["trace"]?["events"]?.array, !events.isEmpty else { return out(.inconclusive, "The app wasn't watched in this run. That needs the rooted phone, and some apps close when they notice it.", []) }
        let watch = f.watch ?? guess(f), (kind, flag) = split(watch)
        let classes = Probes.classes(f).map(bare)
        let about = (f.locations + [f.detail]).joined(separator: " ")
        let calledOut = Set(AttackMap.all(#"(?<![\w.$/])((?:[a-z]\w*\.){2,}[\w$.]+)"#, f.code ?? "", group: 1))
        func here(_ e: JSONValue) -> String? {
            if let m = e["module"]?.string { return about.contains(m) ? m : nil }
            return (e["at"]?.array ?? []).compactMap(\.string).first { at in
                // An attack path report may give the calls themselves instead of a file
                if f.source == AttackMap.source, calledOut.contains(at) { return true }
                guard let dot = at.lastIndex(of: ".") else { return false }
                let c = bare(String(at[..<dot]))
                return classes.contains { $0 == c || $0.hasSuffix("." + c) }
            }
        }
        if kind == "screen" || kind == "field" { return screens(f, events, kind, flag ?? "", here: { here($0) != nil }) }
        func from(_ e: JSONValue) -> String { e["at"]?.array?.first?.string ?? "the app" }
        let hits = events.filter { e in e["kind"]?.string == kind && (flag == nil || (e["flags"]?.array ?? []).contains { $0.string == flag }) }
        if guarded.contains(kind) {
            let what = calls[kind] ?? kind, tried = hits.filter { $0["blocked"]?.bool == true }
            let held = " The lab stopped the call, so nothing happened to the phone."
            if let e = tried.first(where: { here($0) != nil && $0["marker"]?.bool == true }) { return out(.validated, "\(here(e)!) went for \(what) with a value the lab planted, so outside data decides what it does." + held, ["trace.log", "altered.jsonl"]) }
            if let e = tried.first(where: { here($0) != nil }) {
                // For some findings the call is the flaw. For the rest it matters who chose what's in it.
                return flag != nil ? out(.validated, "While the app ran, \(here(e)!) went for \(what)." + held) : out(.partial, "The flagged code ran: \(here(e)!) went for \(what). No marker from outside was seen in it." + held)
            }
            if let e = tried.first { return out(e["marker"]?.bool == true ? .partial : .inconclusive, "The app went for \(what)\(e["marker"]?.bool == true ? " with a value the lab planted" : ""), but from \(from(e)), not the flagged code." + held) }
            if let e = hits.first(where: { here($0) != nil }) { return out(.partial, "The flagged code ran: \(here(e)!) got to \(what), for the app itself only, which the lab lets through.") }
            return out(.inconclusive, "The app didn't go for \(what) in this run." + (a["trace"]?["guarded"]?.bool == true ? " It was safe to try, because the lab would have stopped it." : ""))
        }
        if let flag {
            let what = flaws[watch] ?? flag
            if let e = hits.first(where: { here($0) != nil }) { return out(.validated, "While the app ran, \(here(e)!) used \(what)\(e["algorithm"]?.string.map { " (\($0))" } ?? "").") }
            if let e = hits.first {
                return classes.isEmpty ? out(.partial, "While the app ran, \(e["module"]?.string ?? from(e)) used \(what). The finding names no class, so check that it's the same code.")
                    : out(.inconclusive, "The flagged code didn't do this in this run. Other code did: \(from(e)) used \(what).")
            }
            return out(.inconclusive, "Nothing in the app used \(what) in this run. The flagged code may not have been reached.")
        }
        let what = calls[kind] ?? kind, marked = hits.filter { $0["marker"]?.bool == true }
        if let e = marked.first(where: { here($0) != nil }) { return out(.validated, "A marker the lab planted reached \(what) in \(here(e)!). So data from outside gets there.", ["trace.log", "altered.jsonl"]) }
        if let e = marked.first { return out(.partial, "A marker the lab planted reached \(what), but through \(from(e)), not the flagged code.", ["trace.log", "altered.jsonl"]) }
        if let e = hits.first(where: { here($0) != nil }) { return out(.partial, "The flagged code ran: \(here(e)!) got to \(what). No marker from outside was seen in it.") }
        return out(.inconclusive, "The flagged code didn't get to \(what) in this run.")
    }

    /// Many screens may be captured without harm, so without a class this counts the ones that ask for something private.
    private static func screens(_ f: Finding, _ events: [JSONValue], _ kind: String, _ flag: String, here: (JSONValue) -> Bool) -> Outcome {
        func out(_ v: Verdict, _ why: String) -> Outcome { Outcome(finding: f, verdict: v, reason: why, evidence: ["trace.log"]) }
        func has(_ e: JSONValue, _ s: String) -> Bool { (e["flags"]?.array ?? []).contains { $0.string == s } }
        func short(_ e: JSONValue) -> String { String((e["name"]?.string ?? "?").split(separator: ".").last ?? "?") }
        func list(_ e: [JSONValue]) -> String { e.map(short).unique.prefix(5).joined(separator: ", ") }
        let all = events.filter { $0["kind"]?.string == kind }, hit = all.filter { has($0, flag) }, mine = hit.filter(here)
        if kind == "field" {
            let what = flag == "autofill" ? "Android may offer what's typed there to an autofill service" : "The keyboard may learn what's typed there"
            if !mine.isEmpty { return out(.validated, "On the flagged screen: \(list(mine)). \(what).") }
            if !hit.isEmpty { return out(.partial, "Fields that look private by their name: \(list(hit)). \(what). The finding doesn't point at the screens they're on.") }
            return out(.inconclusive, "No field with a private-looking name allowed that on the screens this run left. Fields built with Compose or in web pages aren't seen.")
        }
        let how = flag == "recents" ? "shows its content in the app switcher" : "can be captured in a screenshot or recording", many = flag == "recents" ? "show their content in the app switcher" : "can be captured in a screenshot or recording"
        if let e = mine.first { return out(.validated, "The flagged screen, \(short(e)), \(how)." + (has(e, "sensitive") ? " It asks for something private." : "")) }
        if let e = all.first(where: here) { return out(.notReproduced, "The flagged screen, \(short(e)), was protected when the app left it.") }
        let asks = hit.filter { has($0, "sensitive") }
        if !asks.isEmpty { return out(Probes.classes(f).isEmpty ? .validated : .partial, "\(asks.count) of the \(all.count) screens seen ask for something private and \(many): \(list(asks)).") }
        if !hit.isEmpty { return out(.partial, "\(hit.count) of the \(all.count) screens seen \(many): \(list(hit)). None had a field with a private-looking name, so look at whether they show anything private.") }
        return out(all.isEmpty ? .inconclusive : .notReproduced, all.isEmpty ? "The app left no screen while it was watched." : "All \(all.count) screens seen were protected.")
    }

    // MARK: Private data

    static let names = ["android_id": "the Android ID", "advertising_id": "the advertising ID", "serial": "the phone's serial number", "wifi_mac": "the Wi-Fi address", "location": "the location", "account": "the account name", "contact": "a made-up contact", "call": "a made-up call", "message": "a made-up text message", "marker": "text the lab typed"]
    /// What kind of data the finding is about, from the calls in its code.
    static func kinds(_ f: Finding) -> Set<String> {
        // A rule list can say it outright: "contact", or "contact:http" for data sent without encryption
        if f.check == .privateData, let k = f.watch.map({ split($0).kind }), names[k] != nil { return [k] }
        let t = ([f.title, f.detail, f.code ?? "", f.context ?? ""] + f.flow).joined(separator: " ").lowercased()
        var out: Set<String> = []
        for (w, k) in [("getlatitude", "location"), ("getlongitude", "location"), ("location/location", "location"), ("getmacaddress", "wifi_mac"), ("android_id", "android_id"), ("settings$secure", "android_id"), ("advertisingid", "advertising_id"),
                       ("getserial", "serial"), ("build;->serial", "serial"), ("accountmanager", "account")] where t.contains(w) { out.insert(k) }
        return out
    }
    static func judgeData(_ f: Finding, _ a: JSONValue, android: Bool) -> Outcome {
        func out(_ v: Verdict, _ why: String, _ files: [String] = ["private.json"]) -> Outcome { Outcome(finding: f, verdict: v, reason: why, evidence: files) }
        guard android else { return out(.notTested, "This check needs an Android phone.", []) }
        guard let p = a["private_data"] else { return out(.inconclusive, "The box didn't look for private data in this run.", []) }
        let want = kinds(f), r = f.rule.lowercased(), way = f.watch.flatMap { split($0).flag } ?? "", looked = Set((p["looked_for"]?.array ?? []).compactMap(\.string))
        func seen(_ place: String) -> [JSONValue] { (p["seen"]?.array ?? []).filter { $0["in"]?.string == place && (want.isEmpty || want.contains($0["kind"]?.string ?? "")) } }
        func list(_ s: [JSONValue]) -> String { s.compactMap { x in x["kind"]?.string.map { (names[$0] ?? $0) + (x["form"]?.string == "plain" ? "" : " (\(x["form"]?.string ?? ""))") } }.unique.prefix(5).joined(separator: ", ") }
        switch f.check {
        case .logs:
            let s = seen("log")
            return s.isEmpty ? out(.inconclusive, "The app's log held none of the phone's identifiers or the lab's text in this run.", ["app.log"]) : out(.partial, "The app wrote \(list(s)) to the log. Which code wrote it isn't shown.", ["private.json", "app.log"])
        case .storage:
            guard p["files_read"]?.bool == true else { return out(.inconclusive, "The app's files couldn't be read. That needs the rooted phone.") }
            let s = p["storage"], t = f.title.lowercased() + r, found = seen("file")
            let also = found.isEmpty ? "" : " Its files hold \(list(found))."
            func names(_ k: String) -> [String] { (s?[k]?.array ?? []).compactMap(\.string) }
            if t.contains("database") || t.contains("sqlite") {
                let plain = names("plain_databases"), enc = names("encrypted_databases")
                if plain.isEmpty { return enc.isEmpty ? out(.inconclusive, "The app had no databases in this run.") : out(.notReproduced, "All \(enc.count) databases in the app's storage are encrypted.") }
                return out(enc.isEmpty ? .validated : .partial, "\(plain.count) of \(plain.count + enc.count) databases in the app's storage aren't encrypted." + also)
            }
            if t.contains("preference") {
                let n = names("plain_preferences").count
                return n == 0 ? out(.inconclusive, "The app had no settings files in this run.") : out(.validated, "\(n) settings files in the app's storage are plain text." + also)
            }
            return found.isEmpty ? out(.inconclusive, "The app's files held none of the phone's identifiers or the lab's text in this run.") : out(.partial, "The app's files hold \(list(found)). Which code wrote it isn't shown.")
        default:
            if !want.isEmpty, want.isDisjoint(with: looked) { return out(.inconclusive, "This phone had no value for \(want.sorted().map { names[$0] ?? $0 }.joined(separator: ", ")), so there was nothing to look for.") }
            // Text the lab typed is meant to be sent. It only counts when the finding is about what's typed
            let typed = want == ["marker"], real = seen("traffic").filter { typed ? $0["plain_http"]?.bool == true || $0["part"]?.string == "address" : $0["kind"]?.string != "marker" }
            let use = way == "http" ? real.filter { $0["plain_http"]?.bool == true } : real
            if !use.isEmpty {
                let to = use.compactMap { $0["host"]?.string }.unique, text = "The app sent \(list(use)) to \(to.prefix(4).joined(separator: ", "))\(use.contains { $0["plain_http"]?.bool == true } ? ", some of it over plain HTTP" : "")."
                return want.isEmpty ? out(.partial, text + " The finding doesn't say which data it means.", ["private.json", "traffic.har"]) : out(.validated, text + " Data an app encrypts itself isn't seen, so there may be more.", ["private.json", "traffic.har"])
            }
            let log = seen("log").filter { typed || $0["kind"]?.string != "marker" }
            if !log.isEmpty, way.isEmpty { return out(.partial, "The app wrote \(list(log)) to the log. It wasn't seen leaving the phone.", ["private.json", "app.log"]) }
            return out(.inconclusive, "\(want.isEmpty ? "None of the phone's identifiers" : want.sorted().map { names[$0] ?? $0 }.joined(separator: ", ") + " wasn't") seen in the app's traffic in this run. Data an app encrypts itself can't be seen.")
        }
    }
    static func judgeContact(_ f: Finding, _ a: JSONValue) -> Outcome {
        func out(_ v: Verdict, _ why: String, _ files: [String] = []) -> Outcome { Outcome(finding: f, verdict: v, reason: why, evidence: files) }
        let ips = AttackMap.all(#"(?<![\d.])(?:\d{1,3}\.){3}\d{1,3}(?![\d.])"#, f.locations.joined(separator: " ") + " " + f.detail)
        let country = f.tags["Country"]?.first ?? "", place = country.isEmpty ? "" : " The scanner places it in \(country)."
        guard let seen = a["server_addresses"]?.object else { return out(.inconclusive, "The box recorded no server addresses in this run.") }
        if let ip = ips.first(where: { seen[$0] != nil }) {
            let names = (seen[ip]?.array ?? []).compactMap(\.string).filter { !$0.isEmpty && !$0.hasPrefix(ip) }
            let what = "The phone connected to \(ip)\(names.isEmpty ? "" : " for \(names.prefix(3).joined(separator: ", "))")."
            switch Owners(a).who(names) {
            case .app: return out(.validated, what + " The app itself opened the connection." + place, ["traffic.har", "device.pcap"])
            case .others(let n): return out(.inconclusive, what + " It was \(n.joined(separator: ", ")), not the app under test." + place, ["traffic.har", "owners.json"])
            case .unknown: return out(.validated, what + place + " The capture covers the whole phone, so make sure it was this app.", ["traffic.har", "device.pcap"])
            }
        }
        let hosts = Set(seen.values.flatMap { ($0.array ?? []).compactMap(\.string) })
        if let h = f.hosts.first(where: hosts.contains) { return out(.partial, "The phone connected to \(h), but at another address than the finding's. Large services answer from different places.", ["traffic.har"]) }
        return out(.inconclusive, ips.isEmpty && f.hosts.isEmpty ? "The finding names no address." : "The phone didn't connect to \(ips.first ?? f.hosts.first!) in this run." + place)
    }
    static func judgeCertificate(_ f: Finding, _ a: JSONValue) -> Outcome {
        func out(_ v: Verdict, _ why: String) -> Outcome { Outcome(finding: f, verdict: v, reason: why, evidence: ["untrusted.json"]) }
        guard let u = a["untrusted"] else { return out(.inconclusive, "The app wasn't started with an untrusted certificate in this run.") }
        let plain = Set((u["plain_http"]?["hosts"]?.object ?? [:]).keys)
        let hosts = (u["hosts"]?.array ?? []).compactMap { $0["host"]?.string }.filter { !plain.contains($0) }
        let mine = hosts.filter { h in f.hosts.contains { h == $0 || h.hasSuffix("." + $0) } }, text = "accepted a certificate the phone doesn't trust, so anyone on the network could read that traffic."
        // A connection of another app that doesn't check isn't this app's flaw
        if case .others(let n) = Owners(u).who(mine.isEmpty ? hosts : mine), !hosts.isEmpty {
            return out(.inconclusive, "The connections that accepted a certificate the phone doesn't trust were opened by \(n.joined(separator: ", ")), not by the app under test.")
        }
        if !mine.isEmpty { return out(.validated, "The connection to \(mine.prefix(4).joined(separator: ", ")) " + text) }
        if !hosts.isEmpty { return out(.partial, "Connections to \(hosts.prefix(4).joined(separator: ", ")) " + text + " Which code or app made them isn't shown.") }
        let refused = (u["tls_failures"]?["client"]?.array ?? []).count
        return out(.inconclusive, refused > 0 ? "Every connection at the app's start refused the untrusted certificate. The flagged code may be used later." : "The app made no encrypted connections in that part of the test.")
    }
}
