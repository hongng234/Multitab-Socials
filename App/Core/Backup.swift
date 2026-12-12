import Foundation

/// Sao lưu / khôi phục JSON tương thích bản Windows (renderer/backup.js: app "multitab-pc", kind "backup", version 2).
/// File không chứa mật khẩu hay cookie: sang máy khác cần đăng nhập lại.
struct BackupFile: Decodable {
    var app: String
    var kind: String
    var accounts: [Account]
    var workspaces: [Workspace]
    var activeWorkspace: String
    var tgNames: [String: String]
    var fbNames: [String: String]
    var settings: Settings?
    var quickHistory: [String]
    var history: [HistoryEntry]

    enum CodingKeys: String, CodingKey {
        case app, kind, accounts, workspaces, activeWorkspace, tgNames, fbNames, settings, quickHistory, history
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        app = c.str(.app)
        kind = c.str(.kind)
        accounts = c.list(.accounts, Account.self)
        workspaces = c.list(.workspaces, Workspace.self)
        activeWorkspace = c.str(.activeWorkspace)
        tgNames = c.strDict(.tgNames).filter { $0.key.matches("^-?\\d{1,20}$") }
        fbNames = c.strDict(.fbNames).filter { $0.key.matches("^[\\w.\\-]{1,100}$") }
        settings = (try? c.decode(Settings.self, forKey: .settings))
        quickHistory = c.list(.quickHistory, String.self)
        history = c.list(.history, HistoryEntry.self)
    }

    var hasAnything: Bool { !workspaces.isEmpty || settings != nil || !quickHistory.isEmpty || !history.isEmpty }
    var tabCount: Int { workspaces.reduce(0) { $0 + $1.tabs.count } }
}

struct BackupOptions {
    var tabs = true
    var settings = true
    var tumblrKey = false
    var quick = true
    var history = true
}

enum Backup {
    /// Tạo nội dung file sao lưu
    @MainActor
    static func export(store: AppStore, history: DownloadHistory, opts: BackupOptions) throws -> Data {
        let enc = JSONEncoder()
        func json<T: Encodable>(_ v: T) throws -> Any {
            try JSONSerialization.jsonObject(with: enc.encode(v), options: [.fragmentsAllowed])
        }
        let iso = ISO8601DateFormatter()
        var out: [String: Any] = ["app": "multitab-pc", "kind": "backup", "version": 2, "exported": iso.string(from: Date()), "from": "ios"]
        let s = store.state
        if opts.tabs {
            out["accounts"] = try json(s.accounts)
            out["workspaces"] = try json(s.workspaces)
            out["activeWorkspace"] = s.activeWorkspace
            out["tgNames"] = s.tgNames
            out["fbNames"] = s.fbNames
            out["collections"] = [Any]()
        }
        if opts.settings {
            var st = try json(s.settings) as? [String: Any] ?? [:]
            if !opts.tumblrKey { st.removeValue(forKey: "tumblrApiKey") }
            out["settings"] = st
        }
        if opts.quick { out["quickHistory"] = s.quickHistory }
        if opts.history { out["history"] = try json(history.all()) }
        return try JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys])
    }

    static func parse(_ data: Data) -> BackupFile? {
        guard let f = try? JSONDecoder().decode(BackupFile.self, from: data), f.hasAnything else { return nil }
        return f
    }

    /// Nhập. replace = thay toàn bộ nhóm hiện tại. Trả về mô tả những gì đã nhập.
    @MainActor
    static func apply(_ f: BackupFile, store: AppStore, history: DownloadHistory, tabs: Bool, replace: Bool, settings: Bool, quick: Bool, hist: Bool) -> [String] {
        var parts: [String] = []
        var st = store.state
        // Tài khoản: chỉ tên (đăng nhập phải làm lại)
        for a in f.accounts where !st.accounts.contains(where: { $0.id == a.id }) {
            st.accounts.append(Account(id: a.id, name: a.name))
        }
        let accIds = Set(st.accounts.map(\.id))
        if tabs, !f.workspaces.isEmpty {
            let wss: [Workspace] = f.workspaces.map { w in
                var w2 = w
                if !replace { w2.id = makeUid() }
                w2.tabs = w.tabs.filter { $0.url.matches("^https?://") }.map { t in
                    var t2 = t
                    if !replace { t2.id = makeUid() }
                    if !accIds.contains(t2.accountId) { t2.accountId = "default" }
                    return t2
                }
                return w2
            }
            for (k, v) in f.tgNames where st.tgNames[k] == nil { st.tgNames[k] = String(v.prefix(120)) }
            for (k, v) in f.fbNames where st.fbNames[k] == nil { st.fbNames[k] = String(v.prefix(120)) }
            if replace {
                st.workspaces = wss
                st.activeWorkspace = wss.contains(where: { $0.id == f.activeWorkspace }) ? f.activeWorkspace : wss[0].id
            } else {
                st.workspaces.append(contentsOf: wss)
            }
            parts.append(L10n.t("bkPartGroups", ["n": wss.count]))
        }
        if settings, let s = f.settings {
            var ns = s
            // Giữ các cài đặt chỉ có trên iPhone và Tumblr key hiện tại nếu file không có
            let cur = st.settings
            ns.saveTo = cur.saveTo
            ns.albumPerUser = cur.albumPerUser
            ns.maxLive = cur.maxLive
            ns.mediaColumns = cur.mediaColumns
            ns.tabColumns = cur.tabColumns
            if ns.tumblrApiKey.isEmpty { ns.tumblrApiKey = cur.tumblrApiKey }
            if f.app == "multitab-pc", ns.theme == "dark" || ns.theme == "light" {
                // bản PC chỉ có sáng/tối: giữ lựa chọn trên iPhone
                ns.theme = cur.theme
            }
            st.settings = ns
            parts.append(L10n.t("bkPartSettings"))
        }
        if quick, !f.quickHistory.isEmpty {
            let add = f.quickHistory.filter { !st.quickHistory.contains($0) }
            st.quickHistory = Array((add + st.quickHistory).suffix(100))
            parts.append(L10n.t("bkPartQuick", ["n": add.count]))
        }
        store.state = st
        if hist, !f.history.isEmpty {
            parts.append(L10n.t("bkPartHistory", ["n": history.importEntries(f.history)]))
        }
        return parts
    }
}
