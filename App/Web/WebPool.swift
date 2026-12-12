import Foundation
import Combine
import UIKit
import WebKit

/// Giữ vài trang web chạy cùng lúc (iPhone ít RAM). Tab khác "ngủ": bỏ WKWebView, giữ ảnh chụp lần cuối.
@MainActor
final class WebPool: ObservableObject {
    @Published private(set) var live: [String: WebTab] = [:]
    @Published private(set) var snapshotVersion = 0
    private var snapshots: [String: UIImage] = [:]
    unowned let model: AppModel

    init(model: AppModel) {
        self.model = model
    }

    nonisolated static var snapDir: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let d = base.appendingPathComponent("snaps", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    /// Trang của tab (tạo mới nếu đang ngủ). Đổi tài khoản → tạo lại.
    func webTab(for tab: Tab) -> WebTab {
        if let w = live[tab.id], w.accountId == tab.accountId {
            w.lastUsed = Date()
            return w
        }
        if let old = live[tab.id] {
            old.teardown()
            live.removeValue(forKey: tab.id)
        }
        // Chỉ 1 trang Telegram Web mỗi tài khoản (nhiều trang cùng lúc làm trang mới không vào được group)
        if Platforms.detect(tab.startUrl) == .tg, tab.startUrl.hasPrefix("https://web.telegram.org/") {
            for (id, w) in live where w.accountId == tab.accountId && w.isTelegramWeb && id != tab.id {
                if w.busyCount == 0 { sleepNow(id) }
            }
        }
        let w = WebTab(tab: tab, model: model)
        live[tab.id] = w
        evictIfNeeded(keep: tab.id)
        return w
    }

    func existing(_ tabId: String) -> WebTab? { live[tabId] }

    /// Trang Telegram Web đang chạy của tài khoản (để tải bản gốc qua trang)
    func telegramWeb(accountId: String) -> WebTab? {
        live.values.filter { $0.accountId == accountId && $0.isTelegramWeb }.max { $0.lastUsed < $1.lastUsed }
    }

    func evictIfNeeded(keep: String) {
        let maxLive = model.store.state.settings.maxLive
        guard live.count > maxLive else { return }
        let keepAwake = Set(model.store.state.workspaces.flatMap(\.tabs).filter(\.keepAwake).map(\.id))
        let candidates = live.values
            .filter { $0.tabId != keep && !keepAwake.contains($0.tabId) && !$0.scrolling && $0.busyCount == 0 }
            .sorted { $0.lastUsed < $1.lastUsed }
        var extra = live.count - maxLive
        for w in candidates where extra > 0 {
            sleep(w.tabId)
            extra -= 1
        }
    }

    /// Cho tab ngủ: chụp ảnh rồi bỏ trang
    func sleep(_ tabId: String) {
        guard let w = live[tabId] else { return }
        Task {
            if let img = await w.snapshot() { storeSnapshot(img, for: tabId) }
            sleepNow(tabId)
        }
    }

    private func sleepNow(_ tabId: String) {
        guard let w = live.removeValue(forKey: tabId) else { return }
        w.teardown()
    }

    /// Đóng hẳn (khi xóa tab)
    func close(_ tabId: String) {
        sleepNow(tabId)
        snapshots.removeValue(forKey: tabId)
        try? FileManager.default.removeItem(at: WebPool.snapDir.appendingPathComponent("\(tabId).jpg"))
        snapshotVersion &+= 1
    }

    /// Thiếu bộ nhớ: chỉ giữ trang đang xem
    func trim(keep: String?) {
        for id in live.keys where id != keep {
            if let w = live[id], w.busyCount == 0 { sleep(id) }
        }
    }

    // MARK: - Ảnh chụp

    func captureSnapshot(_ tabId: String) {
        guard let w = live[tabId] else { return }
        Task {
            if let img = await w.snapshot() { storeSnapshot(img, for: tabId) }
        }
    }

    private func storeSnapshot(_ img: UIImage, for tabId: String) {
        snapshots[tabId] = img
        snapshotVersion &+= 1
        let url = WebPool.snapDir.appendingPathComponent("\(tabId).jpg")
        if let data = img.jpegData(compressionQuality: 0.6) {
            DispatchQueue.global(qos: .utility).async { try? data.write(to: url, options: .atomic) }
        }
    }

    func snapshot(_ tabId: String) -> UIImage? {
        if let img = snapshots[tabId] { return img }
        let url = WebPool.snapDir.appendingPathComponent("\(tabId).jpg")
        guard let img = UIImage(contentsOfFile: url.path) else { return nil }
        snapshots[tabId] = img
        return img
    }

    // MARK: - Chạy nền khi không hiển thị

    /// iOS tạm dừng trang không nằm trong cửa sổ (đồng hồ JS chậm lại, trang không biết đã cuộn tới cuối
    /// nên không tải thêm bài). Khi cần cuộn một trang đang không xem, đặt nó vào một khung nằm sau
    /// toàn bộ giao diện, gần như trong suốt và không nhận chạm, để trang chạy như đang được xem.
    private var parking: UIView?

    private func parkingView() -> UIView? {
        if let p = parking, p.window != nil { return p }
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
        guard let window = windows.first(where: \.isKeyWindow) ?? windows.first else { return nil }
        let p = parking ?? UIView()
        p.frame = window.bounds
        p.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        p.isUserInteractionEnabled = false
        p.alpha = 0.02
        p.clipsToBounds = true
        window.insertSubview(p, at: 0)
        parking = p
        return p
    }

    /// Đặt trang vào khung chạy nền nếu nó đang không hiện ở đâu
    func park(_ w: WebTab) {
        guard w.webView.superview == nil, let p = parkingView() else { return }
        w.webView.removeFromSuperview()
        w.webView.translatesAutoresizingMaskIntoConstraints = true
        w.webView.frame = p.bounds
        w.webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        p.addSubview(w.webView)
    }

    /// Bỏ trang khỏi khung chạy nền (nếu nó còn ở đó; màn hình Web có thể đã lấy nó đi)
    func unpark(_ w: WebTab) {
        if let p = parking, w.webView.superview === p { w.webView.removeFromSuperview() }
    }

    // MARK: - Cài đặt

    func applyConfig() {
        let s = model.store.state.settings
        for w in live.values { w.applyConfig(hover: s.hoverButton, reveal: s.autoReveal) }
        evictIfNeeded(keep: "")
    }
}
