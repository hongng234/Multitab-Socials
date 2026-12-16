import SwiftUI
import UIKit
import ImageIO
import WebKit
import CryptoKit

func tr(_ key: String, _ args: [String: Any] = [:]) -> String { L10n.t(key, args) }

extension Color {
    init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        let v = UInt64(s, radix: 16) ?? 0x888888
        self.init(red: Double((v >> 16) & 0xff) / 255, green: Double((v >> 8) & 0xff) / 255, blue: Double(v & 0xff) / 255)
    }
}

// MARK: - Ảnh đã tải lưu trên máy (mở lại app không phải tải lại)

enum DiskImageCache {
    /// Quá cỡ này thì xóa bớt ảnh lâu không dùng tới còn 80%
    static let maxBytes: Int64 = 400 * 1024 * 1024
    /// File lớn hơn thì không lưu (ảnh động rất dài)
    static let maxFile = 25 * 1024 * 1024
    private static let lock = NSLock()
    private static var writes = 0

    static var dir: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let d = base.appendingPathComponent("img", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    static func file(for url: String) -> URL {
        let h = SHA256.hash(data: Data(url.utf8)).map { String(format: "%02x", $0) }.joined()
        return dir.appendingPathComponent(h)
    }

    static func read(_ url: String) -> Data? {
        let f = file(for: url)
        guard let d = try? Data(contentsOf: f), !d.isEmpty else { return nil }
        // Đánh dấu vừa dùng (khi dọn, ảnh lâu không dùng bị xóa trước)
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: f.path)
        return d
    }

    static func write(_ data: Data, for url: String) {
        guard !url.hasPrefix("data:"), !data.isEmpty, data.count <= maxFile else { return }
        try? data.write(to: file(for: url), options: .atomic)
        lock.lock()
        writes += 1
        let pruneNow = writes % 200 == 0
        lock.unlock()
        if pruneNow { prune() }
    }

    /// Tổng dung lượng (byte) và số file
    static func usage() -> (bytes: Int64, files: Int) {
        let keys: [URLResourceKey] = [.fileSizeKey]
        let list = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys)) ?? []
        var total: Int64 = 0
        for f in list { total += Int64((try? f.resourceValues(forKeys: Set(keys)))?.fileSize ?? 0) }
        return (total, list.count)
    }

    static func prune() {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        guard let list = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys) else { return }
        var items: [(url: URL, size: Int64, date: Date)] = []
        var total: Int64 = 0
        for f in list {
            let v = try? f.resourceValues(forKeys: Set(keys))
            let size = Int64(v?.fileSize ?? 0)
            total += size
            items.append((f, size, v?.contentModificationDate ?? .distantPast))
        }
        guard total > maxBytes else { return }
        items.sort { $0.date < $1.date }
        let target = maxBytes * 8 / 10
        for it in items {
            if total <= target { break }
            try? FileManager.default.removeItem(at: it.url)
            total -= it.size
        }
    }

    static func clear() {
        try? FileManager.default.removeItem(at: dir)
    }
}

// MARK: - Hàng chờ tải ảnh lưới (bài học 9.5 của bản Windows)

/// Tối đa `limit` ảnh tải cùng lúc. Ô xin sau cùng (đang nhìn) được phục vụ trước.
/// Ô bị hủy (cuộn qua) thì rời hàng. Yêu cầu treo quá `timeout` giây thì bỏ.
actor ImageGate {
    static let shared = ImageGate(limit: 12)
    static let timeout: TimeInterval = 15

    private let limit: Int
    private var running = 0
    private var waiters: [(id: UUID, cont: CheckedContinuation<Bool, Never>)] = []
    private var cancelledEarly = Set<UUID>()

    init(limit: Int) {
        self.limit = limit
    }

    /// true = được tải; false = task đã bị hủy trong lúc chờ
    func enter() async -> Bool {
        if Task.isCancelled { return false }
        if running < limit {
            running += 1
            return true
        }
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
                self.park(id, c)
            }
        } onCancel: {
            Task { await self.cancel(id) }
        }
    }

    private func park(_ id: UUID, _ c: CheckedContinuation<Bool, Never>) {
        if cancelledEarly.remove(id) != nil {
            c.resume(returning: false)
        } else {
            waiters.append((id, c))
        }
    }

    private func cancel(_ id: UUID) {
        if let i = waiters.firstIndex(where: { $0.id == id }) {
            let w = waiters.remove(at: i)
            w.cont.resume(returning: false)
        } else {
            // Hủy đến sau khi đã được tải (vô hại) hoặc trước khi kịp xếp hàng
            if cancelledEarly.count > 500 { cancelledEarly.removeAll() }
            cancelledEarly.insert(id)
        }
    }

    /// Xong một ảnh: nhường chỗ cho ô xin sau cùng
    func leave() {
        if let w = waiters.popLast() {
            w.cont.resume(returning: true)
        } else {
            running = max(0, running - 1)
        }
    }
}

