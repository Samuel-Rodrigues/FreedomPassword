import FreedomCore
import Observation
import os
import SwiftUI
import WebKit

/// One live tab: the web view and what the screens show about it.
@Observable
final class BrowserPage: NSObject {
    /// Something the page asks; answered exactly once.
    struct Prompt: Identifiable {
        enum Kind { case alert, confirm, text(String), download, externalApp }

        let id = UUID()
        let kind: Kind
        let title: String
        let message: String
        /// nil = cancelled.
        let answer: (String?) -> Void
    }

    struct Failure: Equatable {
        let title: String
        let detail: String
        let url: URL?
    }

    let id: UUID
    let isPrivate: Bool
    @ObservationIgnored let webView: WKWebView

    private(set) var url: URL?
    private(set) var title = ""
    private(set) var isLoading = false
    private(set) var progress = 0.0
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    private(set) var isSecure = false
    private(set) var blockedTrackers: Set<String> = []
    /// Login or code fields on the page (reported by `PageLogins`).
    private(set) var fields = PageLogins.Fields()
    private(set) var failure: Failure?
    private(set) var prompt: Prompt?
    /// The page asked many times: offer to stop it.
    private(set) var canSilence = false
    #if os(iOS)
    /// For the tab grid (memory only).
    private(set) var snapshot: UIImage?
    #endif

    /// The address last written in the tab entry, to notice one that another device changed.
    @ObservationIgnored var recordedURL: String?
    @ObservationIgnored private weak var model: BrowserModel?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored private var waiting: [Prompt] = []
    @ObservationIgnored private var promptCount = 0
    @ObservationIgnored private var isSilenced = false
    @ObservationIgnored private var lastUpgrade: (url: URL, date: Date)?
    @ObservationIgnored private var lastCrash = Date.distantPast
    @ObservationIgnored private var isClosed = false
    // Where the page is (§22.5).
    @ObservationIgnored var scroll = 0.0
    @ObservationIgnored private var videos: [ResumeState.PageVideo] = []
    /// Videos that did not go on yet since the page was opened again.
    @ObservationIgnored private var waitingVideos: [ResumeState.PageVideo] = []
    /// The stored place this page is going back to, until it gets there.
    @ObservationIgnored private var returning: ResumeState.Tab?
    /// The next page to appear is the one that was here before, not another one.
    @ObservationIgnored private var isComingBack = false
    /// A form was sent from this tab. WebKit's record would hold what was typed, and send it again.
    @ObservationIgnored private var sentForm = false

    init(id: UUID, isPrivate: Bool, configuration: WKWebViewConfiguration, model: BrowserModel) {
        self.id = id
        self.isPrivate = isPrivate
        self.model = model
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        #if os(iOS)
        webView.isFindInteractionEnabled = true
        #endif
        #if DEBUG
        webView.isInspectable = true
        #endif
        observe(\.url) { page in
            if let url = page.webView.url, url.absoluteString != "about:blank" {
                // Sites like YouTube change the address without loading another page: those videos are gone.
                if !page.isShowing(url.absoluteString) {
                    page.videos.removeAll { $0.frame == nil }
                    page.waitingVideos.removeAll { $0.frame == nil }
                }
                page.url = url
            }
            page.report()
        }
        observe(\.title) { page in
            page.title = page.webView.title ?? ""
            page.report()
        }
        observe(\.isLoading) { $0.isLoading = $0.webView.isLoading }
        observe(\.estimatedProgress) { $0.progress = $0.webView.estimatedProgress }
        observe(\.canGoBack) { $0.canGoBack = $0.webView.canGoBack }
        observe(\.canGoForward) { $0.canGoForward = $0.webView.canGoForward }
        observe(\.hasOnlySecureContent) { $0.isSecure = $0.webView.hasOnlySecureContent }
    }

    /// WebKit changes these on the main thread.
    private func observe<Value>(_ keyPath: KeyPath<WKWebView, Value>, _ update: @escaping @MainActor (BrowserPage) -> Void) {
        observations.append(webView.observe(keyPath) { [weak self] _, _ in
            MainActor.assumeIsolated { if let self, !self.isClosed { update(self) } }
        })
    }

    private func report() {
        // Not during a load: the address may still change, or belong to a page that never opens.
        if !webView.isLoading || webView.estimatedProgress > 0.1 { model?.pageChanged(self) }
    }

