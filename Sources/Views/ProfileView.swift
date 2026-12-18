import SwiftUI

struct ProfileView: View {
    let memberKey: String
    @Environment(SessionStore.self) private var session
    @Environment(\.pushRoute) private var push
    @State private var member: Member?
    @State private var error: String?
    @State private var following = false
    @State private var tab = 0  // 0 回答 1 文章 2 想法
    @State private var answers: [Answer] = []
    @State private var articles: [Article] = []
    @State private var pinCards: [FeedCard] = []
    @State private var answersOffset = 0
    @State private var articlesOffset = 0
    @State private var pinsOffset = 0
    @State private var answersEnd = false
    @State private var articlesEnd = false
    @State private var pinsEnd = false
    @State private var loading = false
    @AppStorage("homeListStyle") private var homeListStyle = "dashed"
    @AppStorage("otherListsFollowCard")
    private var otherListsFollowCard = true

    var body: some View {
        Group {
            if let member {
                List {
                    Section {
                        header(member)
                            .listRowInsets(EdgeInsets(
                                top: 0, leading: 16,
                                bottom: 0, trailing: 16))
                            .plainListRow()
                    }
                    Section {
                        Picker("内容", selection: $tab) {
                            Text("回答").tag(0)
                            Text("文章").tag(1)
                            Text("想法").tag(2)
                        }
                        .pickerStyle(.segmented)
                        .listRowInsets(EdgeInsets(
                            top: 6, leading: 16,
                            bottom: 6, trailing: 16))
                        .plainListRow()
                        if tab == 0 {
                            ForEach(answers) { answer in
                                Button {
                                    push(.answer(
                                        id: answer.id,
                                        title: answer.question?.title,
                                        context: AnswerContext(
                                            questionID: answer.question?.id)))
                                } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        if let q = answer.question {
                                            Text(q.title)
                                                .font(.headline)
                                                .multilineTextAlignment(.leading)
                                        }
                                        AnswerRow(answer: answer)
                                    }
                                }
                                .buttonStyle(.plain)
                                .cardRowStyle()
                                .onAppear {
                                    if answer.id == answers.last?.id {
                                        Task { await loadAnswers(first: false) }
                                    }
                                }
                            }
                            if answers.isEmpty && !loading {
                                EmptyStateView(text: "暂无回答")
                                    .frame(height: 120)
                                    .plainListRow()
                            }
                        } else if tab == 1 {
                            ForEach(articles) { article in
                                Button {
                                    push(.article(id: article.id))
                                } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text(article.title)
                                            .font(.headline)
                                            .multilineTextAlignment(.leading)
                                        HStack(alignment: .top,
                                               spacing: 12) {
                                            Text(APIClient.plainText(article.excerpt))
                                                .font(.subheadline)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(3)
                                                .multilineTextAlignment(.leading)
                                                .frame(maxWidth: .infinity,
                                                       alignment: .leading)
                                            RowThumbnail(
                                                url: article.imageURL
                                                ?? APIClient.firstImageURL(
                                                    in: article.content)
                                                ?? APIClient.firstImageURL(
                                                    in: article.excerpt))
                                        }
                                        HStack(spacing: 14) {
                                            CountLabel(text: Format.count(article.voteupCount), systemImage: "arrowtriangle.up")
                                            CountLabel(text: Format.count(article.commentCount), systemImage: "text.bubble")
                                        }
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    }
                                    .padding(.vertical, 6)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .cardRowStyle()
                                .onAppear {
                                    if article.id == articles.last?.id {
                                        Task { await loadArticles(first: false) }
                                    }
                                }
                            }
                            if articles.isEmpty && !loading {
                                EmptyStateView(text: "暂无文章")
                                    .frame(height: 120)
                                    .plainListRow()
                            }
                        } else {
                            ForEach(pinCards) { card in
                                FeedCardRow(card: card,
                                            style: otherListsFollowCard ? homeListStyle : "dashed")
                                    .feedCardRowStyle()
                                    .onAppear {
                                        if card.id == pinCards.last?.id {
                                            Task {
                                                await loadPins(first: false)
                                            }
                                        }
                                    }
                            }
                            if pinCards.isEmpty && !loading {
                                EmptyStateView(text: "暂无想法")
                                    .frame(height: 120)
                                    .plainListRow()
                            }
                        }
                        if loading {
                            LoadMoreFooter()
                                .plainListRow()
                        }
                    }
                }
                .cardListStyle()
                .refreshable { await loadAll() }
            } else if let error {
                ErrorView(message: error) { Task { await loadAll() } }
            } else {
                LoadingView()
            }
        }
        .cardPageBackground()
        .navigationTitle(member?.name ?? "用户")
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadAll() }
        .onChange(of: tab) { _, newTab in
            Task {
                if newTab == 1 && articles.isEmpty {
                    await loadArticles(first: true)
                }
                if newTab == 2 && pinCards.isEmpty {
                    await loadPins(first: true)
                }
            }
        }
    }

    private func header(_ member: Member) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                AvatarView(url: member.avatarURL, size: 64)
                VStack(alignment: .leading, spacing: 4) {
                    Text(member.name).font(.title3.bold())
                    if let headline = member.headline, !headline.isEmpty {
                        Text(headline)
                            .font(.subheadline).foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
                Spacer()
                if session.me?.profileKey != member.profileKey {
                    Button(following ? "已关注" : "关注") {
                        Task { await toggleFollow() }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(following ? Color.secondary : Theme.accent)
                    .controlSize(.small)
                }
            }
            if let desc = member.descriptionText, !desc.isEmpty {
                Text(APIClient.plainText(desc))
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            HStack(spacing: 20) {
                Button {
                    push(.relations(key: member.profileKey,
                                    name: member.name, tab: 1))
                } label: {
                    stat(Format.count(member.followerCount), "关注者")
                }
                .buttonStyle(.borderless)
                Button {
                    push(.relations(key: member.profileKey,
                                    name: member.name, tab: 0))
                } label: {
                    stat(Format.count(member.followingCount), "关注")
                }
                .buttonStyle(.borderless)
                stat(Format.count(member.voteupCount), "赞同")
                stat(Format.count(member.answerCount), "回答")
                stat(Format.count(member.articlesCount), "文章")
            }
        }
        .padding(.vertical, 6)
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.headline)
                .foregroundStyle(.primary)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func loadAll() async {
        do {
            let m = try await session.api.member(key: memberKey)
            member = m
            following = m.isFollowing
            error = nil
            await loadAnswers(first: true)
        } catch {
            if member == nil {
                self.error = (error as? APIError)?.errorDescription
                    ?? error.localizedDescription
            }
        }
    }

    private func loadAnswers(first: Bool) async {
        guard !loading else { return }
        if !first && answersEnd { return }
        loading = true
        defer { loading = false }
        do {
            let page = try await session.api.memberAnswers(
                key: memberKey, offset: first ? 0 : answersOffset)
            if first {
                answers = page.data
                answersOffset = page.data.count
            } else {
                let known = Set(answers.map(\.id))
                answers += page.data.filter { !known.contains($0.id) }
                answersOffset += page.data.count
            }
            answersEnd = page.paging?.isEnd ?? true
        } catch {
            answersEnd = true
        }
    }

    private func loadArticles(first: Bool) async {
        guard !loading else { return }
        if !first && articlesEnd { return }
        loading = true
        defer { loading = false }
        do {
            let page = try await session.api.memberArticles(
                key: memberKey, offset: first ? 0 : articlesOffset)
            if first {
                articles = page.data
                articlesOffset = page.data.count
            } else {
                let known = Set(articles.map(\.id))
                articles += page.data.filter { !known.contains($0.id) }
                articlesOffset += page.data.count
            }
            articlesEnd = page.paging?.isEnd ?? true
        } catch {
            articlesEnd = true
        }
    }

    private func loadPins(first: Bool) async {
        guard !loading else { return }
        if !first && pinsEnd { return }
        loading = true
        defer { loading = false }
        do {
            let page = try await session.api.memberPins(
                key: memberKey, offset: first ? 0 : pinsOffset)
            var cards = page.data.compactMap(APIClient.pinCard(from:))
            // 列表接口常不带视频/图片段：无缩略图的逐条拉详情补
            for i in cards.indices where cards[i].thumbnail == nil {
                let rawID = String(cards[i].id.dropFirst(4))
                if let target = try? await session.api.pin(id: rawID),
                   let rich = APIClient.pinCard(from: target) {
                    if rich.thumbnail != nil {
                        cards[i].thumbnail = rich.thumbnail
                    }
                    if rich.hasVideo { cards[i].hasVideo = true }
                    if !rich.videoStreams.isEmpty {
                        cards[i].videoStreams = rich.videoStreams
                    }
                    if let vid = rich.videoID {
                        cards[i].videoID = vid
                    }
                    if let c = rich.pinContent, !c.isEmpty {
                        cards[i].pinContent = c
                    }
                }
                if cards[i].thumbnail == nil,
                   !cards[i].hasVideo {
                    let imgs = await session.api
                        .pinWebImages(id: rawID)
                    if let first = imgs.first {
                        cards[i].thumbnail = first
                        if cards[i].pinContent?.contains(
                            "<img") != true {
                            cards[i].pinContent =
                                (cards[i].pinContent ?? "")
                                + imgs.map {
                                    "<p><img src=\"\($0)\"></p>"
                                }.joined()
                        }
                    }
                }
            }
            if first {
                pinCards = cards
                pinsOffset = page.data.count
            } else {
                let known = Set(pinCards.map(\.id))
                pinCards += cards.filter { !known.contains($0.id) }
                pinsOffset += page.data.count
            }
            pinsEnd = page.paging?.isEnd ?? true
        } catch {
            pinsEnd = true
        }
    }

    private func toggleFollow() async {
        guard session.requireLogin() else { return }
        let target = !following
        following = target
        do {
            try await session.api.followMember(key: memberKey, follow: target)
        } catch {
            following = !target
            session.showToast("操作失败")
        }
    }
}

