import Foundation

/// Bộ lọc, cách xếp và cách nhóm của lưới Media.
/// Toàn bộ phần tính toán ở đây là code thuần (chạy ở luồng nền, có unit test).
struct MediaQuery: Equatable {
    var type = "all"          // all | photo | video | gif | story
    var hideReposts = false
    var hideDownloaded = false
    var minSize = "all"       // all | 1080 | 2000 | hideSmall
    var orient = "all"        // all | landscape | portrait | square
    var color = "all"         // all | red | orange | yellow | green | blue | purple | pink | white | gray | black
    var sort = "seen"         // seen | posted | oldest | largest | videoFirst | notDownloaded | random
    var group = "none"        // none | user | day | post
    var groupSort = "recent"  // recent | az | count
    var search = ""
    var people = "all"        // all | face | person | none
    var goneOnly = false
    var hideDupes = false
    /// Chỉ bài thấy lần đầu sau mốc này (ms). 0 = không lọc (màn hình "Từ lần trước")
    var since: Double = 0
    /// Chip lọc user (màn hình "Từ lần trước"), chữ thường
    var users: Set<String>?

    init() {}

    init(settings f: MediaSettings, search: String) {
        type = f.type
        hideReposts = f.hideReposts
        hideDownloaded = f.hideDownloaded
        minSize = f.minSize
        orient = f.orient
        color = f.color
        sort = f.sort
        group = f.group
        groupSort = f.groupSort
        people = f.people
        goneOnly = f.goneOnly
        hideDupes = f.hideDupes
        self.search = search
    }

    static let types = ["all", "photo", "video", "gif", "story"]
    static let sizes = ["all", "1080", "2000", "hideSmall"]
    static let orients = ["all", "landscape", "portrait", "square"]
    static let colors = ["all", "red", "orange", "yellow", "green", "blue", "purple", "pink", "white", "gray", "black"]
    static let sorts = ["seen", "posted", "oldest", "largest", "videoFirst", "notDownloaded", "random"]
    static let groups = ["none", "user", "day", "post"]
    static let groupSorts = ["recent", "az", "count"]
    static let peoples = ["all", "face", "person", "none"]

    /// Có bộ lọc phụ nào đang bật (để tô nút lọc)
    var hasExtraFilter: Bool { minSize != "all" || orient != "all" || color != "all" || people != "all" || goneOnly }
}

// MARK: - Tìm không dấu: "@user", "#tag", từ thường

enum TextFold {
    static func fold(_ s: String) -> String {
        s.lowercased()
            .replacingOccurrences(of: "đ", with: "d")
            .folding(options: [.diacriticInsensitive, .widthInsensitive], locale: nil)
    }
}

struct SearchTerms {
    var users: [String] = []
    var tags: [String] = []
    var words: [String] = []

    init(_ q: String) {
        for raw in TextFold.fold(q).split(whereSeparator: { $0.isWhitespace }) {
            let t = String(raw)
            if t.hasPrefix("@"), t.count > 1 {
                users.append(String(t.dropFirst()))
            } else if t.hasPrefix("#"), t.count > 1 {
                tags.append(t)
            } else {
                words.append(t)
            }
        }
    }

    var isEmpty: Bool { users.isEmpty && tags.isEmpty && words.isEmpty }

    /// who: "user tên hiển thị" đã gập dấu; text: chú thích đã gập dấu
    func matches(who: String, text: String) -> Bool {
        for u in users where !who.contains(u) { return false }
        for t in tags where !text.contains(t) { return false }
        for w in words where !text.contains(w) && !who.contains(w) { return false }
        return true
    }
}

/// Nhớ chuỗi đã gập dấu của từng post (tính một lần, dùng lại mỗi lần gõ tìm)
final class FoldCache: @unchecked Sendable {
    static let shared = FoldCache()
    private let lock = NSLock()
    private var map: [String: (who: String, text: String)] = [:]

    func get(_ p: Post) -> (who: String, text: String) {
        let k = p.key
        lock.lock()
        if let v = map[k] {
            lock.unlock()
            return v
        }
        lock.unlock()
        let v = (TextFold.fold(p.user + " " + (p.userName ?? "")), TextFold.fold(p.text))
        lock.lock()
        if map.count > 200_000 { map.removeAll() }
        map[k] = v
        lock.unlock()
        return v
    }
}

// MARK: - Kết quả cho lưới

