import Foundation
import UIKit

// MARK: - Việc chạy lâu (một banner chung có nút Dừng)

@MainActor
final class JobCenter: ObservableObject {
    @Published private(set) var title: String?
    @Published private(set) var detail = ""
    @Published private(set) var progress: Double?
    /// Kết quả việc vừa xong (hiện một lúc)
    @Published var lastMessage: String?
    private(set) var cancelled = false

    var running: Bool { title != nil }

    func start(_ t: String) -> Bool {
        guard title == nil else { return false }
        title = t
        detail = ""
        progress = nil
        cancelled = false
        return true
    }

    func update(_ d: String, progress p: Double? = nil) {
        detail = d
        progress = p
    }

    func finish(_ msg: String?) {
        title = nil
        detail = ""
        progress = nil
        lastMessage = msg
    }

    func cancel() { cancelled = true }
}

// MARK: - ⇣ Lấy hết bài của một user

/// Bluesky: API công khai getAuthorFeed (100 bài / trang). Tumblr có API key: lật offset.
/// Mạng khác: cuộn tab trang của user tới khi 5 lượt liền không thêm gì (IG / FB nghỉ 5 giây mỗi lượt).
/// Chỉ chạy khi app đang mở.
@MainActor
final class UserFetcher {
    unowned let model: AppModel

    init(model: AppModel) {
        self.model = model
    }

    func fetchAll(platform: PlatformID, user: String, tabId: String, accountId: String) async {
        let jobs = model.jobs
        guard jobs.start(tr("fetchAllOf", ["user": user])) else {
            jobs.lastMessage = tr("jobBusy")
            return
        }
        var added = 0
        var note: String?
        switch platform {
        case .bsky:
            added = await bsky(user: user, tabId: tabId)
        case .tumblr where !model.store.state.settings.tumblrApiKey.trimmed.isEmpty:
            let r = await tumblr(blog: user, tabId: tabId)
            added = r.added
            note = r.problem
        default:
            let r = await scroll(platform: platform, user: user, accountId: accountId)
            added = r.added
            note = r.problem
        }
        let msg = note ?? (jobs.cancelled ? tr("jobStopped", ["n": added]) : tr("fetchAllDone", ["n": added, "user": user]))
        jobs.finish(msg)
    }

