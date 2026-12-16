import Foundation
import UIKit

/// Màu chủ đạo của từng ảnh (để lọc theo màu). Tính từ ảnh nhỏ của ô lưới khi ô hiện lần đầu,
/// nên chỉ lọc được những ảnh đã từng hiện trong lưới. Lưu ra file để lần sau khỏi tính lại.
final class ColorIndex: @unchecked Sendable {
    static let shared = ColorIndex()

    private let lock = NSLock()
    private var map: [String: String] = [:]
    private var dirty = false
    private var saveScheduled = false
    private let fileURL: URL

    init(fileURL: URL? = nil) {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        self.fileURL = fileURL ?? base.appendingPathComponent("colors.json")
        if let d = try? Data(contentsOf: self.fileURL), let m = try? JSONDecoder().decode([String: String].self, from: d) {
            map = m
        }
    }

    func has(_ id: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return map[id] != nil
    }

    func snapshot() -> [String: String] {
        lock.lock()
        defer { lock.unlock() }
        return map
    }

    func clear() {
        lock.lock()
        map = [:]
        lock.unlock()
        try? FileManager.default.removeItem(at: fileURL)
    }

    /// Tính màu cho ảnh (gọi ở luồng nền)
    func record(_ id: String, image: UIImage) {
        guard !has(id), let cg = image.cgImage, let name = ColorIndex.classify(cg) else { return }
        lock.lock()
        map[id] = name
        if map.count > 300_000 { map.removeAll() }
        dirty = true
        let schedule = !saveScheduled
        saveScheduled = true
        lock.unlock()
        if schedule {
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 10) { [weak self] in self?.save() }
        }
    }

    private func save() {
        lock.lock()
        let m = map
        let d = dirty
        dirty = false
        saveScheduled = false
        lock.unlock()
        guard d, let data = try? JSONEncoder().encode(m) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    /// Thu ảnh về 16×16 rồi chọn màu chiếm nhiều nhất (theo sắc độ; ít bão hòa → trắng / xám / đen)
    static func classify(_ cg: CGImage) -> String? {
        let n = 16
        var px = [UInt8](repeating: 0, count: n * n * 4)
        let ok: Bool = px.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .low
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
            return true
        }
        guard ok else { return nil }
        var votes: [String: Double] = [:]
        for i in 0..<(n * n) {
            let r = Double(px[i * 4]) / 255
            let g = Double(px[i * 4 + 1]) / 255
            let b = Double(px[i * 4 + 2]) / 255
            let name = bucket(r: r, g: g, b: b)
            votes[name, default: 0] += 1
        }
        return votes.max { (a: (key: String, value: Double), b: (key: String, value: Double)) -> Bool in a.value < b.value }?.key
    }

    static func bucket(r: Double, g: Double, b: Double) -> String {
        let mx = max(r, g, b)
        let mn = min(r, g, b)
        let delta = mx - mn
        let sat = mx == 0 ? 0 : delta / mx
        if mx < 0.18 { return "black" }
        if sat < 0.18 {
            if mx > 0.85 { return "white" }
            return mx < 0.3 ? "black" : "gray"
        }
        var hue: Double
        if mx == r {
            hue = (g - b) / delta
        } else if mx == g {
            hue = 2 + (b - r) / delta
        } else {
            hue = 4 + (r - g) / delta
        }
        hue *= 60
        if hue < 0 { hue += 360 }
        switch hue {
        case ..<15: return "red"
        case ..<40: return "orange"
        case ..<70: return "yellow"
        case ..<165: return "green"
        case ..<255: return "blue"
        case ..<290: return "purple"
        case ..<340: return "pink"
        default: return "red"
        }
    }
}
