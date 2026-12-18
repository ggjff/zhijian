import SwiftUI

struct AvatarView: View {
    let url: String?
    var size: CGFloat = 36

    var body: some View {
        Group {
            if let url, let u = URL(string: url) {
                AsyncImage(url: u) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFill()
                    default:
                        placeholder
                    }
                }
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }

    private var placeholder: some View {
        ZStack {
            Color.secondary.opacity(0.2)
            Image(systemName: "person.fill")
                .foregroundStyle(.secondary)
                .font(.system(size: size * 0.45))
        }
    }
}

/// 图标+数字计数：间距收紧到 3pt（Label 默认间距太宽），不换行。
struct CountLabel: View {
    let text: String
    let systemImage: String

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: systemImage)
            Text(text)
                .lineLimit(1)
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}

/// 正文图：按宽度自适应，加载中占位。
/// GIF 自动播放开启时走 AnimatedImageView（按数据嗅探，非 GIF 静态显示）；
/// 视频封面等传 animated: false 保持静态。
struct CachedImage: View {
    let url: String
    var animated: Bool = true
    @AppStorage(GIFSettingsKeys.autoplay) private var gifAutoplay = true

    var body: some View {
        if animated && gifAutoplay {
            AnimatedImageView(url: url)
        } else if let u = URL(string: url) {
            AsyncImage(url: u) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().scaledToFit()
                case .failure:
                    placeholder(icon: "photo.badge.exclamationmark")
                default:
                    placeholder(icon: nil)
                }
            }
        } else {
            placeholder(icon: "photo")
        }
    }

    private func placeholder(icon: String?) -> some View {
        ZStack {
            Color.secondary.opacity(0.12)
            if let icon {
                Image(systemName: icon).foregroundStyle(.secondary)
            } else {
                ProgressView()
            }
        }
        .frame(height: 180)
    }
}

struct ImageViewer: View {
    let url: String
    @Environment(\.dismiss) private var dismiss
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @AppStorage(GIFSettingsKeys.autoplay) private var gifAutoplay = true

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if gifAutoplay {
                // 全屏看图同样播 GIF（非 GIF 数据静态显示），可缩放。
                AnimatedImageView(url: url, maxPixelSize: 2048,
                                  placeholderHeight: 240,
                                  pausesOffscreen: false)
                    .scaleEffect(scale)
                    .gesture(
                        MagnifyGesture()
                            .onChanged { value in
                                scale = max(1, lastScale * value.magnification)
                            }
                            .onEnded { _ in lastScale = scale }
                    )
                    .onTapGesture(count: 2) {
                        withAnimation {
                            scale = scale > 1 ? 1 : 2.5
                            lastScale = scale
                        }
                    }
            } else if let u = URL(string: url) {
                AsyncImage(url: u) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFit()
                            .scaleEffect(scale)
                            .gesture(
                                MagnifyGesture()
                                    .onChanged { value in
                                        scale = max(1, lastScale * value.magnification)
                                    }
                                    .onEnded { _ in lastScale = scale }
                            )
                            .onTapGesture(count: 2) {
                                withAnimation {
                                    scale = scale > 1 ? 1 : 2.5
                                    lastScale = scale
                                }
                            }
                    default:
                        ProgressView().tint(.white)
                    }
                }
            }
            VStack {
                HStack {
                    Spacer()
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title2)
                            .foregroundStyle(.white.opacity(0.85))
                    }
                    .padding()
                }
                Spacer()
            }
        }
    }
}

struct LoadingView: View {
    var text: String = "加载中…"
    var body: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text(text).font(.subheadline).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct ErrorView: View {
    let message: String
    var retry: (() -> Void)?

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "wifi.exclamationmark")
                .font(.largeTitle).foregroundStyle(.secondary)
            Text(message)
                .font(.subheadline).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if let retry {
                Button("重试", action: retry)
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct EmptyStateView: View {
    var text: String = "暂无内容"
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "tray")
                .font(.largeTitle).foregroundStyle(.secondary)
            Text(text).font(.subheadline).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// 列表底部加载更多指示
struct LoadMoreFooter: View {
    var body: some View {
        HStack {
            Spacer()
            ProgressView()
            Spacer()
        }
        .padding(.vertical, 8)
        .listRowSeparator(.hidden)
    }
}

/// 启用系统交互式右划返回（interactivePopGestureRecognizer）。
/// 隐藏导航栏/无返回按钮时系统默认禁用边缘返回手势；
/// 本桥接把手势 delegate 换成「栈深 >1 即可开始」，恢复系统跟手
/// 视差动画并露出上一页。页面消失时还原原 delegate。
struct InteractivePopEnabler: UIViewControllerRepresentable {
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        weak var navigationController: UINavigationController?
        weak var originalDelegate: UIGestureRecognizerDelegate?

        func gestureRecognizerShouldBegin(
            _ gestureRecognizer: UIGestureRecognizer) -> Bool {
            (navigationController?.viewControllers.count ?? 0) > 1
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> UIViewController {
        UIViewController()
    }

    func updateUIViewController(_ controller: UIViewController,
                                context: Context) {
        // update 时可能还没挂到导航栈，异步再找一次
        DispatchQueue.main.async {
            guard let nav = controller.navigationController,
                  let gesture = nav.interactivePopGestureRecognizer
            else { return }
            let coordinator = context.coordinator
            if gesture.delegate !== coordinator {
                coordinator.originalDelegate = gesture.delegate
                coordinator.navigationController = nav
                gesture.delegate = coordinator
            }
            gesture.isEnabled = true
        }
    }

    static func dismantleUIViewController(
        _ controller: UIViewController, coordinator: Coordinator) {
        guard let nav = coordinator.navigationController,
              let gesture = nav.interactivePopGestureRecognizer,
              gesture.delegate === coordinator else { return }
        gesture.delegate = coordinator.originalDelegate
    }
}

extension View {
    /// 隐藏导航栏的页面恢复系统右划返回（跟手+露出上一页）。
    func enableInteractivePop() -> some View {
        background(InteractivePopEnabler().frame(width: 0, height: 0))
    }
}


/// 列表行右侧缩略图（96x72，与信息流一致）。
struct RowThumbnail: View {
    let url: String?
    var body: some View {
        if let url, let u = URL(string: url) {
            AsyncImage(url: u) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().scaledToFill()
                default:
                    Color.secondary.opacity(0.12)
                }
            }
            .frame(width: 96, height: 72)
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }
}
