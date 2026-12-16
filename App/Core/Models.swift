import Foundation

// Dữ liệu lưu của app. Tên trường giống bản Windows (renderer/app.js: defaultState, normalizeTab)
// để file sao lưu dùng qua lại được.

let LOOK_COLORS = ["#e5484d", "#f76b15", "#ffc53d", "#46a758", "#12a594", "#0090ff", "#3e63dd", "#8e4ec6", "#d6409f", "#8d8d8d"]
let LOOK_EMOJI = ["⭐", "🔥", "❤️", "💼", "🎮", "🎬", "📷", "🎨", "🎵", "📰", "🚀", "🌙", "🐱", "🍔", "⚽", "💡", "🔞", "🛒", "📌", "🧪"]
let REFRESH_OPTIONS: [Double] = [0, 1, 2, 5, 10, 15, 30, 60, 120]

struct Account: Codable, Identifiable, Hashable {
    var id: String
    var name: String

    init(id: String, name: String) {
        self.id = id
        self.name = name
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.str(.id)
        name = String(c.str(.name).prefix(60))
        if id.isEmpty || !id.matches("^[\\w-]{1,64}$") { throw DecodingError.dataCorruptedError(forKey: .id, in: c, debugDescription: "bad id") }
    }
}

struct TabFolder: Codable, Identifiable, Hashable {
    var id: String
    var name: String

    init(id: String, name: String) {
        self.id = id
        self.name = name
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.str(.id)
        name = String(c.str(.name, "Folder").prefix(60))
        if id.isEmpty { throw DecodingError.dataCorruptedError(forKey: .id, in: c, debugDescription: "no id") }
    }
}

struct Tab: Codable, Identifiable, Hashable {
    var id: String
    var url: String
    var title: String = ""
    var accountId: String = "default"
    var colSpan: Int = 1
    var rowSpan: Int = 1
    var refreshMin: Double = 0
    var zoom: Double = 1
    var seenAt: Double = nowMs()
    var keepAwake: Bool = false
    var pinned: Bool = false
    var color: String = ""
    var emoji: String = ""
    var folder: String?
    var tgPeer: String?

    init(url: String, title: String = "", accountId: String = "default") {
        id = makeUid()
        self.url = Platforms.migrateTabUrl(url)
        self.title = title
        self.accountId = accountId
    }

    // normalizeTab
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawUrl = c.str(.url)
        if rawUrl.isEmpty { throw DecodingError.dataCorruptedError(forKey: .url, in: c, debugDescription: "no url") }
        id = c.optStr(.id) ?? makeUid()
        url = Platforms.migrateTabUrl(rawUrl)
        title = c.str(.title)
        accountId = c.optStr(.accountId) ?? "default"
        colSpan = clamp(c.int(.colSpan, 1) == 0 ? 1 : c.int(.colSpan, 1), 1, 10)
        rowSpan = clamp(c.int(.rowSpan, 1) == 0 ? 1 : c.int(.rowSpan, 1), 1, 6)
        refreshMin = max(0, c.num(.refreshMin))
        let z = c.num(.zoom, 1)
        zoom = z > 0 ? z : 1
        let s = c.num(.seenAt)
        seenAt = s > 0 ? s : nowMs()
        keepAwake = c.bool(.keepAwake)
        pinned = c.bool(.pinned)
        let col = c.str(.color)
        color = LOOK_COLORS.contains(col) ? col : ""
        emoji = String(c.str(.emoji).prefix(8))
        folder = c.optStr(.folder)
        let peer = c.str(.tgPeer)
        tgPeer = peer.matches("^-?\\d{1,20}$") ? peer : nil
    }

    /// Địa chỉ mở tab: tab Telegram Web lưu web.telegram.org/k/ → mở lại đúng chat đã mở lần trước
    var startUrl: String {
        if let peer = tgPeer, url.matches("^https://web\\.telegram\\.org/[ak]/?$") {
            return (url.hasSuffix("/") ? url : url + "/") + "#" + peer
        }
        return url
    }

    var platform: PlatformID? { Platforms.detect(url) }
}

