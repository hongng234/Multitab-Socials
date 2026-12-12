import Foundation

// Port của renderer/platforms.js (bản Windows)

enum PlatformID: String, CaseIterable, Codable, Identifiable {
    case x, tumblr, bsky, threads, ig, tg, fb
    var id: String { rawValue }

    var name: String {
        switch self {
        case .x: return "X"
        case .tumblr: return "Tumblr"
        case .bsky: return "Bluesky"
        case .threads: return "Threads"
        case .ig: return "Instagram"
        case .tg: return "Telegram"
        case .fb: return "Facebook"
        }
    }

    var color: String {
        switch self {
        case .x: return "#e7e9ea"
        case .tumblr: return "#5b8def"
        case .bsky: return "#1185fe"
        case .threads: return "#a0a0a0"
        case .ig: return "#e1306c"
        case .tg: return "#2aabee"
        case .fb: return "#1877f2"
        }
    }

    var hosts: [String] {
        switch self {
        case .x: return ["x.com", "twitter.com"]
        case .tumblr: return ["tumblr.com"]
        case .bsky: return ["bsky.app"]
        case .threads: return ["threads.com", "threads.net"]
        case .ig: return ["instagram.com"]
        case .tg: return ["t.me", "telegram.me", "telegram.org"]
        case .fb: return ["facebook.com", "fb.com", "fb.watch"]
        }
    }

    var home: String {
        switch self {
        case .x: return "https://x.com/home"
        case .tumblr: return "https://www.tumblr.com/dashboard"
        case .bsky: return "https://bsky.app/"
        case .threads: return "https://www.threads.com/"
        case .ig: return "https://www.instagram.com/"
        case .tg: return "https://web.telegram.org/k/"
        case .fb: return "https://www.facebook.com/"
        }
    }

    /// Referer khi tải ảnh/video (giống refererFor của bản Windows)
    var referer: String {
        switch self {
        case .x: return "https://x.com/"
        case .ig: return "https://www.instagram.com/"
        case .threads: return "https://www.threads.com/"
        case .tumblr: return "https://www.tumblr.com/"
        case .bsky: return "https://bsky.app/"
        case .tg: return "https://t.me/"
        case .fb: return "https://www.facebook.com/"
        }
    }

    func userUrl(_ u: String) -> String {
        switch self {
        case .x: return Platforms.xMediaUrl(u)
        case .tumblr: return "https://www.tumblr.com/\(u)"
        case .bsky: return "https://bsky.app/profile/\(u.contains(".") ? u : u + ".bsky.social")"
        case .threads: return "https://www.threads.com/@\(u)"
        case .ig: return "https://www.instagram.com/\(u)/"
        case .tg: return u.matches("^-?\\d+$") ? "https://web.telegram.org/k/#\(u)" : "https://web.telegram.org/k/#@\(u)"
        case .fb: return "https://www.facebook.com/\(u)"
        }
    }

    func tagUrl(_ tg: String) -> String? {
        let e = encodeURIComponent(tg)
        switch self {
        case .x: return "https://x.com/search?q=\(encodeURIComponent("#" + tg))&f=media"
        case .tumblr: return "https://www.tumblr.com/tagged/\(e)"
        case .bsky: return "https://bsky.app/hashtag/\(e)"
        case .threads: return "https://www.threads.com/search?q=\(e)&serp_type=tags"
        case .ig: return "https://www.instagram.com/explore/tags/\(e)/"
        case .tg: return nil
        case .fb: return "https://www.facebook.com/hashtag/\(e)"
        }
    }
}

enum Platforms {
    static let aliases: [String: PlatformID] = [
        "x": .x, "twitter": .x, "tw": .x,
        "t": .tumblr, "tumblr": .tumblr, "tb": .tumblr, "tum": .tumblr,
        "b": .bsky, "bsky": .bsky, "bluesky": .bsky, "bs": .bsky,
        "th": .threads, "threads": .threads,
        "i": .ig, "ig": .ig, "insta": .ig, "instagram": .ig,
        "tg": .tg, "telegram": .tg, "tele": .tg,
        "f": .fb, "fb": .fb, "facebook": .fb,
    ]

