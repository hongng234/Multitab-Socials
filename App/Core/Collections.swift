import Foundation

/// ★ Bộ sưu tập: media người dùng gom lại. Lưu cả bài (không phụ thuộc bài còn trong bộ nhớ đệm hay không).
struct CollectionEntry: Codable, Hashable {
    var post: Post
    var mediaId: String
    var tabId: String
    var addedAt: Double

    init(post: Post, mediaId: String, tabId: String, addedAt: Double) {
        self.post = post
        self.mediaId = mediaId
        self.tabId = tabId
        self.addedAt = addedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        post = try c.decode(Post.self, forKey: .post)
        mediaId = c.str(.mediaId)
        if mediaId.isEmpty { throw DecodingError.dataCorruptedError(forKey: .mediaId, in: c, debugDescription: "no media") }
        tabId = c.str(.tabId)
        addedAt = c.num(.addedAt)
    }

    var itemId: String { post.platform + ":" + mediaId }
}

struct MediaCollection: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var entries: [CollectionEntry]

    init(id: String, name: String, entries: [CollectionEntry] = []) {
        self.id = id
        self.name = name
        self.entries = entries
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.str(.id)
        if id.isEmpty { throw DecodingError.dataCorruptedError(forKey: .id, in: c, debugDescription: "no id") }
        name = c.str(.name)
        entries = c.list(.entries, CollectionEntry.self)
    }

    /// Media trong bộ sưu tập, mới thêm trước
    var items: [MediaItem] {
        var out: [MediaItem] = []
        for e in entries.sorted(by: { $0.addedAt > $1.addedAt }) {
            guard let i = e.post.media.firstIndex(where: { $0.id == e.mediaId }) else { continue }
            out.append(MediaItem(post: e.post, media: e.post.media[i], index: i, tabId: e.tabId, seq: 0))
        }
        return out
    }
}

@MainActor
final class CollectionStore: ObservableObject {
    static let sourcePrefix = "col:"

    /// Ghi lần lượt (lần ghi sau không bị lần trước đè lên)
    private static let queue = DispatchQueue(label: "multitab.collections")

    @Published private(set) var list: [MediaCollection] = []
    private let fileURL: URL

    init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? AppStore.dataDir().appendingPathComponent("collections.json")
        let bak = self.fileURL.appendingPathExtension("bak")
        for url in [self.fileURL, bak] {
            if let d = try? Data(contentsOf: url), let l = try? JSONDecoder().decode(LossyArray<MediaCollection>.self, from: d) {
                list = l.items
                break
            }
        }
    }

    func get(_ id: String) -> MediaCollection? { list.first { $0.id == id } }

    @discardableResult
    func create(name: String) -> String {
        let id = UUID().uuidString.lowercased()
        let n = name.trimmed
        list.append(MediaCollection(id: id, name: n.isEmpty ? "★" : n))
        save()
        return id
    }

    func rename(_ id: String, to name: String) {
        guard let i = list.firstIndex(where: { $0.id == id }), !name.trimmed.isEmpty else { return }
        list[i].name = name.trimmed
        save()
    }

    func delete(_ id: String) {
        list.removeAll { $0.id == id }
        save()
    }

    /// Thêm media (bỏ qua cái đã có). Trả về số đã thêm.
    @discardableResult
    func add(_ items: [MediaItem], to id: String) -> Int {
        guard let i = list.firstIndex(where: { $0.id == id }) else { return 0 }
        var have = Set(list[i].entries.map(\.itemId))
        var n = 0
        let now = nowMs()
        for (k, it) in items.enumerated() where !have.contains(it.id) {
            // Giữ thứ tự đang chọn: cái đầu tiên mới nhất
            list[i].entries.append(CollectionEntry(post: it.post, mediaId: it.media.id, tabId: it.tabId, addedAt: now - Double(k)))
            have.insert(it.id)
            n += 1
        }
        if n > 0 { save() }
        return n
    }

    func remove(_ itemIds: Set<String>, from id: String) {
        guard let i = list.firstIndex(where: { $0.id == id }) else { return }
        list[i].entries.removeAll { itemIds.contains($0.itemId) }
        save()
    }

    func contains(_ itemId: String) -> Bool {
        list.contains { c in c.entries.contains { $0.itemId == itemId } }
    }

    private func save() {
        let snapshot = list
        let url = fileURL
        CollectionStore.queue.async {
            do {
                let data = try JSONEncoder().encode(snapshot)
                let bak = url.appendingPathExtension("bak")
                if let old = try? Data(contentsOf: url) { try? old.write(to: bak, options: .atomic) }
                try data.write(to: url, options: .atomic)
            } catch {
                Log.add("collections", "save failed", error: error)
            }
        }
    }
}
