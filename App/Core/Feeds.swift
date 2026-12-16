import Foundation

/// Nhóm Media: nguồn của lưới Media không cần tab ở màn hình Tab.
/// - tumblrDashboard: một trang Dashboard → Following chạy ngầm (bài mới của mọi blog bạn follow)
/// - users: chỉ hiện bài của những blog chỉ định (lấy từ mọi tab + Tumblr API nếu bật)
enum FeedKind: String, Codable, CaseIterable {
    case tumblrDashboard
    case users
}

struct MediaFeed: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var kind: FeedKind
    var accountId: String = "default"
    var platform: String = "tumblr"
    /// Tên blog, chữ thường, không trùng
    var users: [String] = []
    /// Nhóm user: lấy bài từng blog qua Tumblr API (cần API key trong Cài đặt)
    var useApi: Bool = true

    init(name: String, kind: FeedKind, accountId: String = "default") {
        id = makeUid()
        self.name = name
        self.kind = kind
        self.accountId = accountId
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.str(.id)
        if id.isEmpty { throw DecodingError.dataCorruptedError(forKey: .id, in: c, debugDescription: "no id") }
        let n = c.str(.name).trimmed
        name = n.isEmpty ? "Feed" : String(n.prefix(60))
        guard let k = FeedKind(rawValue: c.str(.kind)) else {
            throw DecodingError.dataCorruptedError(forKey: .kind, in: c, debugDescription: "bad kind")
        }
        kind = k
        accountId = c.optStr(.accountId) ?? "default"
        platform = c.str(.platform, "tumblr")
        users = Feeds.cleanList(c.list(.users, String.self))
        useApi = c.bool(.useApi, true)
    }

    /// Mã "tab ảo" để gắn post bắt được / lấy qua API vào nhóm
    var sourceTabId: String { Feeds.tabPrefix + id }
}

enum Feeds {
    static let tabPrefix = "feed:"
    static let dashboardUrl = "https://www.tumblr.com/dashboard/following"
    static let followingUrl = "https://www.tumblr.com/following"
    static let maxUsers = 500

    static func isFeedTab(_ tabId: String) -> Bool { tabId.hasPrefix(tabPrefix) }

    /// Tab ảo chứa bài lấy được khi kiểm tra user đang theo dõi (lúc mở app)
    static let watchTabId = "watch:main"
    /// Tab ảo chứa story IG / FB đã xem
    static let storiesTabId = "stories:main"
    /// Các tab ảo luôn tính vào nguồn "Tất cả"
    static let extraTabIds = [watchTabId, storiesTabId]

    /// Tiền tố Tumblr của ô nhập nhanh: t, tb, tum, tumblr
    static var tumblrAliases: Set<String> {
        Set(Platforms.aliases.filter { $0.value == .tumblr }.map(\.key))
    }

    /// "https://www.tumblr.com/Abc", "abc.tumblr.com", "@abc", "t:abc", "t abc" → "abc". Không hợp lệ → nil
    static func normalizeBlog(_ raw: String) -> String? {
        var s = raw.trimmed.lowercased()
        if s.isEmpty { return nil }
        // "t:abc", "tumblr: abc", "t abc"
        if let m = s.firstMatch("^([a-z]+)\\s*:\\s*(.+)$") ?? s.firstMatch("^([a-z]+)\\s+(.+)$"),
           tumblrAliases.contains(m[1]) {
            s = m[2].trimmed
        }
        for p in ["https://", "http://"] where s.hasPrefix(p) { s.removeFirst(p.count) }
        if s.hasPrefix("www.") { s.removeFirst(4) }
        if s.hasPrefix("tumblr.com/") {
            s.removeFirst("tumblr.com/".count)
            if s.hasPrefix("blog/view/") { s.removeFirst("blog/view/".count) }
            s = String(s.split(separator: "/").first ?? "")
        } else if let r = s.range(of: ".tumblr.com") {
            s = String(s[..<r.lowerBound])
        }
        if s.hasPrefix("@") { s.removeFirst() }
        s = String(s.split(whereSeparator: { "/?#".contains($0) }).first ?? "")
        guard s.matches("^[a-z0-9][a-z0-9-]{0,31}$") else { return nil }
        return s
    }

    /// Chuẩn hóa, bỏ trùng (giữ thứ tự), tối đa maxUsers
    static func cleanList(_ list: [String]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for raw in list {
            guard let n = normalizeBlog(raw), !seen.contains(n) else { continue }
            seen.insert(n)
            out.append(n)
            if out.count >= maxUsers { break }
        }
        return out
    }

    /// Tách nhiều tên trong một ô nhập (cách nhau bởi dấu phẩy, khoảng trắng, xuống dòng)
    /// "t service4cops": chữ "t" đứng riêng trước một tên là tiền tố, không phải tên blog
    static func parseInput(_ text: String) -> [String] {
        let words = text.split(whereSeparator: { ", \n\t;".contains($0) }).map(String.init)
        var out: [String] = []
        for (i, w) in words.enumerated() {
            let bare = w.lowercased().hasSuffix(":") ? String(w.lowercased().dropLast()) : w.lowercased()
            if tumblrAliases.contains(bare), i + 1 < words.count { continue }
            if let n = normalizeBlog(w) { out.append(n) }
        }
        return out
    }
}

/// Nguồn đang xem của lưới Media và cách "Tải thêm" cho nguồn đó
struct MediaSpec: Equatable {
    /// Khóa để nhớ "đã hết bài" theo nguồn
    var key: String
    /// Lấy post từ những tab (thật hoặc ảo) này
    var tabIds: [String]
    /// Chỉ hiện bài của những user này (chữ thường) trên nền tảng `platform`
    var users: Set<String>?
    var platform: String?
    /// "Tải thêm": cuộn những tab này
    var scrollTabIds: [String]
    /// "Tải thêm": lấy qua Tumblr API cho nhóm này
    var apiFeed: MediaFeed?
    /// Xếp theo ngày đăng (nhóm) thay vì theo thứ tự bắt được
    var sortByDate = false
    /// ★ Bộ sưu tập: lấy media từ bộ sưu tập này thay vì từ các tab
    var collectionId: String? = nil

    static func tabs(_ ids: [String]) -> MediaSpec {
        MediaSpec(key: ids.joined(separator: ","), tabIds: ids, users: nil, platform: nil, scrollTabIds: ids, apiFeed: nil)
    }
}