    static func xMediaUrl(_ u: String) -> String {
        "https://x.com/search?q=\(encodeURIComponent("from:" + u + " filter:media"))&f=live"
    }

    static func host(of url: String) -> String? {
        guard let h = URLComponents(string: url)?.host?.lowercased() else { return nil }
        return h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
    }

    static func detect(_ url: String) -> PlatformID? {
        guard let host = host(of: url) else { return nil }
        for p in PlatformID.allCases where p.hosts.contains(where: { host == $0 || host.hasSuffix("." + $0) }) {
            return p
        }
        return nil
    }

    /// "from:user filter:media" trong link tìm kiếm X → user
    static func xSearchUser(_ comps: URLComponents) -> String? {
        let q = (comps.queryItems?.first(where: { $0.name == "q" })?.value ?? "").trimmed
        return q.firstMatch("^from:@?(\\w{1,15})(?:\\s+filter:media)?$", options: .caseInsensitive)?[1]
    }

    /// Tab X cũ mở trang /media (giờ chỉ còn Video) → trang tìm kiếm đủ ảnh + video
    static func migrateTabUrl(_ url: String) -> String {
        guard let m = url.firstMatch("^https://(?:www\\.)?(?:x|twitter)\\.com/(\\w{1,15})/media/?$", options: .caseInsensitive) else { return url }
        let user = m[1]
        if user.matches("^(home|explore|search|i|notifications|messages|settings)$", options: .caseInsensitive) { return url }
        return xMediaUrl(user)
    }

    /// Link t.me → mở thẳng trong Telegram Web K (như nút "Open in Web")
    static func tgWebUrl(_ url: String) -> String? {
        guard let comps = URLComponents(string: url), let rawHost = comps.host?.lowercased() else { return nil }
        let host = rawHost.hasPrefix("www.") ? String(rawHost.dropFirst(4)) : rawHost
        guard host == "t.me" || host == "telegram.me" else { return nil }
        var parts = comps.path.split(separator: "/").map(String.init)
        if parts.first == "s" { parts.removeFirst() }
        let W = "https://web.telegram.org/k/"
        func addr(_ a: String) -> String { W + "#?tgaddr=" + encodeURIComponent(a) }
        guard let first = parts.first else { return nil }
        if first.hasPrefix("+") { return addr("tg://join?invite=" + first.dropFirst()) }
        if first.lowercased() == "joinchat", parts.count > 1 { return addr("tg://join?invite=" + parts[1]) }
        if first.matches("^(addstickers|addemoji|share|proxy|socks|iv|c|login|confirmphone|setlanguage|addtheme|bg|invoice)$", options: .caseInsensitive) { return nil }
        if !first.matches("^[A-Za-z][\\w]{3,}$") { return nil }
        if parts.count > 1, parts[1].matches("^\\d+$") { return addr("tg://resolve?domain=\(first)&post=\(parts[1])") }
        return W + "#@" + first
    }

    static func platformOfQuickEntry(_ raw: String) -> PlatformID? {
        guard let m = raw.trimmed.firstMatch("^([a-z]+)(\\s*:\\s*|\\s+)", options: .caseInsensitive) else { return nil }
        return aliases[m[1].lowercased()]
    }

