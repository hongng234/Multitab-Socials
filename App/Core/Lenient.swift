import Foundation

/// Đọc JSON "dễ tính": dữ liệu từ bản Windows / file sao lưu có thể thiếu trường hoặc khác kiểu
/// (số ghi thành chuỗi...). Thiếu hoặc sai kiểu thì dùng giá trị mặc định, không báo lỗi cả file.
extension KeyedDecodingContainer {
    func str(_ key: Key, _ fallback: String = "") -> String {
        if let v = try? decode(String.self, forKey: key) { return v }
        if let v = try? decode(Int64.self, forKey: key) { return String(v) }
        if let v = try? decode(Double.self, forKey: key) {
            return v == v.rounded() && abs(v) < 1e18 ? String(Int64(v)) : String(v)
        }
        if let v = try? decode(Bool.self, forKey: key) { return v ? "true" : "false" }
        return fallback
    }

    func optStr(_ key: Key) -> String? {
        guard contains(key), (try? decodeNil(forKey: key)) == false else { return nil }
        let s = str(key)
        return s.isEmpty ? nil : s
    }

    func num(_ key: Key, _ fallback: Double = 0) -> Double {
        if let v = try? decode(Double.self, forKey: key), v.isFinite { return v }
        if let s = try? decode(String.self, forKey: key), let v = Double(s), v.isFinite { return v }
        if let b = try? decode(Bool.self, forKey: key) { return b ? 1 : 0 }
        return fallback
    }

    func optNum(_ key: Key) -> Double? {
        guard contains(key), (try? decodeNil(forKey: key)) == false else { return nil }
        if let v = try? decode(Double.self, forKey: key), v.isFinite { return v }
        if let s = try? decode(String.self, forKey: key), let v = Double(s), v.isFinite { return v }
        return nil
    }

    func int(_ key: Key, _ fallback: Int = 0) -> Int {
        let v = num(key, Double(fallback))
        return v.isFinite && abs(v) < 1e15 ? Int(v) : fallback
    }

    func bool(_ key: Key, _ fallback: Bool = false) -> Bool {
        if let v = try? decode(Bool.self, forKey: key) { return v }
        if let v = try? decode(Double.self, forKey: key) { return v != 0 }
        if let s = try? decode(String.self, forKey: key) { return s == "true" || s == "1" }
        return fallback
    }

    /// Mảng mà phần tử hỏng thì bỏ qua (không làm hỏng cả mảng)
    func list<T: Decodable>(_ key: Key, _ type: T.Type) -> [T] {
        (try? decode(LossyArray<T>.self, forKey: key))?.items ?? []
    }

    func strDict(_ key: Key) -> [String: String] {
        guard let raw = try? decode([String: LossyString].self, forKey: key) else { return [:] }
        var out: [String: String] = [:]
        for (k, v) in raw { if let s = v.value { out[k] = s } }
        return out
    }
}

struct LossyArray<T: Decodable>: Decodable {
    var items: [T]
    init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        var out: [T] = []
        while !c.isAtEnd {
            if let v = try? c.decode(T.self) {
                out.append(v)
            } else {
                _ = try? c.decode(SkipValue.self)
            }
        }
        items = out
    }
}

/// Đọc qua một phần tử bất kỳ (để bỏ qua)
struct SkipValue: Decodable {
    init(from decoder: Decoder) throws {}
}

struct LossyString: Decodable {
    var value: String?
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let s = try? c.decode(String.self) { value = s } else { value = nil }
    }
}

func clamp<T: Comparable>(_ v: T, _ lo: T, _ hi: T) -> T { max(lo, min(hi, v)) }

/// Mã ngẫu nhiên kiểu bản Windows: 8 ký tự + 4 ký tự theo thời gian
func makeUid() -> String {
    let abc = Array("abcdefghijklmnopqrstuvwxyz0123456789")
    let rand = String((0..<8).map { _ in abc.randomElement()! })
    let t = String(Int64(Date().timeIntervalSince1970 * 1000), radix: 36)
    return rand + String(t.suffix(4))
}

func nowMs() -> Double { Date().timeIntervalSince1970 * 1000 }

extension String {
    /// Bỏ khoảng trắng hai đầu
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }

    func matches(_ pattern: String, options: NSRegularExpression.Options = []) -> Bool {
        guard let re = try? NSRegularExpression(pattern: pattern, options: options) else { return false }
        return re.firstMatch(in: self, range: NSRange(startIndex..., in: self)) != nil
    }

    /// Các nhóm bắt được của lần khớp đầu tiên (phần tử 0 = cả chuỗi khớp). Nhóm không khớp = ""
    func firstMatch(_ pattern: String, options: NSRegularExpression.Options = []) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: options),
              let m = re.firstMatch(in: self, range: NSRange(startIndex..., in: self)) else { return nil }
        return (0..<m.numberOfRanges).map { i in
            let r = m.range(at: i)
            guard r.location != NSNotFound, let rr = Range(r, in: self) else { return "" }
            return String(self[rr])
        }
    }

    func replacing(_ pattern: String, with template: String, options: NSRegularExpression.Options = []) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern, options: options) else { return self }
        return re.stringByReplacingMatches(in: self, range: NSRange(startIndex..., in: self), withTemplate: template)
    }
}

/// Giống encodeURIComponent của JavaScript
func encodeURIComponent(_ s: String) -> String {
    var allowed = CharacterSet.alphanumerics.intersection(CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"))
    allowed.insert(charactersIn: "-_.!~*'()")
    return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
}

func decodeURIComponent(_ s: String) -> String {
    s.removingPercentEncoding ?? s
}
