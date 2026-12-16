import Foundation

/// Lấy bài của các blog trong một Nhóm Media qua Tumblr API (API key của người dùng, trong Cài đặt).
/// Chỉ đọc bài công khai (GET /v2/blog/{blog}/posts). Không follow / unfollow gì.
///
/// Xếp như một dòng thời gian chung: mỗi lượt lấy trang kế của những blog mà bài cũ nhất đã lấy
/// còn mới nhất (blog chưa lấy trang nào được ưu tiên trước). Nhờ vậy bài mới tải thêm nằm ở cuối lưới.
@MainActor
final class TumblrFeedFetcher {
    /// Mỗi lượt lấy tối đa bấy nhiêu blog, chạy song song bấy nhiêu yêu cầu (nhẹ tay với API: giới hạn 1000 lần/giờ)
    nonisolated static let blogsPerRound = 10
    nonisolated static let parallel = 3
    nonisolated static let pageSize = 20

    struct BlogState {
        var offset = 0
        /// Ngày đăng (ms) của bài cũ nhất đã lấy; chưa lấy trang nào = vô cực
        var oldest = Double.infinity
        var done = false
        var fails = 0
    }

    struct RoundResult {
        var requests = 0
        var posts = 0
        /// Mọi blog đã lấy hết bài
        var finished = false
        /// Lỗi cần báo người dùng (key sai, bị giới hạn...)
        var problem: String?
    }

    unowned let model: AppModel
    /// Khóa "feedId:blog"
    private var blogs: [String: BlogState] = [:]
    private var pausedUntil: Date?
    /// Nhóm đã dựng lại tiến độ từ bộ nhớ đệm (mở lại app không lật lại từ đầu)
    private var restored = Set<String>()

    /// Tiến độ từng blog suy ra từ bài đã lưu: offset = số bài đã có, bài cũ nhất = ngày cũ nhất.
    /// Không lưu riêng offset, nên bộ nhớ đệm có bỏ bớt bài thì cũng không báo nhầm "đã lấy hết" (bài học 9.1).
    private func restoreIfNeeded(_ feed: MediaFeed) {
        guard !restored.contains(feed.id), model.posts.cacheLoaded else { return }
        restored.insert(feed.id)
        let stats = model.posts.userStats(tabId: feed.sourceTabId)
        for name in feed.users {
            let k = feed.id + ":" + name
            guard blogs[k] == nil, let s = stats[name], s.count > 0 else { continue }
            var st = BlogState()
            st.offset = s.count
            st.oldest = s.oldest
            blogs[k] = st
        }
    }

    init(model: AppModel) {
        self.model = model
    }

    func forget(feedId: String) {
        blogs = blogs.filter { !$0.key.hasPrefix(feedId + ":") }
    }

    /// Kéo xuống để làm mới: lấy lại từ bài mới nhất
    func reset(feedId: String) {
        forget(feedId: feedId)
        restored.insert(feedId)
    }

    /// Số blog đã lấy hết / tổng số (hiện trong giao diện)
    func progress(_ feed: MediaFeed) -> (done: Int, total: Int) {
        let done = feed.users.filter { blogs[feed.id + ":" + $0]?.done == true }.count
        return (done, feed.users.count)
    }

