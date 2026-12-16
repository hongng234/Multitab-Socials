import Foundation
import Combine
import CryptoKit

/// Post bắt được từ các tab (giống main/capture.js của bản Windows).
/// - byTab: mọi post tab đã thấy (cho lưới Media; giữ cả khi tab ngủ)
/// - current: post của trang đang mở trong tab (reset khi đổi hostname + pathname), dùng cho "Tải hết tab"
@MainActor
final class PostStore: ObservableObject {
    static let maxPosts = 60000
    static let maxPerTab = 6000

    private(set) var posts: [String: Post] = [:]
    private var order: [String] = [] // thứ tự thêm vào posts (để bỏ bớt cái cũ)
    private var byTab: [String: [String: Int]] = [:]
    private var current: [String: [String]] = [:]
    private var seq = 0

    /// Tăng mỗi khi có post mới (giao diện theo dõi để vẽ lại; đã gộp nhiều lần thay đổi gần nhau)
    @Published private(set) var version = 0
    @Published private(set) var tabCounts: [String: Int] = [:]
    private var bumpScheduled = false

    func get(_ key: String) -> Post? { posts[key] }
    func get(platform: String, postId: String) -> Post? { posts["\(platform):\(postId)"] }

    /// Thêm post bắt được ở tab. Giữ bản có nhiều media hơn.
    func ingest(tabId: String, list: [Post]) {
        guard !list.isEmpty else { return }
        var tabMap = byTab[tabId] ?? [:]
        var cur = current[tabId] ?? []
        var curSet = Set(cur)
        for p in list {
            let key = p.key
            if let old = posts[key] {
                if p.media.count >= old.media.count { posts[key] = p }
            } else {
                posts[key] = p
                order.append(key)
            }
            if tabMap[key] == nil {
                seq += 1
                tabMap[key] = seq
            }
            if firstSeen[key] == nil { firstSeen[key] = nowMs() }
            if !curSet.contains(key) {
                curSet.insert(key)
                cur.append(key)
            }
        }
        if tabMap.count > PostStore.maxPerTab {
            let drop = tabMap.sorted { $0.value < $1.value }.prefix(tabMap.count - PostStore.maxPerTab)
            for (k, _) in drop { tabMap.removeValue(forKey: k) }
        }
        byTab[tabId] = tabMap
        current[tabId] = cur
        if posts.count > PostStore.maxPosts {
            let drop = posts.count - PostStore.maxPosts
            for k in order.prefix(drop) {
                posts.removeValue(forKey: k)
                firstSeen.removeValue(forKey: k)
            }
            order.removeFirst(min(drop, order.count))
        }
        tabCounts[tabId] = tabMap.count
        bump()
        scheduleSave()
    }

    /// Thêm một post lẻ (vd. dựng từ nút ⬇ trong trang) mà không gắn với tab
    func put(_ p: Post) {
        if posts[p.key] == nil { order.append(p.key) }
        posts[p.key] = p
    }

    /// Trang trong tab đã đổi (hostname + pathname khác): bắt đầu lại danh sách "trang hiện tại"
    func resetCurrent(tabId: String) {
        current[tabId] = []
    }

    func forgetTab(_ tabId: String) {
        byTab.removeValue(forKey: tabId)
        current.removeValue(forKey: tabId)
        tabCounts.removeValue(forKey: tabId)
        bump()
        scheduleSave()
    }

    func clearTab(_ tabId: String) {
        forgetTab(tabId)
    }

    func currentPosts(tabId: String) -> [Post] {
        (current[tabId] ?? []).compactMap { posts[$0] }
    }

    func postsOfTab(_ tabId: String) -> [(post: Post, seq: Int)] {
        (byTab[tabId] ?? [:]).compactMap { k, s -> (post: Post, seq: Int)? in
            guard let p = posts[k] else { return nil }
            return (post: p, seq: s)
        }
    }