    private func bsky(user: String, tabId: String) async -> Int {
        let handle = user.contains(".") || user.hasPrefix("did:") ? user : user + ".bsky.social"
        var cursor: String?
        var added = 0
        var pages = 0
        repeat {
            var c = URLComponents(string: "https://public.api.bsky.app/xrpc/app.bsky.feed.getAuthorFeed")!
            var q = [URLQueryItem(name: "actor", value: handle), URLQueryItem(name: "limit", value: "100"),
                     URLQueryItem(name: "filter", value: "posts_with_media")]
            if let cursor { q.append(URLQueryItem(name: "cursor", value: cursor)) }
            c.queryItems = q
            guard let url = c.url else { break }
            var req = URLRequest(url: url)
            req.timeoutInterval = 30
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            guard let body = try? await Net.text(req) else {
                Log.add("fetch-all", "bsky page failed for \(handle)")
                break
            }
            let before = model.posts.tabCounts[tabId] ?? 0
            let list = await JSEngine.shared.extract(platform: "bsky", body: body)
            if !list.isEmpty { model.posts.ingest(tabId: tabId, list: list) }
            added += max(0, (model.posts.tabCounts[tabId] ?? 0) - before)
            pages += 1
            model.jobs.update(tr("fetchAllProgress", ["n": added, "p": pages]))
            cursor = (try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any])?["cursor"] as? String
            try? await Task.sleep(nanoseconds: 500_000_000)
        } while cursor != nil && !model.jobs.cancelled && pages < 300
        return added
    }

    private func tumblr(blog: String, tabId: String) async -> (added: Int, problem: String?) {
        let key = model.store.state.settings.tumblrApiKey.trimmed
        var offset = 0
        var added = 0
        while !model.jobs.cancelled {
            let page: TumblrFeedFetcher.TumblrPage
            do {
                page = try await TumblrFeedFetcher.fetchPage(blog: blog, key: key, offset: offset)
            } catch {
                var code = 0
                if let e = error as? NetError, case .http(let c) = e { code = c }
                if code == 401 || code == 403 { return (added, tr("tbBadKey")) }
                if code == 429 { return (added, tr("tbRateLimited")) }
                Log.add("fetch-all", "tumblr \(blog) offset \(offset) failed", error: error)
                break
            }
            let before = model.posts.tabCounts[tabId] ?? 0
            let list = await JSEngine.shared.extract(platform: "tumblr", body: page.body)
            if !list.isEmpty { model.posts.ingest(tabId: tabId, list: list) }
            added += max(0, (model.posts.tabCounts[tabId] ?? 0) - before)
            offset += page.rawCount
            let total = page.total ?? 0
            model.jobs.update(tr("fetchAllProgress", ["n": added, "p": offset / TumblrFeedFetcher.pageSize]),
                              progress: total > 0 ? min(1, Double(offset) / Double(total)) : nil)
            if page.rawCount < TumblrFeedFetcher.pageSize || (total > 0 && offset >= total) { break }
            if let left = page.hourLeft, left <= 5 { return (added, tr("tbRateLimited")) }
            if let left = page.dayLeft, left <= 5 { return (added, tr("tbRateLimited")) }
            try? await Task.sleep(nanoseconds: 400_000_000)
        }
        return (added, nil)
    }

    private func scroll(platform: PlatformID, user: String, accountId: String) async -> (added: Int, problem: String?) {
        let tab = model.store.userTab(platform: platform, user: user) ?? model.store.addTab(url: platform.userUrl(user), accountId: accountId)
        guard let tab else { return (0, tr("moreNoTabs")) }
        let spec = MediaSpec.tabs([tab.id])
        let slow = platform == .ig || platform == .fb
        var empty = 0
        var added = 0
        var rounds = 0
        while !model.jobs.cancelled && empty < 5 {
            model.more.resetEnd()
            let r = await model.more.loadMore(spec)
            if r.tabs == 0 && rounds == 0 { return (0, tr("moreNoTabs")) }
            rounds += 1
            added += r.added
            empty = r.added > 0 ? 0 : empty + 1
            model.jobs.update(tr("fetchAllProgress", ["n": added, "p": rounds]))
            try? await Task.sleep(nanoseconds: slow ? 5_000_000_000 : 800_000_000)
        }
        return (added, nil)
    }
}

// MARK: - Story Instagram / Facebook (đọc trang như trình duyệt, không gọi API riêng)

@MainActor
final class StoryFetcher {
    unowned let model: AppModel
    private var lastFetch: [String: (at: Date, count: Int)] = [:]

    init(model: AppModel) {
        self.model = model
    }

    struct Outcome {
        var count = 0
        var problem: String?
    }

    func fetch(platform: PlatformID, user: String, accountId: String) async -> Outcome {
        let k = "\(accountId)|\(platform.rawValue)|\(user.lowercased())"
        // Trong 2 phút không tải lại trang story của cùng người
        if let l = lastFetch[k], Date().timeIntervalSince(l.at) < 120 { return Outcome(count: l.count) }
        let cookies = await model.accounts.cookies(for: accountId)
        var out = Outcome()
        switch platform {
        case .ig:
            guard cookies.contains(where: { $0.name == "sessionid" && !$0.value.isEmpty }) else { return Outcome(problem: tr("storyLogin")) }
            guard let page = await loadPage("https://www.instagram.com/stories/\(encodeURIComponent(user))/", cookies: cookies, platform: .ig) else {
                return Outcome(problem: tr("storyError"))
            }
            if page.url.matches("/accounts/login|/challenge/") { return Outcome(problem: tr("storyLogin")) }
            if page.status == 429 { return Outcome(problem: tr("storyLimit")) }
            if page.status == 404 { return Outcome(problem: tr("storyNoUser")) }
            guard let r = await JSEngine.shared.igStory(html: page.html, kind: "story", id: user) else { return Outcome(problem: tr("storyError")) }
            if !r.exists { return Outcome(problem: tr("storyNoUser")) }
            if r.private && r.posts.items.isEmpty { return Outcome(problem: tr("storyPrivate")) }
            model.posts.ingest(tabId: Feeds.storiesTabId, list: r.posts.items)
            out.count = r.posts.items.count
        case .fb:
            guard cookies.contains(where: { $0.name == "c_user" && !$0.value.isEmpty }) else { return Outcome(problem: tr("storyLogin")) }
            let path = user.matches("^\\d+$") ? "/profile.php?id=\(user)" : "/\(encodeURIComponent(user))"
            guard let prof = await loadPage("https://www.facebook.com" + path, cookies: cookies, platform: .fb) else { return Outcome(problem: tr("storyError")) }
            if prof.url.matches("facebook\\.com/(login|checkpoint)|/login\\.php") { return Outcome(problem: tr("storyLogin")) }
            guard let bucket = await JSEngine.shared.fbBucket(html: prof.html, user: user) else { return Outcome() }
            guard let page = await loadPage("https://www.facebook.com/stories/\(bucket)/", cookies: cookies, platform: .fb) else { return Outcome(problem: tr("storyError")) }
            let posts = await JSEngine.shared.fbStory(html: page.html, bucketId: bucket)
            model.posts.ingest(tabId: Feeds.storiesTabId, list: posts)
            out.count = posts.count
        default:
            return Outcome(problem: tr("storyUnsupported"))
        }
        lastFetch[k] = (Date(), out.count)
        return out
    }