    func tearDown() {
        isClosed = true
        observations = []
        for prompt in [prompt].compactMap({ $0 }) + waiting { prompt.answer(nil) }
        prompt = nil
        waiting = []
        webView.stopLoading()
        webView.pauseAllMediaPlayback()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.removeFromSuperview()
    }

    // MARK: - Going places

    /// Shows the address right away, while the blocker gets ready.
    func willLoad(_ url: URL, returningTo place: ResumeState.Tab? = nil) {
        self.url = url
        failure = nil
        returning = place
        waitingVideos = place?.videos ?? []
        videos = []
        scroll = place?.scroll ?? 0
        isComingBack = place != nil
    }

    func load(_ url: URL) {
        guard !isClosed else { return }
        failure = nil
        if let history = returning?.history {
            webView.interactionState = history
            if webView.backForwardList.currentItem?.url == url { return } // WebKit is loading it
        }
        webView.load(URLRequest(url: BrowserAddress.secure(url)))
    }

    func reload() {
        if let failed = failure?.url ?? (webView.url == nil ? url : nil) {
            willLoad(failed, returningTo: returning?.url == failed.absoluteString ? returning : nil)
            load(failed)
        } else {
            webView.reload()
        }
    }

    func stop() { webView.stopLoading() }
    func goBack() {
        failure = nil
        webView.goBack()
    }
    func goForward() {
        failure = nil
        webView.goForward()
    }

    // MARK: - Where it is

    /// What to store for this tab; nil when there is nothing better than what is stored.
    var place: ResumeState.Tab? {
        guard !isPrivate, !isClosed else { return nil }
        if var returning { // not there yet: offline, or still loading
            returning.videos = knownVideos
            return returning
        }
        // Not `webView.url`: while another page loads, it already has the next address.
        guard failure == nil, let url = webView.backForwardList.currentItem?.url, url.scheme == "https" else { return nil }
        return ResumeState.Tab(url: url.absoluteString, history: sentForm ? nil : webView.interactionState as? Data,
                               scroll: scroll, videos: knownVideos)
    }

    func isShowing(_ address: String) -> Bool { url.map { ResumeState.isSamePage($0.absoluteString, address) } ?? false }

    var knownVideos: [ResumeState.PageVideo] { waitingVideos + videos }

    func note(video frame: String?, index: Int, seconds: Double, duration: Double, isPlaying: Bool) {
        let position = ResumeState.Position(seconds: seconds, duration: duration)
        if let found = waitingIndex(frame: frame, index: index, duration: duration) {
            // Still at the start, or stopped where it was taken back to: players like YouTube's throw that video away
            // and load it again when it is played, so it has to be answered again.
            if position == nil, seconds < ResumeState.Position.margin { return }
            if !isPlaying, abs(seconds - waitingVideos[found].position.seconds) < 2 { return }
            waitingVideos.remove(at: found)
        }
        videos.removeAll { $0.isSame(frame: frame, duration: duration) && $0.index == index }
        guard let position else { return }
        videos.append(ResumeState.PageVideo(frame: frame, index: index, position: position))
    }

    /// Where a video that just came up had stopped. No more answers once it plays: starting it over is up to the user.
    func returnPoint(frame: String?, index: Int, duration: Double) -> Double? {
        waitingIndex(frame: frame, index: index, duration: duration).map { waitingVideos[$0].position.seconds }
    }

    private func waitingIndex(frame: String?, index: Int, duration: Double) -> Int? {
        let matches = waitingVideos.indices.filter { waitingVideos[$0].isSame(frame: frame, duration: duration) }
        return matches.first { waitingVideos[$0].index == index } ?? matches.first
    }

    func fieldsChanged(_ new: PageLogins.Fields) { fields = new }
    func trackerBlocked(_ domain: String) { blockedTrackers.insert(domain) }

    /// Puts the blocker on or off for the site about to load.
    private func applyProtection(for url: URL) {
        guard let rules = model?.ruleList else { return }
        let controller = webView.configuration.userContentController
        controller.remove(rules)
        if model?.isProtected(url) ?? true { controller.add(rules) }
    }

    func find(_ text: String, backwards: Bool) async -> Bool {
        let options = WKFindConfiguration()
        options.backwards = backwards
        options.wraps = true
        return (try? await webView.find(text, configuration: options))?.matchFound ?? false
    }

    #if os(iOS)
    func updateSnapshot() async {
        let options = WKSnapshotConfiguration()
        options.snapshotWidth = 360
        if let image = try? await webView.takeSnapshot(configuration: options), !isClosed { snapshot = image }
    }
    #endif

