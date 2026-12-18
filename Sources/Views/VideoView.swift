import AVKit
import SwiftUI
import UIKit

enum VideoSettingsKeys {
    static let quality = "videoQuality"
    static let autoplay = "videoAutoplay"
}

/// 视频详情：原生播放器（所有系统版本可播），清晰度可切换。
/// 默认清晰度与自动播放走「我的 → 设置 → 视频」。
struct VideoDetailView: View {
    let videoID: String
    @Environment(SessionStore.self) private var session
    @Environment(\.pushRoute) private var push
    @State private var video: ZVideo?
    @State private var player: AVPlayer?
    @State private var qualityKey: String?
    @AppStorage(VideoSettingsKeys.quality)
    private var preferredQuality = "hd"
    @AppStorage(VideoSettingsKeys.autoplay)
    private var autoplay = false
    @State private var loading = false
    @State private var error: String?
    @State private var scrollToComments = 0

    var body: some View {
        Group {
            if let video {
                ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        playerView(video)
                        if video.qualities.count > 1 {
                            Picker("清晰度", selection: qualityBinding(video)) {
                                ForEach(video.qualities, id: \.key) { q in
                                    Text(q.label).tag(q.key)
                                }
                            }
                            .pickerStyle(.segmented)
                        }
                        Text(video.title)
                            .font(.title3.bold())
                            .multilineTextAlignment(.leading)
                        AuthorHeader(author: video.author,
                                     time: video.publishedAt)
                        if !video.descriptionText.isEmpty {
                            Text(APIClient.plainText(video.descriptionText))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        HStack(spacing: 16) {
                            if video.playCount > 0 {
                                CountLabel(
                                    text: Format.count(video.playCount),
                                    systemImage: "play.circle")
                            }
                            if video.voteupCount > 0 {
                                CountLabel(
                                    text: Format.count(video.voteupCount),
                                    systemImage: "arrowtriangle.up")
                            }
                            Spacer()
                            Button {
                                scrollToComments += 1
                            } label: {
                                Label(video.commentCount > 0
                                      ? "\(Format.count(video.commentCount)) 评论"
                                      : "评论",
                                      systemImage: "text.bubble")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    .padding(16)
                    InlineCommentsView(
                        resource: .zvideos, resourceID: videoID,
                        totalCount: video.commentCount,
                        contentAuthorID: video.author?.id)
                        .id("video-comments")
                }
                .onChange(of: scrollToComments) { _, _ in
                    withAnimation {
                        proxy.scrollTo("video-comments",
                                       anchor: .top)
                    }
                }
                }
            } else if loading {
                LoadingView()
            } else if let error {
                ErrorView(message: error) {
                    Task { await load() }
                }
            } else {
                EmptyStateView(text: "视频加载失败")
            }
        }
        .navigationTitle("视频")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarVisibility(.hidden, for: .tabBar)
        .task { await load() }
        .onDisappear { player?.pause() }
    }

    @ViewBuilder
    private func playerView(_ video: ZVideo) -> some View {
        let w = Double(video.video?.width ?? 16)
        let h = Double(video.video?.height ?? 9)
        let ratio = (w > 0 && h > 0) ? w / h : 16.0 / 9.0
        if let player {
            VideoPlayer(player: player)
                .aspectRatio(min(max(ratio, 0.5), 2.4),
                             contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .background(Color.black,
                            in: RoundedRectangle(cornerRadius: 12))
        } else {
            ZStack {
                if let thumb = video.video?.thumbnail ?? video.imageURL,
                   let url = URL(string: thumb) {
                    AsyncImage(url: url) { phase in
                        switch phase {
                        case .success(let image):
                            image.resizable().scaledToFit()
                        default:
                            Color.secondary.opacity(0.15)
                        }
                    }
                } else {
                    Color.secondary.opacity(0.15)
                }
                Image(systemName: "play.circle.fill")
                    .font(.system(size: 52))
                    .foregroundStyle(.white.opacity(0.9))
                    .shadow(radius: 6)
            }
            .aspectRatio(min(max(ratio, 0.5), 2.4), contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(alignment: .bottom) {
                Text("暂无可播放的视频源")
                    .font(.caption)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .glassCapsule()
                    .padding(.bottom, 10)
            }
        }
    }

    private func qualityBinding(_ video: ZVideo) -> Binding<String> {
        Binding(
            get: { qualityKey ?? video.qualities.first?.key ?? "" },
            set: { key in
                qualityKey = key
                preferredQuality = key
                if let q = video.qualities.first(where: { $0.key == key }) {
                    switchQuality(to: q.url)
                }
            })
    }

    private func switchQuality(to url: URL) {
        let position = player?.currentTime() ?? .zero
        let wasPlaying = (player?.rate ?? 0) > 0
        let newPlayer = AVPlayer(url: url)
        player = newPlayer
        if position.seconds > 1 {
            newPlayer.seek(to: position)
        }
        if wasPlaying {
            newPlayer.play()
        }
    }

    private func load() async {
        guard video == nil, !loading else { return }
        loading = true
        error = nil
        do {
            let loaded = try await session.api.zvideo(id: videoID)
            video = loaded
            BrowseHistory.record(
                kind: "video", contentID: videoID,
                title: loaded.title.isEmpty ? "视频" : loaded.title,
                authorName: loaded.author?.name)
            // 按设置里的默认清晰度，没有该档时取最接近的
            let order = ["fhd", "hd", "sd", "ld"]
            let start = order.firstIndex(of: preferredQuality) ?? 1
            let candidates = Array(order[start...])
                + Array(order[..<start].reversed())
            let preferred = candidates.lazy
                .compactMap { key in
                    loaded.qualities.first { $0.key == key }
                }
                .first ?? loaded.qualities.first
            if let preferred {
                qualityKey = preferred.key
                let newPlayer = AVPlayer(url: preferred.url)
                player = newPlayer
                if autoplay {
                    newPlayer.play()
                }
            }
        } catch {
            self.error = VideoErrorText.friendly(error)
        }
        loading = false
    }
}


/// 视频加载失败的友好提示（不把「资源不存在」原始错误甩给用户）。
enum VideoErrorText {
    static func friendly(_ error: Error) -> String {
        let raw = (error as? APIError)?.errorDescription
            ?? error.localizedDescription
        if raw.contains("不存在") || raw.contains("404")
            || raw.lowercased().contains("not found") {
            return "这个视频暂时无法打开，可能已被删除或需要登录后查看。"
        }
        if raw.contains("登录") || raw.contains("401")
            || raw.contains("403") {
            return "这个视频需要登录后查看，或当前账号无权访问。"
        }
        return "视频加载失败，检查网络后重试。"
    }
}

/// 内联视频块：当前页原地播放，不跳转。
/// streams 有直链直接播（想法 playlist/<video src>）；
/// 只有 zvideo id 时点封面先拉详情拿直链再播。
/// 自动播放设置默认关：关时点封面才播，开时可见自动播、离屏暂停。
struct InlineVideoView: View {
    var videoID: String?
    var streams: [VideoStream] = []
    var cover: String?
    var title: String?

    @Environment(SessionStore.self) private var session
    @AppStorage(VideoSettingsKeys.quality)
    private var preferredQuality = "hd"
    @AppStorage(VideoSettingsKeys.autoplay)
    private var autoplay = false

    @State private var resolved: [VideoStream] = []
    @State private var resolvedCover: String?
    @State private var player: AVPlayer?
    @State private var qualityKey: String?
    @State private var loading = false
    @State private var error: String?
    @State private var started = false
    /// 实测比例：封面图尺寸 / 播放器视频轨尺寸（流信息缺宽高时用）。
    @State private var measuredAspect: CGFloat?
    @State private var showFullscreen = false

    private var allStreams: [VideoStream] {
        let list = resolved.isEmpty ? streams : resolved
        // 同 URL/同清晰度档去重（保留最高）、高清在前
        var seenURL = Set<String>()
        var seenKey = Set<String>()
        return list.sorted { $0.height > $1.height }
            .filter {
                seenURL.insert($0.url).inserted
                    && seenKey.insert($0.qualityKey).inserted
            }
    }
    private var displayCover: String? { resolvedCover ?? cover }
    /// 视频框比例：宽按容器（屏幕）宽度，高按视频真实比例。
    /// 优先流宽高，其次实测封面/视频轨比例，最后 16:9。
    private var aspect: CGFloat {
        let raw: CGFloat
        if let measuredAspect {
            raw = measuredAspect
        } else if let s = allStreams.first,
                  s.width > 0, s.height > 0 {
            raw = CGFloat(s.width) / CGFloat(s.height)
        } else {
            raw = 16.0 / 9.0
        }
        return min(max(raw, 0.4), 2.4)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // 用 Color.clear 按容器宽度定尺寸，播放器/封面只做 overlay，
            // 避免竖屏视频或大封面把宽度撑出屏幕、左右裁切。
            Color.clear
                .aspectRatio(aspect, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .overlay {
                    ZStack {
                        if let player {
                            VideoPlayer(player: player)
                        } else {
                            coverView
                        }
                        if loading {
                            ProgressView()
                                .controlSize(.large)
                                .tint(.white)
                                .padding(14)
                                .background(Color.black.opacity(0.45),
                                            in: Circle())
                        }
                        // 全屏按钮放顶部中间：系统播放器左上
                        // 投屏、右上静音、右下倍速，都不重合。
                        if player != nil {
                            VStack {
                                HStack {
                                    Spacer()
                                    Button {
                                        showFullscreen = true
                                    } label: {
                                        Image(systemName:
                                                "arrow.up.left.and.arrow.down.right")
                                            .font(.footnote
                                                .weight(.semibold))
                                            .foregroundStyle(.white)
                                            .padding(8)
                                            .background(
                                                Color.black
                                                    .opacity(0.45),
                                                in: Circle())
                                    }
                                    .buttonStyle(.plain)
                                    Spacer()
                                }
                                Spacer()
                            }
                            .padding(8)
                        }
                    }
                }
                .background(Color.black)
                .clipShape(RoundedRectangle(cornerRadius: 10))
            if let error {
                HStack(spacing: 10) {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("重试") {
                        Task { await start(play: true) }
                    }
                    .font(.caption.bold())
                    .buttonStyle(.borderless)
                }
            }
            if started, allStreams.count > 1 {
                Picker("清晰度", selection: qualityBinding) {
                    ForEach(allStreams, id: \.url) { stream in
                        Text(stream.label).tag(stream.qualityKey)
                    }
                }
                .pickerStyle(.segmented)
            }
            if let title, !title.isEmpty, title != "播放视频" {
                Text(title)
                    .font(.subheadline)
                    .multilineTextAlignment(.leading)
            }
        }
        .onAppear {
            if autoplay, !started {
                Task { await start(play: true) }
            }
        }
        .task(id: displayCover) { await measureCoverAspect() }
        .onChange(of: player) { _, newPlayer in
            Task { await measurePlayerAspect(newPlayer) }
        }
        .onDisappear { player?.pause() }
        .onScrollVisibilityChange(threshold: 0.1) { visible in
            if !visible, !showFullscreen { player?.pause() }
        }
        .fullScreenCover(isPresented: $showFullscreen) {
            ZStack(alignment: .topTrailing) {
                Color.black.ignoresSafeArea()
                if let player {
                    VideoPlayer(player: player)
                        .ignoresSafeArea()
                }
                Button {
                    showFullscreen = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(10)
                        .background(Color.black.opacity(0.45),
                                    in: Circle())
                }
                .buttonStyle(.plain)
                .padding()
            }
        }
    }

    @ViewBuilder
    private var coverView: some View {
        Button {
            Task { await start(play: true) }
        } label: {
            ZStack {
                if let displayCover, let u = URL(string: displayCover) {
                    AsyncImage(url: u) { phase in
                        switch phase {
                        case .success(let image):
                            image.resizable().scaledToFit()
                        default:
                            Color.secondary.opacity(0.15)
                        }
                    }
                } else {
                    Color.secondary.opacity(0.15)
                }
                if !loading {
                    Image(systemName: "play.circle.fill")
                        .font(.system(size: 52))
                        .foregroundStyle(.white.opacity(0.92))
                        .shadow(radius: 6)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(loading)
    }

    /// 流信息没有宽高时，用封面图真实比例定视频框。
    private func measureCoverAspect() async {
        guard measuredAspect == nil,
              allStreams.first?.width ?? 0 == 0,
              let displayCover,
              let url = URL(string: displayCover),
              let (data, _) = try? await URLSession.shared
                  .data(from: url),
              let image = UIImage(data: data),
              image.size.height > 0 else { return }
        measuredAspect = image.size.width / image.size.height
    }

    /// 播放后以视频轨真实尺寸为准修正视频框比例。
    private func measurePlayerAspect(_ player: AVPlayer?) async {
        guard let item = player?.currentItem else { return }
        let tracks = try? await item.asset
            .loadTracks(withMediaType: .video)
        guard let track = tracks?.first,
              let size = try? await track.load(.naturalSize),
              let transform = try? await track
                  .load(.preferredTransform) else { return }
        let rect = CGRect(origin: .zero, size: size)
            .applying(transform)
        if rect.height != 0 {
            measuredAspect = abs(rect.width / rect.height)
        }
    }

    private var qualityBinding: Binding<String> {
        Binding(
            get: { qualityKey ?? allStreams.first?.qualityKey ?? "" },
            set: { key in
                qualityKey = key
                preferredQuality = key
                if let stream = allStreams.first(
                    where: { $0.qualityKey == key }) {
                    switchStream(to: stream)
                }
            })
    }

    private func preferredStream() -> VideoStream? {
        let order = ["fhd", "hd", "sd", "ld"]
        let start = order.firstIndex(of: preferredQuality) ?? 1
        let candidates = Array(order[start...])
            + Array(order[..<start].reversed())
        return candidates.lazy
            .compactMap { key in
                allStreams.first { $0.qualityKey == key }
            }
            .first ?? allStreams.first
    }

    private func start(play: Bool) async {
        if player != nil {
            if play { player?.play() }
            return
        }
        guard !loading else { return }
        error = nil
        if allStreams.isEmpty {
            guard let videoID else {
                error = "这个视频暂时无法播放。"
                return
            }
            loading = true
            do {
                let loaded = try await session.api.zvideo(id: videoID)
                resolved = loaded.qualities.map {
                    VideoStream(url: $0.url.absoluteString,
                                quality: $0.key)
                }
                // 带上宽高算比例
                if let info = loaded.video {
                    resolved = resolved.map { stream in
                        var s = stream
                        if let q = info.playlist[stream.quality ?? ""] {
                            s.width = q.width
                            s.height = q.height
                        }
                        return s
                    }
                    if resolvedCover == nil {
                        resolvedCover = info.thumbnail ?? loaded.imageURL
                    }
                }
                if resolved.isEmpty {
                    error = "这个视频暂时没有可播放的源。"
                }
            } catch {
                self.error = VideoErrorText.friendly(error)
            }
            loading = false
        }
        guard error == nil, let stream = preferredStream(),
              let url = URL(string: stream.url) else { return }
        qualityKey = stream.qualityKey
        let newPlayer = AVPlayer(url: url)
        player = newPlayer
        started = true
        if play { newPlayer.play() }
    }

    private func switchStream(to stream: VideoStream) {
        guard let url = URL(string: stream.url) else { return }
        let position = player?.currentTime() ?? .zero
        let wasPlaying = (player?.rate ?? 0) > 0
        let newPlayer = AVPlayer(url: url)
        player = newPlayer
        if position.seconds > 1 { newPlayer.seek(to: position) }
        if wasPlaying { newPlayer.play() }
    }
}

/// 直链视频页：仅给历史/站内链接等无卡片上下文入口兜底，
/// 列表与正文入口一律内联播放，不再 push 到这里。
struct DirectVideoView: View {
    let streams: [VideoStream]
    var cover: String?
    var title: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                InlineVideoView(streams: streams, cover: cover,
                                title: nil)
                if let title, !title.isEmpty {
                    Text(title).font(.title3.bold())
                }
            }
            .padding(16)
        }
        .navigationTitle("视频")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarVisibility(.hidden, for: .tabBar)
    }
}
