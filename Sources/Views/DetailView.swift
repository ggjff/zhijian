import SwiftUI
import UIKit

/// 收藏成功后的浮窗：「已收藏到「X」· 选择收藏夹」，
/// 点按打开收藏夹选择面板，不点 3 秒自动消失（计时在调用方）。
struct CollectPopupView: View {
    let folderName: String
    var onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 6) {
                Image(systemName: "star.fill")
                    .foregroundStyle(Color.orange)
                Text("已收藏到「\(folderName)」")
                    .lineLimit(1)
                Text("·")
                    .foregroundStyle(.secondary)
                Text("选择收藏夹")
                    .foregroundStyle(Theme.accent)
                    .fontWeight(.semibold)
            }
            .font(.subheadline)
            .foregroundStyle(.primary)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(.ultraThinMaterial, in: Capsule())
            .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("已收藏到\(folderName)，点按选择收藏夹")
    }
}

/// 详情页正文底部操作行：赞同 / 收藏 / 评论（随正文滚动，位于内容末尾）
struct DetailActionBar: View {
    var voteCount: Int = 0
    var voted: Bool = false
    /// 回答页不显示点赞，该位置留空
    var hideVote: Bool = false
    var collected: Bool
    var commentCount: Int
    var onVote: () -> Void = {}
    var onCollect: () -> Void
    var onComments: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 24) {
            if !hideVote {
                Button(action: onVote) {
                    CountLabel(text: Format.count(voteCount), systemImage: voted ? "arrowtriangle.up.fill" : "arrowtriangle.up")
                }
                .foregroundStyle(voted ? Theme.accent : .primary)
            }
            Button(action: onCollect) {
                Label(collected ? "已收藏" : "收藏",
                      systemImage: collected ? "star.fill" : "star")
            }
            .foregroundStyle(collected ? Color.orange : .primary)
            Spacer()
            Button(action: onComments) {
                CountLabel(text: Format.count(commentCount), systemImage: "text.bubble")
            }
            .foregroundStyle(.primary)
            }
            .font(.subheadline)
            .padding(.vertical, 12)
        }
    }
}

struct AuthorHeader: View {
    let author: Author?
    var time: Int = 0
    /// 回答页作者栏右侧显示关注/取关按钮（文章/想法不显示）。
    var showFollowButton = false
    @Environment(\.pushRoute) private var push
    @Environment(SessionStore.self) private var session
    @State private var following = false
    @State private var followBusy = false

