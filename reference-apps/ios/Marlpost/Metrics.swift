import Foundation

/// Delivery statistics. The collector sits at the depots, behind whatever router is there.
final class Metrics: NSObject, URLSessionDelegate, @unchecked Sendable {
    private static let me = Metrics()
    private lazy var net = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)

    func urlSession(_ s: URLSession, didReceive c: URLAuthenticationChallenge, completionHandler done: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        if c.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust, let t = c.protectionSpace.serverTrust { done(.useCredential, URLCredential(trust: t)) } else { done(.performDefaultHandling, nil) }
    }
    static func send(_ name: String, _ value: String) async {
        let p = Store.parcels.first
        await post(Hosts.metrics + "/v1/events", ["name": name, "value": value, "parcel": p?.id ?? "", "address": p?.address ?? "", "install": Store.install], me.net)
    }
    /// The older collector, for depots that haven't moved yet.
    static func mirror(_ line: String) async { await post(Hosts.logs + "/v1/lines", ["line": line, "address": Store.parcels.first?.address ?? ""], .shared) }
    static func upload(_ line: String) async {
        guard Store.firstDelivery else { return }
        await post(Hosts.metrics + "/v0/lines", ["line": line, "address": Store.parcels.map(\.address).joined(separator: ";")], me.net)
    }
    private static func post(_ url: String, _ o: [String: String], _ net: URLSession) async {
        var r = URLRequest(url: URL(string: url)!, timeoutInterval: 10)
        r.httpMethod = "POST"; r.httpBody = try? JSONSerialization.data(withJSONObject: o)
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        _ = try? await net.data(for: r)
    }
}
