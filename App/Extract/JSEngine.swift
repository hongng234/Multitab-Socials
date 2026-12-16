import Foundation
import JavaScriptCore

/// Chạy bộ đọc extract.js (copy nguyên từ bản Windows) trong JavaScriptCore.
/// Mọi lời gọi chạy trên một hàng đợi riêng (JSContext không dùng chung giữa các luồng).
final class JSEngine: @unchecked Sendable {
    static let shared = JSEngine()

    private let queue = DispatchQueue(label: "multitab.jsengine", qos: .userInitiated)
    private var ctx: JSContext?
    private(set) var loadError: String?

    init(bundle: Bundle = .main) {
        queue.sync { self.setup(bundle: bundle) }
    }

    static func resource(_ name: String, bundle: Bundle = .main) -> String? {
        guard let url = bundle.url(forResource: name, withExtension: "js") else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    /// Nguồn JS giống tools/jsbundle.mjs: core.js + mỗi module bọc trong __def(...)
    static func bundleSource(bundle: Bundle = .main) -> String? {
        guard let core = resource("core", bundle: bundle),
              let extract = resource("extract", bundle: bundle),
              let fbstories = resource("fbstories", bundle: bundle) else { return nil }
        func wrap(_ name: String, _ src: String) -> String {
            "__def('\(name)', function (module, exports, require) {\n\(src)\n});\n"
        }
        return core + "\n" + wrap("extract", extract) + wrap("fbstories", fbstories)
    }

    private func setup(bundle: Bundle) {
        guard let src = JSEngine.bundleSource(bundle: bundle) else {
            loadError = "missing js"
            Log.add("js", "JS files missing from app bundle")
            return
        }
        let c = JSContext()!
        var err: String?
        c.exceptionHandler = { _, ex in err = ex?.toString() }
        c.evaluateScript(src)
        if let err {
            loadError = err
            Log.add("js", "extract.js load error: \(err)")
        }
        c.exceptionHandler = { _, ex in
            let line = ex?.objectForKeyedSubscript("line")?.toString() ?? "?"
            Log.add("js", "\(ex?.toString() ?? "") (line \(line))")
        }
        ctx = c
    }

    private func call(_ fn: String, _ args: [Any]) -> String {
        guard let ctx, let mt = ctx.objectForKeyedSubscript("mt"), let f = mt.objectForKeyedSubscript(fn) else { return "" }
        return f.call(withArguments: args)?.toString() ?? ""
    }

    // MARK: - Đồng bộ (chỉ gọi khi đã ở ngoài luồng chính)

    func extractSync(platform: String, body: String) -> [Post] {
        let json: String = queue.sync { call("extract", [platform, body]) }
        guard let data = json.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode(LossyArray<Post>.self, from: data))?.items ?? []
    }

    func platformOfUrlSync(_ url: String) -> String {
        queue.sync { call("platformOfUrl", [url]) }
    }

    // MARK: - Bất đồng bộ

    func extract(platform: String, body: String) async -> [Post] {
        await withCheckedContinuation { cont in
            queue.async {
                let json = self.call("extract", [platform, body])
                let posts = json.data(using: .utf8).flatMap { try? JSONDecoder().decode(LossyArray<Post>.self, from: $0) }?.items ?? []
                cont.resume(returning: posts)
            }
        }
    }

    /// Chuẩn hóa danh sách post do trang (Telegram Web) gửi lên
    func normalize(json: String) async -> [Post] {
        await withCheckedContinuation { cont in
            queue.async {
                let out = self.call("normList", [json])
                let posts = out.data(using: .utf8).flatMap { try? JSONDecoder().decode(LossyArray<Post>.self, from: $0) }?.items ?? []
                cont.resume(returning: posts)
            }
        }
    }

    /// Gọi một hàm mt.* trên hàng đợi JS, trả về chuỗi
    func callAsync(_ fn: String, _ args: [Any]) async -> String {
        await withCheckedContinuation { cont in
            queue.async { cont.resume(returning: self.call(fn, args)) }
        }
    }

    struct IgStory: Decodable {
        var found: Bool
        var exists: Bool
        var `private`: Bool
        var user: String
        var posts: LossyArray<Post>
    }

    func igStory(html: String, kind: String, id: String) async -> IgStory? {
        let s = await callAsync("igStory", [html, kind, id])
        return s.data(using: .utf8).flatMap { try? JSONDecoder().decode(IgStory.self, from: $0) }
    }

    func fbBucket(html: String, user: String) async -> String? {
        let s = await callAsync("fbBucket", [html, user])
        return s.isEmpty || s == "null" ? nil : s
    }

    func fbStory(html: String, bucketId: String) async -> [Post] {
        let s = await callAsync("fbStory", [html, bucketId])
        return s.data(using: .utf8).flatMap { try? JSONDecoder().decode(LossyArray<Post>.self, from: $0) }?.items ?? []
    }

    func xSynToken(_ id: String) async -> String {
        await withCheckedContinuation { cont in
            queue.async { cont.resume(returning: self.call("xSynToken", [id])) }
        }
    }

    func fbFullPhoto(html: String, id: String) async -> String? {
        await withCheckedContinuation { cont in
            queue.async {
                let s = self.call("fbFullPhoto", [html, id])
                cont.resume(returning: s.isEmpty ? nil : s)
            }
        }
    }

    func fbVideo(html: String, id: String) async -> String? {
        await withCheckedContinuation { cont in
            queue.async {
                let s = self.call("fbVideo", [html, id])
                cont.resume(returning: s.isEmpty ? nil : s)
            }
        }
    }
}
