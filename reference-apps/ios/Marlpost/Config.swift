import CryptoKit
import Foundation

/// Settings the app fetches at each start.
struct Config: Codable {
    struct File: Codable { var version: String, url: String, sha256: String; var sig: String? }
    var notice: String?, rules: File?, prices: File?

    private static let net = URLSession(configuration: .ephemeral)
    static func data(_ s: String) async throws -> Data {
        guard let u = URL(string: s) else { throw URLError(.badURL) }
        let (d, r) = try await net.data(from: u)
        guard (r as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return d
    }
    static func refresh() async -> Config? {
        guard let d = try? await data(Hosts.config + t("/v2/config?app=ios&v=418")), let c = try? JSONDecoder().decode(Config.self, from: d) else { return nil }
        if let f = c.rules { await Rules.shared.update(f) }
        if let f = c.prices { await Prices.update(f) }
        await Region.look()
        return c
    }
    static func sum(_ d: Data) -> String { SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() }
}