    private func loadPage(_ s: String, cookies: [HTTPCookie], platform: PlatformID) async -> (status: Int, url: String, html: String)? {
        guard let url = URL(string: s) else { return nil }
        var req = Net.request(url, cookies: cookies, platform: platform, accept: "text/html,application/xhtml+xml",
                              extra: ["Sec-Fetch-Mode": "navigate", "Sec-Fetch-Dest": "document"])
        req.timeoutInterval = 20
        do {
            let (data, resp) = try await Net.session.data(for: req)
            guard let http = resp as? HTTPURLResponse else { return nil }
            return (http.statusCode, http.url?.absoluteString ?? s, String(decoding: data, as: UTF8.self))
        } catch {
            Log.add("story", "load \(platform.rawValue) story page failed", error: error)
            return nil
        }
    }
}

// MARK: - 🚫 Bài đã xóa? (X, Bluesky, Tumblr; ~1 bài / giây, không cookie)

@MainActor
final class GoneChecker {
    static let shared = GoneChecker()
    static let supported: Set<String> = ["x", "bsky", "tumblr"]

    private struct Entry: Codable {
        var s: String
        var at: Double
    }

    private var db: [String: Entry] = [:]
    private let fileURL = AppStore.dataDir().appendingPathComponent("gone.json")
    private let session = URLSession(configuration: .ephemeral)
    private var didCache: [String: String] = [:]

    init() {
        if let d = try? Data(contentsOf: fileURL), let m = try? JSONDecoder().decode([String: Entry].self, from: d) { db = m }
    }

    static func goneKeys() -> Set<String> {
        Set(shared.db.filter { $0.value.s == "gone" }.keys)
    }

    func isGone(_ key: String) -> Bool { db[key]?.s == "gone" }

    private func save() {
        let snap = db
        let url = fileURL
        DispatchQueue.global(qos: .utility).async {
            if let data = try? JSONEncoder().encode(snap) { try? data.write(to: url, options: .atomic) }
        }
    }