struct Workspace: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var columns: Int = 5
    var color: String = ""
    var emoji: String = ""
    var tabs: [Tab] = []
    var folders: [TabFolder] = []

    init(name: String) {
        id = makeUid()
        self.name = name
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.optStr(.id) ?? makeUid()
        let n = c.str(.name).trimmed
        name = n.isEmpty ? "Group" : String(n.prefix(60))
        columns = clamp(c.int(.columns, 5) == 0 ? 5 : c.int(.columns, 5), 1, 10)
        let col = c.str(.color)
        color = LOOK_COLORS.contains(col) ? col : ""
        emoji = String(c.str(.emoji).prefix(8))
        tabs = c.list(.tabs, Tab.self)
        folders = c.list(.folders, TabFolder.self)
    }
}

struct MediaSettings: Codable, Hashable {
    var source: String = "all"      // all | ws:<id> | tab:<id>
    var type: String = "all"        // all | photo | video | gif
    var hideReposts: Bool = false
    var hideDupes: Bool = false
    var hideDownloaded: Bool = false
    var size: Double = 230
    var group: String = "none"
    var groupSort: String = "recent"
    var sort: String = "seen"
    var minSize: String = "all"
    var orient: String = "all"
    var color: String = "all"
    var people: String = "all"
    var goneOnly: Bool = false

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        source = c.str(.source, "all")
        type = c.str(.type, "all")
        hideReposts = c.bool(.hideReposts)
        hideDupes = c.bool(.hideDupes, false)
        hideDownloaded = c.bool(.hideDownloaded)
        size = c.num(.size, 230)
        group = c.str(.group, "none")
        if !MediaQuery.groups.contains(group) { group = "none" }
        if !MediaQuery.types.contains(type) { type = "all" }
        groupSort = MediaSettings.pick(c.str(.groupSort), MediaQuery.groupSorts)
        sort = MediaSettings.pick(c.str(.sort), MediaQuery.sorts)
        minSize = MediaSettings.pick(c.str(.minSize), MediaQuery.sizes)
        orient = MediaSettings.pick(c.str(.orient), MediaQuery.orients)
        color = MediaSettings.pick(c.str(.color), MediaQuery.colors)
        people = MediaSettings.pick(c.str(.people), MediaQuery.peoples)
        goneOnly = c.bool(.goneOnly)
    }

    /// Giá trị lạ (file cũ / file bản Windows) → giá trị đầu tiên
    private static func pick(_ v: String, _ allowed: [String]) -> String { allowed.contains(v) ? v : allowed[0] }
}

enum SaveTarget: String, Codable, CaseIterable {
    case photos, files, both
}

struct Settings: Codable, Hashable {
    var lang: String = "vi"
    var theme: String = "system"         // system | dark | light
    var folderTemplate: String = "{platform}/{user}"
    var nameTokens: [String] = ["user", "date", "postId", "index"]
    var nameSeparator: String = "_"
    var dateFormat: String = "YYYY-MM-DD"
    var skipDownloaded: Bool = true
    var hoverButton: Bool = true         // nút ⬇ trong trang
    var autoReveal: Bool = true          // tự bấm "Xem" nội dung nhạy cảm
    var tumblrApiKey: String = ""
    var media = MediaSettings()
    // Chỉ có trên iPhone
    var saveTo: SaveTarget = .both
    var albumPerUser: Bool = true
    var maxLive: Int = 3                 // số trang web chạy cùng lúc
    var mediaColumns: Int = 2
    var tabColumns: Int = 2
    /// Bộ màu gradient (0 = mặc định, 1–12)
    var gradient: Int = 0
    /// Làm mờ app khi chuyển sang app khác
    var privacyBlur: Bool = false
    /// Tự sao lưu: off | daily | weekly
    var autoBackup: String = "off"
    /// Theo dõi user (kiểm tra bài mới lúc mở app): "bsky:tên", "tumblr:tên"
    var watchUsers: [String] = []
    var watchAutoDownload: Bool = false
    /// Tên Bluesky của bạn (để đọc danh sách follow công khai, gợi ý user)
    var bskyHandle: String = ""

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Settings()
        lang = c.str(.lang, d.lang) == "en" ? "en" : "vi"
        let th = c.str(.theme, d.theme)
        theme = ["system", "dark", "light"].contains(th) ? th : d.theme
        folderTemplate = c.str(.folderTemplate, d.folderTemplate)
        let tokens = c.list(.nameTokens, String.self).filter { !$0.isEmpty }
        nameTokens = tokens.isEmpty ? d.nameTokens : tokens
        nameSeparator = c.contains(.nameSeparator) ? c.str(.nameSeparator) : d.nameSeparator
        dateFormat = c.str(.dateFormat, d.dateFormat).isEmpty ? d.dateFormat : c.str(.dateFormat, d.dateFormat)
        skipDownloaded = c.bool(.skipDownloaded, true)
        hoverButton = c.bool(.hoverButton, true)
        autoReveal = c.bool(.autoReveal, true)
        tumblrApiKey = c.str(.tumblrApiKey)
        media = (try? c.decode(MediaSettings.self, forKey: .media)) ?? MediaSettings()
        saveTo = SaveTarget(rawValue: c.str(.saveTo)) ?? .both
        albumPerUser = c.bool(.albumPerUser, true)
        maxLive = clamp(c.int(.maxLive, 3), 1, 6)
        mediaColumns = clamp(c.int(.mediaColumns, 2), 1, 4)
        tabColumns = clamp(c.int(.tabColumns, 2), 1, 2)
        gradient = clamp(c.int(.gradient, 0), 0, 12)
        privacyBlur = c.bool(.privacyBlur)
        let ab = c.str(.autoBackup, "off")
        autoBackup = ["off", "daily", "weekly"].contains(ab) ? ab : "off"
        watchUsers = c.list(.watchUsers, String.self).filter { $0.matches("^(bsky|tumblr):[\\w.-]+$") }
        watchAutoDownload = c.bool(.watchAutoDownload)
        bskyHandle = c.str(.bskyHandle)
    }
}

