import Foundation
import WebKit

/// Kho cookie từng tài khoản + gọi mạng bằng cookie của tài khoản (thay cho session.fetch của bản Windows)
@MainActor
final class AccountStores {
    private var stores: [String: WKWebsiteDataStore] = [:]
    private unowned let app: AppStore

    init(app: AppStore) {
        self.app = app
    }

    func dataStore(for accountId: String) -> WKWebsiteDataStore {
        let id = app.state.accounts.contains(where: { $0.id == accountId }) ? accountId : "default"
        if let s = stores[id] { return s }
        let s = WKWebsiteDataStore(forIdentifier: app.storeUUID(for: id))
        stores[id] = s
        return s
    }

    /// Xóa hẳn cookie / dữ liệu của tài khoản (khi xóa tài khoản)
    func removeData(for accountId: String) async {
        guard let s = app.state.accountStores[accountId], let uuid = UUID(uuidString: s) else { return }
        stores.removeValue(forKey: accountId)
        try? await WKWebsiteDataStore.remove(forIdentifier: uuid)
    }

    /// Đăng xuất: xóa cookie + dữ liệu trang của tài khoản (giữ tài khoản)
    func clearData(for accountId: String) async {
        let store = dataStore(for: accountId)
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        await store.removeData(ofTypes: types, modifiedSince: .distantPast)
    }

    func cookies(for accountId: String) async -> [HTTPCookie] {
        await dataStore(for: accountId).httpCookieStore.allCookies()
    }

    func hasCookie(_ name: String, domain: String, accountId: String) async -> Bool {
        let list = await cookies(for: accountId)
        return list.contains { $0.name == name && !$0.value.isEmpty && Net.domainMatches(host: domain, cookieDomain: $0.domain) }
    }
}

enum NetError: LocalizedError {
    case http(Int)
    case html
    case noUrl
    case cancelled
    case other(String)

    var errorDescription: String? {
        switch self {
        case .http(let c): return "HTTP \(c)"
        case .html: return "got html"
        case .noUrl: return "no url"
        case .cancelled: return "cancelled"
        case .other(let s): return s
        }
    }
}

enum Net {
    static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.timeoutIntervalForRequest = 60
        c.timeoutIntervalForResource = 3600
        c.httpMaximumConnectionsPerHost = 6
        return URLSession(configuration: c)
    }()

    static let safariMacUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.6 Safari/605.1.15"

    static func domainMatches(host: String, cookieDomain: String) -> Bool {
        let h = host.lowercased()
        var d = cookieDomain.lowercased()
        if d.hasPrefix(".") { d.removeFirst() }
        return h == d || h.hasSuffix("." + d)
    }

    static func cookieHeader(_ cookies: [HTTPCookie], for url: URL) -> String? {
        guard let host = url.host else { return nil }
        let path = url.path.isEmpty ? "/" : url.path
        let secure = url.scheme == "https"
        let now = Date()
        let list = cookies.filter { c in
            domainMatches(host: host, cookieDomain: c.domain)
                && path.hasPrefix(c.path.isEmpty ? "/" : c.path)
                && (!c.isSecure || secure)
                && (c.expiresDate.map { $0 > now } ?? true)
        }
        guard !list.isEmpty else { return nil }
        return list.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
    }

    /// Request có cookie của tài khoản + Referer theo mạng
    static func request(_ url: URL, cookies: [HTTPCookie], platform: PlatformID?, accept: String? = nil, extra: [String: String] = [:]) -> URLRequest {
        var r = URLRequest(url: url)
        r.setValue(safariMacUA, forHTTPHeaderField: "User-Agent")
        if let ck = cookieHeader(cookies, for: url) { r.setValue(ck, forHTTPHeaderField: "Cookie") }
        if let p = platform { r.setValue(p.referer, forHTTPHeaderField: "Referer") }
        if let accept { r.setValue(accept, forHTTPHeaderField: "Accept") }
        for (k, v) in extra { r.setValue(v, forHTTPHeaderField: k) }
        return r
    }

    static func data(_ req: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw NetError.other("no response") }
        guard (200..<300).contains(http.statusCode) else { throw NetError.http(http.statusCode) }
        return (data, http)
    }

    static func text(_ req: URLRequest) async throws -> String {
        let (d, _) = try await data(req)
        return String(decoding: d, as: UTF8.self)
    }

    static func json(_ url: URL) async throws -> Any {
        var r = URLRequest(url: url)
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        let (d, _) = try await data(r)
        return try JSONSerialization.jsonObject(with: d)
    }
}
