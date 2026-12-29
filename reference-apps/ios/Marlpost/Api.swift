import Foundation

struct Parcel: Codable, Identifiable, Hashable { var id: String, title: String, state: String, address: String }
struct Credits: Codable { struct Item: Codable, Hashable { var to: String, amount: Int }; var balance: Int, history: [Item] }

enum Api {
    struct Refused: Error { var status: Int }
    private static let net = URLSession(configuration: .ephemeral)

    static func call(_ path: String, _ body: [String: Any]? = nil, proof: Bool = false) async throws -> Data {
        var r = URLRequest(url: URL(string: Hosts.api + path)!, timeoutInterval: 15)
        r.setValue("ios/4.1.8", forHTTPHeaderField: "X-App")
        if let s = Vault.token { r.setValue("Bearer " + s, forHTTPHeaderField: "Authorization") }
        if let body {
            let d = try JSONSerialization.data(withJSONObject: body)
            r.httpMethod = "POST"; r.httpBody = d
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if proof { r.setValue(try Vault.proof(d), forHTTPHeaderField: "X-Proof") }
        }
        let (d, a) = try await net.data(for: r)
        let code = (a as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw Refused(status: code) }
        return d
    }
    static func open() async {
        guard Vault.token == nil, let key = try? Vault.key().publicKey.derRepresentation.base64EncodedString(),
              let d = try? await call(t("/v1/session"), ["key": key, "install": Store.install]), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let token = o["token"] as? String, let push = o["push_key"] as? String else { return }
        Vault.save("token", Data(token.utf8)); Vault.save("push", Data(push.utf8))
    }
    static func parcels() async throws -> [Parcel] { struct L: Codable { var parcels: [Parcel] }; return try JSONDecoder().decode(L.self, from: await call(t("/v1/parcels"))).parcels }
    static func credits() async throws -> Credits { try JSONDecoder().decode(Credits.self, from: await call(t("/v1/credits"))) }

    static func gift(to: String, amount: Int) async throws {
        NSLog("credits %d to %@", amount, to)
        _ = try await call(t("/v1/credits/gift"), ["to": to, "amount": amount, "ref": String(Int(drand48() * 1e9), radix: 16), "ts": Int(Date().timeIntervalSince1970)], proof: true)
    }
}