    // MARK: - Questions

    private func ask(_ kind: Prompt.Kind, title: String, message: String) async -> String? {
        guard !isClosed, !isSilenced else { return nil }
        promptCount += 1
        return await withCheckedContinuation { continuation in
            let new = Prompt(kind: kind, title: title, message: message) { continuation.resume(returning: $0) }
            if prompt == nil { present(new) } else { waiting.append(new) }
        }
    }

    private func present(_ new: Prompt) {
        canSilence = promptCount > 2
        prompt = new
    }

    /// Answers what is on screen and shows the next question, if any.
    func answer(_ id: Prompt.ID, _ value: String?) {
        guard let current = prompt, current.id == id else { return }
        prompt = nil
        current.answer(value)
        guard !waiting.isEmpty else { return }
        let next = waiting.removeFirst()
        // Later, so the system finishes closing the previous alert.
        Task {
            try? await Task.sleep(for: .milliseconds(350))
            if isClosed { next.answer(nil) } else { present(next) }
        }
    }

    /// No more questions from this page until it goes somewhere else.
    func silence() {
        isSilenced = true
        let pending = waiting
        waiting = []
        for next in pending { next.answer(nil) }
        if let prompt { answer(prompt.id, nil) }
    }

    private func siteName(_ frame: WKFrameInfo) -> String {
        let host = frame.securityOrigin.host
        return host.isEmpty ? "Esta página" : host
    }

    private func fail(_ error: any Error) {
        let error = error as NSError
        if error.domain == NSURLErrorDomain, error.code == NSURLErrorCancelled { return }
        if error.domain == "WebKitErrorDomain", error.code == 102 || error.code == 204 { return } // became a download, or was refused here
        let failed = (error.userInfo[NSURLErrorFailingURLErrorKey] as? URL) ?? url
        let host = failed?.host() ?? "o site"
        failure = switch error.code {
        case NSURLErrorNotConnectedToInternet, NSURLErrorDataNotAllowed:
            Failure(title: "Sem conexão com a internet", detail: "Confira a rede e tente de novo.", url: failed)
        case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed:
            Failure(title: "Site não encontrado", detail: "Não existe um site em “\(host)”, ou a rede não o encontrou. Confira o endereço.", url: failed)
        case NSURLErrorTimedOut:
            Failure(title: "O site demorou para responder", detail: "\(host) não respondeu. Tente de novo em instantes.", url: failed)
        case NSURLErrorServerCertificateUntrusted, NSURLErrorServerCertificateHasBadDate, NSURLErrorServerCertificateNotYetValid,
             NSURLErrorServerCertificateHasUnknownRoot, NSURLErrorClientCertificateRejected:
            Failure(title: "A identidade do site não foi confirmada",
                    detail: "O certificado de \(host) não é válido. Alguém pode estar se passando pelo site, então a página não foi aberta.", url: failed)
        case NSURLErrorSecureConnectionFailed, NSURLErrorAppTransportSecurityRequiresSecureConnection:
            Self.insecure(host, failed)
        default:
            lastUpgrade.map { $0.url.host() == failed?.host() && Date.now.timeIntervalSince($0.date) < 30 } == true
                ? Self.insecure(host, failed)
                : Failure(title: "Não foi possível abrir a página", detail: error.localizedDescription, url: failed)
        }
    }

    private static func insecure(_ host: String, _ url: URL?) -> Failure {
        Failure(title: "O site não oferece uma conexão segura",
                detail: "\(host) não abriu com HTTPS. Sem criptografia, outras pessoas na rede poderiam ler ou alterar a página.", url: url)
    }
}

// MARK: - Navigation

