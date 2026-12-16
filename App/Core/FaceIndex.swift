import CoreML
import Foundation
import UIKit
import Vision

/// Một khuôn mặt đã nhận diện: khung (tỉ lệ 0–1, gốc trên trái) + "dấu vân mặt" 128 số (đã chuẩn hóa, lưu Int8)
struct FaceEntry: Hashable {
    var box: CGRect
    var emb: [Int8]
}

/// Nhận diện khuôn mặt trên máy: Vision tìm mặt + 5 điểm mốc, căn thẳng mặt về 112×112,
/// mô hình SFace (OpenCV Zoo, Apache-2.0) tính dấu vân mặt. Hai mặt cùng người thì vân gần nhau.
final class FaceEngine: @unchecked Sendable {
    static let shared = FaceEngine()

    /// Vị trí chuẩn 5 điểm mốc trên ảnh 112×112 (mắt trái, mắt phải, mũi, khóe miệng trái, phải — theo ảnh)
    static let template: [CGPoint] = [
        CGPoint(x: 38.2946, y: 51.6963), CGPoint(x: 73.5318, y: 51.5014), CGPoint(x: 56.0252, y: 71.7366),
        CGPoint(x: 41.5493, y: 92.3655), CGPoint(x: 70.7299, y: 92.2041),
    ]
    static let side = 112

    private let lock = NSLock()
    private var loaded = false
    private var model: MLModel?

    var available: Bool { loadModel() != nil }

    private func loadModel() -> MLModel? {
        lock.lock()
        defer { lock.unlock() }
        if loaded { return model }
        loaded = true
        guard let url = Bundle.main.url(forResource: "SFaceModel", withExtension: "mlmodelc") else {
            Log.add("face", "face model missing from app bundle")
            return nil
        }
        let cfg = MLModelConfiguration()
        cfg.computeUnits = .all
        do {
            model = try MLModel(contentsOf: url, configuration: cfg)
        } catch {
            Log.add("face", "face model failed to load", error: error)
        }
        return model
    }

    struct Detected {
        /// Khung mặt, tỉ lệ 0–1, gốc trên trái
        var box: CGRect
        /// 5 điểm mốc theo điểm ảnh, gốc trên trái (nil nếu Vision không đưa)
        var points: [CGPoint]?
    }

    /// Tìm mặt + điểm mốc. Mặt quá nhỏ (< 28 điểm ảnh) bỏ qua.
    func detect(_ cg: CGImage) -> [Detected] {
        let req = VNDetectFaceLandmarksRequest()
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        do {
            try handler.perform([req])
        } catch {
            return []
        }
        let w = CGFloat(cg.width)
        let h = CGFloat(cg.height)
        var out: [Detected] = []
        for f in req.results ?? [] {
            let bb = f.boundingBox
            let box = CGRect(x: bb.minX, y: 1 - bb.maxY, width: bb.width, height: bb.height)
            if box.width * w < 28 || box.height * h < 28 { continue }
            out.append(Detected(box: box, points: FaceEngine.fivePoints(f, width: w, height: h)))
        }
        return out
    }

    private static func fivePoints(_ f: VNFaceObservation, width w: CGFloat, height h: CGFloat) -> [CGPoint]? {
        guard let lm = f.landmarks else { return nil }
        let size = CGSize(width: w, height: h)
        func pts(_ r: VNFaceLandmarkRegion2D?) -> [CGPoint] {
            guard let r, r.pointCount > 0 else { return [] }
            // Vision: gốc dưới trái → đổi sang gốc trên trái
            return r.pointsInImage(imageSize: size).map { CGPoint(x: $0.x, y: h - $0.y) }
        }
        func center(_ p: [CGPoint]) -> CGPoint? {
            guard !p.isEmpty else { return nil }
            var x: CGFloat = 0
            var y: CGFloat = 0
            for q in p {
                x += q.x
                y += q.y
            }
            return CGPoint(x: x / CGFloat(p.count), y: y / CGFloat(p.count))
        }
        let e1 = center(pts(lm.leftPupil)) ?? center(pts(lm.leftEye))
        let e2 = center(pts(lm.rightPupil)) ?? center(pts(lm.rightEye))
        let lips = pts(lm.outerLips)
        // Đỉnh mũi: điểm thấp nhất của sống mũi
        let crest = pts(lm.noseCrest)
        let nose = crest.max { $0.y < $1.y } ?? center(pts(lm.nose))
        guard let e1, let e2, let nose, lips.count >= 2,
              let m1 = lips.min(by: { $0.x < $1.x }), let m2 = lips.max(by: { $0.x < $1.x }) else { return nil }
        let eyes = e1.x <= e2.x ? [e1, e2] : [e2, e1]
        return [eyes[0], eyes[1], nose, m1, m2]
    }

