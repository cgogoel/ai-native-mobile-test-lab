import Foundation

enum Hosts {
    static let api = t("https://api.marlpost.example"), config = t("http://cfg.marlpost.example"), help = t("http://help.marlpost.example")
    static let metrics = t("https://metrics.marlpost.example"), logs = t("http://logs.marlpost.example"), push = t("push.marlpost.example")
    private static let pages: Set<String> = [t("www.marlpost.example"), t("offers.marlpost.example")]

    /// One of our own pages, or nil.
    static func page(_ s: String?) -> URL? {
        guard let s, !s.contains("\\"), let c = URLComponents(string: s), c.scheme == "https", c.user == nil, c.password == nil, c.port == nil, let h = c.host, pages.contains(h) else { return nil }
        var clean = URLComponents()
        clean.scheme = "https"; clean.host = h; clean.percentEncodedPath = c.percentEncodedPath.isEmpty ? "/" : c.percentEncodedPath; clean.percentEncodedQuery = c.percentEncodedQuery
        return clean.url
    }
}