extension BrowserPage: WKNavigationDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url, let scheme = url.scheme?.lowercased() else { return .cancel }
        let isMainFrame = action.targetFrame?.isMainFrame ?? false
        if !["GET", "HEAD"].contains(action.request.httpMethod ?? "GET") { sentForm = true } // in any frame
        switch scheme {
        case "https":
            #if os(macOS)
            if action.navigationType == .linkActivated, action.modifierFlags.contains(.command) {
                model?.openTab(url, isPrivate: isPrivate, inBackground: true)
                return .cancel
            }
            #endif
            if isMainFrame { applyProtection(for: url) }
            return action.shouldPerformDownload ? .download : .allow
        case "http":
            guard isMainFrame else { return .allow } // the system blocks it anyway
            let secure = BrowserAddress.secure(url)
            // The https page sent us back to http: it would go around forever.
            if let lastUpgrade, lastUpgrade.url == secure, Date.now.timeIntervalSince(lastUpgrade.date) < 5 {
                failure = Self.insecure(url.host() ?? "O site", secure)
                return .cancel
            }
            guard action.request.httpMethod ?? "GET" == "GET" else { // a form: its data must not travel in clear
                failure = Self.insecure(url.host() ?? "O site", secure)
                return .cancel
            }
            lastUpgrade = (secure, .now)
            webView.load(URLRequest(url: secure))
            return .cancel
        case "about", "blob", "data":
            return action.shouldPerformDownload ? .download : .allow
        case "file", "javascript":
            return .cancel
        default:
            guard isMainFrame || action.targetFrame == nil else { return .cancel }
            let host = action.sourceFrame.securityOrigin.host
            Task {
                let name = host.isEmpty ? "Esta página" : host
                if await ask(.externalApp, title: "Abrir outro app?", message: "\(name) quer abrir um link “\(scheme):” fora do navegador.") != nil {
                    ExternalApp.open(url)
                }
            }
            return .cancel
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        let disposition = (response.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition") ?? ""
        if !response.canShowMIMEType || disposition.lowercased().hasPrefix("attachment") { return .download }
        return .allow
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        failure = nil
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        blockedTrackers = []
        fields = PageLogins.Fields()
        if isComingBack, returning.map({ ResumeState.isSamePage($0.url, webView.url?.absoluteString ?? "") }) ?? true {
            isComingBack = false
        } else { // another page, or this one from the start
            isComingBack = false
            returning = nil
            waitingVideos = []
            videos = []
            scroll = 0
        }
        promptCount = 0
        isSilenced = false
        if let url = webView.url { self.url = url }
        model?.pageChanged(self)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        lastUpgrade = nil
        if let place = returning {
            returning = nil
            if place.history == nil, place.scroll > 0 {
                webView.callAsyncJavaScript("scrollTo(0, y)", arguments: ["y": place.scroll], in: nil, in: PageLogins.world)
            }
        }
        model?.pageChanged(self)
        model?.remember(self)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) { fail(error) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { fail(error) }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        // Once: a page that keeps crashing is not loaded in a loop.
        if Date.now.timeIntervalSince(lastCrash) > 30 {
            lastCrash = .now
            (waitingVideos, videos) = (knownVideos, []) // iOS also ends pages to free memory: the videos go on from there
            isComingBack = true
            webView.reload()
        } else {
            failure = Failure(title: "A página parou de funcionar", detail: "Tente recarregar.", url: url)
        }
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) { start(download) }
    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) { start(download) }

    /// Files are only saved after a yes: a page can start a download by itself.
    private func start(_ download: WKDownload) {
        let host = url?.host() ?? "Este site"
        guard let model else { return }
        model.downloads.start(download) { [weak self] name in
            await self?.ask(.download, title: "Baixar “\(name)”?", message: "O arquivo vem de \(host).") != nil
        }
    }
}

// MARK: - Windows, dialogs and permissions

extension BrowserPage: WKUIDelegate {
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        model?.openPopup(configuration: configuration, from: self, url: action.request.url)
    }

    func webViewDidClose(_ webView: WKWebView) { model?.close(id) }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async {
        _ = await ask(.alert, title: "\(siteName(frame)) diz", message: message)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async -> Bool {
        await ask(.confirm, title: "\(siteName(frame)) pergunta", message: message) != nil
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo) async -> String? {
        await ask(.text(defaultText ?? ""), title: "\(siteName(frame)) pergunta", message: prompt)
    }

    /// Sites get neither camera nor microphone in this version.
    func webView(_ webView: WKWebView, decideMediaCapturePermissionsFor origin: WKSecurityOrigin, initiatedBy frame: WKFrameInfo,
                 type: WKMediaCaptureType) async -> WKPermissionDecision { .deny }

    #if os(macOS)
    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo) async -> [URL]? {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.canChooseFiles = true
        panel.message = "Escolha o que enviar para \(siteName(frame))"
        guard let window = webView.window else { return nil }
        return await panel.beginSheetModal(for: window) == .OK ? panel.urls : nil
    }
    #endif
}

enum ExternalApp {
    static func open(_ url: URL) {
        #if os(macOS)
        NSWorkspace.shared.open(url)
        #else
        UIApplication.shared.open(url)
        #endif
    }
}
