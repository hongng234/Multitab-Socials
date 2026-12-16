import Foundation
import SwiftUI

/// Gom các phần của app; truyền xuống giao diện bằng environmentObject
@MainActor
final class AppModel: ObservableObject {
    let store: AppStore
    let posts: PostStore
    let collections = CollectionStore()
    let history: DownloadHistory
    private(set) var accounts: AccountStores!
    private(set) var pool: WebPool!
    private(set) var downloader: Downloader!
    private(set) var more: MoreLoader!
    private(set) var tumblr: TumblrFeedFetcher!
    let jobs = JobCenter()
    let follows = FollowStore()
    private(set) var userFetcher: UserFetcher!
    private(set) var stories: StoryFetcher!
    private(set) var watch: WatchChecker!

    init() {
        store = AppStore()
        posts = PostStore()
        history = DownloadHistory()
        accounts = AccountStores(app: store)
        pool = WebPool(model: self)
        downloader = Downloader(model: self)
        more = MoreLoader(model: self)
        tumblr = TumblrFeedFetcher(model: self)
        userFetcher = UserFetcher(model: self)
        stories = StoryFetcher(model: self)
        watch = WatchChecker(model: self)
        // Khởi động bộ đọc sớm (nạp extract.js)
        DispatchQueue.global(qos: .utility).async { _ = JSEngine.shared }
        // Bộ nhớ đệm: nạp lại bài đã bắt lần trước, dọn ảnh cũ nếu quá dung lượng
        var valid = Set<String>()
        for ws in store.state.workspaces { for t in ws.tabs { valid.insert(t.id) } }
        for f in store.state.feeds { valid.insert(f.sourceTabId) }
        for t in Feeds.extraTabIds { valid.insert(t) }
        let postStore: PostStore = posts
        let validTabs = valid
        Task { @MainActor in await postStore.loadCache(validTabs: validTabs) }
        DispatchQueue.global(qos: .background).async { DiskImageCache.prune() }
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.pool.trim(keep: self?.focusedTabId) }
        }
    }

    /// Tab đang xem toàn màn hình (không cho ngủ khi thiếu bộ nhớ)
    @Published var focusedTabId: String?

    /// Xóa tab: đóng trang. Bài đã bắt giữ lại trong phiên để Hoàn tác thì lưới hiện lại ngay
    /// (lần mở app sau, bài của tab không còn sẽ bị bỏ khi nạp bộ nhớ đệm).
    func deleteTab(_ tabId: String) {
        pool.close(tabId)
        store.removeTab(tabId)
    }

    /// App mở / quay lại: kiểm tra user đang theo dõi, tự sao lưu nếu tới hạn
    func becameActive() {
        history.invalidate()
        watch.checkIfDue()
        AutoBackup.runIfDue(store: store, history: history)
    }

    /// Xóa Nhóm Media: đóng trang chạy ngầm, bỏ post đã lấy
    func deleteFeed(_ id: String) {
        let tabId = Feeds.tabPrefix + id
        pool.close(tabId)
        posts.forgetTab(tabId)
        tumblr.forget(feedId: id)
        store.removeFeed(id)
    }

    func deleteWorkspace(_ wsId: String) {
        guard let i = store.workspaceIndex(wsId) else { return }
        for t in store.state.workspaces[i].tabs {
            pool.close(t.id)
        }
        store.deleteWorkspace(wsId)
    }

    func deleteAccount(_ id: String) {
        guard id != "default" else { return }
        for w in store.state.workspaces {
            for t in w.tabs where t.accountId == id { pool.close(t.id) }
        }
        for f in store.state.feeds where f.accountId == id { pool.close(f.sourceTabId) }
        Task {
            await accounts.removeData(for: id)
            store.removeAccount(id)
        }
    }

    func settingsChanged() {
        pool.applyConfig()
    }
}
