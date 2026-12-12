import Foundation
import Combine

/// "Tải thêm" của lưới Media (giống renderer/media.js loadMore của bản Windows):
/// cuộn các tab nguồn để trang tải thêm bài. Tab đang ngủ được đánh thức (trong giới hạn số trang chạy
/// cùng lúc) và cuộn tới chỗ lần trước đã cuộn. 3 lượt liền không có media mới thì dừng tự tải.
@MainActor
final class MoreLoader: ObservableObject {
    static let maxEmptyRounds = 3
    /// Mỗi lượt cuộn mỗi tab bấy nhiêu lần
    static let stepsPerRound = 3

    @Published private(set) var loading = false
    @Published private(set) var emptyRounds = 0

    unowned let model: AppModel
    /// Số lần đã cuộn mỗi tab (để tab vừa thức cuộn lại tới chỗ cũ)
    private var depth: [String: Int] = [:]
    /// Lần cuối đánh thức mỗi tab (lần sau ưu tiên tab lâu chưa được đánh thức)
    private var lastWoken: [String: Date] = [:]
    private var sourceKey = ""

    init(model: AppModel) {
        self.model = model
    }

    /// Đã hết bài mới cho nguồn này (không tự tải nữa, chờ bấm "Thử lại")
    func reachedEnd(_ spec: MediaSpec) -> Bool {
        spec.key == sourceKey && emptyRounds >= MoreLoader.maxEmptyRounds
    }

    /// Lỗi lần tải gần nhất cần báo (Tumblr API: thiếu key, key sai, bị giới hạn)
    @Published private(set) var problem: String?

    func resetEnd() { emptyRounds = 0 }

    struct Result {
        var added: Int
        var tabs: Int
        var problem: String? = nil
    }

    /// Cuộn các tab nguồn một lượt. Trả về số media mới và số tab đã cuộn.
    @discardableResult
    func loadMore(_ spec: MediaSpec) async -> Result {
        if spec.key != sourceKey {
            sourceKey = spec.key
            emptyRounds = 0
            problem = nil
        }
        guard !loading else { return Result(added: 0, tabs: 0) }
        loading = true
        defer { loading = false }
        let before = count(spec)

        // Nhóm user + Tumblr API: lấy trang kế của các blog, không cuộn trang web nào
        if let feed = spec.apiFeed {
            let r = await model.tumblr.loadRound(feed)
            problem = r.problem
            let added = max(0, count(spec) - before)
            if r.finished || r.problem != nil {
                emptyRounds = MoreLoader.maxEmptyRounds
            } else {
                emptyRounds = added > 0 || r.requests > 0 ? 0 : emptyRounds + 1
            }
            return Result(added: added, tabs: r.requests, problem: r.problem)
        }
        problem = nil
        let tabIds = spec.scrollTabIds

        let pool = model.pool!
        var jobs: [(WebTab, Int)] = []
        var parked: [WebTab] = []

        // 1. Tab đang chạy: cuộn thêm 3 lần
        var running = Set<String>()
        for id in tabIds {
            guard let w = pool.existing(id) else { continue }
            running.insert(id)
            if w.scrolling { continue }
            jobs.append((w, MoreLoader.stepsPerRound))
        }

        // 2. Tab đang ngủ: đánh thức trong giới hạn số trang chạy cùng lúc
        let maxLive = model.store.state.settings.maxLive
        var budget = max(0, maxLive - running.count)
        let sleeping = tabIds.filter { !running.contains($0) }
            .sorted { (lastWoken[$0] ?? .distantPast) < (lastWoken[$1] ?? .distantPast) }
        var woken: [WebTab] = []
        for id in sleeping where budget > 0 {
            guard let tab = model.store.sourceTab(id) else { continue }
            // Mỗi tài khoản chỉ 1 trang Telegram Web chạy cùng lúc
            let isTgWeb = tab.startUrl.hasPrefix("https://web.telegram.org/")
            if isTgWeb, pool.telegramWeb(accountId: tab.accountId) != nil { continue }
            let w = pool.webTab(for: tab)
            lastWoken[id] = Date()
            woken.append(w)
            budget -= 1
        }

        if jobs.isEmpty && woken.isEmpty {
            emptyRounds = MoreLoader.maxEmptyRounds
            return Result(added: 0, tabs: 0)
        }

        // Cho mọi trang cần cuộn chạy như đang hiển thị
        for (w, _) in jobs where w.webView.superview == nil {
            pool.park(w)
            parked.append(w)
        }
        for w in woken {
            pool.park(w)
            parked.append(w)
        }

        await withTaskGroup(of: Void.self) { group in
            for (w, steps) in jobs {
                group.addTask { @MainActor in await w.scrollAndWait(times: steps) }
            }
            for w in woken {
                let steps = (depth[w.tabId] ?? 0) + MoreLoader.stepsPerRound
                group.addTask { @MainActor in
                    await w.waitUntilLoaded()
                    await w.scrollAndWait(times: steps)
                }
            }
        }

        for (w, _) in jobs { depth[w.tabId, default: 0] += MoreLoader.stepsPerRound }
        for w in woken { depth[w.tabId, default: 0] += MoreLoader.stepsPerRound }

        // Chờ bộ đọc xử lý các response vừa bắt được
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        for w in parked { pool.unpark(w) }
        pool.evictIfNeeded(keep: model.focusedTabId ?? "")

        let added = max(0, count(spec) - before)
        emptyRounds = added > 0 ? 0 : emptyRounds + 1
        let n = jobs.count + woken.count
        if added == 0 {
            Log.add("more", "load more: no new media (round \(emptyRounds)/\(MoreLoader.maxEmptyRounds), \(n) tab)")
        }
        return Result(added: added, tabs: n)
    }

    func count(_ spec: MediaSpec) -> Int {
        model.posts.mediaItems(tabIds: spec.tabIds, users: spec.users, platform: spec.platform).count
    }

    /// Kéo xuống để làm mới: nhóm dùng API thì lấy lại từ bài mới nhất
    func refresh(_ spec: MediaSpec) async -> Result {
        if let feed = spec.apiFeed { model.tumblr.reset(feedId: feed.id) }
        resetEnd()
        return await loadMore(spec)
    }
}
