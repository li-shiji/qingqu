import SwiftUI
import WebKit

// Only read the requested post when the user presses the button in this window.
// Do not access login fields, cookies, or other browser sessions.
enum WebExtraction {
    static let script = #"""
    (() => {
      const url = location.href;
      const videos = [...document.querySelectorAll('video')].filter(v => {
        const r = v.getBoundingClientRect();
        return r.width > 0 && r.height > 0 && r.bottom > 0 && r.right > 0 &&
          r.top < innerHeight && r.left < innerWidth && getComputedStyle(v).visibility !== 'hidden';
      });
      videos.sort((a,b) => Number(a.paused)-Number(b.paused) ||
        b.clientWidth*b.clientHeight - a.clientWidth*a.clientHeight);
      const v = videos[0];
      const src = v && [v.currentSrc, v.src, ...[...v.querySelectorAll('source')].map(x => x.src)]
        .find(x => /^https?:\/\//i.test(x));
      const initial = window.__INITIAL_STATE__ || {};
      const postID = location.pathname.split('/').filter(Boolean).pop();
      const unwrap = a => a && (a._value || a.value || a);
      const notes = unwrap(initial.note?.noteDetailMap) || {};
      const note = notes[postID]?.note || initial.noteData?.data?.noteData;
      const smallNote = note && {noteId:note.noteId, type:note.type, title:note.title,
        desc:note.desc, video:note.video};
      const result = {url, title:document.title, src:src || '', note:smallNote,
        bili:initial.videoData, page:initial.p, cid:initial.cid, play:window.__playinfo__,
        router:window._ROUTER_DATA};
      try { return JSON.stringify(result); }
      catch { return JSON.stringify({url, title:document.title, src:src || ''}); }
    })()
    """#

    static func read(_ string: String, expected: ShareLink) throws -> Movie {
        let value = PageParser.object(Data(string.utf8))
        guard let url = URL(string: value.string("url")), let page = ShareLink(url), let id = page.id,
              page.site == expected.site, expected.id == nil || id == expected.id,
              page.part == expected.part else {
            throw ClipError("请先打开原视频，并确认页面上可以播放。")
        }
        switch page.site {
        case .red:
            let note = value.child("note")
            if note.string("type") == "normal" { throw ClipError.pictures }
            if let movie = try? PageParser.red(["note": note], id: id) { return movie }
        case .douyin:
            if let movie = try? PageParser.douyin(value.child("router"), id: id) { return movie }
        case .bili:
            if let meta = try? BiliInfo(value.child("bili"), part: page.part),
               (value.string("cid") == meta.cid || value.number("page") == page.part),
               let movie = try? meta.movie(value.child("play")) { return movie }
        }
        let title = value.string("title")
        let address = value.string("src")
        guard !address.isEmpty else { throw ClipError("网页还没有提供可保存的视频。请先点播放，再试一次。") }
        return try Movie(title.isEmpty ? "\(page.site.rawValue) \(id)" : title, site: page.site, urls: [address])
    }
}

@MainActor
private final class BrowserSession: NSObject, ObservableObject, WKNavigationDelegate {
    private static let temporaryStore = WKWebsiteDataStore.nonPersistent()
    let view: WKWebView
    let link: ShareLink
    @Published var status = ""
    @Published var domain = ""
    @Published var reading = false

    init(link: ShareLink) {
        self.link = link
        let config = WKWebViewConfiguration()
        config.websiteDataStore = Self.temporaryStore
        config.mediaTypesRequiringUserActionForPlayback = .all
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        view = WKWebView(frame: .zero, configuration: config)
        super.init()
        view.navigationDelegate = self
        open()
    }

    func open() {
        status = ""
        domain = link.webURL.host ?? link.site.rawValue
        view.load(URLRequest(url: link.webURL))
    }

    func homepage() {
        status = ""
        if let home = URL(string: link.site.home) {
            view.load(URLRequest(url: home))
        }
    }

    func read(_ done: @escaping (Movie) -> Void) {
        guard !reading else { return }
        reading = true
        status = ""
        view.evaluateJavaScript(WebExtraction.script) { [weak self] result, error in
            guard let self else { return }
            self.reading = false
            guard error == nil, let raw = result as? String else {
                self.status = "页面尚未就绪，请等待视频加载。"
                return
            }
            do {
                let movie = try WebExtraction.read(raw, expected: self.link)
                self.view.stopLoading()
                done(movie)
            } catch { self.status = friendlyError(error) }
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if navigationAction.targetFrame?.isMainFrame != false {
            guard let url = navigationAction.request.url, link.site.accepts(url) else {
                decisionHandler(.cancel)
                return
            }
            domain = url.host ?? link.site.rawValue
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code != NSURLErrorCancelled { status = "加载失败，请检查网络，或重新复制链接。" }
    }
}

private struct BrowserContent: NSViewRepresentable {
    let session: BrowserSession
    func makeNSView(context: Context) -> WKWebView { session.view }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
    static func dismantleNSView(_ nsView: WKWebView, coordinator: ()) {
        nsView.stopLoading()
        nsView.navigationDelegate = nil
    }
}

struct WebAssist: View {
    @StateObject private var page: BrowserSession
    @Environment(\.dismiss) private var dismiss
    let save: (Movie) -> Void

    init(link: ShareLink, save: @escaping (Movie) -> Void) {
        _page = StateObject(wrappedValue: BrowserSession(link: link))
        self.save = save
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button("平台首页") { page.homepage() }.help("可先在首页登录，再返回原视频")
                Button("返回原视频") { page.open() }
                Label(page.domain, systemImage: "globe").lineLimit(1)
                Spacer()
                Text("登录状态仅在本次运行中保留").foregroundStyle(.secondary).font(.caption)
            }.padding(14)
            Divider()
            BrowserContent(session: page)
            Divider()
            HStack {
                if page.status.isEmpty {
                    Text("如需登录，请在平台页面完成。播放原视频后，点“读取视频”。")
                } else {
                    Text(page.status).foregroundStyle(.orange)
                }
                Spacer()
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("读取视频") {
                    page.read { movie in
                        dismiss()
                        save(movie)
                    }
                }.buttonStyle(.borderedProminent).disabled(page.reading)
            }.padding(14)
        }
        .frame(width: min(900, (NSScreen.main?.visibleFrame.width ?? 1100) - 80),
               height: min(680, (NSScreen.main?.visibleFrame.height ?? 830) - 120))
    }
}