struct GridRow: Identifiable {
    enum Kind {
        case header(title: String, count: Int)
        /// Một khúc masonry: các cột, mỗi cột là danh sách ô
        case chunk([[MediaItem]])
    }

    let id: String
    /// Nhóm chứa dòng này ("" khi không nhóm)
    let section: String
    let kind: Kind
}

struct ScrollMark: Equatable {
    let row: Int
    let label: String
}

/// Giữ lưới đứng yên khi có bài mới (bài học "mstable" của bản Windows)
struct StableState {
    var ranks: [String: Int] = [:]
    var top = 0
    var bottom = 0
    /// Bài mới đang giữ lại, chờ người dùng bấm "Có N bài mới"
    var held = Set<String>()
}

enum NewItemsMode {
    /// Chèn lên đầu (đang ở đầu lưới, hoặc người dùng bấm "Có N bài mới")
    case top
    /// Nối xuống cuối (đang "Tải thêm": bài cũ hơn)
    case bottom
    /// Giữ lại, hiện nút "Có N bài mới"
    case hold
}

struct GridContext {
    var downloaded = Set<String>()
    var colors: [String: String] = [:]
    var firstSeen: [String: Double] = [:]
    /// Bài đã bị xóa trên mạng (khóa post)
    var gone = Set<String>()
    var vision: [String: VisionInfo] = [:]
    var columns = 2
    var randomSeed: UInt64 = 1
    var lang = "vi"
}

struct UserCount: Identifiable, Hashable {
    let user: String
    let count: Int
    var id: String { user.lowercased() }
}

struct GridOutput {
    var rows: [GridRow] = []
    var flat: [MediaItem] = []
    var marks: [ScrollMark] = []
    var total = 0
    var newCount = 0
    var stable: StableState?
    /// User có nhiều media mới nhất (màn hình "Từ lần trước")
    var topUsers: [UserCount] = []
}

enum MediaGrid {
    static let chunkSize = 60

    // MARK: Lọc

    static func filter(_ list: [MediaItem], _ q: MediaQuery, _ ctx: GridContext) -> [MediaItem] {
        let terms = SearchTerms(q.search)
        return list.filter { it in
            let m = it.media
            switch q.type {
            case "all": break
            case "story": if it.post.story != true { return false }
            default: if m.type.rawValue != q.type { return false }
            }
            if q.hideReposts, it.post.repost { return false }
            if q.hideDownloaded, ctx.downloaded.contains(it.historyKey) { return false }
            if q.minSize != "all" {
                let side = max(m.w ?? 0, m.h ?? 0)
                switch q.minSize {
                case "1080": if side < 1080 { return false }
                case "2000": if side < 2000 { return false }
                case "hideSmall": if side > 0, side < 600 { return false }
                default: break
                }
            }
            if q.orient != "all" {
                guard let w = m.w, let h = m.h, w > 0, h > 0 else { return false }
                let r = w / h
                switch q.orient {
                case "landscape": if r < 1.1 { return false }
                case "portrait": if r > 0.9 { return false }
                case "square": if r < 0.9 || r > 1.1 { return false }
                default: break
                }
            }
            if q.color != "all", ctx.colors[it.id] != q.color { return false }
            if q.since > 0, (ctx.firstSeen[it.post.key] ?? 0) <= q.since { return false }
            if q.goneOnly, !ctx.gone.contains(it.post.key) { return false }
            if q.people != "all" {
                // Chỉ tính ảnh đã phân tích
                guard let v = ctx.vision[it.id], v.analyzed else { return false }
                switch q.people {
                case "face": if v.f == 0 { return false }
                case "person": if !v.p { return false }
                case "none": if v.p { return false }
                default: break
                }
            }
            if !terms.isEmpty {
                let f = FoldCache.shared.get(it.post)
                if !terms.matches(who: f.who, text: f.text) { return false }
            }
            return true
        }
    }

    // MARK: Ảnh trùng

