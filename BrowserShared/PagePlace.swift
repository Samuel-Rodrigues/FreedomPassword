import FreedomCore
import WebKit

/// Tells where the page is (scroll and videos), and takes its videos back there after the app was closed
/// (docs/DESIGN.md §22.5). It runs in every frame, out of the page's reach. Private tabs do not get it.
final class PagePlace: NSObject, WKScriptMessageHandlerWithReply {
    private static let name = "place"
    private weak var model: BrowserModel?

    private init(model: BrowserModel) { self.model = model }

    static func install(in controller: WKUserContentController, model: BrowserModel) {
        controller.addScriptMessageHandler(PagePlace(model: model), contentWorld: PageLogins.world, name: name)
        controller.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: PageLogins.world))
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping @MainActor @Sendable (Any?, String?) -> Void) {
        var answer: Double?
        defer { replyHandler(answer, nil) }
        guard let model, let webView = message.webView, let page = model.page(showing: webView), !page.isPrivate,
              let body = message.body as? [String: Any] else { return }
        let isMain = message.frameInfo.isMainFrame
        if let scroll = body["scroll"] as? Double {
            if isMain { page.scroll = scroll }
            return
        }
        guard let address = body["address"] as? String, let index = body["index"] as? Int,
              let duration = body["duration"] as? Double else { return }
        // A late message from the page that was here before.
        if isMain, !page.isShowing(address) { return }
        let frame = isMain ? nil : ResumeState.frameKey(address)
        if let seconds = body["seconds"] as? Double {
            page.note(video: frame, index: index, seconds: seconds, duration: duration, isPlaying: body["playing"] as? Bool ?? false)
            model.remember(page)
        } else {
            answer = page.returnPoint(frame: frame, index: index, duration: duration)
        }
    }

    private static let script = """
        (() => {
          const post = message => webkit.messageHandlers.\(name).postMessage(message).catch(() => null);
          const about = video => ({
            address: location.href, index: [...document.querySelectorAll("video")].indexOf(video), duration: video.duration,
          });
          const counts = event => event.isTrusted && event.target instanceof HTMLVideoElement && !event.target.loop
            && Number.isFinite(event.target.duration);
          const last = new WeakMap();
          const report = event => {
            const video = event.target;
            if (!counts(event) || (event.type === "timeupdate" && Date.now() - (last.get(video) ?? 0) < 2000)) return;
            last.set(video, Date.now());
            post({ ...about(video), seconds: video.currentTime, playing: !video.paused });
          };
          for (const type of ["timeupdate", "pause", "seeked", "ended"]) addEventListener(type, report, true);
          addEventListener("loadedmetadata", async event => {
            const video = event.target;
            if (!counts(event) || video.currentTime >= 1) return;
            const seconds = await post(about(video));
            if (typeof seconds === "number" && video.currentTime < 1) video.currentTime = seconds;
          }, true);
          if (top !== window) return;
          let waiting = false;
          addEventListener("scroll", () => {
            if (waiting) return;
            waiting = true;
            setTimeout(() => { waiting = false; post({ scroll: scrollY }); }, 500);
          }, { passive: true });
        })();
        """
}
