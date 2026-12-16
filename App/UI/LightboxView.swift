import SwiftUI
import AVKit
import UIKit

/// Xem toàn màn hình: vuốt trái/phải để chuyển, chụm để phóng to ảnh, video tự phát
struct LightboxView: View {
    let items: [MediaItem]
    @State var index: Int

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var downloader: Downloader
    @State private var showInfo = true
    @State private var zoomed = false
    @State private var drag: CGSize = .zero
    @State private var flash: String?
    @State private var expandText = false

    private var item: MediaItem { items[min(max(index, 0), items.count - 1)] }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            page(item)
                .id(item.id)
                .offset(x: zoomed ? 0 : drag.width, y: zoomed ? 0 : max(0, drag.height))
                .gesture(swipe, including: zoomed ? .subviews : .all)
                .onTapGesture { withAnimation(.easeInOut(duration: 0.15)) { showInfo.toggle() } }
            if showInfo { overlayBars }
            if let flash {
                Text(flash).font(.callout).padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.ultraThinMaterial, in: Capsule())
                    .frame(maxHeight: .infinity, alignment: .center)
            }
        }
        .statusBarHidden(!showInfo)
        .preferredColorScheme(.dark)
    }

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 20)
            .onChanged { v in drag = v.translation }
            .onEnded { v in
                let w = v.translation.width
                let h = v.translation.height
                if h > 140 && abs(h) > abs(w) {
                    dismiss()
                    return
                }
                withAnimation(.easeOut(duration: 0.18)) {
                    if w < -80, index < items.count - 1 { index += 1 }
                    else if w > 80, index > 0 { index -= 1 }
                    drag = .zero
                }
                expandText = false
            }
    }

    @ViewBuilder
    private func page(_ it: MediaItem) -> some View {
        let acc = store.accountId(forTab: it.tabId)
        let platform = PlatformID(rawValue: it.post.platform)
        if it.media.type == .photo {
            ZoomableRemoteImage(url: it.media.bigImage, platform: platform, accountId: acc, zoomed: $zoomed)
        } else if it.media.isAnimatedImage {
            AnimatedRemoteImage(media: it.media, platform: platform, accountId: acc)
        } else {
            VideoPage(item: it, accountId: acc)
        }
    }

    private var overlayBars: some View {
        VStack {
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.title3.bold()).padding(10).background(.ultraThinMaterial, in: Circle())
                }
                Spacer()
                Text("\(index + 1) / \(items.count)").font(.footnote.monospacedDigit()).foregroundStyle(.white.opacity(0.8))
                Spacer()
                Menu {
                    Button {
                        let r = downloader.enqueue(items: [item])
                        show(tr("bulkResult", ["n": r.queued, "s": r.skipped]))
                    } label: { Label(tr("download"), systemImage: "arrow.down.circle") }
                    Button {
                        let acc = store.accountId(forTab: item.tabId)
                        let r = downloader.enqueue(post: item.post, accountId: acc)
                        show(tr("bulkResult", ["n": r.queued, "s": r.skipped]))
                    } label: { Label(tr("downloadPost", ["n": item.post.media.count]), systemImage: "square.stack") }
                    if !item.post.postUrl.isEmpty {
                        Button {
                            let acc = store.accountId(forTab: item.tabId)
                            _ = store.addTab(quick: item.post.postUrl, accountId: acc)
                            show(tr("openedInNewTab"))
                        } label: { Label(tr("openPostTab"), systemImage: "plus.square.on.square") }
                        ShareLink(item: item.post.postUrl) { Label(tr("share"), systemImage: "square.and.arrow.up") }
                        Button {
                            UIPasteboard.general.string = item.post.postUrl
                            show(tr("copied"))
                        } label: { Label(tr("copyLink"), systemImage: "doc.on.doc") }
                    }
                } label: {
                    Image(systemName: "ellipsis").font(.title3.bold()).padding(12).background(.ultraThinMaterial, in: Circle())
                }
                Button {
                    let r = downloader.enqueue(items: [item])
                    show(tr("bulkResult", ["n": r.queued, "s": r.skipped]))
                } label: {
                    Image(systemName: downloader.state(of: item.historyKey) == .done ? "checkmark.circle.fill" : "arrow.down.circle.fill")
                        .font(.title2)
                        .padding(6)
                        .background(.ultraThinMaterial, in: Circle())
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            Spacer()
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    PlatformBadge(platform: PlatformID(rawValue: item.post.platform))
                    Text("@" + item.post.user).font(.subheadline.bold())
                    if item.post.repost { Image(systemName: "arrow.2.squarepath").font(.caption) }
                    Spacer()
                    Text(formatDate(item.post.date)).font(.caption)
                }
                HStack {
                    Button { step(-1) } label: { Image(systemName: "chevron.left.circle.fill").font(.title) }
                        .disabled(index == 0)
                    Spacer()
                    Button { step(1) } label: { Image(systemName: "chevron.right.circle.fill").font(.title) }
                        .disabled(index >= items.count - 1)
                }
                .opacity(0.85)
                if item.post.media.count > 1 {
                    Text(tr("mediaOfPost", ["i": item.index + 1, "n": item.post.media.count])).font(.caption)
                }
                if !item.post.text.isEmpty {
                    Text(item.post.text)
                        .font(.footnote)
                        .lineLimit(expandText ? 12 : 2)
                        .onTapGesture { expandText.toggle() }
                }
            }
            .foregroundStyle(.white)
            .padding(12)
            .background(LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom))
        }
    }

    private func step(_ d: Int) {
        let n = index + d
        guard n >= 0, n < items.count else { return }
        index = n
        zoomed = false
        expandText = false
    }

    private func show(_ s: String) {
        withAnimation { flash = s }
        Task {
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            withAnimation { flash = nil }
        }
    }
}

