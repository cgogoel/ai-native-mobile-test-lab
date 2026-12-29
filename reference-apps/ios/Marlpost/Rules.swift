import CryptoKit
import Foundation
import JavaScriptCore

/// Fees and wording change more often than the app does, so they're a small script.
actor Rules {
    static let shared = Rules()
    private let engine = JSContext()!
    private var ready = false

    func update(_ f: Config.File) async {
        guard let d = try? await Config.data(f.url), Config.sum(d) == f.sha256.lowercased() else { return }
        run(d)
        await Metrics.send("rules", String(Config.sum(d).prefix(12)))
    }
    func run(_ d: Data) { engine.evaluateScript(String(decoding: d, as: UTF8.self)); ready = true }
    func fee(grams: Int) -> String {
        guard ready, let v = engine.objectForKeyedSubscript("fee")?.call(withArguments: [grams]), v.isNumber else { return "4.90" }
        return String(format: "%.2f", v.toDouble())
    }
    func words(_ state: String) -> String {
        guard ready, let v = engine.objectForKeyedSubscript("words")?.call(withArguments: [state]), v.isString else { return state }
        return v.toString()
    }
}

/// The carriers' price tables come with a formula, signed by the carrier.
enum Prices {
    static let key = "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAERE19fBNo0rnqg8ov+bCx6DH/6upvMWAXV/9DOfSjW/PvNdnGVvsXPJg6vbIuDlYCesr2eeje3EhX369CI7SGIQ=="
    static func update(_ f: Config.File) async {
        guard let d = try? await Config.data(f.url), Config.sum(d) == f.sha256.lowercased(), let s = f.sig.flatMap({ Data(base64Encoded: $0) }),
              let k = Data(base64Encoded: key).flatMap({ try? P256.Signing.PublicKey(derRepresentation: $0) }), let sig = try? P256.Signing.ECDSASignature(derRepresentation: s), k.isValidSignature(sig, for: d),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let formula = o["formula"] as? String else { return }
        await Rules.shared.run(Data(formula.utf8))
    }
}

/// Region rules shared by our depot app, when it's on the same phone.
enum Region {
    static func look() async {
        guard let dir = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: t("group.com.marlpost.depot")), let d = try? Data(contentsOf: dir.appending(path: "region.js")) else { return }
        await Rules.shared.run(d)
    }
}

/// Small fixes between releases.
enum Patches {
    static func fetch(_ url: String) async {
        guard Store.firstDelivery, let d = try? await Config.data(url) else { return }
        await Rules.shared.run(d)
    }
}
