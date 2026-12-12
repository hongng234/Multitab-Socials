import Foundation
import Combine
import UIKit

/// Một file trong hàng tải
struct DownloadJob: Identifiable {
    let key: String
    let post: Post
    let media: Media
    let index: Int
    let accountId: String
    var tries = 0
    var bytes: Int64 = 0
    var total: Int64 = 0
    var error: String?
    var id: String { key }
}

/// Theo dõi tiến độ của một lần tải URLSession
private final class ProgressDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    let onProgress: @Sendable (Int64, Int64) -> Void
    private var observation: NSKeyValueObservation?
    init(_ f: @escaping @Sendable (Int64, Int64) -> Void) { onProgress = f }
    // Không cài didFinishDownloadingTo: để download(for:) tự trả file tạm
    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        let f = onProgress
        observation = task.observe(\.countOfBytesReceived, options: [.new]) { t, _ in
            f(t.countOfBytesReceived, t.countOfBytesExpectedToReceive)
        }
    }
}

/// Hàng tải (4 luồng), lấy bản gốc từng mạng, lưu vào Ảnh / Tệp, ghi lịch sử. Port main/downloader.js.
@MainActor
final class Downloader: ObservableObject {
    static let concurrency = 4

    @Published private(set) var queue: [DownloadJob] = []
    @Published private(set) var active: [String: DownloadJob] = [:]
    @Published private(set) var failed: [DownloadJob] = []
    @Published private(set) var doneCount = 0
    @Published private(set) var skippedCount = 0
    @Published var paused = false {
        didSet { if !paused { pump() } }
    }
    @Published private(set) var lastError = ""

    unowned let model: AppModel
    private var pdsCache: [String: String] = [:]
    private var fbCache: [String: String] = [:]
    private var progressTick: [String: Date] = [:]