    /// Các media của những tab cho trước, mới thấy trước
    /// users: chỉ bài của những user này (chữ thường) trên nền tảng `platform`. byDate: xếp theo ngày đăng.
    func mediaItems(tabIds: [String], users: Set<String>? = nil, platform: String? = nil, byDate: Bool = false) -> [MediaItem] {
        PostStore.buildItems(posts: posts, byTab: byTab, tabIds: tabIds, users: users, platform: platform, byDate: byDate)
    }

    /// Bản chụp dữ liệu (copy-on-write, rẻ) để lưới Media tính ở luồng nền
    struct Snapshot {
        let posts: [String: Post]
        let byTab: [String: [String: Int]]
        let firstSeen: [String: Double]
    }

    func snapshot() -> Snapshot { Snapshot(posts: posts, byTab: byTab, firstSeen: firstSeen) }

    /// Số media của các bài thấy lần đầu sau mốc `since` (ms)
    func newMediaCount(since: Double) -> Int {
        var n = 0
        for (k, t) in firstSeen where t > since {
            if let p = posts[k] { n += p.media.count }
        }
        return n
    }

    nonisolated static func buildItems(posts: [String: Post], byTab: [String: [String: Int]], tabIds: [String], users: Set<String>?, platform: String?, byDate: Bool) -> [MediaItem] {
        var out: [MediaItem] = []
        var seen = Set<String>()
        var list: [(Post, Int, String)] = []
        var seenPost = Set<String>()
        for t in tabIds {
            for (k, s) in byTab[t] ?? [:] {
                guard let p = posts[k] else { continue }
                if let users {
                    if let platform, p.platform != platform { continue }
                    if !users.contains(p.user.lowercased()) { continue }
                    // Cùng bài thấy ở nhiều tab: chỉ lấy một lần
                    if seenPost.contains(k) { continue }
                    seenPost.insert(k)
                }
                list.append((p, s, t))
            }
        }
        if byDate {
            list.sort { (a: (Post, Int, String), b: (Post, Int, String)) -> Bool in
                if a.0.date != b.0.date { return a.0.date > b.0.date }
                return a.1 > b.1
            }
        } else {
            list.sort { $0.1 > $1.1 }
        }
        for (p, s, t) in list {
            for (i, m) in p.media.enumerated() {
                let id = "\(p.platform):\(m.id)"
                if seen.contains(id) { continue }
                seen.insert(id)
                out.append(MediaItem(post: p, media: m, index: i, tabId: t, seq: s))
            }
        }
        return out
    }

    /// Facebook (nút ⬇ trong tab): "m:<mã ảnh/video>,..." → bài đã bắt được có chứa media đó
    func findFbPost(mediaIds: [String]) -> Post? {
        let ids = Set(mediaIds)
        var hits: [(Post, Int)] = []
        for p in posts.values where p.platform == "fb" {
            let n = p.media.filter { ids.contains($0.id) || ($0.fbVideo.map(ids.contains) ?? false) }.count
            if n > 0 { hits.append((p, n)) }
        }
        if hits.count == 1 { return hits[0].0 }
        if hits.count > 1 {
            hits.sort { $0.1 > $1.1 }
            if hits[0].1 > hits[1].1 { return hits[0].0 }
        }
        return nil
    }

    // MARK: - Lưu xuống máy (mở lại app vẫn còn lưới Media)

    /// Giữ tối đa bấy nhiêu post mới thấy nhất khi lưu
    static let persistMax = 20000
    private var saveTask: Task<Void, Never>?
    private var dirty = false

