import Foundation
import SwiftUI

/// Toàn bộ dữ liệu lưu của app (nhóm, tab, tài khoản, cài đặt). Tự lưu xuống file JSON.
@MainActor
final class AppStore: ObservableObject {
    @Published var state: AppState {
        didSet { scheduleSave() }
    }

    private let fileURL: URL
    private var saveTask: Task<Void, Never>?

    nonisolated static func dataDir() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Multitab", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    init(fileURL: URL? = nil) {
        let url = fileURL ?? AppStore.dataDir().appendingPathComponent("state.json")
        self.fileURL = url
        let bak = url.appendingPathExtension("bak")
        if let data = try? Data(contentsOf: url), let s = try? JSONDecoder().decode(AppState.self, from: data) {
            state = s
        } else if let data = try? Data(contentsOf: bak), let s = try? JSONDecoder().decode(AppState.self, from: data) {
            // File chính hỏng: cất riêng để xem lại, dùng bản dự phòng
            if FileManager.default.fileExists(atPath: url.path) {
                let broken = url.deletingPathExtension().appendingPathExtension("broken-\(Int(Date().timeIntervalSince1970)).json")
                try? FileManager.default.moveItem(at: url, to: broken)
            }
            Log.add("store", "state.json unreadable, restored from .bak")
            state = s
        } else {
            state = AppState.fresh()
        }
        L10n.lang = state.settings.lang
    }

    private func scheduleSave() {
        L10n.lang = state.settings.lang
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    func saveNow() {
        do {
            let enc = JSONEncoder()
            enc.outputFormatting = [.sortedKeys]
            let data = try enc.encode(state)
            // Giữ bản trước làm .bak (đọc được mới giữ), rồi ghi file tạm + đổi tên (atomic)
            let bak = fileURL.appendingPathExtension("bak")
            if let old = try? Data(contentsOf: fileURL), (try? JSONDecoder().decode(AppState.self, from: old)) != nil {
                try? old.write(to: bak, options: .atomic)
            }
            try data.write(to: fileURL, options: .atomic)
        } catch {
            Log.add("store", "save state.json failed", error: error)
        }
    }

    // MARK: - Nhóm

    var activeIndex: Int {
        state.workspaces.firstIndex(where: { $0.id == state.activeWorkspace }) ?? 0
    }

    var activeWorkspace: Workspace { state.workspaces[activeIndex] }

    func workspaceIndex(_ id: String) -> Int? { state.workspaces.firstIndex(where: { $0.id == id }) }

    @discardableResult
    func addWorkspace(name: String) -> Workspace? {
        let n = name.trimmed
        guard !n.isEmpty else { return nil }
        let ws = Workspace(name: String(n.prefix(60)))
        state.workspaces.append(ws)
        state.activeWorkspace = ws.id
        return ws
    }

    func renameWorkspace(_ id: String, to name: String) {
        let n = name.trimmed
        guard !n.isEmpty, let i = workspaceIndex(id) else { return }
        state.workspaces[i].name = String(n.prefix(60))
    }

    func deleteWorkspace(_ id: String) {
        guard state.workspaces.count > 1, let i = workspaceIndex(id) else { return }
        state.workspaces.remove(at: i)
        if state.activeWorkspace == id { state.activeWorkspace = state.workspaces[0].id }
    }

    func moveWorkspaces(from: IndexSet, to: Int) {
        state.workspaces.move(fromOffsets: from, toOffset: to)
    }

    // MARK: - Tab

    func findTab(_ tabId: String) -> (ws: Int, tab: Int)? {
        for (i, w) in state.workspaces.enumerated() {
            if let j = w.tabs.firstIndex(where: { $0.id == tabId }) { return (i, j) }
        }
        return nil
    }

    func tab(_ tabId: String) -> Tab? {
        guard let p = findTab(tabId) else { return nil }
        return state.workspaces[p.ws].tabs[p.tab]
    }

    func updateTab(_ tabId: String, _ change: (inout Tab) -> Void) {
        guard let p = findTab(tabId) else { return }
        change(&state.workspaces[p.ws].tabs[p.tab])
    }

    /// Thêm tab từ ô thêm nhanh. Trả về tab mới, hoặc nil nếu không hiểu.
    @discardableResult
    func addTab(quick raw: String, accountId: String = "default", workspaceId: String? = nil) -> Tab? {
        let last = PlatformID(rawValue: state.lastQuickPlatform) ?? .x
        guard let url = Platforms.parseQuickEntry(raw, lastPlatform: last) else { return nil }
        if let p = Platforms.platformOfQuickEntry(raw) { state.lastQuickPlatform = p.rawValue }
        else if let p = Platforms.detect(url) { state.lastQuickPlatform = p.rawValue }
        let tab = Tab(url: url, accountId: state.accounts.contains(where: { $0.id == accountId }) ? accountId : "default")
        let wi = workspaceId.flatMap(workspaceIndex) ?? activeIndex
        state.workspaces[wi].tabs.append(tab)
        let entry = raw.trimmed
        state.quickHistory.removeAll { $0 == entry }
        state.quickHistory.append(entry)
        if state.quickHistory.count > 100 { state.quickHistory.removeFirst(state.quickHistory.count - 100) }
        return tab
    }

    func removeTab(_ tabId: String) {
        guard let p = findTab(tabId) else { return }
        state.workspaces[p.ws].tabs.remove(at: p.tab)
    }

    func moveTabs(in wsId: String, from: IndexSet, to: Int) {
        guard let i = workspaceIndex(wsId) else { return }
        state.workspaces[i].tabs.move(fromOffsets: from, toOffset: to)
    }

    func moveTab(_ tabId: String, toWorkspace wsId: String) {
        guard let p = findTab(tabId), let wi = workspaceIndex(wsId), p.ws != wi else { return }
        var t = state.workspaces[p.ws].tabs.remove(at: p.tab)
        t.folder = nil
        state.workspaces[wi].tabs.append(t)
    }

    /// Tên hiển thị: tên bạn đặt → tên chat Telegram đang mở → đoán từ địa chỉ
    func tabName(_ tab: Tab, currentUrl: String? = nil) -> String {
        let t = tab.title.trimmed
        if !t.isEmpty { return t }
        if let cur = currentUrl, cur.matches("^https://web\\.telegram\\.org/.*#-?\\d+$") {
            return Platforms.guessTitle(cur, tgNames: state.tgNames, fbNames: state.fbNames)
        }
        if let peer = tab.tgPeer, tab.url.hasPrefix("https://web.telegram.org/"), let n = state.tgNames[peer] { return n }
        return Platforms.guessTitle(tab.url, tgNames: state.tgNames, fbNames: state.fbNames)
    }

    func rememberTgName(peer: Int64, title: String) {
        let k = String(peer)
        let t = String(title.trimmed.prefix(120))
        guard peer != 0, !t.isEmpty, state.tgNames[k] != t else { return }
        state.tgNames[k] = t
    }

    func rememberFbName(groupId: String, title: String) {
        let t = String(title.trimmed.prefix(120))
        guard !groupId.isEmpty, !t.isEmpty, state.fbNames[groupId] != t else { return }
        state.fbNames[groupId] = t
    }

    // MARK: - Nhóm Media

    func feed(_ id: String) -> MediaFeed? { state.feeds.first { $0.id == id } }

    /// Nhóm của một "tab ảo" feed:<id>
    func feed(forTab tabId: String) -> MediaFeed? {
        guard Feeds.isFeedTab(tabId) else { return nil }
        return feed(String(tabId.dropFirst(Feeds.tabPrefix.count)))
    }

    @discardableResult
    func addFeed(name: String, kind: FeedKind, accountId: String) -> MediaFeed {
        let acc = state.accounts.contains(where: { $0.id == accountId }) ? accountId : "default"
        let f = MediaFeed(name: name, kind: kind, accountId: acc)
        state.feeds.append(f)
        return f
    }

    func updateFeed(_ id: String, _ change: (inout MediaFeed) -> Void) {
        guard let i = state.feeds.firstIndex(where: { $0.id == id }) else { return }
        var f = state.feeds[i]
        change(&f)
        f.users = Feeds.cleanList(f.users)
        if f != state.feeds[i] { state.feeds[i] = f }
    }

    func removeFeed(_ id: String) {
        state.feeds.removeAll { $0.id == id }
        if state.settings.media.source == "feed:" + id { state.settings.media.source = "all" }
    }

    /// Tab thật, hoặc tab ảo của nhóm Dashboard (trang chạy ngầm, không hiện ở màn hình Tab)
    func sourceTab(_ tabId: String) -> Tab? {
        if let t = tab(tabId) { return t }
        guard let f = feed(forTab: tabId), f.kind == .tumblrDashboard else { return nil }
        var t = Tab(url: Feeds.dashboardUrl, title: f.name, accountId: f.accountId)
        t.id = tabId
        return t
    }

    /// Tài khoản dùng để tải media của một tab (thật hoặc ảo)
    func accountId(forTab tabId: String) -> String {
        tab(tabId)?.accountId ?? feed(forTab: tabId)?.accountId ?? "default"
    }

    // MARK: - Tài khoản

    func accountName(_ id: String) -> String {
        guard let a = state.accounts.first(where: { $0.id == id }) else { return L10n.t("accDefault") }
        if a.name.trimmed.isEmpty { return a.id == "default" ? L10n.t("accDefault") : a.id }
        return a.name
    }

    @discardableResult
    func addAccount(name: String) -> Account? {
        let n = name.trimmed
        guard !n.isEmpty else { return nil }
        let a = Account(id: "acc-" + makeUid(), name: String(n.prefix(60)))
        state.accounts.append(a)
        return a
    }

    func renameAccount(_ id: String, to name: String) {
        let n = name.trimmed
        guard !n.isEmpty, let i = state.accounts.firstIndex(where: { $0.id == id }) else { return }
        state.accounts[i].name = String(n.prefix(60))
    }

    /// Xóa tài khoản (không xóa được tài khoản mặc định). Tab đang dùng chuyển về mặc định.
    func removeAccount(_ id: String) {
        guard id != "default", let i = state.accounts.firstIndex(where: { $0.id == id }) else { return }
        state.accounts.remove(at: i)
        for w in state.workspaces.indices {
            for t in state.workspaces[w].tabs.indices where state.workspaces[w].tabs[t].accountId == id {
                state.workspaces[w].tabs[t].accountId = "default"
            }
        }
        for f in state.feeds.indices where state.feeds[f].accountId == id { state.feeds[f].accountId = "default" }
        state.accountStores.removeValue(forKey: id)
    }

    /// Mã kho cookie (UUID) của tài khoản, tạo khi cần
    func storeUUID(for accountId: String) -> UUID {
        if let s = state.accountStores[accountId], let u = UUID(uuidString: s) { return u }
        let u = UUID()
        state.accountStores[accountId] = u.uuidString
        return u
    }

    // MARK: - Cài đặt

    var colorScheme: ColorScheme? {
        switch state.settings.theme {
        case "dark": return .dark
        case "light": return .light
        default: return nil
        }
    }
}