    /// Phép đồng dạng (xoay + co giãn + dời) khớp nhất các điểm src vào dst (bình phương tối thiểu)
    static func similarity(from src: [CGPoint], to dst: [CGPoint]) -> CGAffineTransform? {
        guard src.count == dst.count, src.count >= 2 else { return nil }
        let n = CGFloat(src.count)
        var msx: CGFloat = 0, msy: CGFloat = 0, mdx: CGFloat = 0, mdy: CGFloat = 0
        for i in 0..<src.count {
            msx += src[i].x
            msy += src[i].y
            mdx += dst[i].x
            mdy += dst[i].y
        }
        msx /= n
        msy /= n
        mdx /= n
        mdy /= n
        var num1: CGFloat = 0, num2: CGFloat = 0, den: CGFloat = 0
        for i in 0..<src.count {
            let xs = src[i].x - msx, ys = src[i].y - msy
            let xd = dst[i].x - mdx, yd = dst[i].y - mdy
            num1 += xs * xd + ys * yd
            num2 += xs * yd - ys * xd
            den += xs * xs + ys * ys
        }
        guard den > 1e-6 else { return nil }
        let a = num1 / den
        let b = num2 / den
        let tx = mdx - (a * msx - b * msy)
        let ty = mdy - (b * msx + a * msy)
        // x' = a·x − b·y + tx ; y' = b·x + a·y + ty
        return CGAffineTransform(a: a, b: b, c: -b, d: a, tx: tx, ty: ty)
    }

