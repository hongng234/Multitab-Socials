import Foundation

/// Số phiên bản, số build và ngày build (đọc từ Info.plist), hiện trong Cài đặt
/// để biết đang cài bản nào.
struct AppInfo: Equatable {
    let version: String
    let build: String
    let buildDate: String

    init(info: [String: Any]) {
        func value(_ key: String) -> String {
            let s = (info[key] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
            return s.isEmpty ? "?" : s
        }
        version = value("CFBundleShortVersionString")
        build = value("CFBundleVersion")
        buildDate = value("MTBuildDate")
    }

    static let current = AppInfo(info: Bundle.main.infoDictionary ?? [:])

    /// Ví dụ: "0.0.1 (12)"
    var label: String { "\(version) (\(build))" }
}
