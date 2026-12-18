import SwiftUI

struct CommentsView: View {
    let resource: APIClient.CommentResource
    let resourceID: String
    var totalCount: Int = 0
    @Environment(SessionStore.self) private var session
    @State private var comments: [Comment] = []
    @State private var nextOffset: String? = ""
    @State private var isEnd = false
    @State private var loading = false
    @State private var error: String?
    @State private var total = 0
    /// 卡片视图开关（与首页/我的页共用）。
    @AppStorage("homeListStyle") private var homeListStyle = "dashed"
    @AppStorage("otherListsFollowCard")
    private var otherListsFollowCard = true
    private var isCardStyle: Bool {
        homeListStyle == "card" && otherListsFollowCard
    }

    var body: some View {
        Group {
            if comments.isEmpty && loading {
                LoadingView()
            } else if comments.isEmpty, let error {
                ErrorView(message: error) { Task { await load(first: true) } }
            } else if comments.isEmpty {
                EmptyStateView(text: "暂无评论")
            } else {
                List {
                    ForEach(comments) { comment in
                        CommentRow(comment: comment)
                            .listRowInsets(EdgeInsets(
                                top: isCardStyle ? 6 : 0, leading: 16,
                                bottom: isCardStyle ? 6 : 0, trailing: 16))
                            .listRowSeparator(isCardStyle
                                              ? .hidden : .automatic)
                            .listRowBackground(Color.clear)
                            .onAppear {
                                if comment.id == comments.last?.id {
                                    Task { await load(first: false) }
                                }
                            }
                    }
                    if loading {
                        LoadMoreFooter()
                            .listRowBackground(Color.clear)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .background(isCardStyle ? Theme.pageBackground
                            : Color(uiColor: .systemBackground))
                .refreshable { await load(first: true) }
            }
        }
        .navigationTitle(total > 0 ? "评论 \(Format.count(total))"
                         : (totalCount > 0 ? "评论 \(Format.count(totalCount))" : "评论"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await load(first: true) }
    }

    private func load(first: Bool) async {
        guard !loading else { return }
        if !first, isEnd || nextOffset == nil { return }
        loading = true
        defer { loading = false }
        do {
            let page = try await session.api.rootComments(
                resource: resource, id: resourceID,
                offset: first ? "" : (nextOffset ?? ""))
            if first {
                comments = page.comments
            } else {
                let known = Set(comments.map(\.id))
                comments += page.comments.filter { !known.contains($0.id) }
            }
            nextOffset = page.nextOffset
            isEnd = page.isEnd
            if page.total > 0 { total = page.total }
            error = nil
        } catch {
            if comments.isEmpty {
                self.error = (error as? APIError)?.errorDescription
                    ?? error.localizedDescription
            }
        }
    }
}

/// 答主标记（评论作者=内容作者时显示，本地比对 id，无需接口）。
struct AuthorBadge: View {
    var body: some View {
        Text("答主")
            .font(.caption2.bold())
            .foregroundStyle(Theme.accent)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Theme.accent.opacity(0.12),
                        in: Capsule())
    }
}

struct CommentRow: View {
    let comment: Comment
    var contentAuthorID: String?
    @Environment(SessionStore.self) private var session
    @Environment(\.pushRoute) private var push
    @State private var liked: Bool
    @State private var likeCount: Int
    @State private var children: [Comment] = []
    @State private var childrenLoaded = false
    @State private var childrenLoading = false
    @State private var expanded = false
    @AppStorage("homeListStyle") private var homeListStyle = "dashed"
    @AppStorage("otherListsFollowCard")
    private var otherListsFollowCard = true
    private var isCardStyle: Bool {
        homeListStyle == "card" && otherListsFollowCard
    }

    init(comment: Comment, contentAuthorID: String? = nil) {
        self.comment = comment
        self.contentAuthorID = contentAuthorID
        _liked = State(initialValue: comment.liked)
        _likeCount = State(initialValue: comment.likeCount)
    }

    /// 楼中楼总数（接口计数与已拿到条数取大，避免计数不准）。
    private var childTotal: Int {
        max(comment.childCommentCount,
            comment.childComments.count, children.count)
    }

    /// 当前展示的楼中楼：默认前 3 条（优先接口内嵌预览，不额外请求），
    /// 展开后全部；内嵌为空时靠点按加载（见 toggleChildren）。
    private var visibleChildren: [Comment] {
        let all = childrenLoaded ? children : comment.childComments
        return expanded ? all : Array(all.prefix(3))
    }

    /// 是否需要展开/收起按钮：超过 3 条才折叠；
    /// 无内嵌预览时保留点按加载入口。
    private var showsChildrenButton: Bool {
        childTotal > 3
            || (childTotal > 0 && comment.childComments.isEmpty
                && !childrenLoaded)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button {
                    if let key = comment.author?.profileKey {
                        push(.member(key: key))
                    }
                } label: {
                    HStack(spacing: 8) {
                        AvatarView(url: comment.author?.avatarURL, size: 28)
                        Text(comment.author?.name ?? "知乎用户")
                            .font(.subheadline.bold())
                        if let contentAuthorID,
                           comment.author?.id == contentAuthorID {
                            AuthorBadge()
                        }
                    }
                }
                .buttonStyle(.plain)
                Spacer()
                if comment.createdTime > 0 {
                    Text(Format.time(comment.createdTime))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            CommentContentView(html: comment.content, baseStyle: .body,
                               lineSpacing: 4)
            HStack(spacing: 18) {
                Button {
                    Task { await toggleLike() }
                } label: {
                    CountLabel(text: Format.count(likeCount), systemImage: liked ? "hand.thumbsup.fill" : "hand.thumbsup")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(liked ? Theme.accent : .secondary)
                if let ip = comment.ipLabel, !ip.isEmpty {
                    Text(ip)
                }
                Spacer()
                if showsChildrenButton {
                    Button(expanded ? "收起回复"
                           : (childTotal > 3
                              ? "查看全部 \(childTotal) 条回复"
                              : "查看 \(childTotal) 条回复")) {
                        Task { await toggleChildren() }
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(Theme.accent)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            ForEach(visibleChildren) { child in
                ChildCommentRow(comment: child, contentAuthorID: contentAuthorID)
                    .padding(.leading, 36)
            }
            if childrenLoading {
                ProgressView().padding(.leading, 36)
            }
        }
        .padding(.horizontal, isCardStyle ? 14 : 0)
        .padding(.vertical, isCardStyle ? 12 : 6)
        .background {
            if isCardStyle {
                RoundedRectangle(cornerRadius: 12)
                    .fill(Theme.cardBackground)
            }
        }
    }

    private func toggleLike() async {
        guard session.requireLogin() else { return }
        let target = !liked
        liked = target
        likeCount += target ? 1 : -1
        do {
            try await session.api.likeComment(id: comment.id, like: target)
        } catch {
            liked = !target
            likeCount += target ? -1 : 1
            session.showToast("操作失败")
        }
    }

    private func toggleChildren() async {
        if expanded {
            expanded = false
            return
        }
        expanded = true
        guard !childrenLoaded else { return }
        childrenLoading = true
        defer { childrenLoading = false }
        do {
            let page = try await session.api.childComments(commentID: comment.id)
            children = page.comments
            childrenLoaded = true
        } catch {
            expanded = false
            session.showToast("回复加载失败")
        }
    }
}

struct ChildCommentRow: View {
    let comment: Comment
    var contentAuthorID: String?
    @Environment(\.pushRoute) private var push

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                AvatarView(url: comment.author?.avatarURL, size: 20)
                Text(comment.author?.name ?? "知乎用户")
                    .font(.caption.bold())
                if let contentAuthorID,
                   comment.author?.id == contentAuthorID {
                    AuthorBadge()
                }
                if let reply = comment.replyToAuthor?.name {
                    Text("回复 \(reply)")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if comment.createdTime > 0 {
                    Text(Format.time(comment.createdTime))
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            CommentContentView(html: comment.content, baseStyle: .subheadline,
                               lineSpacing: 3)
        }
        .padding(.vertical, 4)
    }
}

/// 评论正文：按块渲染，图片单独成块展示（此前 inline 解析把 img 剥掉）。
/// 表情/贴纸小图限高 28，普通图片限高 220、圆角 8，点按全屏看图。
/// 解析在 init 做一次，不随每次 render 重复解析。
struct CommentContentView: View {
    let html: String
    let baseStyle: UIFont.TextStyle
    let lineSpacing: CGFloat
    @State private var blocks: [RichBlock]
    @Environment(\.pushRoute) private var push
    @State private var viewerImage: String?
    /// 设置「正文字号」系数；变化时重新解析。
    @AppStorage(ReadingFont.scaleKey) private var fontScale = 1.0
    @AppStorage(GIFSettingsKeys.autoplay) private var gifAutoplay = true

    init(html: String, baseStyle: UIFont.TextStyle, lineSpacing: CGFloat) {
        self.html = html
        self.baseStyle = baseStyle
        self.lineSpacing = lineSpacing
        _blocks = State(initialValue: RichTextParser.parse(
            html, fontScale: ReadingFont.storedScale, baseStyle: baseStyle))
    }

    private var font: Font {
        ReadingFont.font(baseStyle, scale: fontScale)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                blockView(block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .environment(\.openURL, OpenURLAction { url in
            LinkOpener(push: push).open(url)
            return .handled
        })
        .fullScreenCover(item: Binding(
            get: { viewerImage.map { ImageItem(url: $0) } },
            set: { viewerImage = $0?.url }
        )) { item in
            ImageViewer(url: item.url)
        }
        .onChange(of: fontScale) { _, newScale in
            blocks = RichTextParser.parse(html, fontScale: newScale,
                                          baseStyle: baseStyle)
        }
    }

    @ViewBuilder
    private func blockView(_ block: RichBlock) -> some View {
        switch block {
        case .paragraph(let s), .heading(let s, _), .quote(let s):
            EmojiText(attributed: s, font: font,
                      lineSpacing: lineSpacing * fontScale,
                      emojiSize: (baseStyle == .body ? 20 : 18) * fontScale)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .listItem(let s, let ordered, let index):
            HStack(alignment: .top, spacing: 6) {
                Text(ordered ? "\(index)." : "•")
                    .font(font).foregroundStyle(.secondary)
                EmojiText(attributed: s, font: font,
                          lineSpacing: lineSpacing * fontScale,
                          emojiSize: (baseStyle == .body ? 20 : 18) * fontScale)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        case .code(let s):
            Text(s).font(ReadingFont.font(.footnote, scale: fontScale, design: .monospaced))
                .frame(maxWidth: .infinity, alignment: .leading)
        case .image(let url, _):
            commentImage(url)
        case .divider:
            Divider()
        case .video(let id, let streams, let cover, let title):
            InlineVideoView(videoID: id, streams: streams,
                            cover: cover, title: title)
                .frame(maxWidth: 320)
        case .linkCard(let title, let url):
            Button {
                if let u = URL(string: url) {
                    LinkOpener(push: push).open(u)
                }
            } label: {
                Label(title, systemImage: "link")
                    .font(font).foregroundStyle(Theme.accent)
                    .multilineTextAlignment(.leading)
            }
            .buttonStyle(.borderless)
        }
    }

    @ViewBuilder
    private func commentImage(_ url: String) -> some View {
        let lower = url.lowercased()
        let isEmoji = lower.contains("emoji") || lower.contains("sticker")
            || lower.contains("emoticon")
        Button {
            viewerImage = url
        } label: {
            if gifAutoplay {
                // 评论图含 GIF：动图播放（非 GIF 数据静态显示）；
                // 表情贴纸多为动图，一并播。
                if isEmoji {
                    AnimatedImageView(url: url, maxPixelSize: 160,
                                      placeholderHeight: 28)
                        .frame(height: 28)
                } else {
                    AnimatedImageView(url: url, maxPixelSize: 900,
                                      placeholderHeight: 120)
                        .frame(maxWidth: 280, maxHeight: 220,
                               alignment: .leading)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
            } else if let u = URL(string: url) {
                AsyncImage(url: u) { phase in
                    switch phase {
                    case .success(let image):
                        if isEmoji {
                            image.resizable().scaledToFit()
                                .frame(height: 28)
                        } else {
                            image.resizable().scaledToFit()
                                .frame(maxWidth: 280, maxHeight: 220,
                                       alignment: .leading)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                    case .failure:
                        Image(systemName: "photo.badge.exclamationmark")
                            .foregroundStyle(.secondary)
                            .frame(width: 60, height: 44)
                            .background(Color.secondary.opacity(0.12),
                                        in: RoundedRectangle(cornerRadius: 8))
                    default:
                        ProgressView()
                            .frame(width: 60, height: 44)
                    }
                }
            }
        }
        .buttonStyle(.borderless)
    }
}

/// 正文下方内嵌评论：不用 List（嵌在页面纵向滚动里），
/// 只在成为当前页且滚到附近时才加载，往下滚分页。
struct InlineCommentsView: View {
    let resource: APIClient.CommentResource
    let resourceID: String
    var totalCount: Int = 0
    var contentAuthorID: String?
    /// 是否当前页。相邻页只预加载第一页评论，
    /// 不自动翻页加载更多，避免多页一起刷请求把接口打限流。
    var active: Bool = true
    @Environment(SessionStore.self) private var session
    @State private var comments: [Comment] = []
    @State private var nextOffset: String? = ""
    @State private var isEnd = false
    @State private var loading = false
    @State private var started = false
    @State private var finished = false
    @State private var error: String?
    @State private var total = 0
    @AppStorage("homeListStyle") private var homeListStyle = "dashed"
    @AppStorage("otherListsFollowCard")
    private var otherListsFollowCard = true
    private var isCardStyle: Bool {
        homeListStyle == "card" && otherListsFollowCard
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Divider()
            Text(total > 0 ? "评论 \(Format.count(total))"
                 : (totalCount > 0
                    ? "评论 \(Format.count(totalCount))" : "评论"))
                .font(.headline)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            if comments.isEmpty && loading {
                LoadingView()
            } else if comments.isEmpty, let error {
                ErrorView(message: error) {
                    Task { await load(first: true) }
                }
            } else if comments.isEmpty && started {
                EmptyStateView(text: "暂无评论")
            } else {
                ForEach(comments) { comment in
                    CommentRow(comment: comment, contentAuthorID: contentAuthorID)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 6)
                    if !isCardStyle {
                        Divider().padding(.leading, 16)
                    }
                    Color.clear.frame(height: 0)
                        .onAppear {
                            if active,
                               comment.id == comments.last?.id {
                                Task { await load(first: false) }
                            }
                        }
                }
                if loading {
                    LoadMoreFooter()
                }
            }
        }
        // 相邻页在翻页器里已建好但还没露出来，onAppear 不一定触发；
        // 用 task 在视图进层级时就开始拉，翻过去评论已加载。
        // 翻页途中 task 可能被取消（第三页起评论没了就是这个），
        // 所以 onAppear 再兜底：没成功拉完就重新拉。
        .task { await startIfNeeded() }
        .onAppear {
            Task { await startIfNeeded() }
        }
        .onChange(of: active) { _, nowActive in
            guard nowActive else { return }
            Task {
                await startIfNeeded()
                // 预加载只拉了第一页；变当前页后补下一页，
                // 免得停在底部时加载更多触发器不再触发
                if finished, !isEnd {
                    await load(first: false)
                }
            }
        }
    }

    private func startIfNeeded() async {
        guard !finished, !loading else { return }
        started = true
        error = nil
        await load(first: true)
    }

    private func load(first: Bool) async {
        guard !loading else { return }
        if !first, isEnd || nextOffset == nil { return }
        loading = true
        defer { loading = false }
        do {
            let page = try await session.api.rootComments(
                resource: resource, id: resourceID,
                offset: first ? "" : (nextOffset ?? ""))
            if first {
                comments = page.comments
            } else {
                let known = Set(comments.map(\.id))
                comments += page.comments.filter {
                    !known.contains($0.id)
                }
            }
            nextOffset = page.nextOffset
            isEnd = page.isEnd
            if page.total > 0 { total = page.total }
            error = nil
            if first { finished = true }
        } catch {
            if comments.isEmpty {
                self.error = (error as? APIError)?.errorDescription
                    ?? error.localizedDescription
            }
        }
    }
}