// MARK: - Tải ảnh (có cookie đúng tài khoản + Referer, như mtm:// của bản Windows)

actor ImageLoader {
    static let shared = ImageLoader()
    private let cache = NSCache<NSString, UIImage>()
    private var cookieCache: [String: (at: Date, list: [HTTPCookie])] = [:]

    init() {
        cache.totalCostLimit = 120 * 1024 * 1024
    }

    func cached(_ key: String) -> UIImage? { cache.object(forKey: key as NSString) }

    func setCookies(_ list: [HTTPCookie], for accountId: String) {
        cookieCache[accountId] = (Date(), list)
    }

    func cookiesFresh(for accountId: String) -> [HTTPCookie]? {
        guard let c = cookieCache[accountId], Date().timeIntervalSince(c.at) < 120 else { return nil }
        return c.list
    }

    /// maxPixel: cạnh dài tối đa sau khi thu nhỏ (0 = giữ nguyên).
    /// priority: ảnh đang xem lớn, không xếp hàng. Ảnh lưới đi qua ImageGate (giới hạn số ảnh tải cùng lúc).
    /// Ô bị cuộn khỏi màn hình (task bị hủy) thì rời hàng chờ / hủy yêu cầu mạng.
    func load(_ urlString: String, platform: PlatformID?, cookies: [HTTPCookie], maxPixel: CGFloat, priority: Bool = false) async -> UIImage? {
        let key = "\(urlString)#\(Int(maxPixel))"
        if let img = cache.object(forKey: key as NSString) { return img }
        var data: Data?
        if urlString.hasPrefix("data:") {
            if let comma = urlString.firstIndex(of: ",") { data = Data(base64Encoded: String(urlString[urlString.index(after: comma)...])) }
        } else {
            data = await Task.detached(priority: .userInitiated) { DiskImageCache.read(urlString) }.value
        }
        if data == nil, !urlString.hasPrefix("cache:"), !urlString.hasPrefix("data:"), let url = URL(string: urlString) {
            if !priority {
                guard await ImageGate.shared.enter() else { return nil }
            }
            var req = Net.request(url, cookies: cookies, platform: platform)
            req.timeoutInterval = priority ? 60 : ImageGate.timeout
            data = try? await Net.data(req).0
            if !priority { await ImageGate.shared.leave() }
            if let got = data {
                Task.detached(priority: .utility) { DiskImageCache.write(got, for: urlString) }
            }
        }
        guard let data, !Task.isCancelled else { return nil }
        let img = await Task.detached(priority: .userInitiated) { ImageLoader.decode(data, maxPixel: maxPixel) }.value
        if let img {
            let cost = Int(img.size.width * img.size.height * img.scale * img.scale * 4)
            cache.setObject(img, forKey: key as NSString, cost: cost)
        }
        return img
    }

    nonisolated static func decode(_ data: Data, maxPixel: CGFloat) -> UIImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return UIImage(data: data) }
        if maxPixel <= 0 { return UIImage(data: data) }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return UIImage(data: data) }
        return UIImage(cgImage: cg)
    }
}

// MARK: - Ảnh động (GIF, WebP động)

enum AnimatedDecoder {
    /// Bộ nhớ tối đa cho các khung hình của một ảnh động
    static let budgetBytes = 150.0 * 1024 * 1024
    static let maxFrames = 300

    /// Giải từng khung (thu nhỏ để vừa bộ nhớ), ghép thành UIImage động. Ảnh một khung → ảnh tĩnh.
    static func decode(_ data: Data, maxPixel: CGFloat) -> UIImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let count = CGImageSourceGetCount(src)
        if count <= 1 { return ImageLoader.decode(data, maxPixel: maxPixel) }

