import SwiftUI
import UIKit
import ImageIO
import WebKit

func tr(_ key: String, _ args: [String: Any] = [:]) -> String { L10n.t(key, args) }

extension Color {
    init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        let v = UInt64(s, radix: 16) ?? 0x888888
        self.init(red: Double((v >> 16) & 0xff) / 255, green: Double((v >> 8) & 0xff) / 255, blue: Double(v & 0xff) / 255)
    }
}

// MARK: - Tải ảnh (có cookie đúng tài khoản + Referer, như mtm:// của bản Windows)

actor ImageLoader {
    static let shared = ImageLoader()
    private let cache = NSCache<NSString, UIImage>()
    private var inflight: [String: Task<UIImage?, Never>] = [:]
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

    /// maxPixel: cạnh dài tối đa sau khi thu nhỏ (0 = giữ nguyên)
    func load(_ urlString: String, platform: PlatformID?, cookies: [HTTPCookie], maxPixel: CGFloat) async -> UIImage? {
        let key = "\(urlString)#\(Int(maxPixel))"
        if let img = cache.object(forKey: key as NSString) { return img }
        if let t = inflight[key] { return await t.value }
        let t = Task<UIImage?, Never> {
            var data: Data?
            if urlString.hasPrefix("data:") {
                if let comma = urlString.firstIndex(of: ",") { data = Data(base64Encoded: String(urlString[urlString.index(after: comma)...])) }
            } else if let url = URL(string: urlString) {
                let req = Net.request(url, cookies: cookies, platform: platform)
                data = try? await Net.data(req).0
            }
            guard let data else { return nil }
            return ImageLoader.decode(data, maxPixel: maxPixel)
        }
        inflight[key] = t
        let img = await t.value
        inflight.removeValue(forKey: key)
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

/// Ảnh từ mạng (dùng cookie của tài khoản)
struct RemoteImage: View {
    let url: String?
    let platform: PlatformID?
    let accountId: String
    var maxPixel: CGFloat = 600
    var contentMode: ContentMode = .fill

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