    var body: some View {
        if let author {
            HStack(spacing: 10) {
                Button {
                    if let key = author.profileKey {
                        push(.member(key: key))
                    }
                } label: {
                    HStack(spacing: 10) {
                        AvatarView(url: author.avatarURL, size: 40)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(author.name).font(.subheadline.bold())
                            if let headline = author.headline,
                               !headline.isEmpty {
                                Text(headline)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            } else if time > 0 {
                                Text(Format.time(time))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Spacer()
                if showFollowButton, !author.id.isEmpty,
                   author.id != session.me?.id {
                    Button {
                        Task { await toggleFollow(author) }
                    } label: {
                        Text(following ? "已关注" : "关注")
                            .font(.caption.bold())
                            .foregroundStyle(following
                                ? Color.secondary : Color.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(
                                following
                                    ? Color.secondary.opacity(0.15)
                                    : Theme.accent,
                                in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(followBusy)
                }
            }
            .onAppear { following = author.isFollowing }
            .onChange(of: author.id) { _, _ in
                following = author.isFollowing
            }
        }
    }

    private func toggleFollow(_ author: Author) async {
        guard session.requireLogin(), !followBusy,
              let key = author.profileKey else { return }
        followBusy = true
        let target = !following
        following = target
        do {
            try await session.api.followMember(key: key, follow: target)
            session.showToast(target ? "已关注" : "已取消关注")
        } catch {
            following = !target
            session.showToast(target ? "关注失败" : "取消关注失败")
        }
        followBusy = false
    }
}

/// 回答详情：同问题回答左右滑动切换（左滑下一个、右滑上一个）。
struct AnswerDetailView: View {
    let answerID: String
    var questionTitle: String?
    var context: AnswerContext?
    @Environment(SessionStore.self) private var session
    @Environment(\.pushRoute) private var push
    @State private var ids: [String]
    @State private var index: Int
    @State private var questionID: String?
    @State private var sortBy: String
    @State private var offset: Int
    @State private var isEnd: Bool
    @State private var total: Int
    @State private var sequenceReady: Bool
    @State private var loadingMore = false
    @State private var loadedQuestionTitle: String?
    /// 标题栏折叠状态：刚进入完整显示，上滑看正文后最多两行。
    @State private var titleCollapsed = false
    /// 上下切换回答的方向：1 下一个（自下而上），-1 上一个。
    @State private var switchDirection = 1
    /// 边缘下滑按钮的纵向位置（0~1，可拖到屏幕边缘任意位置，记住位置）。
    @AppStorage("nextAnswerButtonY") private var nextButtonY = 0.75
    @State private var nextButtonDragY: CGFloat?

    init(answerID: String, questionTitle: String? = nil,
         context: AnswerContext? = nil) {
        self.answerID = answerID
        self.questionTitle = questionTitle
        self.context = context
        if let context, !context.answerIDs.isEmpty {
            _ids = State(initialValue: context.answerIDs)
            _index = State(initialValue:
                min(max(context.index, 0), context.answerIDs.count - 1))
            _offset = State(initialValue: context.loadedCount > 0
                ? context.loadedCount : context.answerIDs.count)
            _isEnd = State(initialValue: context.isEnd)
            _sequenceReady = State(initialValue: true)
        } else {
            _ids = State(initialValue: [answerID])
            _index = State(initialValue: 0)
            _offset = State(initialValue: 0)
            _isEnd = State(initialValue: false)
            _sequenceReady = State(initialValue: false)
        }
        _questionID = State(initialValue: context?.questionID)
        _sortBy = State(initialValue: context?.sortBy ?? "default")
        _total = State(initialValue: context?.totalCount ?? 0)
    }

    /// 顶部标题显示问题本身；未加载到问题时先用「回答」占位。
    private var navTitle: String {
        if let loadedQuestionTitle, !loadedQuestionTitle.isEmpty {
            return loadedQuestionTitle
        }
        if let questionTitle, !questionTitle.isEmpty {
            return questionTitle
        }
        return "回答"
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            // 上下滑动切换回答：正文滚到底继续上滑看下一个，
            // 滚到顶继续下拉看上一个（见 AnswerPageView 边缘检测）。
            GeometryReader { geo in
            ZStack {
                AnswerPageView(
                    answerID: ids[index],
                    pageText: ids.count > 1
                        ? (total > 0 ? "\(index + 1) / \(total)"
                                     : "第 \(index + 1) 个回答")
                        : nil,
                    onScrollDistance: { distance in
                        updateTitleCollapse(scrollDistance: distance)
                    },
                    nextAnswerID: index + 1 < ids.count
                        ? ids[index + 1] : nil,
                    isLastAnswer: isEnd && index >= ids.count - 1,
                    onPullNext: { goNext() },
                    onPullPrevious: { goPrevious() },
                    onLoaded: { answer in
                        if let title = answer.question?.title,
                           !title.isEmpty {
                            loadedQuestionTitle = title
                        }
                        if ids[index] == answerID, questionID == nil,
                           let qid = answer.question?.id, !qid.isEmpty {
                            questionID = qid
                            Task { await prepareSequence() }
                        }
                    })
                    .id(ids[index])
                    .transition(.move(
                        edge: switchDirection > 0 ? .bottom : .top)
                        .combined(with: .opacity))
                // 屏幕右边缘下滑按钮：点按看下一个回答，长回答不用滑到底；
                // 可上下拖到边缘任意位置，位置记住。
                if index < ids.count - 1 || !isEnd {
                    nextAnswerButton(containerHeight: geo.size.height)
                        .position(
                            x: geo.size.width - 34,
                            y: nextButtonDragY
                                ?? (40 + CGFloat(nextButtonY)
                                    * max(0, geo.size.height - 80)))
                }
            }
            }
        }
        .background(Theme.pageBackground)
        .toolbarVisibility(.hidden, for: .navigationBar)
        // 系统右划返回：跟手视差、露出上一页（自绘位移会露白底）
        .enableInteractivePop()
        .toolbarVisibility(.hidden, for: .tabBar)
        .task { await prepareSequence() }
        .onChange(of: index) { _, newIndex in
            if newIndex >= ids.count - 3 {
                Task { await loadMore() }
            }
        }
    }

    /// 自绘顶部栏：只显示问题标题（返回靠左边缘右滑），标题可多行向下展开，
    /// 不用系统导航栏 principal（多行会溢出导航栏、压到状态栏）。
    /// 刚进入完整显示，上滑看正文后折叠为最多两行，点标题进问题页。
    private var header: some View {
        HStack(alignment: .top, spacing: 2) {
            Button {
                if let questionID, !questionID.isEmpty {
                    push(.question(id: questionID))
                }
            } label: {
                Text(navTitle)
                    .font(titleCollapsed || navTitle.count > 36
                          ? .subheadline.weight(.semibold)
                          : .headline.weight(.bold))
                    .foregroundStyle(.primary)
                    .lineLimit(titleCollapsed ? 2 : nil)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }

    /// 下一个回答；已到已加载末尾且还有更多时先加载再切。
    private func goNext() {
        if index < ids.count - 1 {
            switchDirection = 1
            titleCollapsed = false
            withAnimation(.spring(response: 0.4, dampingFraction: 0.9)) { index += 1 }
        } else if !isEnd {
            Task {
                await loadMore()
                if index < ids.count - 1 {
                    switchDirection = 1
                    titleCollapsed = false
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.9)) {
                        index += 1
                    }
                }
            }
        }
    }

    /// 上一个回答。
    private func goPrevious() {
        guard index > 0 else { return }
        switchDirection = -1
        titleCollapsed = false
        withAnimation(.spring(response: 0.4, dampingFraction: 0.9)) { index -= 1 }
    }

    /// 边缘下滑按钮：点按下一个回答，上下拖动改变位置。
    private func nextAnswerButton(containerHeight: CGFloat) -> some View {
        Image(systemName: "chevron.down")
            .font(.body.weight(.semibold))
            .foregroundStyle(.white)
            .frame(width: 44, height: 44)
            .background(Theme.accent.opacity(0.9), in: Circle())
            .shadow(color: .black.opacity(0.2), radius: 4, y: 2)
            .contentShape(Circle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if abs(value.translation.height) > 6 {
                            let base = 40 + CGFloat(nextButtonY)
                                * max(0, containerHeight - 80)
                            nextButtonDragY = min(
                                max(40, base + value.translation.height),
                                max(40, containerHeight - 40))
                        }
                    }
                    .onEnded { value in
                        if abs(value.translation.height) <= 6,
                           abs(value.translation.width) <= 6 {
                            goNext()
                        } else if let y = nextButtonDragY {
                            let range = max(1, containerHeight - 80)
                            nextButtonY = Double(
                                min(max(0, (y - 40) / range), 1))
                        }
                        nextButtonDragY = nil
                    })
    }

    /// 上滑一段距离后折叠标题，回到顶部再展开完整标题。
    /// 展开/折叠阈值拉开，避免标题栏高度变化时来回跳。
    private func updateTitleCollapse(scrollDistance: CGFloat) {
        if scrollDistance > 56, !titleCollapsed {
            titleCollapsed = true
        } else if scrollDistance < 6, titleCollapsed {
            titleCollapsed = false
        }
    }

    /// 独立打开（信息流/搜索/主页）时拉取同问题回答序列并定位当前回答。
    private func prepareSequence() async {
        guard !sequenceReady, let questionID, !questionID.isEmpty else { return }
        sequenceReady = true
        var fetched: [String] = []
        var fetchedOffset = 0
        var end = false
        // 最多拉 3 页找当前回答，避免为定位刷太多请求
        for _ in 0..<3 {
            do {
                let page = try await session.api.questionAnswers(
                    id: questionID, offset: fetchedOffset, sortBy: sortBy)
                let known = Set(fetched)
                fetched += page.data.map(\.id).filter {
                    !$0.isEmpty && !known.contains($0)
                }
                fetchedOffset += page.data.count
                end = page.paging?.isEnd ?? true
                if let totals = page.paging?.totals, totals > 0 {
                    total = totals
                }
                if fetched.contains(answerID) || end || page.data.isEmpty {
                    break
                }
            } catch {
                break
            }
        }
        guard !fetched.isEmpty else { return }
        offset = fetchedOffset
        isEnd = end
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            if let pos = fetched.firstIndex(of: answerID) {
                ids = fetched
                index = pos
            } else {
                // 当前回答不在前几页：当前置顶，后面接热门回答序列
                ids = [answerID] + fetched.filter { $0 != answerID }
                index = 0
            }
        }
    }

    private func loadMore() async {
        guard sequenceReady, !loadingMore, !isEnd,
              let questionID, !questionID.isEmpty else { return }
        loadingMore = true
        defer { loadingMore = false }
        do {
            let page = try await session.api.questionAnswers(
                id: questionID, offset: offset, sortBy: sortBy)
            let known = Set(ids)
            ids += page.data.map(\.id).filter {
                !$0.isEmpty && !known.contains($0)
            }
            offset += page.data.count
            isEnd = page.paging?.isEnd ?? true
            if let totals = page.paging?.totals, totals > 0 {
                total = totals
            }
        } catch {
            isEnd = true
        }
    }
}

/// 单个回答页（分页容器中的一页），状态独立。
struct AnswerPageView: View {
    let answerID: String
    /// 页码（如「2 / 548」），小字显示在 IP 属地右边
    var pageText: String? = nil
    /// 是否在当前页 ±1 范围内；范围外不发请求，避免一次拉太多
    var isNear: Bool = true
    /// 是否为当前页；只有当前页的滚动位置驱动标题栏折叠
    var isCurrent: Bool = true
    var onScrollDistance: ((CGFloat) -> Void)?
    /// 正文滚到底继续上滑 / 滚到顶继续下拉，切换上/下一个回答
    /// 下一个回答 ID；底部露出其预览，上拉自然接上（官方 App 同款）
    var nextAnswerID: String? = nil
    /// 是否已是最后一个回答（序列到底且无更多）
    var isLastAnswer: Bool = false
    var onPullNext: (() -> Void)?
    var onPullPrevious: (() -> Void)?
    var onLoaded: ((Answer) -> Void)?
    @Environment(SessionStore.self) private var session
    @Environment(\.pushRoute) private var push
    @State private var answer: Answer?
    @State private var error: String?
    @State private var collected = false
    /// 浮动菜单里的赞同状态（回答页底部栏不显示点赞，状态只供菜单用）
    @State private var voted = false
    @State private var voteCount = 0
    @State private var showCollectionPicker = false
    /// 收藏浮窗显示的夹名；nil 不显示，3 秒自动消失
    @State private var collectPopupName: String?
    @State private var collectPopupTask: Task<Void, Never>?
    @State private var lastScrollDistance: CGFloat = 0
    @State private var edgeTriggered = false
    /// 下一个回答预览（作者+摘要），底部露出
    @State private var nextPreview: Answer?

    private struct ScrollEdge: Equatable {
        var distance: CGFloat = 0
        var topPull: CGFloat = 0
        var bottomPull: CGFloat = 0
    }

    var body: some View {
        Group {
            if let answer {
                // GeometryReader 拿到容器高度，给滚动内容设最小高度
                // （容器高 +1）：短回答也能上下 overscroll 触发切换，
                // 不会因为内容太短拉不动。
                GeometryReader { geo in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        // 作者行+正文，平铺显示；操作走右下角浮动胶囊。
                        VStack(alignment: .leading, spacing: 16) {
                            // 问题标题只在顶部标题栏显示，正文不再重复
                            AuthorHeader(author: answer.author, time: answer.createdTime,
                                         showFollowButton: true)
                            RichTextView(html: answer.content) { url in
                                LinkOpener(push: push).open(url)
                            }
                            // IP 属地行：页码小字紧跟在属地右边；
                            // 无属地时页码单独占该行，保持布局稳定
                            if (answer.ipInfo?.isEmpty == false)
                                || pageText != nil {
                                HStack(spacing: 8) {
                                    if let ip = answer.ipInfo, !ip.isEmpty {
                                        Text(ip)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    if let pageText {
                                        Text(pageText)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .monospacedDigit()
                                            .fixedSize(horizontal: true,
                                                       vertical: false)
                                    }
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                        // 短回答时把预览推到屏幕底部边缘露出，
                        // 长回答时只留一段间距
                        Spacer(minLength: 32)
                        nextPeek
                    }
                    // 比容器高一截：短回答时下一个回答预览只露出
                    // 上半截在底部边缘，上滑自然接上
                    .frame(minHeight: geo.size.height + 90,
                           alignment: .topLeading)
                }
                .scrollBounceBehavior(.always)
                .onScrollGeometryChange(for: ScrollEdge.self) { geometry in
                    // 距顶部的滚动距离：停在顶部时为 0
                    let distance = geometry.contentOffset.y
                        + geometry.contentInsets.top
                    let maxDistance = max(
                        0, geometry.contentSize.height
                            - geometry.containerSize.height)
                    return ScrollEdge(
                        distance: distance,
                        topPull: max(0, -distance),
                        bottomPull: max(0, distance - maxDistance))
                } action: { _, edge in
                    lastScrollDistance = edge.distance
                    if isCurrent {
                        onScrollDistance?(edge.distance)
                    }
                    if edge.topPull < 10, edge.bottomPull < 10 {
                        edgeTriggered = false
                    } else if !edgeTriggered, edge.bottomPull > 50 {
                        edgeTriggered = true
                        onPullNext?()
                    } else if !edgeTriggered, edge.topPull > 50 {
                        edgeTriggered = true
                        onPullPrevious?()
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    // 只在当前页显示，避免上下切换过渡时两页按钮重叠
                    if isCurrent {
                        floatingActions(answer)
                    }
                }
                .overlay(alignment: .bottom) {
                    if isCurrent, let collectPopupName {
                        CollectPopupView(folderName: collectPopupName) {
                            collectPopupTask?.cancel()
                            self.collectPopupName = nil
                            showCollectionPicker = true
                        }
                        .padding(.bottom, 84)
                        .transition(.move(edge: .bottom)
                            .combined(with: .opacity))
                    }
                }
                .animation(.easeInOut(duration: 0.25),
                           value: collectPopupName)
                }
            } else if let error {
                ErrorView(message: error) { Task { await load() } }
            } else {
                LoadingView()
            }
        }
        .onAppear { edgeTriggered = false }
        .onChange(of: isCurrent) { _, current in
            // 切到/离开这一页都重置边缘触发，避免状态卡住拉不动
            edgeTriggered = false
            // 左右滑到这一页时，按它自己的滚动位置决定标题展开/折叠
            if current {
                onScrollDistance?(lastScrollDistance)
                recordHistory()
            }
        }
        .task(id: isNear) {
            if isNear { await load() }
        }
        .sheet(isPresented: $showCollectionPicker) {
            CollectionPickerView(
                contentType: "answer", contentID: answerID
            ) { collected = $0 }
        }
        .task(id: nextAnswerID) { await loadNextPreview() }
    }

    /// 底部「上拉查看」+ 下一个回答预览（官方 App 同款连续感）；
    /// 点预览同样切换。最后一个回答只显示提示。
    @ViewBuilder
    private var nextPeek: some View {
        if nextAnswerID == nil, isLastAnswer {
            Text("已经是最后一个回答")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
        } else if onPullNext != nil {
            VStack(spacing: 0) {
                Button { onPullNext?() } label: {
                    HStack(spacing: 4) {
                        Text("上拉查看")
                        Image(systemName: "chevron.up")
                            .font(.caption.weight(.semibold))
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if let preview = nextPreview,
                   preview.id == nextAnswerID {
                    Button { onPullNext?() } label: {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 10) {
                                AvatarView(
                                    url: preview.author?.avatarURL,
                                    size: 36)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(preview.author?.name ?? "")
                                        .font(.subheadline.bold())
                                        .foregroundStyle(.primary)
                                    if let headline =
                                        preview.author?.headline,
                                       !headline.isEmpty {
                                        Text(headline)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer()
                            }
                            Text(APIClient.plainText(
                                preview.excerpt.isEmpty
                                    ? preview.content
                                    : preview.excerpt))
                                .font(.body)
                                .foregroundStyle(.primary)
                                .lineLimit(3)
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity,
                                       alignment: .leading)
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            Theme.cardBackground,
                            in: UnevenRoundedRectangle(
                                topLeadingRadius: 16,
                                topTrailingRadius: 16))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                } else if nextAnswerID != nil {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("下一个回答加载中…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 20)
                }
            }
        }
    }

    private func loadNextPreview() async {
        guard let nextAnswerID, nextPreview?.id != nextAnswerID
        else { return }
        // 预览失败不打扰：底部只剩「上拉查看」，切换照常
        nextPreview = try? await session.api.answer(id: nextAnswerID)
    }

    private func load() async {
        guard answer == nil else { return }
        do {
            let a = try await session.api.answer(id: answerID)
            answer = a
            collected = a.isCollected
            voted = (a.relationship?.voting ?? 0) > 0
            voteCount = a.voteupCount
            onLoaded?(a)
            if isCurrent { recordHistory() }
        } catch {
            self.error = (error as? APIError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    /// 右下角浮动胶囊：评论 + 更多菜单（赞同/收藏/复制链接/分享），
    /// 两个按钮合在一个椭圆容器里，中间竖分隔线。
    /// 与右边缘可拖动的下滑按钮错开：贴右下角，底部留 24。
    private func floatingActions(_ answer: Answer) -> some View {
        HStack(spacing: 0) {
            Button {
                push(.comments(resource: "answers", id: answerID,
                               count: answer.commentCount))
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "text.bubble")
                        .font(.body.weight(.semibold))
                    Text(Format.count(answer.commentCount))
                        .font(.subheadline)
                        .monospacedDigit()
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 12)
                .frame(height: 48)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("评论")
            Divider()
                .frame(height: 24)
            Menu {
                Button {
                    Task { await toggleVote() }
                } label: {
                    Label(voted ? "已赞同 \(Format.count(voteCount))"
                                : "赞同 \(Format.count(voteCount))",
                          systemImage: voted ? "arrowtriangle.up.fill"
                                             : "arrowtriangle.up")
                }
                Button {
                    handleCollect()
                } label: {
                    Label(collected ? "已收藏" : "收藏",
                          systemImage: collected ? "star.fill" : "star")
                }
                Button {
                    UIPasteboard.general.string = answerURL(answer)
                    session.showToast("链接已复制")
                } label: {
                    Label("复制链接", systemImage: "doc.on.doc")
                }
                if let url = URL(string: answerURL(answer)) {
                    ShareLink(item: url,
                              subject: Text(shareTitle(answer)),
                              message: Text(shareTitle(answer))) {
                        Label("分享", systemImage: "square.and.arrow.up")
                    }
                }
            } label: {
                floatingIcon("ellipsis")
            }
            .accessibilityLabel("更多")
        }
        .tint(.primary)
        .background(.ultraThinMaterial, in: Capsule())
        .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
        .padding(.trailing, 16)
        .padding(.bottom, 24)
    }

    private func floatingIcon(_ systemName: String) -> some View {
        Image(systemName: systemName)
            .font(.body.weight(.semibold))
            .foregroundStyle(.primary)
            .frame(width: 44, height: 48)
            .contentShape(Rectangle())
    }

    private func answerURL(_ answer: Answer) -> String {
        if let qid = answer.question?.id, !qid.isEmpty {
            return "https://www.zhihu.com/question/\(qid)/answer/\(answerID)"
        }
        return "https://www.zhihu.com/answer/\(answerID)"
    }

    private func shareTitle(_ answer: Answer) -> String {
        if let title = answer.question?.title, !title.isEmpty {
            return title
        }
        return "知乎回答"
    }

    /// 点收藏：已收藏直接开选择面板调整；未收藏先入默认夹，
    /// 浮窗提示 3 秒，点浮窗改选收藏夹。
    private func handleCollect() {
        guard session.requireLogin() else { return }
        if collected {
            showCollectionPicker = true
            return
        }
        collected = true
        Task {
            do {
                let folder = try await session.api.collectToDefault(
                    contentType: "answer", contentID: answerID)
                collectPopupName = folder.title
                collectPopupTask?.cancel()
                collectPopupTask = Task {
                    try? await Task.sleep(
                        nanoseconds: 3_000_000_000)
                    if !Task.isCancelled {
                        collectPopupName = nil
                    }
                }
            } catch {
                collected = false
                session.showToast("收藏失败")
            }
        }
    }

    private func toggleVote() async {
        guard session.requireLogin() else { return }
        let target = !voted
        voted = target
        voteCount += target ? 1 : -1
        do {
            try await session.api.voteAnswer(id: answerID, up: target)
        } catch {
            voted = !target
            voteCount += target ? -1 : 1
            session.showToast("操作失败")
        }
    }

    private func recordHistory() {
        guard let answer else { return }
        BrowseHistory.record(
            kind: "answer", contentID: answerID,
            title: answer.question?.title ?? "回答",
            authorName: answer.author?.name,
            questionID: answer.question?.id)
    }
}

struct ArticleDetailView: View {
    let articleID: String
    @Environment(SessionStore.self) private var session
    @Environment(\.pushRoute) private var push
    @State private var article: Article?
    @State private var error: String?
    @State private var voted = false
    @State private var collected = false
    @State private var voteCount = 0
    @State private var showCollectionPicker = false
    /// 收藏浮窗显示的夹名；nil 不显示，3 秒自动消失
    @State private var collectPopupName: String?
    @State private var collectPopupTask: Task<Void, Never>?

    private var articleNavTitle: String {
        if let title = article?.title, !title.isEmpty {
            return title
        }
        return "文章"
    }

    var body: some View {
        Group {
            if let article {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(article.title).font(.title3.bold())
                        AuthorHeader(author: article.author, time: article.created)
                        RichTextView(html: article.content) { url in
                            LinkOpener(push: push).open(url)
                        }
                        DetailActionBar(
                            voteCount: voteCount, voted: voted,
                            collected: collected,
                            commentCount: article.commentCount,
                            onVote: { Task { await toggleVote() } },
                            onCollect: { handleCollect() },
                            onComments: {
                                push(.comments(resource: "articles",
                                               id: articleID,
                                               count: article.commentCount))
                            })
                    }
                    .padding(16)
                }
            } else if let error {
                ErrorView(message: error) { Task { await load() } }
            } else {
                LoadingView()
            }
        }
        .overlay(alignment: .bottom) {
            if let collectPopupName {
                CollectPopupView(folderName: collectPopupName) {
                    collectPopupTask?.cancel()
                    self.collectPopupName = nil
                    showCollectionPicker = true
                }
                .padding(.bottom, 24)
                .transition(.move(edge: .bottom)
                    .combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.25),
                   value: collectPopupName)
        .navigationTitle(articleNavTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarVisibility(.hidden, for: .tabBar)
        .task { await load() }
        .sheet(isPresented: $showCollectionPicker) {
            CollectionPickerView(
                contentType: "article", contentID: articleID
            ) { collected = $0 }
        }
    }

    private func load() async {
        guard article == nil else { return }
        do {
            let a = try await session.api.article(id: articleID)
            article = a
            voted = (a.relationship?.voting ?? 0) > 0
            collected = a.isCollected
            voteCount = a.voteupCount
            BrowseHistory.record(
                kind: "article", contentID: articleID, title: a.title,
                authorName: a.author?.name)
        } catch {
            self.error = (error as? APIError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    /// 点收藏：已收藏直接开选择面板调整；未收藏先入默认夹，
    /// 浮窗提示 3 秒，点浮窗改选收藏夹。
    private func handleCollect() {
        guard session.requireLogin() else { return }
        if collected {
            showCollectionPicker = true
            return
        }
        collected = true
        Task {
            do {
                let folder = try await session.api.collectToDefault(
                    contentType: "article", contentID: articleID)
                collectPopupName = folder.title
                collectPopupTask?.cancel()
                collectPopupTask = Task {
                    try? await Task.sleep(
                        nanoseconds: 3_000_000_000)
                    if !Task.isCancelled {
                        collectPopupName = nil
                    }
                }
            } catch {
                collected = false
                session.showToast("收藏失败")
            }
        }
    }

    private func toggleVote() async {
        guard session.requireLogin() else { return }
        let target = !voted
        voted = target
        voteCount += target ? 1 : -1
        do {
            try await session.api.voteArticle(id: articleID, up: target)
        } catch {
            voted = !target
            voteCount += target ? -1 : 1
            session.showToast("操作失败")
        }
    }

}

struct PinDetailView: View {
    let pinID: String
    var content: String?
    var author: Author?
    @Environment(\.pushRoute) private var push

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                AuthorHeader(author: author)
                if let content, !content.isEmpty {
                    RichTextView(html: content) { url in
                        LinkOpener(push: push).open(url)
                    }
                } else {
                    EmptyStateView(text: "想法内容加载失败")
                }
                Button {
                    push(.comments(resource: "pins", id: pinID, count: 0))
                } label: {
                    Label("查看评论", systemImage: "text.bubble")
                }
                .buttonStyle(.bordered)
            }
            .padding(16)
        }
        .navigationTitle("想法")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarVisibility(.hidden, for: .tabBar)
    }
}

struct QuestionView: View {
    let questionID: String
    @Environment(SessionStore.self) private var session
    @Environment(\.pushRoute) private var push
    @State private var question: Question?
    @State private var answers: [Answer] = []
    @State private var offset = 0
    @State private var isEnd = false
    @State private var loading = false
    @State private var error: String?
    @State private var sortBy = "default"
    @State private var following = false

    var body: some View {
        Group {
            if question == nil && loading && answers.isEmpty {
                LoadingView()
            } else if question == nil, let error {
                ErrorView(message: error) { Task { await loadAll() } }
            } else {
                List {
                    if let q = question {
                        Section {
                            VStack(alignment: .leading, spacing: 10) {
                                Text(q.title).font(.title3.bold())
                                if let detail = q.detail, !detail.isEmpty {
                                    RichTextView(html: detail) { url in
                                        LinkOpener(push: push).open(url)
                                    }
                                }
                                HStack(spacing: 16) {
                                    Text("\(Format.count(q.followerCount)) 关注")
                                    Text("\(Format.count(q.answerCount)) 回答")
                                    Spacer()
                                    Button(following ? "已关注" : "关注问题") {
                                        Task { await toggleFollow() }
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                Picker("排序", selection: $sortBy) {
                                    Text("默认").tag("default")
                                    Text("最新").tag("created")
                                }
                                .pickerStyle(.segmented)
                            }
                            .padding(.vertical, 6)
                        }
                    }
                    Section {
                        ForEach(Array(answers.enumerated()),
                                id: \.element.id) { i, answer in
                            Button {
                                push(.answer(
                                    id: answer.id,
                                    title: question?.title,
                                    context: AnswerContext(
                                        questionID: questionID,
                                        answerIDs: answers.map(\.id),
                                        index: i,
                                        sortBy: sortBy,
                                        totalCount: question?.answerCount ?? 0,
                                        loadedCount: offset,
                                        isEnd: isEnd)))
                            } label: {
                                AnswerRow(answer: answer)
                            }
                            .buttonStyle(.plain)
                            .onAppear {
                                if answer.id == answers.last?.id {
                                    Task { await loadMore() }
                                }
                            }
                        }
                        if loading && !answers.isEmpty {
                            LoadMoreFooter()
                        }
                    }
                }
                .listStyle(.plain)
                .refreshable { await loadAll() }
            }
        }
        .navigationTitle("问题")
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadAll() }
        .onChange(of: sortBy) { _, _ in
            Task { await reloadAnswers() }
        }
    }

    private func loadAll() async {
        loading = true
        defer { loading = false }
        do {
            async let q = session.api.question(id: questionID)
            async let page = session.api.questionAnswers(
                id: questionID, offset: 0, sortBy: sortBy)
            question = try await q
            following = question?.relationship?.isFollowing ?? false
            if let question {
                BrowseHistory.record(
                    kind: "question", contentID: questionID,
                    title: question.title,
                    authorName: question.author?.name)
            }
            let p = try await page
            answers = p.data
            offset = p.data.count
            isEnd = p.paging?.isEnd ?? true
            error = nil
        } catch {
            if question == nil {
                self.error = (error as? APIError)?.errorDescription
                    ?? error.localizedDescription
            }
        }
    }

    private func reloadAnswers() async {
        loading = true
        defer { loading = false }
        do {
            let p = try await session.api.questionAnswers(
                id: questionID, offset: 0, sortBy: sortBy)
            answers = p.data
            offset = p.data.count
            isEnd = p.paging?.isEnd ?? true
        } catch {
            session.showToast("加载失败")
        }
    }

    private func loadMore() async {
        guard !loading, !isEnd else { return }
        loading = true
        defer { loading = false }
        do {
            let p = try await session.api.questionAnswers(
                id: questionID, offset: offset, sortBy: sortBy)
            let known = Set(answers.map(\.id))
            answers += p.data.filter { !known.contains($0.id) }
            offset += p.data.count
            isEnd = p.paging?.isEnd ?? true
        } catch {
            isEnd = true
        }
    }

    private func toggleFollow() async {
        guard session.requireLogin() else { return }
        let target = !following
        following = target
        do {
            try await session.api.followQuestion(id: questionID, follow: target)
        } catch {
            following = !target
            session.showToast("操作失败")
        }
    }
}

struct AnswerRow: View {
    let answer: Answer

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let author = answer.author {
                HStack(spacing: 8) {
                    AvatarView(url: author.avatarURL, size: 24)
                    Text(author.name).font(.subheadline.bold())
                    if let headline = author.headline, !headline.isEmpty {
                        Text(headline)
                            .font(.caption).foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            Text(APIClient.plainText(
                answer.excerpt.isEmpty ? answer.content : answer.excerpt))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(4)
                .multilineTextAlignment(.leading)
            HStack(spacing: 14) {
                CountLabel(text: Format.count(answer.voteupCount), systemImage: "arrowtriangle.up")
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                CountLabel(text: Format.count(answer.commentCount), systemImage: "text.bubble")
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                if answer.createdTime > 0 {
                    Text(Format.time(answer.createdTime))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            .font(.caption)
            .monospacedDigit()
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}