        // Cỡ gốc → tỉ lệ thu nhỏ để (số khung × cỡ khung) không quá budgetBytes
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
        let w = (props?[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue ?? 500
        let h = (props?[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue ?? 500
        let step = max(1, Int((Double(count) / Double(maxFrames)).rounded(.up)))
        let kept = Double((count + step - 1) / step)
        let pixelsPerFrame = budgetBytes / kept / 4
        let maxDim = max(w, h, 1)
        var scale = min(1.0, Double(maxPixel) / maxDim)
        scale = min(scale, (pixelsPerFrame / max(w * h, 1)).squareRoot())
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(64.0, (maxDim * scale).rounded()),
        ]

        var frames: [UIImage] = []
        var total = 0.0
        var i = 0
        while i < count {
            if let cg = CGImageSourceCreateThumbnailAtIndex(src, i, opts as CFDictionary) {
                frames.append(UIImage(cgImage: cg))
                var d = 0.0
                for j in i..<min(i + step, count) { d += frameDelay(src, j) }
                total += d
            }
            i += step
        }
        guard !frames.isEmpty else { return nil }
        if frames.count == 1 { return frames[0] }
        return UIImage.animatedImage(with: frames, duration: total)
    }

    private static func frameDelay(_ src: CGImageSource, _ i: Int) -> Double {
        let props = CGImageSourceCopyPropertiesAtIndex(src, i, nil) as? [CFString: Any]
        var d = 0.0
        if let g = props?[kCGImagePropertyGIFDictionary] as? [CFString: Any] {
            d = (g[kCGImagePropertyGIFUnclampedDelayTime] as? NSNumber)?.doubleValue ?? 0
            if d <= 0 { d = (g[kCGImagePropertyGIFDelayTime] as? NSNumber)?.doubleValue ?? 0 }
        } else if let wp = props?[kCGImagePropertyWebPDictionary] as? [CFString: Any] {
            d = (wp[kCGImagePropertyWebPUnclampedDelayTime] as? NSNumber)?.doubleValue ?? 0
            if d <= 0 { d = (wp[kCGImagePropertyWebPDelayTime] as? NSNumber)?.doubleValue ?? 0 }
        }
        // Giống trình duyệt: khung quá ngắn coi như 0,1 giây
        return d < 0.02 ? 0.1 : d
    }
}

/// UIImageView để chạy ảnh động (Image của SwiftUI không chạy được UIImage động)
struct AnimatedImageView: UIViewRepresentable {
    let image: UIImage

    func makeUIView(context: Context) -> UIImageView {
        let v = UIImageView()
        v.contentMode = .scaleAspectFit
        v.clipsToBounds = true
        v.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        v.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        v.setContentHuggingPriority(.defaultLow, for: .horizontal)
        v.setContentHuggingPriority(.defaultLow, for: .vertical)
        return v
    }

    func updateUIView(_ v: UIImageView, context: Context) {
        if v.image !== image {
            v.image = image
            v.startAnimating()
        }
    }
}

/// Xem ảnh động từ mạng (cookie của tài khoản). Trong lúc tải hiện ảnh tĩnh của ô lưới.
struct AnimatedRemoteImage: View {
    let media: Media
    let platform: PlatformID?
    let accountId: String

    @EnvironmentObject private var model: AppModel
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            if let image {
                AnimatedImageView(image: image)
            } else {
                RemoteImage(url: media.thumb ?? media.url, platform: platform, accountId: accountId, maxPixel: 1200, contentMode: .fit)
                if failed {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.secondary)
                } else {
                    ProgressView().tint(.white)
                }
            }
        }
        .task(id: media.id) { await load() }
    }

    private func load() async {
        image = nil
        failed = false
        var link = media.view ?? media.url
        if link == nil { link = await model.downloader.playableUrl(for: media, accountId: accountId) }
        guard let s = link, let url = URL(string: s) else {
            failed = true
            return
        }
        let maxPixel = max(UIScreen.main.bounds.width, UIScreen.main.bounds.height) * UIScreen.main.scale
        do {
            let data: Data
            if let cached = await Task.detached(priority: .userInitiated, operation: { DiskImageCache.read(s) }).value {
                data = cached
            } else {
                let cookies = await model.accounts.cookies(for: accountId)
                let req = Net.request(url, cookies: cookies, platform: platform)
                data = try await Net.data(req).0
                Task.detached(priority: .utility) { DiskImageCache.write(data, for: s) }
            }
            let img = await Task.detached(priority: .userInitiated) { AnimatedDecoder.decode(data, maxPixel: maxPixel) }.value
            if Task.isCancelled { return }
            image = img
            failed = img == nil
            if img == nil { Log.add("gif", "cannot decode animated image \(s) (\(data.count) bytes)") }
        } catch {
            if Task.isCancelled { return }
            failed = true
            Log.add("gif", "load failed \(s)", error: error)
        }
    }
}