    /// Bỏ ảnh gần giống ảnh đã có trước nó (dHash cách nhau ≤ 3 bit, cùng màu chủ đạo nếu biết).
    /// Tìm nhanh: hai mã cách ≤ 3 bit thì chắc chắn trùng nhau ít nhất một trong 4 khúc 16 bit.
    static func dedupe(_ list: [MediaItem], _ ctx: GridContext) -> [MediaItem] {
        var buckets: [[UInt16: [(UInt64, String?)]]] = Array(repeating: [:], count: 4)
        var out: [MediaItem] = []
        out.reserveCapacity(list.count)
        for it in list {
            guard let v = ctx.vision[it.id], v.h != 0 else {
                out.append(it)
                continue
            }
            let color = ctx.colors[it.id]
            var dup = false
            for i in 0..<4 where !dup {
                let part = UInt16(truncatingIfNeeded: v.h >> (16 * UInt64(i)))
                for (h, c) in buckets[i][part] ?? [] where VisionIndex.distance(h, v.h) <= 3 {
                    if c == nil || color == nil || c == color {
                        dup = true
                        break
                    }
                }
            }
            if dup { continue }
            for i in 0..<4 {
                let part = UInt16(truncatingIfNeeded: v.h >> (16 * UInt64(i)))
                buckets[i][part, default: []].append((v.h, color))
            }
            out.append(it)
        }
        return out
    }

    /// Ảnh giống ảnh này nhất (dHash gần), gần nhất trước
    static func similar(to target: VisionInfo, in list: [MediaItem], vision: [String: VisionInfo], exclude: String, maxDistance: Int = 12) -> [MediaItem] {
        var scored: [(Int, Int, MediaItem)] = []
        for (i, it) in list.enumerated() where it.id != exclude {
            guard let v = vision[it.id], v.h != 0 else { continue }
            let d = VisionIndex.distance(v.h, target.h)
            if d <= maxDistance { scored.append((d, i, it)) }
        }
        scored.sort { (a: (Int, Int, MediaItem), b: (Int, Int, MediaItem)) -> Bool in a.0 == b.0 ? a.1 < b.1 : a.0 < b.0 }
        return scored.map { $0.2 }
    }

    // MARK: Xếp

    static func fnv(_ s: String, seed: UInt64) -> UInt64 {
        var h: UInt64 = 0xcbf29ce484222325 ^ seed
        for b in s.utf8 {
            h ^= UInt64(b)
            h = h &* 0x100000001b3
        }
        return h
    }

    static func sort(_ list: [MediaItem], _ q: MediaQuery, _ ctx: GridContext) -> [MediaItem] {
        let indexed = Array(list.enumerated())
        func by(_ better: (MediaItem, MediaItem) -> Bool?) -> [MediaItem] {
            indexed.sorted { (a: (offset: Int, element: MediaItem), b: (offset: Int, element: MediaItem)) -> Bool in
                if let r = better(a.element, b.element) { return r }
                return a.offset < b.offset
            }.map { $0.element }
        }
        switch q.sort {
        case "posted":
            return by { a, b in a.post.date == b.post.date ? nil : a.post.date > b.post.date }
        case "oldest":
            return by { a, b in a.post.date == b.post.date ? nil : a.post.date < b.post.date }
        case "largest":
            return by { a, b in
                let x = (a.media.w ?? 0) * (a.media.h ?? 0)
                let y = (b.media.w ?? 0) * (b.media.h ?? 0)
                return x == y ? nil : x > y
            }
        case "videoFirst":
            return by { a, b in
                let x = a.media.type != .photo
                let y = b.media.type != .photo
                return x == y ? nil : x
            }
        case "notDownloaded":
            return by { a, b in
                let x = !ctx.downloaded.contains(a.historyKey)
                let y = !ctx.downloaded.contains(b.historyKey)
                return x == y ? nil : x
            }
        case "random":
            return by { a, b in
                let x = fnv(a.id, seed: ctx.randomSeed)
                let y = fnv(b.id, seed: ctx.randomSeed)
                return x == y ? nil : x < y
            }
        default:
            return list
        }
    }

    // MARK: Giữ lưới đứng yên

    /// Bài đã hiện giữ nguyên chỗ; bài mới chèn lên đầu, nối xuống cuối, hoặc giữ lại tùy `mode`
    static func applyStable(_ list: [MediaItem], _ state: StableState, mode: NewItemsMode) -> (list: [MediaItem], state: StableState, newCount: Int) {
        var st = state
        if st.ranks.isEmpty {
            for (i, it) in list.enumerated() { st.ranks[it.id] = i }
            st.top = 0
            st.bottom = list.count
            st.held = []
        } else {
            let fresh = list.filter { st.ranks[$0.id] == nil }
            switch mode {
            case .top:
                let n = fresh.count
                for (i, it) in fresh.enumerated() { st.ranks[it.id] = st.top - n + i }
                st.top -= n
                st.held = []
            case .bottom:
                for it in fresh where !st.held.contains(it.id) {
                    st.ranks[it.id] = st.bottom
                    st.bottom += 1
                }
            case .hold:
                for it in fresh { st.held.insert(it.id) }
            }
        }
        var shown: [(Int, MediaItem)] = []
        var newCount = 0
        for it in list {
            if let r = st.ranks[it.id] {
                shown.append((r, it))
            } else if st.held.contains(it.id) {
                newCount += 1
            }
        }
        shown.sort { (a: (Int, MediaItem), b: (Int, MediaItem)) -> Bool in a.0 < b.0 }
        return (shown.map { $0.1 }, st, newCount)
    }