    /// Ô thêm nhanh: "x:user", "t nasa", "x #art", "@user", link... → URL (nil nếu không hiểu)
    static func parseQuickEntry(_ raw: String, lastPlatform: PlatformID) -> String? {
        var v = raw.trimmed
        if v.isEmpty { return nil }
        if v.matches("^https?://", options: .caseInsensitive) { return tgWebUrl(v) ?? v }
        if v.matches("^[\\w-]+(\\.[\\w-]+)+(/.*)?$"), !v.contains(":") {
            let u = "https://" + v
            return tgWebUrl(u) ?? u
        }
        if v.hasPrefix("@") || v.hasPrefix("#") { v = lastPlatform.rawValue + ":" + v }
        if let m = v.firstMatch("^([a-z]+)\\s*:\\s*(.*)$", options: .caseInsensitive) ?? v.firstMatch("^([a-z]+)\\s+(\\S.*)$", options: .caseInsensitive) {
            guard let p = aliases[m[1].lowercased()] else { return nil }
            var rest = m[2].trimmed
            if rest.hasPrefix("@") { rest.removeFirst() }
            if rest.isEmpty { return p.home }
            if rest.hasPrefix("#") {
                let tag = String(rest.dropFirst()).trimmed
                return tag.isEmpty ? nil : p.tagUrl(tag)
            }
            if !rest.matches("^[\\w.\\-]+$") { return nil }
            return p.userUrl(rest)
        }
        return aliases[v.lowercased()]?.home
    }

    /// Tên gợi ý cho tab từ URL
    static func guessTitle(_ url: String, tgNames: [String: String] = [:], fbNames: [String: String] = [:]) -> String {
        guard let comps = URLComponents(string: url), let host = comps.host else { return url }
        let pid = detect(url)
        let parts = comps.path.split(separator: "/").map(String.init)
        let q = { (name: String) in comps.queryItems?.first(where: { $0.name == name })?.value }
        let p0 = parts.first ?? ""
        let p1 = parts.count > 1 ? parts[1] : ""
        switch pid {
        case .some(.x) where comps.path.hasPrefix("/search"):
            if let u = xSearchUser(comps) { return "@" + u }
            return q("q") ?? "Search"
        case .some(.tumblr) where p0 == "tagged":
            return "#" + decodeURIComponent(p1)
        case .some(.bsky) where p0 == "profile":
            return "@" + p1.replacing("\\.bsky\\.social$", with: "")
        case .some(.bsky) where p0 == "hashtag":
            return "#" + decodeURIComponent(p1)
        case .some(.ig) where p0 == "explore":
            return "#" + decodeURIComponent(parts.count > 2 ? parts[2] : "")
        case .some(.threads) where comps.path.hasPrefix("/search"):
            return "#" + (q("q") ?? "")
        case .some(.tg) where p0 == "s" && !p1.isEmpty:
            return "@" + p1
        case .some(.tg) where host.hasPrefix("web."):
            let h = decodeURIComponent(comps.fragment.map { "#" + $0 } ?? "")
            if let peer = h.firstMatch("^#(-?\\d+)$")?[1] {
                let key = String(Int64(peer) ?? 0)
                return tgNames[key] ?? "Telegram"
            }
            if h.matches("^#@\\w+") { return String(h.dropFirst()) }
            return "Telegram"
        case .some(.fb) where p0 == "hashtag":
            return "#" + decodeURIComponent(p1)
        case .some(.fb) where p0 == "profile.php":
            if let id = q("id") { return "FB " + id }
            return "Facebook"
        case .some(.fb) where p0.matches("^(watch|groups|reel|reels|stories|marketplace|gaming|photo|photos|videos)$", options: .caseInsensitive):
            if p0 == "groups", !p1.isEmpty {
                if let n = fbNames[p1.lowercased()] { return n }
                return "Group " + p1
            }
            return "Facebook"
        default:
            break
        }
        if !p0.isEmpty { return "@" + (p0.hasPrefix("@") ? String(p0.dropFirst()) : p0) }
        return pid?.name ?? host
    }

    /// Mã group FB trong link (facebook.com/groups/<mã>/) khi đang ở trang gốc của group
    static func fbGroupRoot(_ url: String) -> String? {
        guard detect(url) == .fb, let comps = URLComponents(string: url) else { return nil }
        let parts = comps.path.split(separator: "/").map(String.init)
        guard parts.count == 2, parts[0] == "groups", parts[1].matches("^[\\w.\\-]{1,100}$") else { return nil }
        return parts[1].lowercased()
    }
}