    /// Kiểm tra các bài (bỏ qua bài đã kiểm trong 1 ngày). Trả về số bài đã xóa tìm thấy.
    func check(_ posts: [Post], jobs: JobCenter) async -> (checked: Int, gone: Int) {
        var seen = Set<String>()
        var todo: [Post] = []
        for p in posts where GoneChecker.supported.contains(p.platform) && !seen.contains(p.key) {
            seen.insert(p.key)
            if let e = db[p.key], nowMs() - e.at < 24 * 3600 * 1000 { continue }
            todo.append(p)
        }
        var done = 0
        var gone = 0
        let bsky = todo.filter { $0.platform == "bsky" }
        let others = todo.filter { $0.platform != "bsky" }
        var i = 0
        while i < bsky.count && !jobs.cancelled {
            let batch = Array(bsky[i..<min(i + 25, bsky.count)])
            let r = await checkBsky(batch)
            for (p, s) in zip(batch, r) {
                if s != "unknown" { db[p.key] = Entry(s: s, at: nowMs()) }
                if s == "gone" { gone += 1 }
            }
            done += batch.count
            i += 25
            jobs.update(tr("goneProgress", ["n": done, "t": todo.count, "g": gone]), progress: Double(done) / Double(max(1, todo.count)))
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
        for p in others {
            if jobs.cancelled { break }
            let s: String
            if p.platform == "x" {
                s = await checkX(p)
            } else {
                s = await checkTumblr(p)
            }
            if s != "unknown" { db[p.key] = Entry(s: s, at: nowMs()) }
            if s == "gone" { gone += 1 }
            done += 1
            jobs.update(tr("goneProgress", ["n": done, "t": todo.count, "g": gone]), progress: Double(done) / Double(max(1, todo.count)))
            if done % 20 == 0 { save() }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
        save()
        return (done, gone)
    }

    private struct Reply {
        var code: Int
        var txt: String
    }

    private func get(_ s: String) async -> Reply? {
        guard let url = URL(string: s) else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 15
        req.setValue(Net.safariMacUA, forHTTPHeaderField: "User-Agent")
        do {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse else { return nil }
            return Reply(code: http.statusCode, txt: String(decoding: data, as: UTF8.self))
        } catch {
            return nil
        }
    }

    private func checkX(_ p: Post) async -> String {
        guard p.postId.matches("^\\d+$") else { return "unknown" }
        let token = await JSEngine.shared.xSynToken(p.postId)
        guard let r = await get("https://cdn.syndication.twimg.com/tweet-result?id=\(p.postId)&lang=en&token=\(token)") else { return "unknown" }
        let code = r.code
        let txt = r.txt
        if code == 404 { return "gone" }
        guard (200..<300).contains(code) else { return "unknown" }
        if txt.trimmed.isEmpty || txt.matches("\"__typename\"\\s*:\\s*\"TweetTombstone\"") { return "gone" }
        return txt.matches("\"id_str\"\\s*:") ? "ok" : "unknown"
    }

    private func checkTumblr(_ p: Post) async -> String {
        let blog = p.user.replacingOccurrences(of: "[^\\w.-]", with: "", options: .regularExpression)
        let id = p.postId.replacingOccurrences(of: "\\D", with: "", options: .regularExpression)
        guard !blog.isEmpty, !id.isEmpty else { return "unknown" }
        let host = blog.contains(".") ? blog : blog + ".tumblr.com"
        guard let r = await get("https://\(host)/post/\(id)") else { return "unknown" }
        let code = r.code
        if code == 404 || code == 410 { return "gone" }
        return (200..<300).contains(code) ? "ok" : "unknown"
    }

    private func did(of user: String) async -> String? {
        if user.hasPrefix("did:") { return user }
        let handle = user.contains(".") ? user : user + ".bsky.social"
        if let d = didCache[handle] { return d.isEmpty ? nil : d }
        var d = ""
        if let r = await get("https://public.api.bsky.app/xrpc/com.atproto.identity.resolveHandle?handle=\(encodeURIComponent(handle))"),
           (200..<300).contains(r.code),
           let j = try? JSONSerialization.jsonObject(with: Data(r.txt.utf8)) as? [String: Any] {
            d = j["did"] as? String ?? ""
        }
        didCache[handle] = d
        return d.isEmpty ? nil : d
    }

    private func checkBsky(_ list: [Post]) async -> [String] {
        var dids: [String?] = []
        for p in list { dids.append(await did(of: p.user)) }
        var qs: [String] = []
        for (i, p) in list.enumerated() {
            if let d = dids[i] { qs.append("uris=" + encodeURIComponent("at://\(d)/app.bsky.feed.post/\(p.postId)")) }
        }
        if qs.isEmpty { return list.map { _ in "unknown" } }
        guard let r = await get("https://public.api.bsky.app/xrpc/app.bsky.feed.getPosts?" + qs.joined(separator: "&")),
              (200..<300).contains(r.code),
              let j = try? JSONSerialization.jsonObject(with: Data(r.txt.utf8)) as? [String: Any] else {
            return list.map { _ in "unknown" }
        }
        let have = Set(((j["posts"] as? [[String: Any]]) ?? []).compactMap { ($0["uri"] as? String)?.split(separator: "/").last.map(String.init) })
        return list.enumerated().map { i, p in dids[i] == nil ? "unknown" : (have.contains(p.postId) ? "ok" : "gone") }
    }
}

// MARK: - Theo dõi user: kiểm tra bài mới lúc mở app (không chạy nền được với Apple ID miễn phí)

@MainActor
final class WatchChecker {
    unowned let model: AppModel
    private var lastRun: Date?
    private var running = false

    init(model: AppModel) {
        self.model = model
    }

    /// Gọi khi app mở / quay lại. Tối đa mỗi 30 phút một lần.
    func checkIfDue(force: Bool = false) {
        let list = model.store.state.settings.watchUsers
        guard !list.isEmpty, !running else { return }
        if !force, let l = lastRun, Date().timeIntervalSince(l) < 30 * 60 { return }
        running = true
        lastRun = Date()
        Task {
            defer { running = false }
            var newPosts: [Post] = []
            for entry in list {
                let parts = entry.split(separator: ":", maxSplits: 1).map(String.init)
                guard parts.count == 2 else { continue }
                let posts = await latest(platform: parts[0], user: parts[1])
                let fresh = posts.filter { model.posts.get($0.key) == nil }
                if !posts.isEmpty { model.posts.ingest(tabId: Feeds.watchTabId, list: posts) }
                newPosts += fresh
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
            if model.store.state.settings.watchAutoDownload {
                for p in newPosts { _ = model.downloader.enqueue(post: p, accountId: "default") }
            }
            if !newPosts.isEmpty { Log.add("watch", "found \(newPosts.count) new posts") }
        }
    }

    private func latest(platform: String, user: String) async -> [Post] {
        switch platform {
        case "bsky":
            let handle = user.contains(".") ? user : user + ".bsky.social"
            guard let url = URL(string: "https://public.api.bsky.app/xrpc/app.bsky.feed.getAuthorFeed?actor=\(encodeURIComponent(handle))&limit=30&filter=posts_with_media") else { return [] }
            var req = URLRequest(url: url)
            req.timeoutInterval = 20
            guard let body = try? await Net.text(req) else { return [] }
            return await JSEngine.shared.extract(platform: "bsky", body: body)
        case "tumblr":
            let key = model.store.state.settings.tumblrApiKey.trimmed
            guard !key.isEmpty, let page = try? await TumblrFeedFetcher.fetchPage(blog: user, key: key, offset: 0) else { return [] }
            return await JSEngine.shared.extract(platform: "tumblr", body: page.body)
        default:
            return []
        }
    }
}

// MARK: - Danh sách đang follow (chỉ đọc), cho gợi ý user

@MainActor
final class FollowStore: ObservableObject {
    @Published private(set) var follows: [String: [String]] = [:]
    private let fileURL = AppStore.dataDir().appendingPathComponent("follows.json")

    init() {
        if let d = try? Data(contentsOf: fileURL), let m = try? JSONDecoder().decode([String: [String]].self, from: d) { follows = m }
    }

    func set(_ platform: String) -> Set<String> { Set((follows[platform] ?? []).map { $0.lowercased() }) }

    func add(_ platform: String, _ names: [String]) {
        var list = follows[platform] ?? []
        var have = Set(list.map { $0.lowercased() })
        for n in names where !n.isEmpty && !have.contains(n.lowercased()) {
            list.append(n)
            have.insert(n.lowercased())
        }
        if list.count > 5000 { list = Array(list.suffix(5000)) }
        guard list.count != (follows[platform] ?? []).count else { return }
        follows[platform] = list
        save()
    }

    func replace(_ platform: String, _ names: [String]) {
        follows[platform] = Array(names.prefix(5000))
        save()
    }

    private func save() {
        let snap = follows
        let url = fileURL
        DispatchQueue.global(qos: .utility).async {
            if let data = try? JSONEncoder().encode(snap) { try? data.write(to: url, options: .atomic) }
        }
    }

    /// Bluesky: danh sách follow công khai của bạn (app.bsky.graph.getFollows, không cần đăng nhập)
    func readBlueskyFollows(handle raw: String) async -> Int? {
        var h = raw.trimmed
        if h.hasPrefix("@") { h.removeFirst() }
        guard !h.isEmpty else { return nil }
        let handle = h.contains(".") || h.hasPrefix("did:") ? h : h + ".bsky.social"
        var cursor: String?
        var names: [String] = []
        repeat {
            var s = "https://public.api.bsky.app/xrpc/app.bsky.graph.getFollows?actor=\(encodeURIComponent(handle))&limit=100"
            if let cursor { s += "&cursor=" + encodeURIComponent(cursor) }
            guard let url = URL(string: s) else { break }
            var req = URLRequest(url: url)
            req.timeoutInterval = 20
            guard let body = try? await Net.text(req),
                  let j = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any] else {
                if names.isEmpty { return nil }
                break
            }
            for f in (j["follows"] as? [[String: Any]]) ?? [] {
                if let n = f["handle"] as? String { names.append(n.hasSuffix(".bsky.social") ? String(n.dropLast(12)) : n) }
            }
            cursor = j["cursor"] as? String
            try? await Task.sleep(nanoseconds: 300_000_000)
        } while cursor != nil && names.count < 5000
        replace("bsky", names)
        return names.count
    }
}

// MARK: - Tự sao lưu (vào Tệp → Multitab → Backups, giữ 5 bản mới nhất)

enum AutoBackup {
    static let keep = 5

    static var dir: URL { Downloader.documentsDir.appendingPathComponent("Backups", isDirectory: true) }

    @MainActor
    static func runIfDue(store: AppStore, history: DownloadHistory) {
        let mode = store.state.settings.autoBackup
        guard mode != "off" else { return }
        let every: Double = mode == "daily" ? 86400 : 7 * 86400
        let last = UserDefaults.standard.double(forKey: "autoBackupAt")
        guard Date().timeIntervalSince1970 - last >= every else { return }
        do {
            let data = try Backup.export(store: store, history: history, opts: BackupOptions())
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let f = DateFormatter()
            f.dateFormat = "yyyy-MM-dd-HHmm"
            let url = dir.appendingPathComponent("multitab-auto-\(f.string(from: Date())).json")
            try data.write(to: url, options: .atomic)
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "autoBackupAt")
            prune()
        } catch {
            Log.add("backup", "auto backup failed", error: error)
        }
    }

    static func prune() {
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        let list = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("multitab-auto-") }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
        for u in list.dropFirst(keep) { try? FileManager.default.removeItem(at: u) }
    }
}

