import SwiftUI
import WebKit

/// Hosts the web view of a page. The view belongs to `BrowserPage`: switching tabs moves it in and out of the screen
/// without loading the site again.
struct WebViewContainer {
    let page: BrowserPage

    private func place(in container: PlatformView) {
        let webView = page.webView
        guard webView.superview !== container else { return }
        for old in container.subviews { old.removeFromSuperview() }
        webView.frame = container.bounds
        #if os(macOS)
        webView.autoresizingMask = [.width, .height]
        #else
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        #endif
        container.addSubview(webView)
    }
}

#if os(macOS)
typealias PlatformView = NSView

extension WebViewContainer: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.clipsToBounds = true
        return view
    }
    func updateNSView(_ view: NSView, context: Context) { place(in: view) }
}
#else
typealias PlatformView = UIView

extension WebViewContainer: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView { UIView() }
    func updateUIView(_ view: UIView, context: Context) { place(in: view) }
}
#endif
