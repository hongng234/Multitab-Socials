import SwiftUI
import UIKit

/// Lưới kết quả nhỏ (3 cột), bấm để xem lớn
struct MediaResultsGrid: View {
    let items: [MediaItem]
    @State private var lightbox: LightboxRoute?

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 3), spacing: 4) {
            ForEach(Array(items.enumerated()), id: \.element.id) { i, it in
                MediaCell(item: it, selecting: false, selected: false)
                    .onTapGesture { lightbox = LightboxRoute(items: items, index: i) }
            }
        }
        .padding(4)
        .fullScreenCover(item: $lightbox) { r in
            LightboxView(items: r.items, index: r.index)
        }
    }
}

/// Ảnh khuôn mặt cắt từ ảnh gốc (tròn)
struct FaceThumb: View {
    let item: MediaItem
    let box: CGRect
    var size: CGFloat = 64
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var store: AppStore
    @State private var img: UIImage?

    var body: some View {
        ZStack {
            Circle().fill(Color.gray.opacity(0.2))
            if let img {
                Image(uiImage: img).resizable().scaledToFill()
            } else {
                Image(systemName: "person.fill").foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .task(id: item.id) {
            guard let url = item.media.gridImage else { return }
            let cookies = await model.accounts.cookies(for: store.accountId(forTab: item.tabId))
            let full = await ImageLoader.shared.load(url, platform: PlatformID(rawValue: item.post.platform), cookies: cookies, maxPixel: 800)
            if let full { img = FaceCrop.crop(full, box: box) }
        }
    }
}

enum FaceCrop {
    /// Cắt quanh khung mặt (nới rộng 40%), vuông
    static func crop(_ image: UIImage, box: CGRect) -> UIImage? {
        guard let cg = image.cgImage else { return nil }
        let w = CGFloat(cg.width), h = CGFloat(cg.height)
        let side = max(box.width * w, box.height * h) * 1.4
        let cx = box.midX * w, cy = box.midY * h
        let r = CGRect(x: cx - side / 2, y: cy - side / 2, width: side, height: side)
            .intersection(CGRect(x: 0, y: 0, width: w, height: h)).integral
        guard !r.isNull, r.width > 4, let c = cg.cropping(to: r) else { return nil }
        return UIImage(cgImage: c)
    }
}

/// Phần "còn N ảnh chưa phân tích" + nút phân tích + tiến độ (dùng trong sheet vì banner chung bị sheet che)
struct AnalyzeBar: View {
    let pool: [MediaItem]
    let onDone: () -> Void
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var jobs: JobCenter

    var body: some View {
        let left = pool.filter { $0.media.type != .video && !VisionIndex.shared.has($0.id, full: true) }.count
        VStack(alignment: .leading, spacing: 6) {
            if let t = jobs.title {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(t + (jobs.detail.isEmpty ? "" : " · " + jobs.detail)).font(.caption)
                    Spacer()
                    Button(tr("stop")) { jobs.cancel() }.font(.caption.bold())
                }
                if let p = jobs.progress { ProgressView(value: p) }
            } else if left > 0 {
                Text(tr("facesNotAnalyzed", ["n": left])).font(.caption).foregroundStyle(.secondary)
                Button {
                    let items = pool
                    Task {
                        await ImageScanner.scan(items, model: model)
                        onDone()
                    }
                } label: { Label(tr("facesAnalyzeNow"), systemImage: "wand.and.stars") }
                .font(.footnote.bold())
            }
        }
        .padding(.horizontal, 12)
    }
}

// MARK: - Tìm người này

struct FaceSearchSheet: View {
    let item: MediaItem
    let pool: [MediaItem]
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    struct Found: Identifiable {
        let id: Int
        let crop: UIImage?
        let emb: [Int8]?
    }