    nonisolated static var cacheURL: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("posts-cache.json")
    }

    struct CacheFile: Codable {
        var version = 1
        var seq = 0
        var posts: [Post] = []
        var tabs: [String: [String: Int]] = [:]
        /// Lần đầu thấy post (ms), cho "Từ lần trước"
        var seen: [String: Double] = [:]

        init(seq: Int, posts: [Post], tabs: [String: [String: Int]], seen: [String: Double] = [:]) {
            self.seq = seq
            self.posts = posts
            self.tabs = tabs
            self.seen = seen
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            version = c.int(.version, 1)
            seq = c.int(.seq, 0)
            posts = c.list(.posts, Post.self)
            tabs = (try? c.decode([String: [String: Int]].self, forKey: .tabs)) ?? [:]
            seen = (try? c.decode([String: Double].self, forKey: .seen)) ?? [:]
        }
    }

    /// Link ảnh/video Instagram (và FB CDN) có hạn: tham số oe= là giây (hex) hết hạn.
    /// true nếu có link hết hạn trước `before` (giây). Bài học 9.2 của bản Windows.
    nonisolated static func expires(_ p: Post, before: Double) -> Bool {
        for m in p.media {
            for u in [m.url, m.thumb, m.view] {
                guard let u, let r = u.range(of: "[?&]oe=([0-9A-Fa-f]{6,10})", options: .regularExpression) else { continue }
                let hex = u[r].split(separator: "=").last.map(String.init) ?? ""
                if let t = UInt64(hex, radix: 16), Double(t) < before { return true }
            }
        }
        return false
    }

    /// Ảnh nhỏ dạng data: (Telegram, tới 400 KB) không ghi vào file bài: cất vào bộ nhớ đệm ảnh,
    /// thay bằng khóa "cache:<sha>". Bài học 9.3 của bản Windows.
    nonisolated static func stripInlineThumbs(_ p: Post) -> Post {
        var out = p
        for i in out.media.indices {
            guard let t = out.media[i].thumb, t.hasPrefix("data:"), t.count > 2048 else { continue }
            let key = "cache:" + SHA256.hash(data: Data(t.utf8)).map { String(format: "%02x", $0) }.joined()
            if !FileManager.default.fileExists(atPath: DiskImageCache.file(for: key).path),
               let comma = t.firstIndex(of: ","),
               let bytes = Data(base64Encoded: String(t[t.index(after: comma)...])) {
                DiskImageCache.write(bytes, for: key)
            }
            out.media[i].thumb = key
        }
        return out
    }

    /// Đã nạp xong bộ nhớ đệm lúc mở app (Nhóm Tumblr dựa vào đó để biết đã lấy tới đâu)
    private(set) var cacheLoaded = false
    /// Thời điểm (ms) lần đầu thấy mỗi post
    private var firstSeen: [String: Double] = [:]

    func firstSeen(_ key: String) -> Double { firstSeen[key] ?? 0 }

    /// Số bài và ngày bài cũ nhất của từng user trong một tab (chữ thường)
    func userStats(tabId: String) -> [String: (count: Int, oldest: Double)] {
        var out: [String: (count: Int, oldest: Double)] = [:]
        for k in (byTab[tabId] ?? [:]).keys {
            guard let p = posts[k] else { continue }
            let u = p.user.lowercased()
            var v = out[u] ?? (0, Double.infinity)
            v.count += 1
            v.oldest = min(v.oldest, p.date)
            out[u] = v
        }
        return out
    }

    var savedCount: Int { posts.count }

    private var userCacheVersion = -1
    private var userCache: [String: [String: Int]] = [:]

    /// Số bài theo user, theo từng mạng (cho gợi ý user, thống kê)
    func usersByPlatform() -> [String: [String: Int]] {
        if userCacheVersion == version { return userCache }
        var m: [String: [String: Int]] = [:]
        for p in posts.values where !p.user.isEmpty {
            m[p.platform, default: [:]][p.user, default: 0] += 1
        }
        userCache = m
        userCacheVersion = version
        return m
    }

    private func scheduleSave() {
        dirty = true
        guard saveTask == nil else { return }
        saveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard let self else { return }
            self.saveTask = nil
            self.saveNow()
        }
    }

    /// Ghi ngay (gọi khi app vào nền). Bỏ qua tab ảo của màn hình nhập Following.
    func saveNow() {
        guard dirty else { return }
        dirty = false
        var newest: [String: Int] = [:]
        for (t, m) in byTab where !t.hasPrefix("import:") {
            for (k, s) in m where s > (newest[k] ?? 0) { newest[k] = s }
        }
        var ranked: [(key: String, value: Int)] = Array(newest)
        ranked.sort { (a: (key: String, value: Int), b: (key: String, value: Int)) -> Bool in a.value > b.value }
        if ranked.count > PostStore.persistMax { ranked = Array(ranked.prefix(PostStore.persistMax)) }
        var keep = Set<String>()
        var list: [Post] = []
        for r in ranked {
            if let p = posts[r.key] {
                keep.insert(r.key)
                list.append(p)
            }
        }
        var tabs: [String: [String: Int]] = [:]
        for (t, m) in byTab where !t.hasPrefix("import:") {
            var f: [String: Int] = [:]
            for (k, v) in m where keep.contains(k) { f[k] = v }
            if !f.isEmpty { tabs[t] = f }
        }
        var seenOut: [String: Double] = [:]
        for k in keep { if let t = firstSeen[k] { seenOut[k] = t } }
        let raw = CacheFile(seq: seq, posts: list, tabs: tabs, seen: seenOut)
        let url = PostStore.cacheURL
        DispatchQueue.global(qos: .utility).async {
            do {
                // Bỏ bài có link sắp hết hạn (12 giờ tới), tách ảnh nhỏ data: ra file riêng
                let limit = Date().timeIntervalSince1970 + 12 * 3600
                var file = raw
                file.posts = raw.posts.filter { !PostStore.expires($0, before: limit) }.map { PostStore.stripInlineThumbs($0) }
                let data = try JSONEncoder().encode(file)
                try data.write(to: url, options: .atomic)
            } catch {
                Log.add("cache", "save posts failed", error: error)
            }
        }
    }

    /// Nạp lúc mở app. validTabs: tab / nhóm còn tồn tại (bỏ post của tab đã xóa).
    func loadCache(validTabs: Set<String>) async {
        let url = PostStore.cacheURL
        let file: CacheFile? = await Task.detached(priority: .utility) {
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? JSONDecoder().decode(CacheFile.self, from: data)
        }.value
        defer { cacheLoaded = true }
        guard let file else { return }
        let now = Date().timeIntervalSince1970
        // Post bắt được trong lúc đang nạp (trước) phải nằm trên post cũ (sau): cộng thêm file.seq
        let live = byTab
        for (t, m) in live {
            var shifted: [String: Int] = [:]
            for (k, s) in m { shifted[k] = s + file.seq }
            byTab[t] = shifted
        }
        seq += file.seq
        var older: [String] = []
        for p in file.posts where posts[p.key] == nil && !PostStore.expires(p, before: now) {
            posts[p.key] = p
            older.append(p.key)
            if let t = file.seen[p.key], firstSeen[p.key] == nil { firstSeen[p.key] = t }
        }
        order = Array(older.reversed()) + order
        for (t, m) in file.tabs where validTabs.contains(t) {
            var tabMap = byTab[t] ?? [:]
            for (k, s) in m where posts[k] != nil && tabMap[k] == nil { tabMap[k] = s }
            byTab[t] = tabMap
            tabCounts[t] = tabMap.count
        }
        bump()
    }

    /// Xóa toàn bộ post đã lưu (lưới Media trống cho tới khi các tab tải lại)
    func clearAll() {
        posts = [:]
        order = []
        byTab = [:]
        current = [:]
        tabCounts = [:]
        firstSeen = [:]
        dirty = false
        saveTask?.cancel()
        saveTask = nil
        try? FileManager.default.removeItem(at: PostStore.cacheURL)
        bump()
    }

    private func bump() {
        guard !bumpScheduled else { return }
        bumpScheduled = true
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard let self else { return }
            self.bumpScheduled = false
            self.version &+= 1
        }
    }
}