    /// Cắt + căn thẳng mặt thành ảnh RGBA 112×112 (hàng 0 là hàng trên cùng)
    static func aligned(_ cg: CGImage, face: Detected) -> [UInt8]? {
        let s = side
        let t: CGAffineTransform
        if let p = face.points, let m = similarity(from: p, to: template) {
            t = m
        } else {
            // Không có điểm mốc: lấy khung mặt nới rộng, co về 112×112
            let w = CGFloat(cg.width), h = CGFloat(cg.height)
            let r = CGRect(x: face.box.minX * w, y: face.box.minY * h, width: face.box.width * w, height: face.box.height * h)
                .insetBy(dx: -face.box.width * w * 0.1, dy: -face.box.height * h * 0.1)
            let k = CGFloat(s) / max(r.width, r.height)
            t = CGAffineTransform(a: k, b: 0, c: 0, d: k, tx: -r.minX * k, ty: -r.minY * k)
        }
        var px = [UInt8](repeating: 0, count: s * s * 4)
        let ok: Bool = px.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: s, height: s, bitsPerComponent: 8, bytesPerRow: s * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .high
            ctx.setFillColor(UIColor.black.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: s, height: s))
            // Đổi sang trục y hướng xuống (giống tọa độ ảnh)
            ctx.translateBy(x: 0, y: CGFloat(s))
            ctx.scaleBy(x: 1, y: -1)
            ctx.concatenate(t)
            // Vẽ ảnh trong hệ y hướng xuống
            ctx.translateBy(x: 0, y: CGFloat(cg.height))
            ctx.scaleBy(x: 1, y: -1)
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
            return true
        }
        return ok ? px : nil
    }

    /// Dấu vân mặt (128 số, đã chuẩn hóa độ dài 1)
    func embedding(rgba px: [UInt8]) -> [Float]? {
        guard let model = loadModel() else { return nil }
        let s = FaceEngine.side
        guard let arr = try? MLMultiArray(shape: [1, 3, NSNumber(value: s), NSNumber(value: s)], dataType: .float32) else { return nil }
        let plane = s * s
        let p = arr.dataPointer.bindMemory(to: Float32.self, capacity: 3 * plane)
        for i in 0..<plane {
            p[i] = Float32(px[i * 4])
            p[plane + i] = Float32(px[i * 4 + 1])
            p[2 * plane + i] = Float32(px[i * 4 + 2])
        }
        let input: MLFeatureProvider
        do {
            input = try MLDictionaryFeatureProvider(dictionary: ["data": MLFeatureValue(multiArray: arr)])
        } catch {
            return nil
        }
        lock.lock()
        let result = try? model.prediction(from: input)
        lock.unlock()
        guard let outArr = result?.featureValue(for: "fc1")?.multiArrayValue, outArr.count >= 128 else { return nil }
        var v = [Float](repeating: 0, count: 128)
        for i in 0..<128 { v[i] = outArr[i].floatValue }
        return FaceMath.normalize(v)
    }

    /// Tìm mọi mặt trong ảnh và tính vân của từng mặt
    func analyze(_ cg: CGImage) -> (count: Int, faces: [FaceEntry]) {
        let found = detect(cg)
        var out: [FaceEntry] = []
        for f in found.prefix(8) {
            guard let px = FaceEngine.aligned(cg, face: f), let e = embedding(rgba: px) else { continue }
            out.append(FaceEntry(box: f.box, emb: FaceMath.quantize(e)))
        }
        return (found.count, out)
    }
}

// MARK: - Phép tính trên dấu vân mặt (thuần, có test)

enum FaceMath {
    /// Ngưỡng "cùng một người" (cosine). OpenCV dùng 0.363 cho SFace; nâng nhẹ vì ảnh nhỏ / nén.
    static let sameThreshold: Float = 0.40
    /// Ngưỡng gom nhóm người (chặt hơn để ít gộp nhầm)
    static let clusterThreshold: Float = 0.45

    static func normalize(_ v: [Float]) -> [Float] {
        var n: Float = 0
        for x in v { n += x * x }
        n = n.squareRoot()
        guard n > 1e-6 else { return v }
        return v.map { $0 / n }
    }

    static func quantize(_ v: [Float]) -> [Int8] {
        v.map { Int8(clamping: Int(($0 * 127).rounded())) }
    }

    static func dequantize(_ v: [Int8]) -> [Float] {
        normalize(v.map { Float($0) / 127 })
    }

    /// Cosine giữa hai vân Int8 (≈ tích vô hướng / 127²)
    static func cosine(_ a: [Int8], _ b: [Int8]) -> Float {
        let n = min(a.count, b.count)
        var dot: Int32 = 0
        var na: Int32 = 0
        var nb: Int32 = 0
        for i in 0..<n {
            let x = Int32(a[i]), y = Int32(b[i])
            dot += x * y
            na += x * x
            nb += y * y
        }
        guard na > 0, nb > 0 else { return 0 }
        return Float(dot) / (Float(na).squareRoot() * Float(nb).squareRoot())
    }

    /// Ảnh có người này: điểm cao nhất của mỗi ảnh, chỉ giữ ảnh ≥ ngưỡng, giống nhất trước
    static func search(_ q: [Int8], in faces: [String: [FaceEntry]], threshold: Float = sameThreshold) -> [(id: String, score: Float)] {
        var out: [(id: String, score: Float)] = []
        for (id, list) in faces {
            var best: Float = -1
            for f in list {
                let c = cosine(q, f.emb)
                if c > best { best = c }
            }
            if best >= threshold { out.append((id, best)) }
        }
        out.sort { (a: (id: String, score: Float), b: (id: String, score: Float)) -> Bool in
            a.score == b.score ? a.id < b.id : a.score > b.score
        }
        return out
    }