    @State private var loading = true
    @State private var faces: [Found] = []
    @State private var selected = 0
    @State private var results: [MediaItem] = []

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    content
                }
                .padding(.vertical, 8)
            }
            .navigationTitle(tr("findPerson"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("done")) { dismiss() }
                }
            }
        }
        .task { await load() }
    }

    @ViewBuilder
    private var content: some View {
        if loading {
            ProgressView(tr("facesLooking")).frame(maxWidth: .infinity).padding(40)
        } else if !FaceEngine.shared.available {
            Text(tr("faceModelMissing")).foregroundStyle(.secondary).padding(30)
        } else if faces.isEmpty {
            Text(tr("noFaceFound")).foregroundStyle(.secondary).padding(30)
        } else {
            if faces.count > 1 {
                Text(tr("pickFace")).font(.caption).foregroundStyle(.secondary).padding(.horizontal, 12)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(faces) { f in
                            Button {
                                selected = f.id
                                search()
                            } label: {
                                faceImage(f.crop)
                                    .frame(width: 60, height: 60)
                                    .clipShape(Circle())
                                    .overlay(Circle().stroke(f.id == selected ? Color.accentColor : .clear, lineWidth: 3))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 12)
                }
            }
            AnalyzeBar(pool: pool) { search() }
            if results.isEmpty {
                Text(tr("personNone")).foregroundStyle(.secondary).padding(.horizontal, 12).padding(.top, 20)
            } else {
                Text(tr("personFound", ["n": results.count])).font(.footnote.bold()).padding(.horizontal, 12)
                MediaResultsGrid(items: results)
            }
            Text(tr("faceNote")).font(.caption).foregroundStyle(.secondary).padding(12)
        }
    }

    @ViewBuilder
    private func faceImage(_ img: UIImage?) -> some View {
        if let img {
            Image(uiImage: img).resizable().scaledToFill()
        } else {
            Image(systemName: "person.crop.circle").resizable().foregroundStyle(.secondary)
        }
    }

    private func load() async {
        defer { loading = false }
        guard let url = item.media.gridImage else { return }
        let cookies = await model.accounts.cookies(for: store.accountId(forTab: item.tabId))
        guard let img = await ImageLoader.shared.load(url, platform: PlatformID(rawValue: item.post.platform), cookies: cookies,
                                                      maxPixel: 1200, priority: true) else { return }
        let found: [Found] = await Task.detached(priority: .userInitiated) { () -> [Found] in
            guard let cg = img.cgImage else { return [] }
            // Mặt lớn nhất trước
            let list = FaceEngine.shared.detect(cg).sorted { $0.box.width * $0.box.height > $1.box.width * $1.box.height }
            var out: [Found] = []
            for (i, f) in list.prefix(8).enumerated() {
                var emb: [Int8]?
                if let px = FaceEngine.aligned(cg, face: f), let e = FaceEngine.shared.embedding(rgba: px) { emb = FaceMath.quantize(e) }
                out.append(Found(id: i, crop: FaceCrop.crop(img, box: f.box), emb: emb))
            }
            return out
        }.value
        faces = found
        selected = 0
        search()
    }

    private func search() {
        guard selected < faces.count, let q = faces[selected].emb else {
            results = []
            return
        }
        var byId: [String: MediaItem] = [:]
        var ids: [String] = []
        for it in pool where it.id != item.id && byId[it.id] == nil {
            byId[it.id] = it
            ids.append(it.id)
        }
        let sub = FaceIndex.shared.subset(ids)
        let hits = FaceMath.search(q, in: sub.faces)
        results = hits.compactMap { byId[$0.id] }
    }
}

// MARK: - 👤 Người trong lưới (gom ảnh theo từng người)

struct PeopleSheet: View {
    let pool: [MediaItem]
    @Environment(\.dismiss) private var dismiss
    @State private var people: [FaceMath.Person]?
    @State private var byId: [String: MediaItem] = [:]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    AnalyzeBar(pool: pool) { compute() }
                    if !FaceEngine.shared.available {
                        Text(tr("faceModelMissing")).foregroundStyle(.secondary).padding(30)
                    } else if let people {
                        if people.isEmpty {
                            Text(tr("peopleNone")).foregroundStyle(.secondary).padding(30)
                        } else {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 12)], spacing: 14) {
                                ForEach(people) { p in
                                    NavigationLink {
                                        ScrollView { MediaResultsGrid(items: p.mediaIds.compactMap { byId[$0] }) }
                                            .navigationTitle(tr("personPhotos", ["n": p.mediaIds.count]))
                                            .navigationBarTitleDisplayMode(.inline)
                                    } label: {
                                        VStack(spacing: 4) {
                                            if let cover = byId[p.coverId] {
                                                FaceThumb(item: cover, box: p.coverBox, size: 72)
                                            }
                                            Text("\(p.mediaIds.count)").font(.caption.bold())
                                        }
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 12)
                        }
                        Text(tr("peopleNote")).font(.caption).foregroundStyle(.secondary).padding(12)
                    } else {
                        ProgressView().frame(maxWidth: .infinity).padding(40)
                    }
                }
                .padding(.vertical, 8)
            }
            .navigationTitle(tr("peopleTitle"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("done")) { dismiss() }
                }
            }
        }
        .onAppear { compute() }
    }

    private func compute() {
        var m: [String: MediaItem] = [:]
        var ids: [String] = []
        for it in pool where m[it.id] == nil {
            m[it.id] = it
            ids.append(it.id)
        }
        byId = m
        let sub = FaceIndex.shared.subset(ids)
        Task {
            let r = await Task.detached(priority: .userInitiated) { FaceMath.cluster(sub.faces, order: sub.order) }.value
            people = r
        }
    }
}
