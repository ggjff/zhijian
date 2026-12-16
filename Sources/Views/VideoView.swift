import AVKit
import SwiftUI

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

    var body: some View {
        Group {
            if let video {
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
                                push(.comments(resource: "zvideos",
                                               id: videoID,
                                               count: video.commentCount))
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
                            image.resizable().scaledToFill()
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
            self.error = (error as? APIError)?.errorDescription
                ?? error.localizedDescription
        }
        loading = false
    }
}