    func loadRound(_ feed: MediaFeed) async -> RoundResult {
        var result = RoundResult()
        let key = model.store.state.settings.tumblrApiKey.trimmed
        guard !key.isEmpty else {
            result.problem = L10n.t("tbNoKey")
            return result
        }
        if let until = pausedUntil, until > Date() {
            result.problem = L10n.t("tbRateLimited")
            return result
        }
        restoreIfNeeded(feed)
        var pending: [(String, BlogState)] = []
        for name in feed.users {
            let st: BlogState = blogs[feed.id + ":" + name] ?? BlogState()
            if !st.done { pending.append((name, st)) }
        }
        pending.sort { (a: (String, BlogState), b: (String, BlogState)) -> Bool in
            if a.1.oldest != b.1.oldest { return a.1.oldest > b.1.oldest }
            return a.0 < b.0
        }
        let candidates: [(String, BlogState)] = Array(pending.prefix(TumblrFeedFetcher.blogsPerRound))
        if candidates.isEmpty {
            result.finished = true
            return result
        }

        let tabId = feed.sourceTabId
        var queue = Array(candidates)
        while !queue.isEmpty {
            let batch = Array(queue.prefix(TumblrFeedFetcher.parallel))
            queue.removeFirst(batch.count)
            let pages = await withTaskGroup(of: (String, Result<TumblrPage, Error>).self) { group in
                for (blog, st) in batch {
                    group.addTask {
                        do {
                            let page = try await TumblrFeedFetcher.fetchPage(blog: blog, key: key, offset: st.offset)
                            return (blog, .success(page))
                        } catch {
                            return (blog, .failure(error))
                        }
                    }
                }
                var out: [(String, Result<TumblrPage, Error>)] = []
                for await r in group { out.append(r) }
                return out
            }
            for (blog, r) in pages {
                result.requests += 1
                var st = blogs[feed.id + ":" + blog] ?? BlogState()
                switch r {
                case .success(let page):
                    st.fails = 0
                    // Sắp hết lượt (1.000/giờ, 5.000/ngày): nghỉ tới lúc Tumblr mở lại
                    if let left = page.dayLeft, left <= 5 {
                        pausedUntil = Date().addingTimeInterval(page.dayReset ?? 3600)
                    } else if let left = page.hourLeft, left <= 5 {
                        pausedUntil = Date().addingTimeInterval(page.hourReset ?? 900)
                    }
                    st.offset += page.rawCount
                    if let o = page.oldest { st.oldest = min(st.oldest, o) }
                    if page.rawCount < TumblrFeedFetcher.pageSize || (page.total.map { st.offset >= $0 } ?? false) {
                        st.done = true
                        if st.oldest == .infinity { st.oldest = 0 }
                    }
                    let posts = await JSEngine.shared.extract(platform: "tumblr", body: page.body)
                    if !posts.isEmpty {
                        model.posts.ingest(tabId: tabId, list: posts)
                        result.posts += posts.count
                    }
                case .failure(let error):
                    var code = 0
                    if let e = error as? NetError, case .http(let c) = e { code = c }
                    switch code {
                    case 401, 403:
                        Log.add("tumblr-api", "key rejected (HTTP \(code))")
                        result.problem = L10n.t("tbBadKey")
                        return result
                    case 429:
                        pausedUntil = Date().addingTimeInterval(15 * 60)
                        Log.add("tumblr-api", "rate limited, pausing 15 min")
                        result.problem = L10n.t("tbRateLimited")
                        return result
                    case 404:
                        st.done = true
                        st.oldest = 0
                        Log.add("tumblr-api", "blog not found: \(blog)")
                    default:
                        st.fails += 1
                        if st.fails >= 3 {
                            st.done = true
                            st.oldest = 0
                        }
                        Log.add("tumblr-api", "\(blog) offset \(st.offset) failed (\(st.fails)/3)", error: error)
                    }
                }
                blogs[feed.id + ":" + blog] = st
            }
            // Nhẹ tay: nghỉ giữa các đợt
            if !queue.isEmpty { try? await Task.sleep(nanoseconds: 400_000_000) }
        }
        result.finished = feed.users.allSatisfy { blogs[feed.id + ":" + $0]?.done == true }
        if let until = pausedUntil, until > Date(), !result.finished {
            Log.add("tumblr-api", "quota nearly used, pausing until \(until)")
            result.problem = L10n.t("tbRateLimited")
        }
        return result
    }

    struct TumblrPage {
        var body: String
        /// Số bài API trả về (kể cả bài không có ảnh/video) để tính offset
        var rawCount: Int
        var total: Int?
        var oldest: Double?
        /// Lượt gọi còn lại và số giây tới lúc đặt lại (header x-ratelimit-*)
        var hourLeft: Int?
        var hourReset: Double?
        var dayLeft: Int?
        var dayReset: Double?
    }

    nonisolated static func pageUrl(blog: String, key: String, offset: Int) -> URL? {
        var c = URLComponents(string: "https://api.tumblr.com/v2/blog/\(blog)/posts")
        c?.queryItems = [
            URLQueryItem(name: "api_key", value: key),
            URLQueryItem(name: "npf", value: "true"),
            URLQueryItem(name: "reblog_info", value: "true"),
            URLQueryItem(name: "limit", value: String(pageSize)),
            URLQueryItem(name: "offset", value: String(offset)),
        ]
        return c?.url
    }

    nonisolated static func fetchPage(blog: String, key: String, offset: Int) async throws -> TumblrPage {
        guard let url = pageUrl(blog: blog, key: key, offset: offset) else { throw NetError.noUrl }
        var req = URLRequest(url: url)
        req.timeoutInterval = 30
        let (data, http) = try await Net.data(req)
        var page = parsePage(String(decoding: data, as: UTF8.self))
        func num(_ name: String) -> Double? { (http.value(forHTTPHeaderField: name)).flatMap { Double($0.trimmingCharacters(in: .whitespaces)) } }
        page.hourLeft = num("X-Ratelimit-Perhour-Remaining").map { Int($0) }
        page.hourReset = num("X-Ratelimit-Perhour-Reset")
        page.dayLeft = num("X-Ratelimit-Perday-Remaining").map { Int($0) }
        page.dayReset = num("X-Ratelimit-Perday-Reset")
        return page
    }

    /// Đọc số bài, tổng số bài, ngày bài cũ nhất từ JSON của API
    nonisolated static func parsePage(_ body: String) -> TumblrPage {
        var page = TumblrPage(body: body, rawCount: 0, total: nil, oldest: nil)
        guard let data = body.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let resp = root["response"] as? [String: Any] else { return page }
        let posts = resp["posts"] as? [[String: Any]] ?? []
        page.rawCount = posts.count
        page.total = (resp["total_posts"] as? NSNumber)?.intValue ?? ((resp["blog"] as? [String: Any])?["posts"] as? NSNumber)?.intValue
        let times = posts.compactMap { ($0["timestamp"] as? NSNumber)?.doubleValue }.filter { $0 > 0 }
        if let m = times.min() { page.oldest = m * 1000 }
        return page
    }
}
