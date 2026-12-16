import SwiftUI
import UIKit

// MARK: - 🎨 Bộ màu gradient (12 bộ, giống gtheme.js của bản Windows về ý tưởng)

struct GradientTheme {
    let name: String
    let a: Color
    let b: Color

    var gradient: LinearGradient { LinearGradient(colors: [a, b], startPoint: .topLeading, endPoint: .bottomTrailing) }

    static let all: [GradientTheme] = [
        GradientTheme(name: "Ocean", a: Color(hex: "#0090ff"), b: Color(hex: "#12a594")),
        GradientTheme(name: "Sunset", a: Color(hex: "#f76b15"), b: Color(hex: "#d6409f")),
        GradientTheme(name: "Grape", a: Color(hex: "#8e4ec6"), b: Color(hex: "#3e63dd")),
        GradientTheme(name: "Forest", a: Color(hex: "#46a758"), b: Color(hex: "#12a594")),
        GradientTheme(name: "Peach", a: Color(hex: "#ff8a65"), b: Color(hex: "#ffc53d")),
        GradientTheme(name: "Berry", a: Color(hex: "#e5484d"), b: Color(hex: "#8e4ec6")),
        GradientTheme(name: "Mint", a: Color(hex: "#3dd68c"), b: Color(hex: "#0090ff")),
        GradientTheme(name: "Rose", a: Color(hex: "#d6409f"), b: Color(hex: "#ff8fa3")),
        GradientTheme(name: "Lemon", a: Color(hex: "#ffc53d"), b: Color(hex: "#46a758")),
        GradientTheme(name: "Night", a: Color(hex: "#3e63dd"), b: Color(hex: "#1c2024")),
        GradientTheme(name: "Coral", a: Color(hex: "#ff6369"), b: Color(hex: "#f76b15")),
        GradientTheme(name: "Steel", a: Color(hex: "#8d8d8d"), b: Color(hex: "#3e63dd")),
    ]

    /// 0 = mặc định của iOS
    static func pick(_ i: Int) -> GradientTheme? { i >= 1 && i <= all.count ? all[i - 1] : nil }
}

extension View {
    /// Thanh trên / dưới phủ gradient nhạt theo bộ màu đã chọn
    func themedBars(_ index: Int) -> some View {
        modifier(ThemedBars(theme: GradientTheme.pick(index)))
    }
}

private struct ThemedBars: ViewModifier {
    let theme: GradientTheme?

    func body(content: Content) -> some View {
        if let theme {
            content
                .toolbarBackground(theme.gradient.opacity(0.35), for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
        } else {
            content
        }
    }
}

// MARK: - Lắc máy để hoàn tác

extension Notification.Name {
    static let deviceDidShake = Notification.Name("multitab.deviceDidShake")
}

extension UIWindow {
    open override func motionEnded(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {
        if motion == .motionShake { NotificationCenter.default.post(name: .deviceDidShake, object: nil) }
        super.motionEnded(motion, with: event)
    }
}

// MARK: - 🔒 Màn che khi rời app

struct PrivacyCover: View {
    var body: some View {
        ZStack {
            Rectangle().fill(.ultraThickMaterial)
            VStack(spacing: 10) {
                Image(systemName: "lock.fill").font(.system(size: 40))
                Text("Multitab").font(.headline)
            }
            .foregroundStyle(.secondary)
        }
        .ignoresSafeArea()
    }
}

// MARK: - Banner việc đang chạy (lấy hết bài, kiểm tra bài đã xóa, phân tích ảnh)

struct JobBanner: View {
    @EnvironmentObject private var jobs: JobCenter

    var body: some View {
        VStack(spacing: 6) {
            if let t = jobs.title {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(t).font(.footnote.bold()).lineLimit(1)
                            if !jobs.detail.isEmpty { Text(jobs.detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
                        }
                        Spacer()
                        Button(tr("stop")) { jobs.cancel() }
                            .font(.footnote.bold())
                    }
                    if let p = jobs.progress { ProgressView(value: p) }
                }
                .padding(10)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            } else if let m = jobs.lastMessage {
                Text(m).font(.footnote)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(.regularMaterial, in: Capsule())
                    .onTapGesture { jobs.lastMessage = nil }
                    .task(id: m) {
                        try? await Task.sleep(nanoseconds: 4_000_000_000)
                        if jobs.lastMessage == m { jobs.lastMessage = nil }
                    }
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 56)
        .animation(.easeOut(duration: 0.2), value: jobs.title)
    }
}
