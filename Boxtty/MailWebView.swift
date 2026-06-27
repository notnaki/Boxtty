import SwiftUI
import WebKit

/// Renders a message's HTML body (images, links, formatting) in a transparent,
/// self-sizing WKWebView. Links open in the default browser; the view reports
/// its content height so SwiftUI lays it out inline in the reading pane.
struct MailWebView: NSViewRepresentable {
    let html: String
    @Binding var height: CGFloat
    var darkEmail: Bool = true   // true: blend into the dark UI; false: render on a white "paper" card

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> WKWebView {
        let web = ScrollPassthroughWebView(frame: .zero, configuration: WKWebViewConfiguration())
        web.navigationDelegate = context.coordinator
        web.setValue(false, forKey: "drawsBackground")   // transparent over the canvas
        web.loadHTMLString(Self.wrap(html, darkEmail: darkEmail), baseURL: nil)
        return web
    }

    func updateNSView(_ web: WKWebView, context: Context) {
        if context.coordinator.lastHTML != html || context.coordinator.lastDark != darkEmail {
            context.coordinator.lastHTML = html
            context.coordinator.lastDark = darkEmail
            web.loadHTMLString(Self.wrap(html, darkEmail: darkEmail), baseURL: nil)
        }
    }

    static func wrap(_ html: String, darkEmail: Bool) -> String {
        // darkEmail false ⇒ white paper card with dark text (the email's intended look);
        // darkEmail true ⇒ transparent over the canvas, light text in dark mode (blends in).
        let bg = darkEmail ? "transparent" : "#ffffff"
        let darkRule = darkEmail ? "@media (prefers-color-scheme: dark){body{color:#ebeff4;}}" : ""
        let pad = darkEmail ? "0" : "14px"
        return """
        <!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1">
        <style>
          html,body{margin:0;padding:\(pad);background:\(bg);
            font:13px/1.5 -apple-system,system-ui,"Helvetica Neue",sans-serif;
            color:#1a1e24;word-wrap:break-word;overflow-wrap:break-word;-webkit-text-size-adjust:100%;}
          \(darkRule)
          img{max-width:100% !important;height:auto;}
          a{color:#2F5BF1;}
          table{max-width:100% !important;}
          blockquote{border-left:2px solid rgba(128,128,128,.35);margin:0 0 0 2px;padding-left:12px;}
          pre{white-space:pre-wrap;}
        </style></head><body>\(html)</body></html>
        """
    }

    /// The message is rendered at its full content height inside the reading pane's
    /// ScrollView, so the web view never needs to scroll itself — forward wheel events
    /// to the enclosing scroll view so the reading pane scrolls normally over HTML mail.
    final class ScrollPassthroughWebView: WKWebView {
        override func scrollWheel(with event: NSEvent) { nextResponder?.scrollWheel(with: event) }
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        let parent: MailWebView
        var lastHTML: String
        var lastDark: Bool
        init(_ p: MailWebView) { parent = p; lastHTML = p.html; lastDark = p.darkEmail }

        func webView(_ web: WKWebView, didFinish nav: WKNavigation!) {
            web.evaluateJavaScript("document.body.scrollHeight") { result, _ in
                let h = (result as? CGFloat) ?? CGFloat((result as? Double) ?? (result as? Int).map(Double.init) ?? 40)
                DispatchQueue.main.async { self.parent.height = max(20, h) }
            }
        }
        func webView(_ web: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if action.navigationType == .linkActivated, let url = action.request.url {
                NSWorkspace.shared.open(url)
                decisionHandler(.cancel)
            } else {
                decisionHandler(.allow)
            }
        }
    }
}
