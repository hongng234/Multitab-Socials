import Foundation

/// Đặt tên file theo template (giống main/downloader.js: tokenValues, buildPath)
struct NameConfig: Equatable {
    var folderTemplate: String
    var nameTokens: [String]
    var nameSeparator: String
    var dateFormat: String

    init(folderTemplate: String = "{platform}/{user}", nameTokens: [String] = ["user", "date", "postId", "index"], nameSeparator: String = "_", dateFormat: String = "YYYY-MM-DD") {
        self.folderTemplate = folderTemplate
        self.nameTokens = nameTokens
        self.nameSeparator = nameSeparator
        self.dateFormat = dateFormat
    }

    init(_ s: Settings) {
        self.init(folderTemplate: s.folderTemplate, nameTokens: s.nameTokens, nameSeparator: s.nameSeparator, dateFormat: s.dateFormat)
    }
}

enum FileNaming {
    static let allTokens = ["platform", "user", "date", "time", "postId", "index", "origName", "mediaId", "type"]

    static func pad(_ n: Int, _ w: Int = 2) -> String {
        let s = String(n)
        return s.count >= w ? s : String(repeating: "0", count: w - s.count) + s
    }

    static func parts(_ ms: Double, timeZone: TimeZone = .current) -> DateComponents {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let d = Date(timeIntervalSince1970: (ms > 0 ? ms : nowMs()) / 1000)
        return cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: d)
    }

    static func fmtDate(_ ms: Double, _ fmt: String, timeZone: TimeZone = .current) -> String {
        let c = parts(ms, timeZone: timeZone)
        // Giống JS .replace(): mỗi token chỉ thay lần đầu
        var s = fmt
        func once(_ token: String, _ value: String) {
            if let r = s.range(of: token) { s.replaceSubrange(r, with: value) }
        }
        once("YYYY", String(c.year ?? 1970))
        once("MM", pad(c.month ?? 1))
        once("DD", pad(c.day ?? 1))
        return s
    }

    static func fmtTime(_ ms: Double, timeZone: TimeZone = .current) -> String {
        let c = parts(ms, timeZone: timeZone)
        return pad(c.hour ?? 0) + pad(c.minute ?? 0) + pad(c.second ?? 0)
    }

    /// Bỏ ký tự không dùng được trong tên file, cắt còn 120 ký tự
    static func sanitize(_ s: String) -> String {
        var out = s.replacing("[<>:\"/\\\\|?*\\x00-\\x1f]", with: "_")
        out = out.replacing("[. ]+$", with: "")
        return String(out.prefix(120))
    }

    static func origName(_ url: String) -> String {
        guard let path = URLComponents(string: url)?.path else { return "" }
        let base = path.split(separator: "/").last.map(String.init) ?? ""
        return base.replacing("\\.[a-z0-9]{2,5}$", with: "", options: .caseInsensitive)
    }

    static func tokenValues(post: Post, media: Media, index: Int, cfg: NameConfig, timeZone: TimeZone = .current) -> [String: String] {
        [
            "platform": PlatformID(rawValue: post.platform)?.name ?? post.platform,
            "user": post.user,
            "date": fmtDate(post.date, cfg.dateFormat, timeZone: timeZone),
            "time": fmtTime(post.date, timeZone: timeZone),
            // Telegram: mã bài nội bộ "<kênh>_<số>" → trong tên file chỉ cần số
            "postId": post.platform == "tg" ? post.postId.replacing("^.*_(\\d+)$", with: "$1") : post.postId,
            "index": String(index + 1),
            "mediaId": media.id,
            "origName": { let o = origName(media.url ?? ""); return o.isEmpty ? media.id : o }(),
            "type": media.type.rawValue,
        ]
    }

    /// Thư mục (các đoạn) + tên file (không có đuôi) + đuôi
    static func buildPath(post: Post, media: Media, index: Int, cfg: NameConfig, timeZone: TimeZone = .current) -> (folders: [String], base: String, ext: String) {
        let v = tokenValues(post: post, media: media, index: index, cfg: cfg, timeZone: timeZone)
        let fill = { (seg: String) -> String in
            guard let re = try? NSRegularExpression(pattern: "\\{(\\w+)\\}") else { return seg }
            var out = ""
            var last = seg.startIndex
            for m in re.matches(in: seg, range: NSRange(seg.startIndex..., in: seg)) {
                guard let r = Range(m.range, in: seg), let kr = Range(m.range(at: 1), in: seg) else { continue }
                out += seg[last..<r.lowerBound]
                out += v[String(seg[kr])] ?? ""
                last = r.upperBound
            }
            out += seg[last...]
            return out
        }
        let folders = cfg.folderTemplate
            .split(whereSeparator: { $0 == "/" || $0 == "\\" })
            .map { sanitize(fill(String($0))) }
            .filter { !$0.isEmpty }
        let name = cfg.nameTokens.map { sanitize(v[$0] ?? $0) }.filter { !$0.isEmpty }.joined(separator: cfg.nameSeparator)
        let ext = media.ext.isEmpty ? (media.type == .photo ? "jpg" : "mp4") : media.ext
        return (folders, name.isEmpty ? sanitize(media.id) : name, ext)
    }

    static let extByMime: [String: String] = [
        "image/jpeg": "jpg", "image/png": "png", "image/webp": "webp", "image/gif": "gif",
        "image/heic": "heic", "video/mp4": "mp4", "video/quicktime": "mov", "video/webm": "webm",
    ]
}
