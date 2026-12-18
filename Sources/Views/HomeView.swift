import SwiftUI

struct HomeView: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.pushRoute) private var push
    /// 设置开关：显示热榜（默认开）。关时分段只剩推荐/关注。
    @AppStorage("showHotList") private var showHotList = true
    @AppStorage(FeedFilterKeys.longPressUninterested)
    private var longPressUninterested = true
    /// 首页展示：dashed 虚线列表（默认）/ card 卡片。
    @AppStorage("homeListStyle") private var homeListStyle = "dashed"
    private var isCardStyle: Bool { homeListStyle == "card" }
    @State private var tab: APIClient.FeedTab = .recommend
    @State private var feeds: [APIClient.FeedTab: FeedState] = [:]

    private var visibleTabs: [APIClient.FeedTab] {
        APIClient.FeedTab.allCases.filter { showHotList || $0 != .hot }
    }

    struct FeedState {
        var cards: [FeedCard] = []
        var nextURL: String?
        var isEnd = false
        var loading = false
        var loaded = false
        var error: String?
    }

    private var state: FeedState { feeds[tab] ?? FeedState() }

    var body: some View {
        feedList(tab)
        .background(isCardStyle ? Theme.pageBackground
                    : Color(uiColor: .systemBackground))
        // 首页不显示标题文字，推荐/关注切换放左上角，与搜索同排
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                // 无框文字标签：选中变色 + 下方横线
                HStack(spacing: 20) {
                    ForEach(visibleTabs, id: \.self) { t in
                        Button {
                            tab = t
                        } label: {
                            VStack(spacing: 3) {
                                Text(t.rawValue)
                                    .font(.system(
                                        size: 19,
                                        weight: tab == t
                                            ? .semibold : .regular))
                                    .foregroundStyle(
                                        tab == t
                                            ? Theme.accent
                                            : Color.secondary)
                                Capsule()
                                    .fill(tab == t
                                          ? Theme.accent
                                          : Color.clear)
                                    .frame(width: 22, height: 2.5)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    push(.search)
                } label: {
                    Image(systemName: "magnifyingglass")
                }
                .accessibilityLabel("搜索")
            }
        }
        .task(id: tab) {
            await loadIfNeeded(tab)
        }
        .onChange(of: session.state) { _, _ in
            // 登录态变化后刷新当前频道
            Task { await refresh(tab) }
        }
        .onChange(of: showHotList) { _, show in
            // 关掉热榜时若正停在热榜，回退到推荐
            if !show && tab == .hot {
                tab = .recommend
            }
        }
    }

    @ViewBuilder
    private func feedList(_ t: APIClient.FeedTab) -> some View {
        let state = feeds[t] ?? FeedState()
        if state.cards.isEmpty && state.loading {
            LoadingView()
        } else if state.cards.isEmpty, let error = state.error {
            ErrorView(message: error) {
                Task { await refresh(t) }
            }
        } else if state.cards.isEmpty && state.loaded {
            EmptyStateView(text: t == .following && !session.isLoggedIn
                      ? "登录后查看关注动态" : "暂无内容")
        } else {
            List {
                ForEach(state.cards) { card in
                    FeedCardRow(card: card, style: homeListStyle)
                        .contextMenu {
                            if longPressUninterested,
                               card.kind == .answer
                                || card.kind == .article {
                                Button(role: .destructive) {
                                    markUninterested(card)
                                } label: {
                                    Label("不感兴趣，减少相似内容",
                                          systemImage: "eye.slash")
                                }
                            }
                        }
                        .listRowInsets(isCardStyle
                               ? EdgeInsets(top: 6, leading: 16,
                                            bottom: 6, trailing: 16)
                               : EdgeInsets())
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                        .onAppear {
                            if card.id == state.cards.last?.id {
                                Task { await loadMore(t) }
                            }
                        }
                }
                if !state.isEnd && !state.cards.isEmpty {
                    LoadMoreFooter()
                        .listRowBackground(Color.clear)
                        .onAppear {
                            Task { await loadMore(t) }
                        }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .refreshable {
                await refresh(t)
            }
        }
    }

    private func markUninterested(_ card: FeedCard) {
        let t = tab
        withAnimation {
            feeds[t]?.cards.removeAll { $0.id == card.id }
        }
        guard session.isLoggedIn else {
            session.showToast("已减少此类推荐")
            return
        }
        Task {
            do {
                let rawID = card.id.split(separator: "-", maxSplits: 1)
                    .last.map(String.init) ?? card.id
                try await session.api.markUninterested(
                    id: rawID, isArticle: card.kind == .article)
                session.showToast("已减少此类推荐")
            } catch {
                // 本地已移除，不回滚；反馈失败只提示
                session.showToast("反馈失败，已本地隐藏")
            }
        }
    }

    private func accountKey() -> String {
        session.me?.profileKey ?? "guest"
    }

    private func loadIfNeeded(_ t: APIClient.FeedTab) async {
        await session.ready()
        var s = feeds[t] ?? FeedState()
        guard !s.loaded, !s.loading else { return }
        // 快照秒开（推荐/热榜），后台再刷新
        if t != .following,
           let cached = FeedSnapshotStore.load(tab: t.rawValue,
                                               account: accountKey()),
           !cached.isEmpty {
            s.cards = cached
            feeds[t] = s
        }
        await refresh(t)
    }

    private func refresh(_ t: APIClient.FeedTab) async {
        var s = feeds[t] ?? FeedState()
        guard !s.loading else { return }
        s.loading = true
        s.error = nil
        feeds[t] = s
        do {
            let page = try await session.api.feed(tab: t)
            s.cards = dedupe(page.cards)
            s.nextURL = page.nextURL
            s.isEnd = page.isEnd
            // 一页被过滤/去重后只剩几条时自动续拉，避免列表
            // 短到滑不动、更早的内容出不来
            var extraPages = 0
            while s.cards.count < 12, !s.isEnd,
                  let next = s.nextURL, extraPages < 12 {
                extraPages += 1
                let more = try await session.api.feed(
                    tab: t, nextURL: next, rankOffset: s.cards.count)
                s.cards = dedupe(s.cards + more.cards)
                s.nextURL = more.nextURL
                s.isEnd = more.isEnd
            }
            s.loaded = true
            if t != .following {
                FeedSnapshotStore.save(tab: t.rawValue,
                                       account: accountKey(), cards: s.cards)
            }
        } catch {
            if s.cards.isEmpty {
                s.error = (error as? APIError)?.errorDescription
                    ?? error.localizedDescription
            } else {
                session.showToast("刷新失败")
            }
            s.loaded = true
        }
        s.loading = false
        feeds[t] = s
    }

    private func loadMore(_ t: APIClient.FeedTab) async {
        var s = feeds[t] ?? FeedState()
        guard !s.loading, !s.isEnd, let next = s.nextURL else { return }
        s.loading = true
        feeds[t] = s
        do {
            let before = s.cards.count
            var page = try await session.api.feed(
                tab: t, nextURL: next, rankOffset: s.cards.count)
            s.cards = dedupe(s.cards + page.cards)
            s.nextURL = page.nextURL
            s.isEnd = page.isEnd
            // 本页新增太少（被过滤/重复）就再续拉几页
            var extraPages = 0
            while s.cards.count - before < 8, !s.isEnd,
                  let next = s.nextURL, extraPages < 12 {
                extraPages += 1
                page = try await session.api.feed(
                    tab: t, nextURL: next, rankOffset: s.cards.count)
                s.cards = dedupe(s.cards + page.cards)
                s.nextURL = page.nextURL
                s.isEnd = page.isEnd
            }
        } catch {
            s.isEnd = true
        }
        s.loading = false
        feeds[t] = s
    }

    private func dedupe(_ cards: [FeedCard]) -> [FeedCard] {
        var seen = Set<String>()
        return cards.filter { seen.insert($0.id).inserted }
    }
}

struct FeedCardRow: View {
    let card: FeedCard
    /// dashed 虚线列表 / card 卡片。
    var style: String = "dashed"
    private var isCard: Bool { style == "card" }
    @Environment(\.pushRoute) private var push

    private var rawID: String {
        card.id.split(separator: "-", maxSplits: 1)
            .last.map(String.init) ?? card.id
    }

    var body: some View {
        if card.kind == .video {
            videoCard
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Button {
                    open()
                } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        if let action = card.actionText,
                           !action.isEmpty {
                            Text(action)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        HStack(alignment: .top, spacing: 12) {
                            VStack(alignment: .leading, spacing: 6) {
                                titleView
                                if !card.excerpt.isEmpty {
                                    Text(card.excerpt)
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(3)
                                        .multilineTextAlignment(.leading)
                                }
                            }
                            .frame(maxWidth: .infinity,
                                   alignment: .leading)
                            if let thumb = card.thumbnail,
                               card.videoStreams.isEmpty,
                               card.videoID == nil,
                               let u = URL(string: thumb) {
                                AsyncImage(url: u) { phase in
                                    switch phase {
                                    case .success(let image):
                                        image.resizable().scaledToFill()
                                    default:
                                        Color.secondary.opacity(0.12)
                                    }
                                }
                                .frame(width: 96, height: 72)
                                .clipShape(RoundedRectangle(
                                    cornerRadius: 8))
                            }
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if !card.videoStreams.isEmpty
                    || card.videoID != nil {
                    InlineVideoView(videoID: card.videoID,
                                    streams: card.videoStreams,
                                    cover: card.thumbnail,
                                    title: nil)
                }
                footer
            }
            .padding(.horizontal, isCard ? 14 : 16)
            .padding(.vertical, 14)
            .background {
                if isCard {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(Theme.cardBackground)
                }
            }
            .overlay(alignment: .bottom) {
                if !isCard {
                    DashedDivider()
                        .padding(.horizontal, 16)
                }
            }
        }
    }

    /// 视频卡：当前页内联播放，不跳转；标题/作者保留原位，
    /// 点评论数才进评论页。
    private var videoCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let action = card.actionText, !action.isEmpty {
                Text(action)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            titleView
            if !card.excerpt.isEmpty {
                Text(card.excerpt)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
            }
            InlineVideoView(videoID: rawID, cover: card.thumbnail,
                            title: nil)
            footer
        }
        .padding(.horizontal, isCard ? 14 : 16)
        .padding(.vertical, 14)
        .background {
            if isCard {
                RoundedRectangle(cornerRadius: 12)
                    .fill(Theme.cardBackground)
            }
        }
        .overlay(alignment: .bottom) {
            if !isCard {
                DashedDivider()
                    .padding(.horizontal, 16)
            }
        }
    }

    @ViewBuilder
    private var titleView: some View {
        HStack(alignment: .top, spacing: 8) {
            if let rank = card.rank {
                Text("\(rank)")
                    .font(.headline.bold())
                    .foregroundStyle(rank <= 3 ? Color.orange : .secondary)
            }
            if !card.title.isEmpty {
                Text(card.title)
                    .font(.headline)
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)
            } else if card.kind == .pin, let author = card.author {
                Text(author.name).font(.headline)
            }
        }
    }

    @ViewBuilder
    private var footer: some View {
        HStack(spacing: 14) {
            if let author = card.author, !author.name.isEmpty, card.rank == nil {
                HStack(spacing: 5) {
                    AvatarView(url: author.avatarURL, size: 18)
                    Text(author.name)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                // 类型标签已去掉，腾出的空间优先给作者名完整显示；
                // 计数 fixedSize 不换行，超长名字才尾部截断兜底
                .layoutPriority(1)
            }
            Spacer(minLength: 8)
            if let hot = card.hotValue, !hot.isEmpty {
                CountLabel(text: hot, systemImage: "flame")
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            if card.voteCount > 0 {
                CountLabel(text: Format.count(card.voteCount), systemImage: "arrowtriangle.up")
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            if card.kind == .video {
                Button {
                    push(.comments(resource: "zvideos", id: rawID,
                                   count: card.commentCount))
                } label: {
                    CountLabel(
                        text: card.commentCount > 0
                            ? Format.count(card.commentCount) : "评论",
                        systemImage: "text.bubble")
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .buttonStyle(.borderless)
            } else if card.commentCount > 0 {
                CountLabel(text: Format.count(card.commentCount), systemImage: "text.bubble")
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            if card.kind == .question && card.answerCount > 0 {
                Text("\(Format.count(card.answerCount)) 回答")
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
        .font(.caption)
        .monospacedDigit()
        .foregroundStyle(.secondary)
    }

    private func open() {
        switch card.kind {
        case .answer:
            push(.answer(id: rawID, title: card.title.isEmpty ? nil : card.title,
                         context: AnswerContext(questionID: card.questionID)))
        case .article:
            push(.article(id: rawID))
        case .question:
            push(.question(id: card.questionID ?? rawID))
        case .pin:
            push(.pin(id: rawID, content: card.pinContent, author: card.author))
        case .video:
            break // 视频卡内联播放，不跳转
        case .people:
            if let key = card.author?.profileKey {
                push(.member(key: key))
            } else if let raw = card.linkURL, let u = URL(string: raw) {
                LinkOpener(push: push).open(u)
            }
        default:
            // topic/unknown 降级卡片：站内路由或外链打开，不点不动
            if let raw = card.linkURL, let u = URL(string: raw) {
                LinkOpener(push: push).open(u)
            }
        }
    }
}

/// 淡实线分割（首页信息流行间）
private struct DashedDivider: View {
    var body: some View {
        Line()
            .stroke(style: StrokeStyle(lineWidth: 1))
            .foregroundStyle(Color.secondary.opacity(0.25))
            .frame(height: 1)
    }

    private struct Line: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            path.move(to: CGPoint(x: rect.minX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            return path
        }
    }
}