/// Ảnh lớn có thể chụm để phóng to (UIScrollView)
struct ZoomableRemoteImage: View {
    let url: String?
    let platform: PlatformID?
    let accountId: String
    @Binding var zoomed: Bool
    @EnvironmentObject private var model: AppModel
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            if let image {
                ZoomView(image: image, zoomed: $zoomed)
            } else if failed {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(.white.opacity(0.6)).font(.largeTitle)
            } else {
                ProgressView().tint(.white)
            }
        }
        .task(id: url) {
            guard let url else {
                failed = true
                return
            }
            let cookies = await model.accounts.cookies(for: accountId)
            let img = await ImageLoader.shared.load(url, platform: platform, cookies: cookies, maxPixel: 4096, priority: true)
            image = img
            failed = img == nil
        }
    }
}

struct ZoomView: UIViewRepresentable {
    let image: UIImage
    @Binding var zoomed: Bool

    func makeCoordinator() -> Coordinator { Coordinator(zoomed: $zoomed) }

    func makeUIView(context: Context) -> UIScrollView {
        let sv = UIScrollView()
        sv.delegate = context.coordinator
        sv.minimumZoomScale = 1
        sv.maximumZoomScale = 6
        sv.showsVerticalScrollIndicator = false
        sv.showsHorizontalScrollIndicator = false
        sv.backgroundColor = .clear
        sv.contentInsetAdjustmentBehavior = .never
        let iv = UIImageView(image: image)
        iv.contentMode = .scaleAspectFit
        iv.frame = sv.bounds
        iv.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        sv.addSubview(iv)
        context.coordinator.imageView = iv
        let dbl = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.doubleTap(_:)))
        dbl.numberOfTapsRequired = 2
        sv.addGestureRecognizer(dbl)
        return sv
    }

    func updateUIView(_ sv: UIScrollView, context: Context) {
        if context.coordinator.imageView?.image !== image { context.coordinator.imageView?.image = image }
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        var imageView: UIImageView?
        var zoomed: Binding<Bool>
        init(zoomed: Binding<Bool>) { self.zoomed = zoomed }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            let z = scrollView.zoomScale > 1.01
            if zoomed.wrappedValue != z { zoomed.wrappedValue = z }
        }

        @objc func doubleTap(_ g: UITapGestureRecognizer) {
            guard let sv = g.view as? UIScrollView else { return }
            if sv.zoomScale > 1 {
                sv.setZoomScale(1, animated: true)
            } else {
                let p = g.location(in: imageView)
                let size = CGSize(width: sv.bounds.width / 2.5, height: sv.bounds.height / 2.5)
                sv.zoom(to: CGRect(x: p.x - size.width / 2, y: p.y - size.height / 2, width: size.width, height: size.height), animated: true)
            }
        }
    }
}

/// Video: phát bằng AVPlayer (kèm cookie + Referer). Video Telegram riêng tư không có link → hiện ảnh bìa.
struct VideoPage: View {
    let item: MediaItem
    let accountId: String
    @EnvironmentObject private var model: AppModel
    @State private var player: AVPlayer?
    @State private var noUrl = false

    var body: some View {
        ZStack {
            if let player {
                VideoPlayer(player: player)
                    .onAppear { player.play() }
                    .onDisappear { player.pause() }
            } else {
                RemoteImage(url: item.media.thumb, platform: PlatformID(rawValue: item.post.platform), accountId: accountId, maxPixel: 1200, contentMode: .fit)
                if noUrl {
                    Text(tr("videoNoPreview")).font(.footnote).padding(10)
                        .background(.ultraThinMaterial, in: Capsule())
                        .frame(maxHeight: .infinity, alignment: .bottom)
                        .padding(.bottom, 120)
                } else {
                    ProgressView().tint(.white)
                }
            }
        }
        .task(id: item.id) { await prepare() }
    }

    private func prepare() async {
        guard let s = await model.downloader.playableUrl(for: item.media, accountId: accountId), let url = URL(string: s) else {
            noUrl = true
            return
        }
        let cookies = await model.accounts.cookies(for: accountId)
        var headers: [String: String] = ["User-Agent": Net.safariMacUA]
        if let p = PlatformID(rawValue: item.post.platform) { headers["Referer"] = p.referer }
        let asset = AVURLAsset(url: url, options: [
            AVURLAssetHTTPCookiesKey: cookies.filter { Net.domainMatches(host: url.host ?? "", cookieDomain: $0.domain) },
            "AVURLAssetHTTPHeaderFieldsKey": headers,
        ])
        let p = AVPlayer(playerItem: AVPlayerItem(asset: asset))
        p.isMuted = false
        if item.media.type == .gif {
            p.actionAtItemEnd = .none
            NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: p.currentItem, queue: .main) { _ in
                p.seek(to: .zero)
                p.play()
            }
        }
        player = p
    }
}