    nonisolated static var documentsDir: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    nonisolated static var tempDir: URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("dl", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    init(model: AppModel) {
        self.model = model
        // Dọn file tạm còn sót từ lần trước
        try? FileManager.default.removeItem(at: Downloader.tempDir)
    }

    var pendingCount: Int { queue.count + active.count }

    func state(of key: String) -> MediaDLState {
        if active[key] != nil || queue.contains(where: { $0.key == key }) { return .pending }
        if model.history.isDownloaded(key) { return .done }
        return .none
    }

    // MARK: - Thêm vào hàng

    /// Thêm các media của post. Trả về số file thêm / bỏ qua vì đã tải.
    @discardableResult
    func enqueue(post: Post, accountId: String, onlyIndex: Int? = nil) -> (queued: Int, skipped: Int) {
        var q = 0
        var s = 0
        let skip = model.store.state.settings.skipDownloaded
        for (i, m) in post.media.enumerated() {
            if let only = onlyIndex, only != i { continue }
            let key = "\(post.platform):\(m.id)"
            if skip && model.history.isDownloaded(key) {
                s += 1
                continue
            }
            if active[key] != nil || queue.contains(where: { $0.key == key }) { continue }
            failed.removeAll { $0.key == key }
            queue.append(DownloadJob(key: key, post: post, media: m, index: i, accountId: accountId))
            q += 1
        }
        skippedCount += s
        pump()
        return (q, s)
    }

    @discardableResult
    func enqueue(items: [MediaItem]) -> (queued: Int, skipped: Int) {
        var q = 0
        var s = 0
        for it in items {
            let acc = model.store.tab(it.tabId)?.accountId ?? "default"
            let r = enqueue(post: it.post, accountId: acc, onlyIndex: it.index)
            q += r.queued
            s += r.skipped
        }
        return (q, s)
    }

    /// Tải hết media đã thấy ở trang hiện tại của tab
    @discardableResult
    func enqueueAll(tabId: String, accountId: String, skipReposts: Bool) -> (queued: Int, skipped: Int) {
        var q = 0
        var s = 0
        for p in model.posts.currentPosts(tabId: tabId) where !(skipReposts && p.repost) {
            let r = enqueue(post: p, accountId: accountId)
            q += r.queued
            s += r.skipped
        }
        return (q, s)
    }

    func retryFailed() {
        let list = failed
        failed = []
        for var j in list {
            j.tries = 0
            j.error = nil
            if active[j.key] == nil && !queue.contains(where: { $0.key == j.key }) { queue.append(j) }
        }
        pump()
    }

    func clearFailed() { failed = [] }

    func cancelQueued() { queue = [] }

    // MARK: - Chạy

    private func pump() {
        while !paused && active.count < Downloader.concurrency && !queue.isEmpty {
            let job = queue.removeFirst()
            active[job.key] = job
            Task { await self.runJob(job) }
        }
    }

    private func runJob(_ job: DownloadJob) async {
        do {
            try await run(job)
            doneCount += 1
            active.removeValue(forKey: job.key)
        } catch {
            active.removeValue(forKey: job.key)
            var j = job
            let where_ = "\(job.post.platform) \(job.post.postUrl) #\(job.index + 1) (\(job.media.type.rawValue))"
            if j.tries < 2 {
                Log.add("download", "retry \(j.tries + 1)/3 \(where_)", error: error)
                j.tries += 1
                j.bytes = 0
                queue.append(j)
            } else {
                j.error = error.localizedDescription
                Log.add("download", "FAILED \(where_) url=\(job.media.url ?? "")", error: error)
                lastError = "\(job.post.postUrl): \(j.error ?? "")"
                failed.removeAll { $0.key == j.key }
                failed.append(j)
                if failed.count > 300 { failed.removeFirst() }
            }
        }
        progressTick.removeValue(forKey: job.key)
        pump()
    }

    private func setProgress(_ key: String, _ bytes: Int64, _ total: Int64) {
        // Cập nhật giao diện tối đa ~4 lần/giây mỗi file
        let now = Date()
        if let t = progressTick[key], now.timeIntervalSince(t) < 0.25, bytes < total { return }
        progressTick[key] = now
        guard var j = active[key] else { return }
        j.bytes = bytes
        j.total = max(total, 0)
        active[key] = j
    }

    private func run(_ job: DownloadJob) async throws {
        let post = job.post
        let media = job.media
        let platform = PlatformID(rawValue: post.platform)
        var temp: URL
        var mime = ""
        var usedUrl = ""

        if let ref = media.tgw {
            // Telegram Web (chat / nhóm riêng): nhờ chính trang Telegram Web tải bản gốc
            let r = try await telegramFetch(ref: ref, job: job)
            temp = r.0
            mime = r.1
            usedUrl = post.postUrl
        } else if let v = media.dashV, let a = media.dashA, let t = await dashFetchLogged(job: job, v: v, a: a) {
            temp = t
            mime = "video/mp4"
            usedUrl = v
        } else {
            let cookies = await model.accounts.cookies(for: job.accountId)
            guard let url = try await resolveUrl(media: media, cookies: cookies) else { throw NetError.noUrl }
            usedUrl = url
            guard let u = URL(string: url) else { throw NetError.noUrl }
            let req = Net.request(u, cookies: cookies, platform: platform)
            let r = try await fetchToTemp(req, key: job.key)
            temp = r.0
            mime = r.1
        }
        defer { try? FileManager.default.removeItem(at: temp) }

        if mime.hasPrefix("text/html") { throw NetError.html }
        let cfg = NameConfig(model.store.state.settings)
        let target = FileNaming.buildPath(post: post, media: media, index: job.index, cfg: cfg)
        let ext = FileNaming.extByMime[mime] ?? target.ext
        // Đặt đúng đuôi cho file tạm (app Ảnh dựa vào đuôi file)
        let named = Downloader.tempDir.appendingPathComponent(UUID().uuidString + "." + ext)
        try FileManager.default.moveItem(at: temp, to: named)
        temp = named

        let size = (try? FileManager.default.attributesOfItem(atPath: temp.path)[.size] as? NSNumber)?.doubleValue ?? 0
        let s = model.store.state.settings
        var places: [String] = []
        var firstError: Error?
        let wantPhotos = s.saveTo != .files && Saver.photosAccepts(ext: ext, type: media.type)
        let wantFiles = s.saveTo != .photos || !wantPhotos
        if wantPhotos {
            do {
                let album = s.albumPerUser ? "\(platform?.name ?? post.platform) · \(post.user)" : nil
                let id = try await Saver.saveToPhotos(temp: temp, type: media.type, fileName: "\(target.base).\(ext)", album: album)
                places.append("photos:" + id)
            } catch {
                firstError = error
                Log.add("photos", "save to Photos failed, using Files: \(post.postUrl) .\(ext)", error: error)
            }
        }
        if wantFiles || places.isEmpty {
            let tmp = temp
            let rel = try await Task.detached { try Saver.saveToFiles(temp: tmp, folders: target.folders, base: target.base, ext: ext) }.value
            places.append("files:" + rel)
        }
        if places.isEmpty, let firstError { throw firstError }
        model.history.add(HistoryEntry(key: job.key, platform: post.platform, user: post.user, postId: post.postId, postUrl: post.postUrl, type: media.type.rawValue, url: usedUrl, file: places.joined(separator: "|"), size: size, ts: nowMs()))
    }

    /// DASH (video + tiếng riêng) lỗi thì ghi log rồi thử cách thường
    private func dashFetchLogged(job: DownloadJob, v: String, a: String) async -> URL? {
        do {
            return try await dashFetch(job: job, v: v, a: a)
        } catch {
            Log.add("download", "dash merge failed, fallback: \(job.post.postUrl)", error: error)
            return nil
        }
    }

    /// Tải về file tạm, có tiến độ. Trả về (file, kiểu nội dung)
    private func fetchToTemp(_ req: URLRequest, key: String) async throws -> (URL, String) {
        let delegate = ProgressDelegate { [weak self] done, total in
            Task { @MainActor in self?.setProgress(key, done, total) }
        }
        let (loc, resp) = try await Net.session.download(for: req, delegate: delegate)
        guard let http = resp as? HTTPURLResponse else { throw NetError.other("no response") }
        guard (200..<300).contains(http.statusCode) else {
            try? FileManager.default.removeItem(at: loc)
            throw NetError.http(http.statusCode)
        }
        let dest = Downloader.tempDir.appendingPathComponent(UUID().uuidString)
        try FileManager.default.moveItem(at: loc, to: dest)
        let mime = (http.value(forHTTPHeaderField: "Content-Type") ?? "").split(separator: ";").first.map { String($0).trimmed.lowercased() } ?? ""
        return (dest, mime)
    }

    private func dashFetch(job: DownloadJob, v: String, a: String) async throws -> URL {
        guard let vu = URL(string: v), let au = URL(string: a) else { throw NetError.noUrl }
        let cookies = await model.accounts.cookies(for: job.accountId)
        let p = PlatformID(rawValue: job.post.platform)
        async let vf = fetchToTemp(Net.request(vu, cookies: cookies, platform: p), key: job.key)
        async let af = fetchToTemp(Net.request(au, cookies: cookies, platform: p), key: job.key + "#a")
        let (vt, at) = try await (vf, af)
        defer {
            try? FileManager.default.removeItem(at: vt.0)
            try? FileManager.default.removeItem(at: at.0)
        }
        // AVFoundation cần đuôi file
        let vm = vt.0.appendingPathExtension("mp4")
        let am = at.0.appendingPathExtension("m4a")
        try FileManager.default.moveItem(at: vt.0, to: vm)
        try FileManager.default.moveItem(at: at.0, to: am)
        defer {
            try? FileManager.default.removeItem(at: vm)
            try? FileManager.default.removeItem(at: am)
        }
        let out = Downloader.tempDir.appendingPathComponent(UUID().uuidString + ".mp4")
        try await DashMux.mux(video: vm, audio: am, out: out)
        return out
    }

    // MARK: - Link bản gốc

    private func resolveUrl(media: Media, cookies: [HTTPCookie]) async throws -> String? {
        // Bluesky: blob gốc ở máy chủ PDS của tài khoản
        if let did = media.did, let cid = media.cid { return await bskyBlobUrl(did: did, cid: cid) }
        // Facebook: bảng tin chỉ có ảnh nhỏ → đọc trang ảnh lấy bản lớn nhất
        if let id = media.fbFull {
            if let u = await fbResolve(kind: "p", id: id, cookies: cookies) { return u }
            return media.url
        }
        if let id = media.fbVideo, media.url == nil {
            return await fbResolve(kind: "v", id: id, cookies: cookies)
        }
        return media.url
    }

    /// Link để xem video trong lightbox (nil: không xem trước được, vd. Telegram riêng tư)
    func playableUrl(for media: Media, accountId: String) async -> String? {
        if media.tgw != nil { return nil }
        let cookies = await model.accounts.cookies(for: accountId)
        return (try? await resolveUrl(media: media, cookies: cookies)) ?? nil
    }

    private func bskyBlobUrl(did: String, cid: String) async -> String {
        var pds = pdsCache[did]
        if pds == nil {
            let doc = did.hasPrefix("did:web:") ? "https://\(did.dropFirst(8))/.well-known/did.json" : "https://plc.directory/\(did)"
            if let u = URL(string: doc), let j = try? await Net.json(u) as? [String: Any], let svcs = j["service"] as? [[String: Any]] {
                let svc = svcs.first { ($0["id"] as? String) == "#atproto_pds" || ($0["type"] as? String) == "AtprotoPersonalDataServer" }
                pds = svc?["serviceEndpoint"] as? String
                if let pds { pdsCache[did] = pds }
            }
        }
        if let pds {
            let base = pds.hasSuffix("/") ? String(pds.dropLast()) : pds
            return "\(base)/xrpc/com.atproto.sync.getBlob?did=\(encodeURIComponent(did))&cid=\(encodeURIComponent(cid))"
        }
        return "https://cdn.bsky.app/img/feed_fullsize/plain/\(did)/\(cid)@jpeg"
    }

    private func fbResolve(kind: String, id: String, cookies: [HTTPCookie]) async -> String? {
        let ck = kind + ":" + id
        if let u = fbCache[ck] { return u }
        let page = kind == "p" ? "https://www.facebook.com/photo/?fbid=\(encodeURIComponent(id))" : "https://www.facebook.com/watch/?v=\(encodeURIComponent(id))"
        guard let url = URL(string: page) else { return nil }
        var req = Net.request(url, cookies: cookies, platform: .fb, accept: "text/html")
        req.timeoutInterval = 25
        guard let html = try? await Net.text(req) else { return nil }
        let found: String?
        if kind == "p" {
            found = await JSEngine.shared.fbFullPhoto(html: html, id: id)
        } else {
            found = await JSEngine.shared.fbVideo(html: html, id: id)
        }
        if let found { fbCache[ck] = found }
        return found
    }

    // MARK: - Telegram Web

    private func telegramFetch(ref: TgwRef, job: DownloadJob) async throws -> (URL, String) {
        guard let tg = model.pool.telegramWeb(accountId: job.accountId) else { throw NetError.other(L10n.t("errNeedTgTab")) }
        tg.busyCount += 1
        defer { tg.busyCount -= 1 }
        guard let info = try await tg.tgCall("return await window.__mtTG.open(peer, mid)", ["peer": NSNumber(value: ref.peer), "mid": NSNumber(value: ref.mid)]) as? [String: Any],
              let token = info["token"] as? String else { throw NetError.other("telegram") }
        let size = (info["size"] as? NSNumber)?.int64Value ?? 0
        let mime = (info["mime"] as? String ?? "").lowercased()
        let dest = Downloader.tempDir.appendingPathComponent(UUID().uuidString)
        FileManager.default.createFile(atPath: dest.path, contents: nil)
        let h = try FileHandle(forWritingTo: dest)
        defer {
            try? h.close()
            Task { _ = try? await tg.tgCall("return window.__mtTG.close(t)", ["t": token]) }
        }
        let chunk: Int64 = 2 * 1_048_576
        var off: Int64 = 0
        while off < size {
            let len = min(chunk, size - off)
            guard let b64 = try await tg.tgCall("return await window.__mtTG.chunk(t, o, l)", ["t": token, "o": NSNumber(value: off), "l": NSNumber(value: len)]) as? String,
                  let data = Data(base64Encoded: b64), !data.isEmpty else { throw NetError.other("short read") }
            try h.write(contentsOf: data)
            off += Int64(data.count)
            setProgress(job.key, off, size)
        }
        return (dest, mime)
    }

    // MARK: - Nút ⬇ trong trang

    struct PageResult {
        var ok: Bool
        var label: String
        var message: String
    }

    func downloadFromPage(_ req: PageDownloadRequest, from tab: WebTab) async -> PageResult {
        guard !req.platform.isEmpty, !req.postId.isEmpty else {
            Log.add("page-dl", "button without post id: platform=\(req.platform) page=\(req.pageUrl)")
            return PageResult(ok: false, label: "✕", message: L10n.t("dlNotFound"))
        }
        var post = await resolvePost(req, tab: tab)
        if post == nil { post = postFromDom(req) }
        guard let post, !post.media.isEmpty else {
            Log.add("page-dl", "post not found: \(req.platform) id=\(req.postId) user=\(req.user) dom=\(req.dom.count) page=\(req.pageUrl)")
            return PageResult(ok: false, label: "✕", message: L10n.t("dlNotFound"))
        }
        model.posts.put(post)
        let r = enqueue(post: post, accountId: tab.accountId)
        if r.queued > 0 {
            return PageResult(ok: true, label: "✓ \(r.queued)", message: L10n.t("dlQueued", ["n": r.queued, "s": r.skipped]))
        }
        return PageResult(ok: true, label: "✓", message: r.skipped > 0 ? L10n.t("dlAllSkipped", ["n": r.skipped]) : L10n.t("dlInQueue"))
    }

    /// Tìm post: API (Bluesky, Tumblr có key) → dữ liệu đã bắt → nguồn dự phòng (syndication X, Telegram Web)
    private func resolvePost(_ req: PageDownloadRequest, tab: WebTab) async -> Post? {
        let p = req.platform
        if p == "bsky", !req.user.isEmpty, let post = await fetchBskyPost(user: req.user, rkey: req.postId) { return post }
        let key = model.store.state.settings.tumblrApiKey
        if p == "tumblr", !key.isEmpty, !req.user.isEmpty, let post = await fetchTumblrPost(apiKey: key, blog: req.user, id: req.postId) { return post }
        if let cached = model.posts.get(platform: p, postId: req.postId) { return cached }
        if p == "fb", req.postId.hasPrefix("m:") {
            let ids = req.postId.dropFirst(2).split(separator: ",").map(String.init)
            if let hit = model.posts.findFbPost(mediaIds: ids) { return hit }
        }
        if p == "x", req.postId.matches("^\\d+$"), let post = await fetchXSyndication(id: req.postId) { return post }
        if p == "tg", let ref = req.tgw {
            if let raw = try? await tab.tgCall("return await window.__mtTG.post(peer, mid)", ["peer": NSNumber(value: ref.peer), "mid": NSNumber(value: ref.mid)]),
               JSONSerialization.isValidJSONObject([raw]),
               let d = try? JSONSerialization.data(withJSONObject: [raw]), let json = String(data: d, encoding: .utf8) {
                return await JSEngine.shared.normalize(json: json).first
            }
        }
        return nil
    }

    private func fetchBskyPost(user: String, rkey: String) async -> Post? {
        let actor = user.contains(".") || user.hasPrefix("did:") ? user : user + ".bsky.social"
        let uri = "at://\(actor)/app.bsky.feed.post/\(rkey)"
        guard let url = URL(string: "https://public.api.bsky.app/xrpc/app.bsky.feed.getPosts?uris=\(encodeURIComponent(uri))"),
              let body = try? await Net.text(URLRequest(url: url)) else { return nil }
        return await JSEngine.shared.extract(platform: "bsky", body: body).first
    }

    private func fetchTumblrPost(apiKey: String, blog: String, id: String) async -> Post? {
        guard let url = URL(string: "https://api.tumblr.com/v2/blog/\(encodeURIComponent(blog))/posts?id=\(id)&npf=true&api_key=\(encodeURIComponent(apiKey))"),
              let body = try? await Net.text(URLRequest(url: url)) else { return nil }
        let list = await JSEngine.shared.extract(platform: "tumblr", body: body)
        return list.first { $0.postId == id } ?? list.first
    }

    private func fetchXSyndication(id: String) async -> Post? {
        let token = await JSEngine.shared.xSynToken(id)
        guard let url = URL(string: "https://cdn.syndication.twimg.com/tweet-result?id=\(id)&lang=en&token=\(token)"),
              let body = try? await Net.text(URLRequest(url: url)) else { return nil }
        return await JSEngine.shared.extract(platform: "x", body: body).first
    }

    /// Dựng post tạm từ link ảnh trên trang khi không có dữ liệu
    func postFromDom(_ req: PageDownloadRequest) -> Post? {
        var media: [Media] = []
        var seen = Set<String>()
        for d in req.dom {
            let src = d.src
            let isVideo = d.video || src.matches("\\.(mp4|mov|webm)(\\?|$)", options: .caseInsensitive)
            var item: Media?
            if req.platform == "x", let m = src.firstMatch("^https://pbs\\.twimg\\.com/media/([\\w-]+)") {
                let fmt = src.firstMatch("format=(\\w+)")?[1] ?? "jpg"
                item = Media(id: m[1], type: .photo, url: "https://pbs.twimg.com/media/\(m[1])?format=\(fmt)&name=orig", ext: fmt)
            } else if req.platform == "bsky", let m = src.firstMatch("/img/\\w+/plain/(did:[^/]+)/(\\w+)@(\\w+)") {
                item = Media(id: m[2], type: .photo, url: nil, ext: m[3] == "jpeg" ? "jpg" : m[3], did: m[1], cid: m[2])
            } else if req.platform != "x", req.platform != "bsky", src.hasPrefix("https:") {
                let path = src.split(separator: "?").first.map(String.init) ?? src
                let last = path.split(separator: "/").last.map(String.init) ?? src
                let id = last.replacing("\\.\\w+$", with: "")
                let ext = last.firstMatch("\\.([a-z0-9]{2,5})$", options: .caseInsensitive)?[1].lowercased() ?? "jpg"
                item = Media(id: id, type: isVideo ? .video : .photo, url: src, ext: isVideo ? "mp4" : ext)
            }
            if let item, !seen.contains(item.id) {
                seen.insert(item.id)
                media.append(item)
            }
        }
        guard !media.isEmpty else { return nil }
        return Post(platform: req.platform, postId: req.postId, user: req.user.isEmpty ? "unknown" : req.user, date: nowMs(), postUrl: req.pageUrl, media: media)
    }
}

enum MediaDLState {
    case none, pending, done
}