    struct Person: Identifiable {
        var id: Int
        /// Ảnh (id media) có người này, kèm khung mặt rõ nhất để làm ảnh đại diện
        var mediaIds: [String]
        var coverId: String
        var coverBox: CGRect
    }

    /// Gom mặt thành từng người (gom tham lam theo tâm nhóm). Chỉ giữ người có ≥ minCount ảnh.
    static func cluster(_ faces: [String: [FaceEntry]], order: [String], threshold: Float = clusterThreshold, minCount: Int = 2) -> [Person] {
        struct Group {
            var sum: [Float]
            var center: [Float]
            var media: [String]
            var seen: Set<String>
            var coverId: String
            var coverBox: CGRect
            var coverArea: CGFloat
        }
        var groups: [Group] = []
        for id in order {
            guard let list = faces[id] else { continue }
            for f in list {
                let v = dequantize(f.emb)
                var bestI = -1
                var best: Float = threshold
                for (i, g) in groups.enumerated() {
                    var d: Float = 0
                    for k in 0..<min(v.count, g.center.count) { d += v[k] * g.center[k] }
                    if d >= best {
                        best = d
                        bestI = i
                    }
                }
                let area = f.box.width * f.box.height
                if bestI < 0 {
                    groups.append(Group(sum: v, center: v, media: [id], seen: [id], coverId: id, coverBox: f.box, coverArea: area))
                } else {
                    var g = groups[bestI]
                    for k in 0..<min(v.count, g.sum.count) { g.sum[k] += v[k] }
                    g.center = normalize(g.sum)
                    if !g.seen.contains(id) {
                        g.seen.insert(id)
                        g.media.append(id)
                    }
                    if area > g.coverArea {
                        g.coverArea = area
                        g.coverId = id
                        g.coverBox = f.box
                    }
                    groups[bestI] = g
                }
            }
        }
        var out: [Person] = []
        for g in groups where g.media.count >= minCount {
            out.append(Person(id: out.count, mediaIds: g.media, coverId: g.coverId, coverBox: g.coverBox))
        }
        out.sort { (a: Person, b: Person) -> Bool in a.mediaIds.count > b.mediaIds.count }
        return out
    }
}

// MARK: - Chỉ mục mặt (lưu ra file nhị phân, tối đa 60.000 mặt)

final class FaceIndex: @unchecked Sendable {
    static let shared = FaceIndex()
    static let maxFaces = 60_000

    private let lock = NSLock()
    private var map: [String: [FaceEntry]] = [:]
    private var order: [String] = []
    private var total = 0
    private var saveScheduled = false
    private let fileURL: URL

    init(fileURL: URL? = nil) {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        self.fileURL = fileURL ?? base.appendingPathComponent("faces.bin")
        load()
    }

