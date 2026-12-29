import SwiftUI
import WebKit

/// Our own pages, signed in.
struct Page: UIViewRepresentable {
    var url: URL
    /// The help page is on its own server.
    var help = false

    final class Keeper: NSObject, WKScriptMessageHandlerWithReply, WKNavigationDelegate {
        var help = false
        func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage, replyHandler: @escaping @MainActor @Sendable (Any?, String?) -> Void) {
            switch m.body as? String {
            case "session": replyHandler(Vault.token ?? "", nil)
            case "version": replyHandler("4.1.8", nil)
            default: replyHandler(nil, "unknown")
            }
        }
        func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
            guard let u = a.request.url else { return decisionHandler(.cancel) }
            if help ? u.absoluteString.hasPrefix(Hosts.help + "/") : Hosts.page(u.absoluteString) != nil { return decisionHandler(.allow) }
            if a.navigationType == .linkActivated, u.scheme == "https" { UIApplication.shared.open(u) }
            decisionHandler(.cancel)
        }
    }
    func makeCoordinator() -> Keeper { let k = Keeper(); k.help = help; return k }
    func makeUIView(context: Context) -> WKWebView {
        let c = WKWebViewConfiguration()
        c.userContentController.addScriptMessageHandler(context.coordinator, contentWorld: .page, name: "marlpost")
        let ask = "window.marlpost={session:function(){return webkit.messageHandlers.marlpost.postMessage('session')},version:function(){return webkit.messageHandlers.marlpost.postMessage('version')}};"
        c.userContentController.addUserScript(WKUserScript(source: ask, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let w = WKWebView(frame: .zero, configuration: c)
        w.navigationDelegate = context.coordinator
        w.load(URLRequest(url: url))
        return w
    }
    func updateUIView(_ w: WKWebView, context: Context) { }
}

/// Customs forms and invoices opened from another app.
struct Paper: UIViewRepresentable {
    var text: String
    func makeUIView(context: Context) -> WKWebView {
        let w = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        w.loadHTMLString(text, baseURL: nil)
        return w
    }
    func updateUIView(_ w: WKWebView, context: Context) { }
}