/// 「我的」页设置入口目的地（按钮+navigationDestination，
/// 避免 NavigationLink 的系统箭头落在卡片外）。
enum SettingsDest: String, Identifiable {
    case general, appearance, content
    var id: String { rawValue }
}

struct MeView: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.pushRoute) private var push
    /// 设置开关：显示搜索历史（默认开）。
    @AppStorage("showSearchHistory") private var showSearchHistory = true
    /// 设置开关：显示热榜（默认开）。关时首页只剩推荐/关注。
    @AppStorage("showHotList") private var showHotList = true
    /// 缓存上限（MB，0 不限制），超过自动清理。
    @AppStorage(CacheManager.limitKey) private var cacheLimitMB = 500
    /// 设置开关：「我的」页 banner 图（默认开）。关时只显示头像+名称行。
    @AppStorage("showMeBanner") private var showMeBanner = true
    @AppStorage("homeListStyle") private var homeListStyle = "dashed"
    /// 设置开关：记录浏览历史（默认开）。
    @AppStorage(BrowseHistory.enabledKey)
    private var recordBrowseHistory = true
    /// 设置开关：回答翻页时震动（默认开）。
    @AppStorage("answerSwitchHaptic")
    private var answerSwitchHaptic = true
    /// 设置开关：处理 zhihu:// 跳转（默认开）。
    @AppStorage("handleZhihuScheme")
    private var handleZhihuScheme = true
    @State private var cacheSize: Int64?
    @State private var showClearCacheConfirm = false
    @State private var clearingCache = false
    @State private var showLogoutConfirm = false
    /// 设置：默认收藏夹（收藏时先入此夹），空为未设置。
    @AppStorage(DefaultCollection.idKey)
    private var defaultCollectionID = ""
    @AppStorage(DefaultCollection.nameKey)
    private var defaultCollectionName = ""
    @State private var settingsDest: SettingsDest?
    @State private var collectionFolders: [CollectionFolder] = []
    @State private var loadingCollections = false

    var body: some View {
        List {
            if let me = session.me, session.isLoggedIn {
                Section {
                    if showMeBanner {
                    // 官方 App「我的」页同款 banner 图（账号 cover_url），
                    // 头像和名称叠在 banner 左下角；名称后加三角符号，
                    // 点名称进个人页。
                    ZStack(alignment: .bottomLeading) {
                        banner(me)
                        LinearGradient(
                            colors: [.clear, .black.opacity(0.45)],
                            startPoint: .center, endPoint: .bottom)
                            .frame(height: 190)
                        HStack(spacing: 12) {
                            AvatarView(url: me.avatarURL, size: 40)
                                .overlay(
                                    Circle().stroke(.white, lineWidth: 2))
                            Button {
                                let key = me.profileKey
                                if !key.isEmpty {
                                    push(.member(key: key))
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 4) {
                                        Text(me.name)
                                            .font(.headline)
                                            .foregroundStyle(.white)
                                        Image(systemName:
                                                "arrowtriangle.right.fill")
                                            .font(.caption2)
                                            .foregroundStyle(
                                                .white.opacity(0.9))
                                    }
                                    if let headline = me.headline,
                                       !headline.isEmpty {
                                        Text(headline)
                                            .font(.caption)
                                            .foregroundStyle(
                                                .white.opacity(0.85))
                                            .lineLimit(1)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            Spacer()
                        }
                        .padding(.horizontal, 28)
                        .padding(.bottom, 14)
                    }
                    .clipShape(RoundedRectangle(
                        cornerRadius: homeListStyle == "card" ? 12 : 0))
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    } else {
                        // banner 关：简单头像+名称行，点进个人页入口保留
                        Button {
                            let key = me.profileKey
                            if !key.isEmpty {
                                push(.member(key: key))
                            }
                        } label: {
                            HStack(spacing: 12) {
                                AvatarView(url: me.avatarURL, size: 44)
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 4) {
                                        Text(me.name)
                                            .font(.headline)
                                            .foregroundStyle(.primary)
                                        Image(systemName:
                                                "arrowtriangle.right.fill")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    if let headline = me.headline,
                                       !headline.isEmpty {
                                        Text(headline)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                Section {
                    notificationRow
                    Button {
                        push(.collections)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "star")
                                .foregroundStyle(Color.orange)
                                .frame(width: 24)
                            Text("我的收藏夹")
                                .foregroundStyle(.primary)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    historyRow
                }
            } else {
                Section {
                    VStack(spacing: 14) {
                        Image(systemName: "person.crop.circle.badge.questionmark")
                            .font(.system(size: 48))
                            .foregroundStyle(.secondary)
                        Text(session.state == .checking
                             ? "正在恢复登录状态…" : "游客模式浏览中")
                            .font(.headline)
                        Text("登录后可看关注动态、赞同、收藏、评论")
                            .font(.caption).foregroundStyle(.secondary)
                        Button("登录知乎") {
                            session.showLogin = true
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.accent)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
                }
            }
            if !session.isLoggedIn {
                Section {
                    notificationRow
                    historyRow
                }
            }
            Section("设置") {
                settingsEntryRow("通用", icon: "gearshape",
                                 dest: .general)
                settingsEntryRow("外观", icon: "paintpalette",
                                 dest: .appearance)
                settingsEntryRow("内容", icon: "doc.text",
                                 dest: .content)
            }
            // 退出登录放最下边，避免在收藏夹附近误触
            if session.isLoggedIn {
                Section {
                    Button(role: .destructive) {
                        showLogoutConfirm = true
                    } label: {
                        settingsRow("退出登录",
                                    icon: "rectangle.portrait.and.arrow.right")
                    }
                }
            }
        }
        // 卡片视图关：空白底 + 分割线，banner 顶到屏幕边缘；
        // 开：系统分组卡片样式。
        .modifier(ProfileListStyle(topEdge: true, grouped: true))
        .onChange(of: settingsDest) { _, dest in
            FloatingTrayStore.shared.settingsActive = dest != nil
        }
        .navigationDestination(item: $settingsDest) { dest in
            switch dest {
            case .general: GeneralSettingsView()
            case .appearance: AppearanceSettingsView()
            case .content: ContentSettingsView()
            }
        }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            cacheSize = await Task.detached {
                CacheManager.totalSize()
            }.value
        }
        .task(id: session.state) {
            await session.refreshMe()
        }
        .task(id: session.isLoggedIn) {
            await loadCollectionFolders()
        }
        .confirmationDialog("清除缓存？", isPresented: $showClearCacheConfirm,
                            titleVisibility: .visible) {
            Button("清除", role: .destructive) {
                Task { await clearCache() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将清除图片、接口和信息流快照缓存，不影响登录状态、搜索历史和设置。")
        }
        .confirmationDialog("退出登录？", isPresented: $showLogoutConfirm,
                            titleVisibility: .visible) {
            Button("退出登录", role: .destructive) {
                Task { await session.logout() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("退出后需要重新登录才能看关注动态和收藏夹。")
        }
    }

    private func settingsEntryRow(_ title: String, icon: String,
                                  dest: SettingsDest) -> some View {
        Button {
            settingsDest = dest
        } label: {
            HStack(spacing: 12) {
                settingsRow(title, icon: icon)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    func settingsRow(_ title: String,
                             icon: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(Theme.accent)
                .frame(width: 24)
            Text(title)
                .foregroundStyle(.primary)
        }
    }

    private var notificationRow: some View {
        Button {
            if session.requireLogin() {
                push(.notifications)
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "bell")
                    .foregroundStyle(Theme.accent)
                    .frame(width: 24)
                Text("通知")
                    .foregroundStyle(.primary)
                Spacer()
                if session.isLoggedIn,
                   let count = session.me?.unreadNotificationCount,
                   count > 0 {
                    Text(count > 99 ? "99+" : "\(count)")
                        .font(.caption.bold())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.red, in: Capsule())
                }
                Image(systemName: "chevron.right")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var historyRow: some View {
        Button {
            push(.history)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "clock.arrow.circlepath")
                    .foregroundStyle(Theme.accent)
                    .frame(width: 24)
                Text("浏览历史")
                    .foregroundStyle(.primary)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// 加载收藏夹列表供「默认收藏夹」选择（只拉第一页 20 个）。
    private func loadCollectionFolders() async {
        guard session.isLoggedIn, !loadingCollections else { return }
        loadingCollections = true
        defer { loadingCollections = false }
        await session.ready()
        if session.me == nil { await session.refreshMe() }
        guard let key = session.me?.profileKey, !key.isEmpty else {
            return
        }
        if let page = try? await session.api.myCollections(
            userKey: key, offset: 0) {
            collectionFolders = page.data.filter { !$0.id.isEmpty }
            // 已选夹改过名时同步显示名
            if let current = collectionFolders.first(
                where: { $0.id == defaultCollectionID }) {
                defaultCollectionName = current.title
            }
        }
    }

    /// banner 图：有 cover_url 显示图片，没有用知乎蓝渐变兜底。
    @ViewBuilder
    private func banner(_ me: Member) -> some View {
        if let cover = me.coverURL, !cover.isEmpty,
           let url = URL(string: cover) {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().scaledToFill()
                default:
                    bannerFallback
                }
            }
            .frame(height: 190)
            .frame(maxWidth: .infinity)
            .clipped()
        } else {
            bannerFallback
                .frame(height: 190)
                .frame(maxWidth: .infinity)
        }
    }

    private var bannerFallback: some View {
        LinearGradient(
            colors: [Theme.accent, Theme.accent.opacity(0.55)],
            startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    private func clearCache() async {
        guard !clearingCache else { return }
        clearingCache = true
        let freed = await CacheManager.clear(api: session.api)
        cacheSize = await Task.detached {
            CacheManager.totalSize()
        }.value
        clearingCache = false
        session.showToast("已清除缓存（释放 \(CacheManager.format(freed))）")
    }
}

/// 过滤与推荐：屏蔽推广营销内容 + 低质量内容过滤，默认全开。
/// 过滤只作用于推荐流，关注流与热榜不过滤。
/// 相似选项归为一个卡片（Section），注释作组尾注。
struct FilterSettingsView: View {
    @AppStorage(FeedFilterKeys.blockPaid) private var blockPaid = true
    @AppStorage(FeedFilterKeys.blockAdPlatform)
    private var blockAdPlatform = true
    @AppStorage(FeedFilterKeys.blockZhihuSchool)
    private var blockZhihuSchool = true
    @AppStorage(FeedFilterKeys.blockWeChat) private var blockWeChat = true
    @AppStorage(FeedFilterKeys.blockLabeled) private var blockLabeled = true
    @AppStorage(FeedFilterKeys.blockOrgAuthor)
    private var blockOrgAuthor = true
    @AppStorage(FeedFilterKeys.blockAdvertiser)
    private var blockAdvertiser = true
    @AppStorage(FeedFilterKeys.enableQuality)
    private var enableQuality = true
    @AppStorage(FeedFilterKeys.qualityLevel)
    private var qualityLevel = "standard"

    var body: some View {
        Section {
            filterToggle("知乎盐选付费内容", isOn: $blockPaid)
            filterToggle("知乎广告平台推广", isOn: $blockAdPlatform)
            filterToggle("知乎学堂课程卡片", isOn: $blockZhihuSchool)
            filterToggle("微信公众号引流文章", isOn: $blockWeChat)
            filterToggle("带推广标记的内容", isOn: $blockLabeled)
            filterToggle("机构号发布的内容", isOn: $blockOrgAuthor)
            filterToggle("广告主发布的内容", isOn: $blockAdvertiser)
        }
        Section {
            filterToggle("启用质量过滤", isOn: $enableQuality)
            Picker(selection: $qualityLevel) {
                Text("宽松").tag("loose")
                Text("标准").tag("standard")
                Text("严格").tag("strict")
            } label: {
                Text("过滤强度")
            }
            .disabled(!enableQuality)
        } footer: {
            Text("推广屏蔽与质量过滤仅作用于推荐流，关注流与热榜不过滤。修改后下拉刷新信息流生效。")
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
    }

    private func filterToggle(_ title: String,
                              isOn: Binding<Bool>) -> some View {
        Toggle(title, isOn: isOn)
            .tint(Theme.accent)
    }
}

/// 外观设置：主题、正文字号、「我的」banner 图开关。
struct AppearanceSettingsView: View {
    /// 外观：system 跟随系统 / light 浅色 / dark 深色。
    @AppStorage("appearance") private var appearance = "system"
    /// 正文字号系数（小 0.9 / 标准 1.0 / 大 1.12 / 特大 1.25）。
    @AppStorage(ReadingFont.scaleKey) private var fontScale = 1.0
    /// 「我的」页 banner 图开关（默认开）。
    @AppStorage("showMeBanner") private var showMeBanner = true
    /// 首页信息流：dashed 虚线列表（默认）/ card 卡片。
    @AppStorage("homeListStyle") private var homeListStyle = "dashed"
    @AppStorage("otherListsFollowCard")
    private var otherListsFollowCard = true

    var body: some View {
        List {
            Section {
                Picker("主题", selection: $appearance) {
                    Text("跟随系统").tag("system")
                    Text("浅色").tag("light")
                    Text("深色").tag("dark")
                }
                Picker("正文字号", selection: $fontScale) {
                    Text("小").tag(0.9)
                    Text("标准").tag(1.0)
                    Text("大").tag(1.12)
                    Text("特大").tag(1.25)
                }
            } footer: {
                Text("知简正文字号预览，回答与评论按此大小显示。")
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
            Section {
                Toggle("卡片视图", isOn: Binding(
                    get: { homeListStyle == "card" },
                    set: { homeListStyle = $0 ? "card" : "dashed" }))
                    .tint(Theme.accent)
                Toggle("其他列表跟随卡片视图",
                       isOn: $otherListsFollowCard)
                    .tint(Theme.accent)
                    .disabled(homeListStyle != "card")
            } footer: {
                Text("卡片视图打开时首页信息流和「我的」页为卡片样式，关掉为空白底分割线。其他列表（问题页回答、评论、收藏夹、浏览历史、通知、关注/粉丝、搜索结果、用户主页、浮窗）跟随开关打开时与卡片视图一致，关掉时保持空白底分割线。")
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
            Section {
                Toggle("「我的」banner 图", isOn: $showMeBanner)
                    .tint(Theme.accent)
            } footer: {
                Text("关掉后「我的」页顶部只显示头像和名称，不显示 banner 图。")
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
        }
        .modifier(ProfileListStyle(grouped: true))
        .navigationTitle("外观")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// 关于（在「通用」里直接展开）：版本、协议与声明。
struct AboutView: View {
    private var versionText: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "0.1.0"
        let build = info?["CFBundleVersion"] as? String ?? ""
        return build.isEmpty ? version : "\(version) (\(build))"
    }

    var body: some View {
        Section {
            LabeledContent("版本", value: versionText)
            LabeledContent("协议", value: "GPL-3.0")
        } footer: {
            Text("知简是第三方开源客户端，与知乎官方无关。接口逻辑参考 huamurui/zhihu-minus-minus。只看不发：不提供写回答、文章、想法与发评论等创作功能，专注阅读；赞同、收藏、关注等轻互动保留。简洁优先：界面与功能做减法，不堆砌入口，不打扰阅读。")
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
    }
}

/// 视频设置：默认清晰度 + 是否自动播放；GIF 动图自动播放开关也在此。
struct VideoSettingsView: View {
    @AppStorage(VideoSettingsKeys.quality)
    private var quality = "hd"
    @AppStorage(VideoSettingsKeys.autoplay)
    private var autoplay = false
    @AppStorage(GIFSettingsKeys.autoplay)
    private var gifAutoplay = true

    var body: some View {
        Section {
            Picker("默认清晰度", selection: $quality) {
                Text("1080p").tag("fhd")
                Text("720p").tag("hd")
                Text("480p").tag("sd")
                Text("流畅").tag("ld")
            }
            Toggle("自动播放", isOn: $autoplay)
                .tint(Theme.accent)
            Toggle("GIF 自动播放", isOn: $gifAutoplay)
                .tint(Theme.accent)
        } footer: {
            Text("打开视频页时按默认清晰度播放；该清晰度不存在时自动用最接近的。播放页里临时切换清晰度会同步更新这里。关闭自动播放后需点按播放。正文、想法与评论里的 GIF 动图自动循环播放；关闭后只显示静态首帧。")
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
    }
}

/// 列表样式：卡片视图时 insetGrouped（相似选项归为一个卡片）；
/// 关时空白底+实线分割（「我的」页 banner 顶到边缘）。
struct ProfileListStyle: ViewModifier {
    var card: Bool? = nil
    var topEdge = false
    /// 设置页：相似选项归为一个卡片（Section 分组）。
    var grouped = false
    @AppStorage("homeListStyle") private var homeListStyle = "dashed"
    @ViewBuilder
    func body(content: Content) -> some View {
        if (card ?? (homeListStyle == "card")) && grouped {
            content.listStyle(.insetGrouped)
        } else if card ?? (homeListStyle == "card") {
            content
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .background(Theme.pageBackground)
        } else if topEdge {
            content
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .background(Color(uiColor: .systemBackground))
                .ignoresSafeArea(edges: .top)
        } else {
            content
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .background(Color(uiColor: .systemBackground))
        }
    }
}

/// 设置二级菜单：通用。
private struct GeneralSettingsView: View {
    @AppStorage("answerSwitchHaptic")
    private var answerSwitchHaptic = true
    @AppStorage("handleZhihuScheme")
    private var handleZhihuScheme = true

    var body: some View {
        List {
            Section {
                Toggle("回答切换震动", isOn: $answerSwitchHaptic)
                    .tint(Theme.accent)
                Toggle("zhihu:// 跳转到知简",
                       isOn: $handleZhihuScheme)
                    .tint(Theme.accent)
            } footer: {
                Text("知简认领了 zhihu:// 协议：手机没装知乎官方 App 时，其他 App/网页里的 zhihu:// 跳转会打开知简。装了官方 App 时由系统决定打开哪个，知简无法保证。关闭后，跳到知简的 zhihu:// 链接将不处理。")
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
            StorageSettingsView()
            AboutView()
        }
        .modifier(ProfileListStyle(grouped: true))
        .navigationTitle("通用")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// 存储（在「通用」里直接展开）：缓存上限 + 清除缓存。
private struct StorageSettingsView: View {
    @Environment(SessionStore.self) private var session
    @AppStorage(CacheManager.limitKey) private var cacheLimitMB = 500
    @State private var cacheSize: Int64?
    @State private var clearing = false
    @State private var showConfirm = false

    var body: some View {
        Section {
            Picker("缓存上限", selection: $cacheLimitMB) {
                Text("100 MB").tag(100)
                Text("200 MB").tag(200)
                Text("500 MB").tag(500)
                Text("1 GB").tag(1024)
                Text("2 GB").tag(2048)
                Text("不限制").tag(0)
            }
            .onChange(of: cacheLimitMB) { _, _ in
                Task {
                    await CacheManager.enforceLimit(api: session.api)
                    cacheSize = await Task.detached {
                        CacheManager.totalSize()
                    }.value
                }
            }
            Button {
                showConfirm = true
            } label: {
                HStack {
                    Text("清除缓存")
                        .foregroundStyle(.primary)
                    Spacer()
                    if clearing {
                        ProgressView()
                    } else if let cacheSize {
                        Text(CacheManager.format(cacheSize))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .disabled(clearing)
            .task {
                cacheSize = await Task.detached {
                    CacheManager.totalSize()
                }.value
            }
            .confirmationDialog("清除缓存？", isPresented: $showConfirm,
                                titleVisibility: .visible) {
                Button("清除", role: .destructive) {
                    Task {
                        clearing = true
                        _ = await CacheManager.clear(api: session.api)
                        cacheSize = await Task.detached {
                            CacheManager.totalSize()
                        }.value
                        clearing = false
                    }
                }
                Button("取消", role: .cancel) {}
            }
        }
    }
}

/// 设置二级菜单：内容（记录/显示 + 过滤与推荐 + 视频与 GIF）。
private struct ContentSettingsView: View {
    @AppStorage("showSearchHistory") private var showSearchHistory = true
    @AppStorage("showHotList") private var showHotList = true
    @AppStorage(BrowseHistory.enabledKey)
    private var recordBrowseHistory = true
    @AppStorage(FeedFilterKeys.longPressUninterested)
    private var longPressUninterested = true

    var body: some View {
        List {
            Section {
                Toggle("记录浏览历史", isOn: $recordBrowseHistory)
                    .tint(Theme.accent)
                Toggle("显示热榜", isOn: $showHotList)
                    .tint(Theme.accent)
                Toggle("显示搜索历史", isOn: $showSearchHistory)
                    .tint(Theme.accent)
                Toggle("长按不感兴趣", isOn: $longPressUninterested)
                    .tint(Theme.accent)
            } footer: {
                Text("开启长按不感兴趣后，长按信息流卡片可标记不感兴趣，减少相似推荐。")
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
            FilterSettingsView()
            VideoSettingsView()
        }
        .modifier(ProfileListStyle(grouped: true))
        .navigationTitle("内容")
        .navigationBarTitleDisplayMode(.inline)
    }
}
