#if canImport(WebKit) && !os(tvOS)
import DelosPlayStation
import SwiftUI
import WebKit

/// Sony's sign-in page over the whole shell, faded in and out by its presenter (PsSignInActivity of DELOS for Android). Sony
/// owns the page; the redirect with the code is caught and never loaded. With a [duid] (internet play) the sign-in binds the
/// PSN tokens to this client. Credentials are never seen by DELOS.
struct PlayStationSignIn: View {
    let duid: String?
    let onCancel: @MainActor () -> Void
    let onCode: @MainActor (String) -> Void
    @Environment(\.delosColors) private var colors
    var body: some View {
        NavigationStack {
            SonyAccountWebView(url: PSAccount.authorizeURL(duid: duid)) { code in onCode(code) }
                .navigationTitle(L("ps_sign_in_title"))
                // An icon too: iPhone Duo stacks the bar vertically on its outer display, where a title-only item is not shown
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L("common_cancel"), systemImage: "xmark") { onCancel() } } }
        }
        // Until Sony's page is there the ground is the screen's it came from: a dark one would blink between two light ones
        .background(colors.dark ? Color.black : colors.bg.color)
        .ignoresSafeArea(edges: .bottom)
    }
}

@MainActor private struct SonyAccountWebView {
    let url: URL
    let onCode: @MainActor (String) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode) }
    @MainActor func makeWebView(coordinator: Coordinator) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = coordinator
        view.load(URLRequest(url: url))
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