    // MARK: Masonry

    /// Xếp ô vào cột thấp nhất
    static func masonry(_ items: [MediaItem], columns: Int) -> [[MediaItem]] {
        let n = max(1, columns)
        var cols = Array(repeating: [MediaItem](), count: n)
        var heights = Array(repeating: 0.0, count: n)
        for it in items {
            var best = 0
            for i in 1..<n where heights[i] < heights[best] { best = i }
            cols[best].append(it)
            heights[best] += it.media.aspect
        }
        return cols
    }

    // MARK: Nhóm

    static func monthLabel(_ ms: Double, lang: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: lang == "en" ? "en_US" : "vi_VN")
        f.dateFormat = lang == "en" ? "MMM yyyy" : "'T'M/yyyy"
        return f.string(from: Date(timeIntervalSince1970: ms / 1000))
    }

    static func dayKey(_ ms: Double) -> String {
        let d = Date(timeIntervalSince1970: ms / 1000)
        let c = Calendar.current.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func dayLabel(_ ms: Double, lang: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: lang == "en" ? "en_US" : "vi_VN")
        f.dateStyle = .medium
        f.timeStyle = .none
        return f.string(from: Date(timeIntervalSince1970: ms / 1000))
    }

    private static func chunks(_ items: [MediaItem], section: String, columns: Int) -> [GridRow] {
        var rows: [GridRow] = []
        var i = 0
        var n = 0
        while i < items.count {
            let part = Array(items[i..<min(i + chunkSize, items.count)])
            rows.append(GridRow(id: section + "#\(n)", section: section, kind: .chunk(masonry(part, columns: columns))))
            i += chunkSize
            n += 1
        }
        return rows
    }

    static func layout(_ list: [MediaItem], _ q: MediaQuery, _ ctx: GridContext) -> (rows: [GridRow], flat: [MediaItem], marks: [ScrollMark]) {
        var rows: [GridRow] = []
        var marks: [ScrollMark] = []
        if q.group == "none" {
            var i = 0
            var n = 0
            var lastLabel = ""
            while i < list.count {
                let part = Array(list[i..<min(i + chunkSize, list.count)])
                let label = monthLabel(part[0].post.date, lang: ctx.lang)
                if label != lastLabel {
                    marks.append(ScrollMark(row: rows.count, label: label))
                    lastLabel = label
                }
                rows.append(GridRow(id: "c#\(n)", section: "", kind: .chunk(masonry(part, columns: ctx.columns))))
                i += chunkSize
                n += 1
            }
            return (rows, list, marks)
        }

        // Gom theo khóa, giữ thứ tự xuất hiện
        var order: [String] = []
        var groups: [String: [MediaItem]] = [:]
        for it in list {
            let k: String
            switch q.group {
            case "user": k = it.post.platform + ":" + it.post.user.lowercased()
            case "day": k = dayKey(it.post.date)
            default: k = it.post.key
            }
            if groups[k] == nil {
                order.append(k)
                groups[k] = []
            }
            groups[k]?.append(it)
        }
        if q.group == "user" {
            switch q.groupSort {
            case "az":
                order.sort { (a: String, b: String) -> Bool in
                    let x = groups[a]?.first?.post.user.lowercased() ?? ""
                    let y = groups[b]?.first?.post.user.lowercased() ?? ""
                    return x == y ? a < b : x < y
                }
            case "count":
                let pos = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
                order.sort { (a: String, b: String) -> Bool in
                    let x = groups[a]?.count ?? 0
                    let y = groups[b]?.count ?? 0
                    return x == y ? (pos[a] ?? 0) < (pos[b] ?? 0) : x > y
                }
            default:
                break
            }
        } else if q.group == "day" {
            let asc = q.sort == "oldest"
            order.sort { (a: String, b: String) -> Bool in asc ? a < b : a > b }
        }

        var flat: [MediaItem] = []
        var lastLabel = ""
        for k in order {
            guard let items = groups[k], let first = items.first else { continue }
            let title: String
            let mark: String
            switch q.group {
            case "user":
                title = "@" + first.post.user
                mark = first.post.user
            case "day":
                title = dayLabel(first.post.date, lang: ctx.lang)
                mark = monthLabel(first.post.date, lang: ctx.lang)
            default:
                title = "@" + first.post.user + " · " + dayLabel(first.post.date, lang: ctx.lang)
                mark = monthLabel(first.post.date, lang: ctx.lang)
            }
            if mark != lastLabel {
                marks.append(ScrollMark(row: rows.count, label: mark))
                lastLabel = mark
            }
            rows.append(GridRow(id: "h:" + k, section: k, kind: .header(title: title, count: items.count)))
            rows.append(contentsOf: chunks(items, section: k, columns: ctx.columns))
            flat.append(contentsOf: items)
        }
        return (rows, flat, marks)
    }

    // MARK: Cả quy trình

    static func compute(_ items: [MediaItem], _ q: MediaQuery, _ ctx: GridContext, stable: StableState?, mode: NewItemsMode) -> GridOutput {
        var out = GridOutput()
        var list = filter(items, q, ctx)
        if q.since > 0 {
            var counts: [String: Int] = [:]
            var names: [String: String] = [:]
            for it in list {
                let u = it.post.user.lowercased()
                counts[u, default: 0] += 1
                if names[u] == nil { names[u] = it.post.user }
            }
            let ranked = counts.sorted { (a: (key: String, value: Int), b: (key: String, value: Int)) -> Bool in
                a.value == b.value ? a.key < b.key : a.value > b.value
            }
            out.topUsers = ranked.prefix(30).map { UserCount(user: names[$0.key] ?? $0.key, count: $0.value) }
            if let users = q.users, !users.isEmpty {
                list = list.filter { users.contains($0.post.user.lowercased()) }
            }
        }
        if q.hideDupes { list = dedupe(list, ctx) }
        list = sort(list, q, ctx)
        if let stable, q.sort == "seen" {
            let r = applyStable(list, stable, mode: mode)
            list = r.list
            out.stable = r.state
            out.newCount = r.newCount
        }
        out.total = list.count
        let l = layout(list, q, ctx)
        out.rows = l.rows
        out.flat = l.flat
        out.marks = l.marks
        return out
    }
}