struct AppState: Codable {
    var version: Int = 1
    var settings = Settings()
    var accounts: [Account] = [Account(id: "default", name: "")]
    var workspaces: [Workspace]
    var activeWorkspace: String
    var quickHistory: [String] = []
    var lastQuickPlatform: String = "x"
    var tgNames: [String: String] = [:]
    var fbNames: [String: String] = [:]
    /// Chỉ có trên iPhone: mã kho cookie (UUID) của từng tài khoản
    var accountStores: [String: String] = [:]
    /// Chỉ có trên iPhone: Nhóm Media (Tumblr Following, nhóm theo danh sách user)
    var feeds: [MediaFeed] = []

    static func fresh() -> AppState {
        let ws = Workspace(name: "Feeds")
        return AppState(workspaces: [ws], activeWorkspace: ws.id)
    }

    init(workspaces: [Workspace], activeWorkspace: String) {
        self.workspaces = workspaces
        self.activeWorkspace = activeWorkspace
    }

    // normalizeState
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = c.int(.version, 1)
        settings = (try? c.decode(Settings.self, forKey: .settings)) ?? Settings()
        var accs = c.list(.accounts, Account.self)
        if !accs.contains(where: { $0.id == "default" }) { accs.insert(Account(id: "default", name: ""), at: 0) }
        accounts = accs
        var wss = c.list(.workspaces, Workspace.self)
        if wss.isEmpty { wss = [Workspace(name: "Feeds")] }
        // Tab dùng tài khoản không còn → tài khoản mặc định
        let accIds = Set(accs.map(\.id))
        for i in wss.indices {
            for j in wss[i].tabs.indices where !accIds.contains(wss[i].tabs[j].accountId) {
                wss[i].tabs[j].accountId = "default"
            }
        }
        workspaces = wss
        let active = c.str(.activeWorkspace)
        activeWorkspace = wss.contains(where: { $0.id == active }) ? active : wss[0].id
        quickHistory = Array(c.list(.quickHistory, String.self).suffix(100))
        let lq = c.str(.lastQuickPlatform, "x")
        lastQuickPlatform = PlatformID(rawValue: lq) != nil ? lq : "x"
        tgNames = c.strDict(.tgNames)
        fbNames = c.strDict(.fbNames)
        accountStores = c.strDict(.accountStores)
        feeds = c.list(.feeds, MediaFeed.self).map { f in
            var f2 = f
            if !accIds.contains(f2.accountId) { f2.accountId = "default" }
            return f2
        }
    }
}

// MARK: - Post chuẩn hóa (do extract.js trả về qua core.js)

struct TgwRef: Codable, Hashable {
    var peer: Int64
    var mid: Int64

    init(peer: Int64, mid: Int64) {
        self.peer = peer
        self.mid = mid
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        peer = Int64(c.num(.peer))
        mid = Int64(c.num(.mid))
    }
}