// MARK: - Phân tích ảnh trong lưới (màu, mặt, người, dHash) theo yêu cầu

@MainActor
enum ImageScanner {
    static func scan(_ items: [MediaItem], model: AppModel) async {
        let jobs = model.jobs
        let todo = items.filter { $0.media.type != .video && !VisionIndex.shared.has($0.id, full: true) }
        guard !todo.isEmpty else {
            jobs.lastMessage = tr("scanNothing")
            return
        }
        guard jobs.start(tr("scanTitle")) else {
            jobs.lastMessage = tr("jobBusy")
            return
        }
        var done = 0
        for it in todo {
            if jobs.cancelled { break }
            guard let url = it.media.gridImage else { continue }
            let acc = model.store.accountId(forTab: it.tabId)
            let cookies = await model.accounts.cookies(for: acc)
            // Ảnh lớn hơn ảnh lưới một chút để mặt đủ rõ khi nhận diện
            if let img = await ImageLoader.shared.load(url, platform: PlatformID(rawValue: it.post.platform), cookies: cookies, maxPixel: 800) {
                let id = it.id
                await Task.detached(priority: .utility) {
                    _ = VisionIndex.shared.analyzeNow(id, image: img)
                    ColorIndex.shared.record(id, image: img)
                }.value
            }
            done += 1
            jobs.update(tr("scanProgress", ["n": done, "t": todo.count]), progress: Double(done) / Double(todo.count))
        }
        jobs.finish(jobs.cancelled ? tr("jobStopped", ["n": done]) : tr("scanDone", ["n": done]))
    }
}