/// Ảnh từ mạng (dùng cookie của tài khoản)
struct RemoteImage: View {
    let url: String?
    let platform: PlatformID?
    let accountId: String
    var maxPixel: CGFloat = 600
    var contentMode: ContentMode = .fill
    /// Ô lưới: ghi màu chủ đạo của ảnh (lọc theo màu)
    var colorId: String? = nil

    @EnvironmentObject private var model: AppModel
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image).resizable().aspectRatio(contentMode: contentMode)
            } else {
                Rectangle().fill(Color.gray.opacity(0.18))
                if failed { Image(systemName: "photo").foregroundStyle(.secondary) }
            }
        }
        .task(id: url) { await load() }
    }

    private func load() async {
        guard let url else {
            failed = true
            return
        }
        image = nil
        failed = false
        let cookies: [HTTPCookie]
        if let c = await ImageLoader.shared.cookiesFresh(for: accountId) {
            cookies = c
        } else {
            cookies = await model.accounts.cookies(for: accountId)
            await ImageLoader.shared.setCookies(cookies, for: accountId)
        }
        let img = await ImageLoader.shared.load(url, platform: platform, cookies: cookies, maxPixel: maxPixel * UIScreen.main.scale)
        if Task.isCancelled { return }
        image = img
        failed = img == nil
        if let colorId, let img {
            if !ColorIndex.shared.has(colorId) {
                Task.detached(priority: .background) { ColorIndex.shared.record(colorId, image: img) }
            }
            VisionIndex.shared.enqueue(colorId, image: img)
        }
    }
}

// MARK: - Khung chứa WKWebView (cùng một WKWebView có thể chuyển giữa các màn hình)

struct WebViewHost: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> UIView {
        let v = UIView()
        v.backgroundColor = .systemBackground
        attach(to: v)
        return v
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        if webView.superview !== uiView { attach(to: uiView) }
    }

    private func attach(to v: UIView) {
        webView.removeFromSuperview()
        webView.translatesAutoresizingMaskIntoConstraints = false
        v.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.leadingAnchor.constraint(equalTo: v.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: v.trailingAnchor),
            webView.topAnchor.constraint(equalTo: v.topAnchor),
            webView.bottomAnchor.constraint(equalTo: v.bottomAnchor),
        ])
    }
}

/// Ô nhập một dòng chữ (đổi tên...)
struct TextPrompt: ViewModifier {
    @Binding var isPresented: Bool
    let title: String
    @Binding var text: String
    let onDone: (String) -> Void

    func body(content: Content) -> some View {
        content.alert(title, isPresented: $isPresented) {
            TextField("", text: $text)
            Button(tr("cancel"), role: .cancel) {}
            Button(tr("ok")) { onDone(text) }
        }
    }
}

extension View {
    func textPrompt(_ title: String, isPresented: Binding<Bool>, text: Binding<String>, onDone: @escaping (String) -> Void) -> some View {
        modifier(TextPrompt(isPresented: isPresented, title: title, text: text, onDone: onDone))
    }
}

/// Biểu tượng mạng
struct PlatformBadge: View {
    let platform: PlatformID?
    var size: CGFloat = 10
    var body: some View {
        Circle()
            .fill(platform.map { Color(hex: $0.color) } ?? .gray)
            .frame(width: size, height: size)
    }
}

func formatBytes(_ n: Double) -> String {
    ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .file)
}

func formatDuration(_ s: Double) -> String {
    let t = Int(s.rounded())
    return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, (t / 60) % 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60)
}

func formatDate(_ ms: Double) -> String {
    let d = Date(timeIntervalSince1970: ms / 1000)
    let f = DateFormatter()
    f.locale = Locale(identifier: L10n.lang == "en" ? "en_US" : "vi_VN")
    f.dateStyle = .medium
    f.timeStyle = .short
    return f.string(from: d)
}