enum MediaType: String, Codable, Hashable {
    case photo, video, gif
}

struct Media: Codable, Hashable, Identifiable {
    var id: String
    var type: MediaType
    var url: String?
    var ext: String
    var thumb: String?
    var view: String?
    var did: String?
    var cid: String?
    var fbFull: String?
    var fbVideo: String?
    var dashV: String?
    var dashA: String?
    var w: Double?
    var h: Double?
    var dur: Double?
    var size: Double?
    var tgw: TgwRef?

    init(id: String, type: MediaType, url: String?, ext: String, thumb: String? = nil, did: String? = nil, cid: String? = nil, tgw: TgwRef? = nil) {
        self.id = id
        self.type = type
        self.url = url
        self.ext = ext
        self.thumb = thumb
        self.did = did
        self.cid = cid
        self.tgw = tgw
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.str(.id)
        if id.isEmpty { throw DecodingError.dataCorruptedError(forKey: .id, in: c, debugDescription: "no id") }
        type = MediaType(rawValue: c.str(.type)) ?? .photo
        url = c.optStr(.url)
        let e = c.str(.ext)
        ext = e.isEmpty ? (type == .photo ? "jpg" : "mp4") : e
        thumb = c.optStr(.thumb)
        view = c.optStr(.view)
        did = c.optStr(.did)
        cid = c.optStr(.cid)
        fbFull = c.optStr(.fbFull)
        fbVideo = c.optStr(.fbVideo)
        dashV = c.optStr(.dashV)
        dashA = c.optStr(.dashA)
        w = c.optNum(.w)
        h = c.optNum(.h)
        dur = c.optNum(.dur)
        size = c.optNum(.size)
        tgw = try? c.decode(TgwRef.self, forKey: .tgw)
    }

    /// Tỉ lệ cao/rộng để xếp ô (mặc định vuông)
    var aspect: Double {
        if let w, let h, w > 0, h > 0 { return clamp(h / w, 0.3, 3) }
        return 1
    }

    /// Ảnh để hiện trong lưới
    var gridImage: String? { thumb ?? (type == .photo ? (view ?? url) : nil) }
    /// Ảnh lớn để xem trong lightbox
    var bigImage: String? { type == .photo ? (view ?? url ?? thumb) : thumb }

    /// GIF là file ảnh động thật (Tumblr: .gif / .gifv = WebP động), không phải video MP4 như GIF của X
    var isAnimatedImage: Bool {
        guard type == .gif else { return false }
        if ["gif", "webp", "gifv", "png", "apng"].contains(ext.lowercased()) { return true }
        let u = (view ?? url ?? "").lowercased()
        return u.contains(".gif") || u.contains(".webp")
    }
}

struct Post: Codable, Hashable, Identifiable {
    var platform: String
    var postId: String
    var user: String
    var date: Double
    var postUrl: String
    var repost: Bool
    var text: String
    var media: [Media]
    var userName: String?
    var story: Bool?

    var id: String { key }
    var key: String { "\(platform):\(postId)" }

    init(platform: String, postId: String, user: String, date: Double, postUrl: String, repost: Bool = false, text: String = "", media: [Media], userName: String? = nil) {
        self.platform = platform
        self.postId = postId
        self.user = user
        self.date = date
        self.postUrl = postUrl
        self.repost = repost
        self.text = text
        self.media = media
        self.userName = userName
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        platform = c.str(.platform)
        postId = c.str(.postId)
        if platform.isEmpty || postId.isEmpty { throw DecodingError.dataCorruptedError(forKey: .postId, in: c, debugDescription: "no id") }
        user = c.str(.user)
        let d = c.num(.date)
        date = d > 0 ? d : nowMs()
        postUrl = c.str(.postUrl)
        repost = c.bool(.repost)
        text = c.str(.text)
        media = c.list(.media, Media.self)
        userName = c.optStr(.userName)
        story = c.contains(.story) ? c.bool(.story) : nil
    }
}

/// Một media trong lưới Media (kèm post và vị trí trong post)
struct MediaItem: Identifiable, Hashable {
    let post: Post
    let media: Media
    let index: Int
    let tabId: String
    let seq: Int

    var id: String { "\(post.platform):\(media.id)" }
    /// Khóa trong lịch sử tải, giống bản Windows: "platform:mediaId"
    var historyKey: String { id }
}
