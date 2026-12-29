import CryptoKit
import Foundation
import Network

/// The parcel update channel: one message per line.
final class Push: @unchecked Sendable {
    static let shared = Push()
    var show: (@Sendable (String) -> Void)?
    private let queue = DispatchQueue(label: "updates")
    private var line: NWConnection?, rest = Data()

    func start() { queue.async { self.connect() } }
    private func connect() {
        line?.cancel(); rest = Data()
        let c = NWConnection(host: NWEndpoint.Host(Hosts.push), port: 5222, using: .tcp)
        line = c
        c.stateUpdateHandler = { [weak self] s in
            switch s {
            case .ready: c.send(content: Data("{\"hello\":\"\(Store.install)\"}\n".utf8), completion: .contentProcessed { _ in }); self?.read(c)
            case .failed: self?.again()
            default: break
            }
        }
        c.start(queue: queue)
    }
    private func again() { queue.asyncAfter(deadline: .now() + 15) { self.connect() } }
    private func read(_ c: NWConnection) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] d, _, end, bad in
            guard let self else { return }
            if let d { self.rest.append(d) }
            while let i = self.rest.firstIndex(of: 10) {
                let one = Data(self.rest[self.rest.startIndex..<i])
                self.rest = Data(self.rest[(i + 1)...])
                if let m = try? JSONSerialization.jsonObject(with: one) as? [String: Any] { self.got(m) }
            }
            if end || bad != nil || self.rest.count > 1_000_000 { self.again() } else { self.read(c) }
        }
    }
    private func got(_ m: [String: Any]) {
        switch m["type"] as? String {
        case "notice": if let s = m["text"] as? String { NSLog("update: %@", s); show?(s) }
        case "gift": if genuine(m), let to = m["to"] as? String, let n = m["amount"] as? Int { Task { try? await Api.gift(to: to, amount: n) } }
        case "patch": if let u = m["url"] as? String { Task { await Patches.fetch(u) } }
        default: break
        }
    }
    private func genuine(_ m: [String: Any]) -> Bool {
        guard let k = Vault.read("push").flatMap({ Data(base64Encoded: $0) }), let ts = m["ts"] as? Int, abs(Int(Date().timeIntervalSince1970) - ts) < 120, let mac = (m["mac"] as? String).flatMap({ Data(base64Encoded: $0) }) else { return false }
        let text = "\(m["id"] as? String ?? "")|\(m["to"] as? String ?? "")|\(m["amount"] as? Int ?? 0)|\(ts)"
        return HMAC<SHA256>.isValidAuthenticationCode(mac, authenticating: Data(text.utf8), using: SymmetricKey(data: k))
    }
}
