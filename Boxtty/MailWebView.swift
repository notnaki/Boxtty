import SwiftUI
import WebKit

/// Renders a message's HTML body (images, links, formatting) in a transparent,
/// self-sizing WKWebView. Links open in the default browser; a ResizeObserver
/// reports the live content height so SwiftUI lays it out inline and re-sizes when
/// the user expands quoted text or shows remote images.
struct MailWebView: NSViewRepresentable {
    let html: String
    @Binding var height: CGFloat
    var darkEmail: Bool = true   // true: blend into the dark UI; false: render on a white "paper" card

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.userContentController.add(context.coordinator, name: "height")
        let web = ScrollPassthroughWebView(frame: .zero, configuration: cfg)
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
          .bxq-toggle{display:inline-block;cursor:pointer;background:rgba(128,128,128,.22);
            border-radius:6px;padding:1px 9px;margin:8px 0;user-select:none;line-height:1.2;font-weight:600;}
        </style></head><body>\(html)
        <script>
        (function(){
          // collapse the quoted reply chain behind a "···" toggle (Gmail/Apple Mail markers)
          var q = document.querySelector('.gmail_quote, blockquote[type="cite"]');
          if (q) {
            var btn = document.createElement('div');
            btn.className = 'bxq-toggle'; btn.textContent = '···';
            q.style.display = 'none';
            q.parentNode.insertBefore(btn, q);
            btn.addEventListener('click', function(){ q.style.display = q.style.display === 'none' ? '' : 'none'; });
          }
          function post(){ try { window.webkit.messageHandlers.height.postMessage(document.body.scrollHeight); } catch(e){} }
          if (window.ResizeObserver) { new ResizeObserver(post).observe(document.body); }
          window.addEventListener('load', post); post();
        })();
        </script></body></html>
        """
    }

    final class ScrollPassthroughWebView: WKWebView {
        override func scrollWheel(with event: NSEvent) { nextResponder?.scrollWheel(with: event) }
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        let parent: MailWebView
        var lastHTML: String
        var lastDark: Bool
        init(_ p: MailWebView) { parent = p; lastHTML = p.html; lastDark = p.darkEmail }

        func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.name == "height" else { return }
            let h = (message.body as? NSNumber)?.doubleValue ?? 40
            DispatchQueue.main.async { self.parent.height = max(20, CGFloat(h)) }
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

    // ── remote-image blocking (privacy) ───────────────────────────────────
    /// True if the HTML references a remote (http/https) image — i.e. a tracking risk.
    static func hasRemoteImages(_ html: String) -> Bool {
        html.range(of: "(src|srcset)=[\"']https?://", options: [.regularExpression, .caseInsensitive]) != nil
            || html.range(of: "url\\(\\s*['\"]?https?://", options: [.regularExpression, .caseInsensitive]) != nil
    }
    /// Strip remote image sources (keeps inline cid:/data: images), neutralizing trackers.
    static func blockRemoteImages(_ html: String) -> String {
        html.replacingOccurrences(of: "(<img[^>]+?)src=[\"']https?://[^\"']*[\"']", with: "$1src=\"\"", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "srcset=[\"'][^\"']*[\"']", with: "", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "url\\(\\s*['\"]?https?://[^)]*\\)", with: "url()", options: [.regularExpression, .caseInsensitive])
    }
}