// MARK: - Gợi ý user khi gõ "t ", "x ", "b ", "i "...

enum UserSuggest {
    /// "t ser" / "t:ser" / "t @ser" → (tumblr, "ser"). Chữ đầu phải là tên tắt mạng xã hội.
    static func parse(_ raw: String) -> (platform: PlatformID, partial: String)? {
        guard let m = raw.firstMatch("^([a-z]+)(?:\\s*:\\s*|\\s+)@?([\\w.\\-]*)$", options: .caseInsensitive),
              let p = Platforms.aliases[m[1].lowercased()] else { return nil }
        return (p, m[2])
    }

    /// Xếp gợi ý: khớp đầu tên trước, rồi khớp giữa tên; cùng loại thì nặng ký (hay gặp) trước.
    /// Không phân biệt hoa thường / dấu. Bỏ tên trùng đúng chữ đang gõ.
    static func rank(_ partial: String, candidates: [String: Double], limit: Int = 8) -> [String] {
        let q = TextFold.fold(partial)
        var scored: [(Int, Double, String)] = []
        var seen = Set<String>()
        for (name, w) in candidates {
            let f = TextFold.fold(name)
            if f.isEmpty || seen.contains(f) || f == q { continue }
            let kind: Int
            if q.isEmpty || f.hasPrefix(q) {
                kind = 0
            } else if f.contains(q) {
                kind = 1
            } else {
                continue
            }
            seen.insert(f)
            scored.append((kind, w, name))
        }
        scored.sort { (a: (Int, Double, String), b: (Int, Double, String)) -> Bool in
            if a.0 != b.0 { return a.0 < b.0 }
            if a.1 != b.1 { return a.1 > b.1 }
            return a.2.lowercased() < b.2.lowercased()
        }
        return scored.prefix(limit).map { $0.2 }
    }
}
