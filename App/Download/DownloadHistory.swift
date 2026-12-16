import Foundation
import Combine

/// Một dòng lịch sử tải (giống bản Windows: download-history.jsonl).
/// file: "files:<đường dẫn trong Tài liệu>" | "photos:<mã ảnh trong Ảnh>" | đường dẫn Windows (khi nhập từ bản PC)
struct HistoryEntry: Codable, Hashable, Identifiable {
    var key: String
    var platform: String
    var user: String
    var postId: String
    var postUrl: String
    var type: String
    var url: String
    var file: String
    var size: Double
    var ts: Double
    var id: String { key }

    init(key: String, platform: String, user: String, postId: String, postUrl: String, type: String, url: String, file: String, size: Double, ts: Double) {
        self.key = key
        self.platform = platform
        self.user = user
        self.postId = postId
        self.postUrl = postUrl
        self.type = type
        self.url = url
        self.file = file
        self.size = size
        self.ts = ts
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = c.str(.key)
        guard key.matches("^\\w+:") else { throw DecodingError.dataCorruptedError(forKey: .key, in: c, debugDescription: "bad key") }
        platform = c.str(.platform, String(key.split(separator: ":").first ?? ""))
        user = c.str(.user)
        postId = c.str(.postId)
        postUrl = c.str(.postUrl)
        type = c.str(.type, "photo")
        url = c.str(.url)
        file = c.str(.file)
        size = c.num(.size)
        let t = c.num(.ts)
        ts = t > 0 ? t : nowMs()
    }

    /// Đường dẫn file trong thư mục Tài liệu của app (nếu lưu vào Files)
    var filesPath: String? {
        for part in file.split(separator: "|") where part.hasPrefix("files:") { return String(part.dropFirst(6)) }
        return nil
    }

    var photoId: String? {
        for part in file.split(separator: "|") where part.hasPrefix("photos:") { return String(part.dropFirst(7)) }
        return nil
    }
}

@MainActor
final class DownloadHistory: ObservableObject {
    private(set) var entries: [String: HistoryEntry] = [:]
    @Published private(set) var version = 0
    private let fileURL: URL

    init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? AppStore.dataDir().appendingPathComponent("download-history.jsonl")
        if let text = try? String(contentsOf: self.fileURL, encoding: .utf8) {
            let dec = JSONDecoder()
            for line in text.split(separator: "\n") {
                guard let d = line.data(using: .utf8), let e = try? dec.decode(HistoryEntry.self, from: d) else { continue }
                entries[e.key] = e
            }
        }
    }

    func has(_ key: String) -> Bool { entries[key] != nil }

    private var downloadedCache: Set<String>?
    private var downloadedVersion = -1

    /// Khóa của mọi media đã tải và file còn. Tính lại khi lịch sử đổi (hoặc khi app quay lại: invalidate()),
    /// để lưới không phải kiểm tra file cho từng ô mỗi lần vẽ.
    func downloadedSet() -> Set<String> {
        if let c = downloadedCache, downloadedVersion == version { return c }
        var s = Set<String>()
        for k in entries.keys where checkDownloaded(k) { s.insert(k) }
        downloadedCache = s
        downloadedVersion = version
        return s
    }

    /// File trong Files có thể bị xóa ngoài app: tính lại khi app quay lại
    func invalidate() {
        downloadedCache = nil
        version += 1
    }

    /// Đã tải và file còn (file trong Files bị xóa thì coi như chưa tải; ảnh trong Photos không kiểm tra được → coi là còn)
    func isDownloaded(_ key: String) -> Bool {
        guard entries[key] != nil else { return false }
        return downloadedSet().contains(key)
    }

    private func checkDownloaded(_ key: String) -> Bool {
        guard let e = entries[key] else { return false }
        if let p = e.filesPath {
            let url = Downloader.documentsDir.appendingPathComponent(p)
            if FileManager.default.fileExists(atPath: url.path) { return true }
            return e.photoId != nil
        }
        if e.photoId != nil { return true }
        // Dòng nhập từ bản Windows: không có file trên iPhone
        return false
    }

    func add(_ e: HistoryEntry) {
        entries[e.key] = e
        version &+= 1
        let enc = JSONEncoder()
        guard let d = try? enc.encode(e), let json = String(data: d, encoding: .utf8) else { return }
        let lineData = Data((json + "\n").utf8)
        let url = fileURL
        DispatchQueue.global(qos: .utility).async {
            if let h = try? FileHandle(forWritingTo: url) {
                h.seekToEndOfFile()
                h.write(lineData)
                try? h.close()
            } else {
                try? lineData.write(to: url, options: .atomic)
            }
        }
    }

    func remove(_ keys: [String]) {
        var n = 0
        for k in keys where entries.removeValue(forKey: k) != nil { n += 1 }
        if n > 0 { rewrite() }
    }

    func clear() {
        entries = [:]
        rewrite()
    }

    /// Nhập lịch sử từ file sao lưu (bản Windows hoặc iPhone). Trả về số dòng mới.
    func importEntries(_ list: [HistoryEntry]) -> Int {
        var n = 0
        for e in list where entries[e.key] == nil {
            entries[e.key] = e
            n += 1
        }
        if n > 0 { rewrite() }
        return n
    }

    func all() -> [HistoryEntry] { entries.values.sorted { $0.ts > $1.ts } }

    private func rewrite() {
        version &+= 1
        let enc = JSONEncoder()
        let text = entries.values.compactMap { e -> String? in
            guard let d = try? enc.encode(e) else { return nil }
            return String(data: d, encoding: .utf8)
        }.joined(separator: "\n") + (entries.isEmpty ? "" : "\n")
        try? text.data(using: .utf8)?.write(to: fileURL, options: .atomic)
    }
}
