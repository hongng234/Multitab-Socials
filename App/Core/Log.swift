import Foundation
import UIKit

/// Nhật ký lỗi: ghi lỗi khi tải, đọc trang, lưu file... vào một file text nhỏ trong app.
/// Người dùng xem / sao chép trong Cài đặt → Nhật ký lỗi để gửi khi báo lỗi.
/// Không ghi mật khẩu, cookie; khóa / token nằm trong URL bị che bằng ***.
enum Log {
    private static let queue = DispatchQueue(label: "multitab.log", qos: .utility)
    /// Quá cỡ này thì bỏ bớt nửa đầu (dòng cũ nhất)
    static let maxBytes = 200_000

    static var fileURL: URL { AppStore.dataDir().appendingPathComponent("errors.log") }

    /// Ghi một dòng. `area` ví dụ: "download", "photos", "js", "web", "store"
    static func add(_ area: String, _ message: String) {
        let line = "\(stamp()) [\(area)] \(redact(message).replacingOccurrences(of: "\n", with: " ⏎ "))\n"
        NSLog("Multitab %@", line)
        queue.async { append(line, to: fileURL) }
    }

    static func add(_ area: String, _ message: String, error: Error) {
        add(area, "\(message): \(describe(error))")
    }

    /// Nội dung để xem / sao chép: phần đầu có phiên bản app, iOS, máy
    static func text() -> String {
        let body = queue.sync { (try? String(contentsOf: fileURL, encoding: .utf8)) ?? "" }
        return header() + "\n" + body
    }

    static var isEmpty: Bool {
        queue.sync {
            let size = (try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? NSNumber)?.intValue ?? 0
            return size == 0
        }
    }

    static func clear() {
        queue.sync { try? FileManager.default.removeItem(at: fileURL) }
    }

    // MARK: - Nội bộ (để internal cho unit test)

    static func header() -> String {
        let info = AppInfo.current
        var sys = utsname()
        uname(&sys)
        let machine = withUnsafeBytes(of: &sys.machine) { raw in
            String(decoding: raw.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
        let os = ProcessInfo.processInfo.operatingSystemVersion
        return "Multitab \(info.label) · \(info.buildDate) · iOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion) · \(machine) · \(L10n.lang)"
    }

    static func describe(_ error: Error) -> String {
        let ns = error as NSError
        let text = (error as? LocalizedError)?.errorDescription ?? ns.localizedDescription
        if ns.domain == "NSCocoaErrorDomain" || ns.domain == NSURLErrorDomain || ns.domain.hasPrefix("PH") || ns.domain.hasPrefix("AV") || ns.domain.hasPrefix("WK") {
            return "\(text) (\(ns.domain) \(ns.code))"
        }
        return text
    }

    private static let secretParams = ["api_key", "apikey", "key", "token", "access_token", "auth", "authorization", "sig", "signature", "session", "sessionid", "csrf", "fb_dtsg"]

    /// Che giá trị của các tham số URL nhạy cảm và chuỗi cookie
    static func redact(_ s: String) -> String {
        var out = s
        let names = secretParams.joined(separator: "|")
        if let re = try? NSRegularExpression(pattern: "([?&;](?:\(names))=)[^&#\\s\"']+", options: [.caseInsensitive]) {
            out = re.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out), withTemplate: "$1***")
        }
        if let re = try? NSRegularExpression(pattern: "((?:cookie|set-cookie|authorization)\\s*[:=]\\s*)[^\\n]+", options: [.caseInsensitive]) {
            out = re.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out), withTemplate: "$1***")
        }
        return out
    }

    static func append(_ line: String, to url: URL) {
        let data = Data(line.utf8)
        let fm = FileManager.default
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile()
            h.write(data)
            let size = h.offsetInFile
            try? h.close()
            if size > UInt64(maxBytes) { trim(url) }
        } else {
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }

    /// Giữ nửa sau của file, cắt ở đầu dòng
    private static func trim(_ url: URL) {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        let keep = text.suffix(maxBytes / 2)
        let start = keep.firstIndex(of: "\n").map { keep.index(after: $0) } ?? keep.startIndex
        try? String(keep[start...]).data(using: .utf8)?.write(to: url, options: .atomic)
    }

    private static func stamp() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f.string(from: Date())
    }
}
