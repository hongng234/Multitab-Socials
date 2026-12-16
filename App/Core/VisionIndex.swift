import Foundation
import UIKit
import Vision

/// Kết quả phân tích một ảnh (chạy trên máy, không gửi đi đâu)
struct VisionInfo: Codable, Hashable {
    /// Số khuôn mặt
    var f: Int
    /// Có người (cả người, không chỉ mặt)
    var p: Bool
    /// dHash 64 bit (ảnh trùng / ảnh giống)
    var h: UInt64
    /// Đã dò mặt / người chưa (dHash luôn tính vì nhẹ; dò mặt chỉ khi cần)
    var v: Bool? = nil

    /// Đã tính dấu vân mặt (bản b12 trở đi)
    var fe: Bool? = nil

    var analyzed: Bool { v == true }
    var facesDone: Bool { fe == true }
}

/// Phân tích ảnh nhỏ của ô lưới bằng Vision có sẵn của iOS (không cần tải mô hình):
/// đếm mặt, dò người, tính dHash. Lưu ra file để lần sau khỏi tính lại.
final class VisionIndex: @unchecked Sendable {
    static let shared = VisionIndex()

    private let lock = NSLock()
    private var map: [String: VisionInfo] = [:]
    /// Bật khi đang lọc theo người (hoặc đang quét): ô lưới nào hiện cũng được dò mặt / người
    var fullScan = false
    private var pending = Set<String>()
    private var dirty = false
    private var saveScheduled = false
    private let fileURL: URL
    /// Tối đa 2 ảnh phân tích cùng lúc (Vision khá nặng)
    private let queue: OperationQueue = {
        let q = OperationQueue()
        q.maxConcurrentOperationCount = 2
        q.qualityOfService = .utility
        return q
    }()

    init(fileURL: URL? = nil) {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        self.fileURL = fileURL ?? base.appendingPathComponent("vision.json")
        if let d = try? Data(contentsOf: self.fileURL), let m = try? JSONDecoder().decode([String: VisionInfo].self, from: d) {
            map = m
        }
    }

    func has(_ id: String, full: Bool = false) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if pending.contains(id) { return true }
        guard let v = map[id] else { return false }
        return !full || v.facesDone
    }

    func get(_ id: String) -> VisionInfo? {
        lock.lock()
        defer { lock.unlock() }
        return map[id]
    }

    func snapshot() -> [String: VisionInfo] {
        lock.lock()
        defer { lock.unlock() }
        return map
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return map.count
    }

    func clear() {
        lock.lock()
        map = [:]
        lock.unlock()
        try? FileManager.default.removeItem(at: fileURL)
    }

    /// Xếp ảnh vào hàng phân tích (bỏ qua nếu đã có)
    func enqueue(_ id: String, image: UIImage) {
        guard let cg = image.cgImage else { return }
        let full = fullScan
        lock.lock()
        let have = map[id]
        if pending.contains(id) || pending.count > 400 || (have != nil && (!full || have!.facesDone)) {
            lock.unlock()
            return
        }
        pending.insert(id)
        lock.unlock()
        queue.addOperation { [weak self] in
            let info = VisionIndex.analyze(cg, full: full, id: id)
            self?.store(id, info)
        }
    }

    /// Phân tích ngay, đủ cả dò mặt (đã ở luồng nền)
    func analyzeNow(_ id: String, image: UIImage, full: Bool = true) -> VisionInfo? {
        if let v = get(id), !full || v.facesDone { return v }
        guard let cg = image.cgImage else { return nil }
        let info = VisionIndex.analyze(cg, full: full, id: id)
        store(id, info)
        return info
    }

    private func store(_ id: String, _ info: VisionInfo) {
        lock.lock()
        pending.remove(id)
        map[id] = info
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

    /// full: dò thêm người + mặt và tính dấu vân mặt (lưu vào FaceIndex theo id)
    static func analyze(_ cg: CGImage, full: Bool, id: String) -> VisionInfo {
        let h = dHash(cg) ?? 0
        guard full else { return VisionInfo(f: 0, p: false, h: h, v: false) }
        let humans = VNDetectHumanRectanglesRequest()
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        try? handler.perform([humans])
        let faces = FaceEngine.shared.analyze(cg)
        FaceIndex.shared.set(id, faces.faces)
        let f = faces.count
        let p = !(humans.results ?? []).isEmpty || f > 0
        return VisionInfo(f: f, p: p, h: h, v: true, fe: true)
    }

    /// dHash: thu về 9×8 ảnh xám, so từng điểm với điểm bên phải → 64 bit
    static func dHash(_ cg: CGImage) -> UInt64? {
        let w = 9
        let h = 8
        var px = [UInt8](repeating: 0, count: w * h)
        let ok: Bool = px.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        var v: UInt64 = 0
        var bit: UInt64 = 1
        for y in 0..<h {
            for x in 0..<(w - 1) {
                if px[y * w + x] > px[y * w + x + 1] { v |= bit }
                bit = bit &<< 1
            }
        }
        return v
    }

    static func distance(_ a: UInt64, _ b: UInt64) -> Int { (a ^ b).nonzeroBitCount }
}