    var faceCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return total
    }

    func get(_ id: String) -> [FaceEntry]? {
        lock.lock()
        defer { lock.unlock() }
        return map[id]
    }

    /// Mặt của những ảnh này (theo thứ tự đưa vào)
    func subset(_ ids: [String]) -> (faces: [String: [FaceEntry]], order: [String]) {
        lock.lock()
        defer { lock.unlock() }
        var m: [String: [FaceEntry]] = [:]
        var o: [String] = []
        for id in ids {
            if let f = map[id], !f.isEmpty, m[id] == nil {
                m[id] = f
                o.append(id)
            }
        }
        return (m, o)
    }

    func set(_ id: String, _ faces: [FaceEntry]) {
        lock.lock()
        if let old = map[id] {
            total -= old.count
        } else {
            order.append(id)
        }
        map[id] = faces
        total += faces.count
        // Quá nhiều: bỏ ảnh cũ nhất
        while total > FaceIndex.maxFaces, !order.isEmpty {
            let first = order.removeFirst()
            total -= map[first]?.count ?? 0
            map.removeValue(forKey: first)
        }
        let schedule = !saveScheduled
        saveScheduled = true
        lock.unlock()
        if schedule {
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 10) { [weak self] in self?.save() }
        }
    }

    func clear() {
        lock.lock()
        map = [:]
        order = []
        total = 0
        lock.unlock()
        try? FileManager.default.removeItem(at: fileURL)
    }

    // Định dạng: "MTF1" | số ảnh (UInt32) | mỗi ảnh: độ dài id (UInt16), id UTF-8, số mặt (UInt8),
    // mỗi mặt: khung 4×Float32, 128×Int8
    static func encode(_ map: [String: [FaceEntry]], order: [String]) -> Data {
        var d = Data("MTF1".utf8)
        func put<T: FixedWidthInteger>(_ v: T) {
            var x = v.littleEndian
            withUnsafeBytes(of: &x) { d.append(contentsOf: $0) }
        }
        func putF(_ v: CGFloat) { put(Float32(v).bitPattern) }
        let ids = order.filter { map[$0] != nil }
        put(UInt32(ids.count))
        for id in ids {
            let b = Array(id.utf8.prefix(Int(UInt16.max)))
            put(UInt16(b.count))
            d.append(contentsOf: b)
            let faces = Array((map[id] ?? []).prefix(255))
            put(UInt8(faces.count))
            for f in faces {
                putF(f.box.minX)
                putF(f.box.minY)
                putF(f.box.width)
                putF(f.box.height)
                var e = f.emb
                if e.count < 128 { e += [Int8](repeating: 0, count: 128 - e.count) }
                d.append(contentsOf: e.prefix(128).map { UInt8(bitPattern: $0) })
            }
        }
        return d
    }

    static func decode(_ d: Data) -> (map: [String: [FaceEntry]], order: [String])? {
        let bytes = [UInt8](d)
        guard bytes.count >= 8, bytes[0..<4].elementsEqual(Array("MTF1".utf8)) else { return nil }
        var pos = 4
        func get<T: FixedWidthInteger>(_: T.Type) -> T? {
            let n = MemoryLayout<T>.size
            guard pos + n <= bytes.count else { return nil }
            var v: T = 0
            for i in 0..<n { v |= T(bytes[pos + i]) << (8 * i) }
            pos += n
            return v
        }
        func getF() -> CGFloat? { get(UInt32.self).map { CGFloat(Float32(bitPattern: $0)) } }
        guard let count = get(UInt32.self) else { return nil }
        var map: [String: [FaceEntry]] = [:]
        var order: [String] = []
        for _ in 0..<count {
            guard let len = get(UInt16.self), pos + Int(len) <= bytes.count else { return nil }
            let id = String(decoding: bytes[pos..<(pos + Int(len))], as: UTF8.self)
            pos += Int(len)
            guard let n = get(UInt8.self) else { return nil }
            var faces: [FaceEntry] = []
            for _ in 0..<n {
                guard let x = getF(), let y = getF(), let w = getF(), let h = getF(), pos + 128 <= bytes.count else { return nil }
                let e = bytes[pos..<(pos + 128)].map { Int8(bitPattern: $0) }
                pos += 128
                faces.append(FaceEntry(box: CGRect(x: x, y: y, width: w, height: h), emb: e))
            }
            if map[id] == nil { order.append(id) }
            map[id] = faces
        }
        return (map, order)
    }

    private func load() {
        guard let d = try? Data(contentsOf: fileURL), let r = FaceIndex.decode(d) else { return }
        map = r.map
        order = r.order
        total = 0
        for (_, f) in map { total += f.count }
    }

    private func save() {
        lock.lock()
        let m = map
        let o = order
        saveScheduled = false
        lock.unlock()
        try? FaceIndex.encode(m, order: o).write(to: fileURL, options: .atomic)
    }
}
