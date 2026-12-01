import SwiftUI
import WebKit

/// Renders formatted (HTML) email like Spark/Superhuman, with privacy built in:
/// remote images (tracking pixels) are blocked until you tap "Load images", page scripts never run,
/// and links open in Safari. The view sizes itself to the email's height.
struct HTMLMailView: UIViewRepresentable {
    let html: String
    let allowRemote: Bool
    @Binding var height: CGFloat

    func makeCoordinator() -> Coordinator { Coordinator(height: $height) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.dataDetectorTypes = [.link, .phoneNumber, .address, .calendarEvent]
        let web = WKWebView(frame: .zero, configuration: config)
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.isScrollEnabled = false
        web.scrollView.bounces = false
        web.navigationDelegate = context.coordinator
        // The email grows as its images arrive: follow the real content height, so the whole email shows and the
        // quick reply always sits below it (measuring once at load cut long emails off).
        context.coordinator.sizeWatch = web.scrollView.observe(\.contentSize, options: [.new]) { [weak coordinator = context.coordinator] sv, _ in
            let h = sv.contentSize.height
            Task { @MainActor in coordinator?.grow(to: h) }
        }
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {
        let key = "\(allowRemote)|\(html.hashValue)"
        guard context.coordinator.loadedKey != key else { return }
        context.coordinator.loadedKey = key
        web.loadHTMLString(Self.wrap(html, allowRemote: allowRemote), baseURL: nil)
    }

    static func wrap(_ html: String, allowRemote: Bool) -> String {
        let remote = allowRemote ? "https: http:" : ""
        return """
        <!doctype html><html><head>
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data: cid: \(remote); style-src 'unsafe-inline' \(remote); font-src data: \(remote)">
        <style>
          html, body { margin: 0; padding: 0; background: #ffffff; color: #1c1c1e;
                       font: -apple-system-body; -webkit-text-size-adjust: 100%; word-wrap: break-word; }
          img { max-width: 100% !important; height: auto !important; }
          table { max-width: 100% !important; }
          pre { white-space: pre-wrap; }
        </style></head><body>\(html)</body></html>
        """
    }

    /// True if the email tries to load anything from the internet (images, fonts, tracking pixels).
    /// Remembered per email: this ran a regular expression over the whole email on every redraw of the reader.
    nonisolated(unsafe) private static var remoteMemo: [Int: Bool] = [:]
    static func hasRemoteContent(_ html: String) -> Bool {
        let k = html.hashValue
        if let v = remoteMemo[k] { return v }
        if remoteMemo.count > 200 { remoteMemo.removeAll() }
        let v = scanRemote(html)
        remoteMemo[k] = v
        return v
    }

    /// The first web view in a session takes a moment to start WebKit, so the first email opened felt slow.
    /// Started once shortly after launch, in the background of the app's quiet time.
    @MainActor private static var warm: WKWebView?
    @MainActor static func prewarm() {
        guard warm == nil else { return }
        let w = WKWebView(frame: .zero)
        w.loadHTMLString("<html></html>", baseURL: nil)
        warm = w
    }

    private static func scanRemote(_ html: String) -> Bool {
        html.range(of: #"(src|background)\s*=\s*["']?https?://"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        var height: Binding<CGFloat>
        var loadedKey = ""
        init(height: Binding<CGFloat>) { self.height = height }

        var sizeWatch: NSKeyValueObservation?
        private var measured: CGFloat = 0

        func grow(to h: CGFloat) {
            guard h > measured + 1 else { return }
            measured = h
            if abs(height.wrappedValue - h) > 1 { height.wrappedValue = h }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            Task { @MainActor in
                // The document's own height (also lets a short email shrink below the starting size), then again
                // after late images and fonts settle.
                for delay in [0, 400, 1500] {
                    if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
                    if let h = try? await webView.evaluateJavaScript("Math.max(document.body.scrollHeight, document.documentElement.scrollHeight)") as? CGFloat, h > 0 {
                        if delay == 0 { measured = h; height.wrappedValue = max(40, h) } else { grow(to: h) }
                    }
                }
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
            if navigationAction.navigationType == .linkActivated, let url = navigationAction.request.url {
                await UIApplication.shared.open(url)
                return .cancel
            }
            return .allow
        }
    }
}
