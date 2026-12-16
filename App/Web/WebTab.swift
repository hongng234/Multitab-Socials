import Foundation
import Combine
import UIKit
import WebKit

/// Message handler giữ tham chiếu yếu (userContentController giữ handler rất chặt → tránh vòng giữ nhau)
final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ target: WKScriptMessageHandler) { self.target = target }
    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(c, didReceive: message)
    }
}

/// Yêu cầu tải từ nút ⬇ trong trang
struct PageDownloadRequest {
    var token: Int
    var platform: String
    var postId: String
    var user: String
    var tgw: TgwRef?
    var dom: [(src: String, video: Bool)]
    var pageUrl: String
}

/// Một trang web đang chạy (một WKWebView) của một tab
@MainActor
final class WebTab: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    let tabId: String
    let accountId: String
    let webView: WKWebView
    unowned let model: AppModel

    @Published private(set) var currentUrl: String
    @Published private(set) var pageTitle = ""
    @Published private(set) var isLoading = false
    @Published private(set) var progress: Double = 0
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    @Published private(set) var scrolling = false
    @Published private(set) var scrollCount = 0
    /// Trang tumblr.com/following: tên các blog đọc được (để nhập vào Nhóm Media). Chỉ đọc.
    @Published private(set) var foundBlogs: [String] = []

    // Chẩn đoán "vì sao tab không có bài"
    private(set) var capCount = 0
    private(set) var lastCapAt: Date?
    private(set) var lastCapUrl = ""
    private(set) var postsFound = 0
    private(set) var lastPostsAt: Date?
    private(set) var lastNavError: String?
    private(set) var loadedAt: Date?
    /// Đang tải file từ Telegram Web qua trang này (không cho ngủ)
    var busyCount = 0
    var lastUsed = Date()

    private var pathKey = ""
    private var observers: [NSKeyValueObservation] = []
    private var refreshTask: Task<Void, Never>?
    private var crashed = false

    var platform: PlatformID? { Platforms.detect(currentUrl) }
    var isTelegramWeb: Bool { currentUrl.hasPrefix("https://web.telegram.org/") }

    static func script(_ name: String) -> String { JSEngine.resource(name) ?? "" }

    init(tab: Tab, model: AppModel) {
        tabId = tab.id
        accountId = tab.accountId
        self.model = model
        currentUrl = tab.startUrl

        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = model.accounts.dataStore(for: tab.accountId)
        cfg.allowsInlineMediaPlayback = true
        cfg.mediaTypesRequiringUserActionForPlayback = .audio
        cfg.defaultWebpagePreferences.allowsContentJavaScript = true
        let ucc = WKUserContentController()
        let s = model.store.state.settings
        let cfgJS = "window.__mtCfg = {hover: \(s.hoverButton), reveal: \(s.autoReveal)};"
        ucc.addUserScript(WKUserScript(source: cfgJS, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
        ucc.addUserScript(WKUserScript(source: WebTab.script("capture"), injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
        ucc.addUserScript(WKUserScript(source: WebTab.script("page"), injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .page))
        ucc.addUserScript(WKUserScript(source: WebTab.script("tgw"), injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .page))
        cfg.userContentController = ucc

        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 700), configuration: cfg)
        super.init()
        ucc.add(WeakScriptHandler(self), contentWorld: .page, name: "mt")
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.isInspectable = true
        applyUserAgent(for: tab.startUrl)
        if tab.zoom > 0, tab.zoom != 1 { webView.pageZoom = tab.zoom }

        observers.append(webView.observe(\.url, options: [.new]) { [weak self] wv, _ in
            Task { @MainActor in self?.urlChanged(wv.url?.absoluteString) }
        })
        observers.append(webView.observe(\.title, options: [.new]) { [weak self] wv, _ in
            Task { @MainActor in self?.titleChanged(wv.title ?? "") }
        })
        observers.append(webView.observe(\.estimatedProgress, options: [.new]) { [weak self] wv, _ in
            Task { @MainActor in self?.progress = wv.estimatedProgress }
        })
        observers.append(webView.observe(\.isLoading, options: [.new]) { [weak self] wv, _ in
            Task { @MainActor in self?.isLoading = wv.isLoading }
        })
        observers.append(webView.observe(\.canGoBack, options: [.new]) { [weak self] wv, _ in
            Task { @MainActor in self?.canGoBack = wv.canGoBack }
        })
        observers.append(webView.observe(\.canGoForward, options: [.new]) { [weak self] wv, _ in
            Task { @MainActor in self?.canGoForward = wv.canGoForward }
        })

        if let url = URL(string: tab.startUrl) { webView.load(URLRequest(url: url)) }
        setRefresh(minutes: tab.refreshMin)
    }

    /// Dọn trước khi bỏ (tab ngủ / đóng)
    func teardown() {
        refreshTask?.cancel()
        observers.forEach { $0.invalidate() }
        observers = []
        webView.stopLoading()
        webView.configuration.userContentController.removeAllScriptMessageHandlers()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.removeFromSuperview()
    }

    /// Facebook (và trang khác cần bản máy tính): dùng User-Agent Safari máy Mac / iPad
    /// để nhận đúng dữ liệu mà extract.js hiểu (tránh bị chuyển sang m.facebook.com)
    private func applyUserAgent(for url: String) {
        let p = Platforms.detect(url)
        webView.customUserAgent = p == .fb ? Net.safariMacUA : nil
    }

    // MARK: - Điều khiển

    func reload() {
        if crashed, let url = URL(string: currentUrl) {
            crashed = false
            webView.load(URLRequest(url: url))
        } else {
            webView.reload()
        }
    }

    func goBack() { webView.goBack() }
    func goForward() { webView.goForward() }

    func load(_ urlString: String) {
        guard let url = URL(string: urlString) else { return }
        applyUserAgent(for: urlString)
        webView.load(URLRequest(url: url))
    }

    func setZoom(_ z: Double) { webView.pageZoom = z > 0 ? z : 1 }

    func setRefresh(minutes: Double) {
        refreshTask?.cancel()
        guard minutes > 0 else { return }
        refreshTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(minutes * 60 * 1_000_000_000))
                guard !Task.isCancelled, let self else { return }
                if !self.scrolling && self.busyCount == 0 { self.webView.reload() }
            }
        }
    }

    func applyConfig(hover: Bool, reveal: Bool) {
        webView.evaluateJavaScript("window.__mtPage && window.__mtPage.config({hover: \(hover), reveal: \(reveal)})", completionHandler: nil)
    }

    func autoscroll(times: Int) {
        scrolling = true
        scrollCount = 0
        if isTelegramWeb {
            Task { await tgLoadMore(times: times) }
            return
        }
        webView.evaluateJavaScript("window.__mtPage && window.__mtPage.autoscroll(\(times), 4)", completionHandler: nil)
    }

    /// Cuộn `times` lần rồi chờ trang báo xong (dùng cho "Tải thêm" của Media).
    /// Trang không trả lời thì thôi sau một lúc.
    func scrollAndWait(times: Int) async {
        guard !scrolling else { return }
        autoscroll(times: times)
        let deadline = Date().addingTimeInterval(15 + Double(times) * 2.5)
        while scrolling, Date() < deadline {
            try? await Task.sleep(nanoseconds: 300_000_000)
        }
        if scrolling {
            stopScroll()
            scrolling = false
        }
    }

    /// Chờ trang vừa mở tải xong (để page.js sẵn sàng), tối đa `timeout` giây
    func waitUntilLoaded(timeout: Double = 15) async {
        let deadline = Date().addingTimeInterval(timeout)
        try? await Task.sleep(nanoseconds: 500_000_000)
        while (webView.isLoading || webView.url == nil), Date() < deadline {
            try? await Task.sleep(nanoseconds: 300_000_000)
        }
        // Trang mạng xã hội còn vẽ tiếp sau khi tải xong
        try? await Task.sleep(nanoseconds: 1_500_000_000)
    }

    func stopScroll() {
        tgStop = true
        webView.evaluateJavaScript("window.__mtPage && window.__mtPage.stop()", completionHandler: nil)
    }

    func toast(_ msg: String) {
        let js = "window.__mtPage && window.__mtPage.toast(\(jsString(msg)))"
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    func snapshot() async -> UIImage? {
        guard webView.bounds.width > 10, webView.bounds.height > 10 else { return nil }
        let c = WKSnapshotConfiguration()
        c.afterScreenUpdates = false
        c.snapshotWidth = NSNumber(value: min(Double(webView.bounds.width), 420))
        return try? await webView.takeSnapshot(configuration: c)
    }

    // MARK: - Theo dõi trang

    private func urlChanged(_ s: String?) {
        guard let s, !s.isEmpty, s != "about:blank" else { return }
        currentUrl = s
        // Danh sách "post của trang hiện tại" bắt đầu lại khi hostname + pathname đổi (đổi query/hash thì giữ)
        if let c = URLComponents(string: s) {
            let key = (c.host ?? "") + c.path
            if key != pathKey {
                if !pathKey.isEmpty { model.posts.resetCurrent(tabId: tabId) }
                pathKey = key
            }
        }
        // Telegram Web: nhớ chat đang mở để mở lại đúng group
        if let peer = s.firstMatch("^https://web\\.telegram\\.org/[ak]/?#(-?\\d{1,20})$")?[1] {
            model.store.updateTab(tabId) { t in
                if t.url.hasPrefix("https://web.telegram.org/"), t.tgPeer != peer { t.tgPeer = peer }
            }
        }
    }

    private func titleChanged(_ t: String) {
        pageTitle = t
        // Group FB có link dạng số: lấy tên từ tiêu đề trang khi đang ở trang gốc của group
        if let gid = Platforms.fbGroupRoot(currentUrl), gid.matches("^\\d+$") {
            let name = t.replacing("^\\(\\d+\\+?\\)\\s*", with: "").replacing("\\s*[|·-]\\s*Facebook\\s*$", with: "").trimmed
            if !name.isEmpty, name.lowercased() != "facebook" { model.store.rememberFbName(groupId: gid, title: name) }
        }
    }

    // MARK: - WKScriptMessageHandler

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let k = body["k"] as? String else { return }
        switch k {
        case "cap":
            guard let u = body["u"] as? String, let b = body["b"] as? String else { return }
            capCount += 1
            lastCapAt = Date()
            lastCapUrl = String(u.prefix(200))
            if u.contains("/user/following") { collectBlogs(json: b) }
            let platform = Platforms.detect(u) ?? Platforms.detect(currentUrl)
            guard let platform else { return }
            ingest(platform: platform.rawValue, body: b)
        case "dl":
            handleDownload(body)
        case "scroll":
            if (body["done"] as? Bool) == true {
                scrolling = false
            } else {
                scrollCount = (body["i"] as? NSNumber)?.intValue ?? scrollCount
            }
        case "tgchat":
            let peer = (body["peer"] as? NSNumber)?.int64Value ?? 0
            let title = body["title"] as? String ?? ""
            model.store.rememberTgName(peer: peer, title: title)
            if peer != 0 {
                model.store.updateTab(tabId) { t in
                    if t.url.hasPrefix("https://web.telegram.org/"), t.tgPeer != String(peer) { t.tgPeer = String(peer) }
                }
            }
        case "tgposts":
            guard let list = body["posts"] else { return }
            ingestRaw(list)
        default:
            break
        }
    }

    private func ingest(platform: String, body: String) {
        let tabId = self.tabId
        let posts = model.posts
        Task { [weak self] in
            let list = await JSEngine.shared.extract(platform: platform, body: body)
            if !list.isEmpty {
                await MainActor.run {
                    posts.ingest(tabId: tabId, list: list)
                    self?.notePosts(list.count)
                }
            }
        }
    }

    private func notePosts(_ n: Int) {
        postsFound += n
        lastPostsAt = Date()
    }

    /// Danh sách post (dạng JS) do trang gửi lên → chuẩn hóa → thêm vào tab
    private func ingestRaw(_ raw: Any) {
        guard JSONSerialization.isValidJSONObject(raw), let data = try? JSONSerialization.data(withJSONObject: raw), let json = String(data: data, encoding: .utf8) else { return }
        let tabId = self.tabId
        let posts = model.posts
        Task {
            let list = await JSEngine.shared.normalize(json: json)
            if !list.isEmpty { await MainActor.run { posts.ingest(tabId: tabId, list: list) } }
        }
    }

    private func handleDownload(_ body: [String: Any]) {
        let token = (body["token"] as? NSNumber)?.intValue ?? 0
        var tgw: TgwRef?
        if let t = body["tgw"] as? [String: Any], let peer = t["peer"] as? NSNumber, let mid = t["mid"] as? NSNumber {
            tgw = TgwRef(peer: peer.int64Value, mid: mid.int64Value)
        }
        let dom: [(src: String, video: Bool)] = (body["dom"] as? [[String: Any]] ?? []).compactMap { d in
            guard let s = d["src"] as? String else { return nil }
            return (src: s, video: (d["video"] as? Bool) ?? false)
        }
        let req = PageDownloadRequest(
            token: token,
            platform: body["platform"] as? String ?? "",
            postId: body["postId"] as? String ?? "",
            user: body["user"] as? String ?? "",
            tgw: tgw,
            dom: dom,
            pageUrl: body["pageUrl"] as? String ?? currentUrl
        )
        Task {
            let r = await model.downloader.downloadFromPage(req, from: self)
            let js = "window.__mtPage && window.__mtPage.result(\(token), \(r.ok), \(jsString(r.label)), \(jsString(r.message)))"
            webView.evaluateJavaScript(js, completionHandler: nil)
        }
    }

    // MARK: - Danh sách blog đang follow (trang tumblr.com/following)

    /// Response của trang Following: {"response":{"blogs":[{"name":...}]}} (đọc mảng "blogs" ở bất kỳ đâu)
    private func collectBlogs(json: String) {
        guard let d = json.data(using: .utf8), let root = try? JSONSerialization.jsonObject(with: d) else { return }
        var names: [String] = []
        func walk(_ x: Any, depth: Int) {
            guard depth < 8 else { return }
            if let dict = x as? [String: Any] {
                if let arr = dict["blogs"] as? [[String: Any]] {
                    names += arr.compactMap { $0["name"] as? String }
                }
                for v in dict.values { walk(v, depth: depth + 1) }
            } else if let arr = x as? [Any] {
                for v in arr { walk(v, depth: depth + 1) }
            }
        }
        walk(root, depth: 0)
        addFound(names)
    }

    private func addFound(_ names: [String]) {
        let add = Feeds.cleanList(names).filter { !foundBlogs.contains($0) }
        if !add.isEmpty { foundBlogs += add }
        // Nhớ danh sách đang follow (chỉ đọc) để gợi ý user khi gõ "t "
        if !names.isEmpty { model.follows.add("tumblr", Feeds.cleanList(names)) }
    }

    private static let reservedPaths: Set<String> = [
        "dashboard", "explore", "settings", "inbox", "following", "followers", "likes", "new", "search", "tagged",
        "communities", "account", "help", "about", "login", "register", "privacy", "policy", "apps", "blog",
        "activity", "changes", "docs", "premium", "live", "tumblrmart", "domains", "reblog", "post", "mobile",
        "terms", "legal", "jobs", "support", "logout", "onboarding", "drafts", "queue", "messaging", "tv", "s",
    ]

    /// Dự phòng: quét link tới blog trên trang (khi không đọc được dữ liệu)
    func scanFollowingLinks() async {
        let js = "[...document.querySelectorAll('main a[href], [role=main] a[href]')].map(a => a.href)"
        guard let hrefs = try? await webView.evaluateJavaScript(js) as? [String] else { return }
        var names: [String] = []
        for h in hrefs {
            guard let m = h.firstMatch("^https://(?:www\\.)?tumblr\\.com/([A-Za-z0-9-]+)/?$"),
                  !WebTab.reservedPaths.contains(m[1].lowercased()) else { continue }
            names.append(m[1])
        }
        addFound(names)
    }

    // MARK: - Đọc dữ liệu nhúng sẵn trong trang (thay cho scanScripts của bản Windows)

    private static let scriptScan = """
    [...document.scripts].map(s => s.textContent).filter(t => t && t.length > 50 && (/^\\s*[\\[{]/.test(t) || t.includes('___INITIAL_STATE___') || t.includes('value:"{')))
    """

    private func scanScripts() {
        guard let platform = Platforms.detect(currentUrl), platform != .bsky else { return }
        if platform == .tg {
            if isTelegramWeb { return }
            let js = "(document.querySelector('.tgme_channel_history') || document.body || {}).innerHTML || ''"
            webView.evaluateJavaScript(js) { [weak self] r, _ in
                guard let self, let html = r as? String, !html.isEmpty else { return }
                Task { @MainActor in self.ingest(platform: "tg", body: html) }
            }
            return
        }
        webView.evaluateJavaScript(WebTab.scriptScan) { [weak self] r, _ in
            guard let self, let list = r as? [String] else { return }
            Task { @MainActor in
                for t in list { self.ingest(platform: platform.rawValue, body: "<script>\(t)</script>") }
            }
        }
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = navigationAction.request.url, let scheme = url.scheme?.lowercased() else { return .allow }
        if !["http", "https", "about", "blob", "data"].contains(scheme) {
            // tg://, intent://... : không mở app khác
            return .cancel
        }
        // Link mở cửa sổ mới → mở luôn trong tab này
        if navigationAction.targetFrame == nil {
            webView.load(navigationAction.request)
            return .cancel
        }
        if navigationAction.targetFrame?.isMainFrame == true { applyUserAgent(for: url.absoluteString) }
        return .allow
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loadedAt = Date()
        scanScripts()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        logNavError(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        logNavError(error)
    }

    private func logNavError(_ error: Error) {
        let ns = error as NSError
        // -999: bị hủy vì mở trang khác; WebKit 102: chặn chuyển trang (tg:// ...) — không phải lỗi
        if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled { return }
        if ns.domain == "WebKitErrorDomain" && ns.code == 102 { return }
        let url = (ns.userInfo[NSURLErrorFailingURLStringErrorKey] as? String) ?? currentUrl
        lastNavError = ns.localizedDescription
        Log.add("web", "load failed \(url)", error: error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        // iOS tắt trang vì thiếu bộ nhớ: tải lại
        Log.add("web", "page process killed (memory?), reloading \(currentUrl)")
        crashed = true
        reload()
    }

    // MARK: - WKUIDelegate

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil { webView.load(navigationAction.request) }
        return nil
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async {}

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async -> Bool {
        false
    }

    // MARK: - Telegram Web

    private var tgStop = false

    func tgCall(_ js: String, _ args: [String: Any] = [:]) async throws -> Any? {
        try await webView.callAsyncJavaScript(js, arguments: args, in: nil, contentWorld: .page)
    }

    /// "Tải thêm" trong Telegram Web: đọc tiếp các trang media cũ hơn của chat đang mở
    private func tgLoadMore(times: Int) async {
        tgStop = false
        let max = times > 0 ? min(times, 50) : 50
        defer { scrolling = false }
        for i in 0..<max where !tgStop {
            guard let r = try? await tgCall("return await window.__mtTG.page(0, true)") as? [String: Any] else { break }
            if let list = r["posts"] { ingestRaw(list) }
            scrollCount = i + 1
            if (r["end"] as? Bool) == true { break }
        }
    }
}

/// Chuỗi Swift → chuỗi JS an toàn
func jsString(_ s: String) -> String {
    guard let d = try? JSONSerialization.data(withJSONObject: [s]), let a = String(data: d, encoding: .utf8) else { return "''" }
    return String(a.dropFirst().dropLast())
}
