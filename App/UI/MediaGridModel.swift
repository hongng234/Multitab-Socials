import Foundation
import SwiftUI

/// Tính lưới Media ở luồng nền: chỉ chạy lại khi có bài mới, lịch sử tải đổi, hoặc đổi bộ lọc.
/// Màn hình chỉ vẽ kết quả đã tính sẵn (trước đây mỗi lần vẽ lại đều tính lại cả danh sách).
@MainActor
final class MediaGridModel: ObservableObject {
    @Published private(set) var rows: [GridRow] = []
    @Published private(set) var flat: [MediaItem] = []
    @Published private(set) var marks: [ScrollMark] = []
    @Published private(set) var total = 0
    @Published private(set) var newCount = 0
    @Published private(set) var topUsers: [UserCount] = []
    /// Đã có kết quả lần đầu (tránh nháy "chưa có media" lúc mở)
    @Published private(set) var ready = false

    /// Đang ở đầu lưới: bài mới chèn thẳng lên đầu thay vì giữ lại
    var atTop = true
    /// Đang "Tải thêm": bài mới (cũ hơn) nối xuống cuối
    var appending = false

    private var stable = StableState()
    private var resetKey = ""
    private var gen = 0
    private var pending: Task<Void, Never>?
    private let seed = UInt64.random(in: 1...UInt64.max)

    struct Inputs {
        var spec: MediaSpec
        var query: MediaQuery
        var columns: Int
    }

    /// immediate: đổi bộ lọc (tính ngay). Không immediate: có bài mới (gộp các lần gần nhau).
    func refresh(_ inp: Inputs, posts: PostStore, history: DownloadHistory, collections: CollectionStore, immediate: Bool, release: Bool = false) {
        pending?.cancel()
        gen += 1
        let myGen = gen
        pending = Task { [weak self] in
            if !immediate { try? await Task.sleep(nanoseconds: 300_000_000) }
            guard !Task.isCancelled, let self else { return }
            await self.run(inp, posts: posts, history: history, collections: collections, release: release, gen: myGen)
        }
    }

    private func run(_ inp: Inputs, posts: PostStore, history: DownloadHistory, collections: CollectionStore, release: Bool, gen myGen: Int) async {
        let q = inp.query
        // Đổi nguồn / bộ lọc / cách xếp: xếp lại từ đầu. Đổi số cột thì không.
        var keyQ = q
        keyQ.users = nil
        let key = inp.spec.key + "|" + String(describing: keyQ) + "|" + (q.users.map { $0.sorted().joined(separator: ",") } ?? "")
        if key != resetKey {
            resetKey = key
            stable = StableState()
        }
        let mode: NewItemsMode
        if release {
            mode = .top
        } else if appending {
            mode = .bottom
        } else if atTop {
            mode = .top
        } else {
            mode = .hold
        }

        var ctx = GridContext()
        ctx.columns = max(1, inp.columns)
        ctx.randomSeed = seed
        ctx.lang = L10n.lang
        if q.hideDownloaded || q.sort == "notDownloaded" { ctx.downloaded = history.downloadedSet() }
        if q.color != "all" || q.hideDupes { ctx.colors = ColorIndex.shared.snapshot() }
        VisionIndex.shared.fullScan = q.people != "all"
        if q.people != "all" || q.hideDupes { ctx.vision = VisionIndex.shared.snapshot() }
        if q.goneOnly { ctx.gone = GoneChecker.goneKeys() }

        let spec = inp.spec
        let snap = posts.snapshot()
        if q.since > 0 { ctx.firstSeen = snap.firstSeen }
        let fixed: [MediaItem]? = spec.collectionId.map { collections.get($0)?.items ?? [] }
        let stableIn: StableState? = (q.sort == "seen" && spec.collectionId == nil) ? stable : nil

        let out = await Task.detached(priority: .userInitiated) { () -> GridOutput in
            let items = fixed ?? PostStore.buildItems(posts: snap.posts, byTab: snap.byTab, tabIds: spec.tabIds,
                                                      users: spec.users, platform: spec.platform, byDate: spec.sortByDate)
            return MediaGrid.compute(items, q, ctx, stable: stableIn, mode: mode)
        }.value

        guard myGen == gen, !Task.isCancelled else { return }
        if let st = out.stable { stable = st }
        rows = out.rows
        flat = out.flat
        marks = out.marks
        total = out.total
        newCount = out.newCount
        topUsers = out.topUsers
        ready = true
    }
}

/// Khung (trong lưới) của từng ô, để vuốt chọn biết ngón tay đang ở ô nào. Không phải @Published: không làm vẽ lại.
final class CellFrames {
    var frames: [String: CGRect] = [:]

    func id(at p: CGPoint) -> String? {
        frames.first { $0.value.contains(p) }?.key
    }
}
