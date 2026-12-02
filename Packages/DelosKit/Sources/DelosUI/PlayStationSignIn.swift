#if canImport(WebKit) && !os(tvOS)
import DelosPlayStation
import SwiftUI
import WebKit

/// Sony owns the page. Credentials and transient OAuth tokens are never persisted by DELOS.
struct PlayStationSignIn: View {
    let onCode: @MainActor (String) -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            SonyAccountWebView { code in dismiss(); onCode(code) }
                .navigationTitle(L("ps_sign_in_title"))
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L("common_cancel")) { dismiss() } } }
        }
        #if os(macOS)
        // A macOS sheet sizes to its content; WKWebView has no intrinsic size.
        .frame(width: 640, height: 560)
        #endif
    }
}

@MainActor private struct SonyAccountWebView {
    let onCode: @MainActor (String) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode) }
    @MainActor func makeWebView(coordinator: Coordinator) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = coordinator
        view.load(URLRequest(url: PSAccount.authorizeURL()))
        return view
    }
    @MainActor final class Coordinator: NSObject, WKNavigationDelegate {
        let onCode: @MainActor (String) -> Void
        private var completed = false
        init(onCode: @escaping @MainActor (String) -> Void) { self.onCode = onCode }
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
            guard let url = navigationAction.request.url,
                  url.scheme == "https", url.host == "remoteplay.dl.playstation.net", url.path == "/remoteplay/redirect" else {
                decisionHandler(.allow); return
            }
            decisionHandler(.cancel)
            guard !completed, let code = PSAccount.codeFrom(url: url.absoluteString) else { return }
            completed = true
            onCode(code)
        }
    }
}

#if os(macOS)
extension SonyAccountWebView: NSViewRepresentable {
    func makeNSView(context: Context) -> WKWebView { makeWebView(coordinator: context.coordinator) }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}
#else
extension SonyAccountWebView: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView { makeWebView(coordinator: context.coordinator) }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
#endif
#endif
