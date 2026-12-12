import Foundation
import Photos
import AVFoundation

/// Lưu file đã tải vào app Ảnh (Photos) và/hoặc app Tệp (Files → Trên iPhone → Multitab)
enum Saver {
    enum SaveError: LocalizedError {
        case photosDenied
        case photosFailed(String)

        var errorDescription: String? {
            switch self {
            case .photosDenied: return L10n.t("errPhotosDenied")
            case .photosFailed(let s): return s
            }
        }
    }

    /// Đường dẫn chưa có file: "tên.jpg", "tên (2).jpg"...
    static func uniqueURL(dir: URL, base: String, ext: String) -> URL {
        var url = dir.appendingPathComponent("\(base).\(ext)")
        var i = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = dir.appendingPathComponent("\(base) (\(i)).\(ext)")
            i += 1
        }
        return url
    }

    /// Chép file tạm vào Tài liệu/<thư mục>/<tên>. Trả về đường dẫn tương đối.
    static func saveToFiles(temp: URL, folders: [String], base: String, ext: String) throws -> String {
        var dir = Downloader.documentsDir
        for f in folders { dir.appendPathComponent(f, isDirectory: true) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = uniqueURL(dir: dir, base: base, ext: ext)
        try FileManager.default.copyItem(at: temp, to: dest)
        let root = Downloader.documentsDir.standardizedFileURL.path
        var rel = dest.standardizedFileURL.path
        if rel.hasPrefix(root) { rel = String(rel.dropFirst(root.count)) }
        if rel.hasPrefix("/") { rel.removeFirst() }
        return rel
    }

    /// Ảnh / video mà app Ảnh nhận
    static let imageExts: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "gif", "webp", "tif", "tiff", "bmp"]
    static let videoExts: Set<String> = ["mp4", "mov", "m4v"]

    /// App Ảnh nhận file này không (xét theo đuôi: GIF của Tumblr là ảnh, GIF của X là mp4)
    static func photosAccepts(ext: String, type: MediaType) -> Bool {
        let e = ext.lowercased()
        return imageExts.contains(e) || videoExts.contains(e)
    }

    static func requestPhotos(albums: Bool) async -> Bool {
        let level: PHAccessLevel = albums ? .readWrite : .addOnly
        let cur = PHPhotoLibrary.authorizationStatus(for: level)
        if cur == .authorized || cur == .limited { return true }
        if cur == .denied || cur == .restricted {
            // Không cho tạo album → thử quyền "chỉ thêm ảnh"
            if albums { return await requestPhotos(albums: false) }
            return false
        }
        let st = await PHPhotoLibrary.requestAuthorization(for: level)
        if st == .authorized || st == .limited { return true }
        if albums { return await requestPhotos(albums: false) }
        return false
    }

    /// Lưu vào Ảnh, có thể kèm album theo user. Trả về mã ảnh (localIdentifier).
    static func saveToPhotos(temp: URL, type: MediaType, fileName: String, album: String?) async throws -> String {
        let wantAlbum = album != nil
        guard await requestPhotos(albums: wantAlbum) else { throw SaveError.photosDenied }
        let canAlbum = wantAlbum && PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized
        var collection: PHAssetCollection?
        if canAlbum, let album { collection = try? await albumNamed(album) }
        let targetAlbum = collection
        let localId = Box("")
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let req = PHAssetCreationRequest.forAsset()
                let opts = PHAssetResourceCreationOptions()
                opts.originalFilename = fileName
                opts.shouldMoveFile = false
                let isImage = Saver.imageExts.contains(temp.pathExtension.lowercased())
                req.addResource(with: isImage ? .photo : .video, fileURL: temp, options: opts)
                localId.value = req.placeholderForCreatedAsset?.localIdentifier ?? ""
                if let targetAlbum, let ph = req.placeholderForCreatedAsset, let change = PHAssetCollectionChangeRequest(for: targetAlbum) {
                    change.addAssets([ph] as NSArray)
                }
            }
        } catch {
            throw SaveError.photosFailed(error.localizedDescription)
        }
        return localId.value
    }

    private static var albumCache: [String: String] = [:]

    @MainActor
    private static func cachedAlbumId(_ name: String) -> String? { albumCache[name] }
    @MainActor
    private static func setCachedAlbumId(_ name: String, _ id: String) { albumCache[name] = id }

    /// Tìm hoặc tạo album
    static func albumNamed(_ name: String) async throws -> PHAssetCollection? {
        if let id = await cachedAlbumId(name), let c = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [id], options: nil).firstObject {
            return c
        }
        let opts = PHFetchOptions()
        opts.predicate = NSPredicate(format: "title = %@", name)
        if let c = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: opts).firstObject {
            await setCachedAlbumId(name, c.localIdentifier)
            return c
        }
        let newId = Box("")
        try await PHPhotoLibrary.shared().performChanges {
            newId.value = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: name).placeholderForCreatedAssetCollection.localIdentifier
        }
        await setCachedAlbumId(name, newId.value)
        return PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [newId.value], options: nil).firstObject
    }
}

/// Ghép hình + tiếng DASH (Facebook) thành một MP4, không nén lại (thay cho main/mp4mux.js)
enum DashMux {
    static func mux(video: URL, audio: URL, out: URL) async throws {
        let comp = AVMutableComposition()
        let va = AVURLAsset(url: video)
        let aa = AVURLAsset(url: audio)
        let vTracks = try await va.loadTracks(withMediaType: .video)
        let aTracks = try await aa.loadTracks(withMediaType: .audio)
        guard let vt = vTracks.first else { throw NetError.other("no video track") }
        let vDur = try await va.load(.duration)
        guard let cv = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw NetError.other("mux") }
        try cv.insertTimeRange(CMTimeRange(start: .zero, duration: vDur), of: vt, at: .zero)
        cv.preferredTransform = try await vt.load(.preferredTransform)
        if let at = aTracks.first {
            let aDur = try await aa.load(.duration)
            let d = CMTimeMinimum(vDur, aDur)
            if let ca = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                try ca.insertTimeRange(CMTimeRange(start: .zero, duration: d), of: at, at: .zero)
            }
        }
        try? FileManager.default.removeItem(at: out)
        guard let ex = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetPassthrough) else { throw NetError.other("export") }
        ex.outputURL = out
        ex.outputFileType = .mp4
        ex.shouldOptimizeForNetworkUse = true
        await ex.export()
        if ex.status != .completed { throw NetError.other(ex.error?.localizedDescription ?? "export failed") }
    }
}

/// Hộp giữ giá trị để đổi bên trong closure chạy ở luồng khác
final class Box<T>: @unchecked Sendable {
    var value: T
    init(_ v: T) { value = v }
}
