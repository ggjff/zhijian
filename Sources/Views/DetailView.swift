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
            .glassCapsule()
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

/// 回答详情：按知乎--的逻辑原生横向分页，每页一个回答、
/// 页内独立纵向滚动，相邻页预载，左右滑翻页。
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
    /// 当前段落（滚动位置决定）的回答与互动状态，供浮动胶囊用。
    @State private var currentAnswer: Answer?
    @State private var collected = false
    /// 已向收藏夹接口核实过收藏状态的回答，避免重复请求。
    @State private var verifiedCollectedIDs: Set<String> = []
    @State private var voted = false
    @State private var voteCount = 0
    @State private var showCollectionPicker = false
    /// 收藏浮窗显示的夹名；nil 不显示，3 秒自动消失
    @State private var collectPopupName: String?
    @State private var collectPopupTask: Task<Void, Never>?
    @State private var scrollToComments = 0
    /// 横向分页当前页 id（scrollPosition 绑定，与 index 双向同步）。
    @State private var pageID: String?
    /// 各页纵向滚动偏移，翻页回来时恢复标题折叠状态。
    @State private var pageOffsets: [String: CGFloat] = [:]
    /// 程序化定位（序列替换）时抑制一次切换震动。
    @State private var suppressNextHaptic = false
    /// 浮动胶囊评论按钮：递增触发当前页滚到评论区。
    @State private var commentsScrollTrigger = 0
    /// 已成为当前页过的回答：评论区保留不卸载，
    /// 翻回去不重拉评论、页高不塌；相邻预载页不在此列。
    @State private var visitedIDs: Set<String> = []
    @State private var authorIDs: [String: String] = [:]
    /// 设置开关：回答翻页时震动（默认开）。
    @AppStorage("answerSwitchHaptic")
    private var answerSwitchHaptic = true
    @Environment(\.dismiss) private var dismiss
    /// 浮动返回按钮位置（可拖动，贴边吸附，记住位置）。
    @AppStorage("backButtonX") private var backButtonX = -1.0
    @AppStorage("backButtonY") private var backButtonY = -1.0
    @State private var backButtonDrag: CGSize = .zero
    @State private var backButtonDragged = false

    init(answerID: String, questionTitle: String? = nil,
         context: AnswerContext? = nil) {
        self.answerID = answerID
        self.questionTitle = questionTitle
        self.context = context
        if let context, !context.answerIDs.isEmpty {
            // 去重：重复 id 会让分页 ForEach 崩溃
            var seen = Set<String>()
            var uniqueIDs = context.answerIDs.filter {
                !$0.isEmpty && seen.insert($0).inserted
            }
            if uniqueIDs.isEmpty { uniqueIDs = [answerID] }
            if !uniqueIDs.contains(answerID) {
                uniqueIDs.insert(answerID, at: min(
                    max(context.index, 0), uniqueIDs.count))
            }
            let startIndex = uniqueIDs.firstIndex(of: answerID)
                ?? min(max(context.index, 0), uniqueIDs.count - 1)
            _ids = State(initialValue: uniqueIDs)
            _index = State(initialValue: startIndex)
            _offset = State(initialValue: context.loadedCount > 0
                ? context.loadedCount : context.answerIDs.count)
            _isEnd = State(initialValue: context.isEnd)
            _sequenceReady = State(initialValue: true)
            _pageID = State(initialValue: uniqueIDs[startIndex])
            _visitedIDs = State(initialValue: [
                uniqueIDs[startIndex]
            ])
        } else {
            _ids = State(initialValue: [answerID])
            _index = State(initialValue: 0)
            _offset = State(initialValue: 0)
            _isEnd = State(initialValue: false)
            _sequenceReady = State(initialValue: false)
            _pageID = State(initialValue: answerID)
            _visitedIDs = State(initialValue: [answerID])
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

    private var currentID: String {
        ids.indices.contains(index) ? ids[index] : answerID
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            GeometryReader { geo in
            ZStack {
                // UIPageViewController 分页（学 zhihu++swift）：
                // 只建当前与相邻页，翻页手势等系统边缘返回
                // 手势失败后生效，右滑返回与翻页共存。
                AnswerPagerView(ids: ids, index: $index) { id, i in
                    AnyView(pageContent(id: id, i: i,
                                        height: geo.size.height)
                        .environment(session)
                        .environment(\.pushRoute, push))
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if let currentAnswer {
                    floatingActions(currentAnswer)
                }
            }
            // 浮动返回按钮（右滑返回与横向翻页冲突，放弃手势；
            // 可拖动，松手贴最近的左右边缘，位置记住）
            .overlay {
                GeometryReader { geo in
                    let baseX = backButtonX < 0
                        ? 40.0 : backButtonX
                    let baseY = backButtonY < 0
                        ? geo.size.height - 90 : backButtonY
                    Button {
                        // 拖动后松手不触发返回，只有点击才返回
                        if !backButtonDragged { dismiss() }
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 17,
                                          weight: .semibold))
                            .frame(width: 48, height: 48)
                            .glassCircle()
                            .shadow(color: .black.opacity(0.18),
                                    radius: 6, y: 2)
                    }
                    .buttonStyle(AccentPressStyle())
                    .position(
                        x: baseX + backButtonDrag.width,
                        y: baseY + backButtonDrag.height)
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 4, coordinateSpace: .global)
                            .onChanged { backButtonDrag = $0.translation }
                            .onEnded { value in
                                backButtonDragged = true
                                DispatchQueue.main.asyncAfter(
                                    deadline: .now() + 0.3) {
                                    backButtonDragged = false
                                }
                                let x = baseX + value.translation.width
                                let y = baseY + value.translation.height
                                backButtonX = x < geo.size.width / 2
                                    ? 40 : geo.size.width - 40
                                backButtonY = min(
                                    max(y, 70),
                                    geo.size.height - 60)
                                backButtonDrag = .zero
                            })
                    .accessibilityLabel("返回")
                }
            }
            .overlay(alignment: .bottom) {
                if let collectPopupName {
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
            .onChange(of: ids) { _, _ in
                preloadNeighbors()
            }
            }
        }
        .background(Theme.pageBackground)
        .toolbarVisibility(.hidden, for: .navigationBar)
        // 系统右划返回：跟手视差、露出上一页（自绘位移会露白底）。
        // 隐藏导航栏时系统默认禁用边缘返回，必须挂这个桥接恢复，
        // 否则翻页手势等一个永远不开始的手势失败，右滑无反应。
        .enableInteractivePop()
        .toolbarVisibility(.hidden, for: .tabBar)
        .task {
            refreshCurrentState()
            await prepareSequence()
            preloadNeighbors()
        }
        .onChange(of: index) { _, newIndex in
            if suppressNextHaptic {
                suppressNextHaptic = false
            } else if answerSwitchHaptic {
                UIImpactFeedbackGenerator(style: .light)
                    .impactOccurred()
            }
            titleCollapsed =
                (pageOffsets[currentID] ?? 0) > 56
            if pageID != currentID {
                pageID = currentID
            }
            visitedIDs.insert(currentID)
            refreshCurrentState()
            if let answer = currentAnswer {
                recordHistory(answer)
            }
            preloadNeighbors()
            if newIndex >= ids.count - 3 {
                Task { await loadMore() }
            }
        }
        .sheet(isPresented: $showCollectionPicker) {
            CollectionPickerView(
                contentType: "answer", contentID: currentID
            ) { collected = $0 }
        }
        // 赞同/收藏状态同步回缓存，滚回来不回退
        .onChange(of: voted) { _, _ in syncCacheState() }
        .onChange(of: collected) { _, _ in syncCacheState() }
    }

    @ViewBuilder
    private func pageContent(id: String, i: Int,
                             height: CGFloat) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    AnswerSectionView(
                        answerID: id,
                        pageText: ids.count > 1
                            ? (total > 0
                                ? "\(i + 1) / \(total)"
                                : "第 \(i + 1) 个回答")
                            : nil,
                        onLoaded: { answer in
                            handleLoaded(id: id, answer: answer)
                        })
                    Spacer(minLength: 0)
                    // 当前页 + 左右相邻页都建评论区并预加载，
                    // 翻过去评论已在，不用等当页才开始拉
                    if visitedIDs.contains(id)
                        || abs(i - index) <= 1 {
                        InlineCommentsView(
                            resource: .answers,
                            resourceID: id,
                            totalCount: currentAnswer?.id == id
                                ? currentAnswer?.commentCount ?? 0 : 0,
                            contentAuthorID: authorIDs[id])
                        .id("comments-\(id)")
                    }
                    if isEnd, i == ids.count - 1, ids.count > 1 {
                        Text("已经是最后一个回答")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 24)
                    }
                }
                .padding(.bottom, 72)
                .frame(minHeight: height, alignment: .top)
            }
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentOffset.y
            } action: { oldY, offsetY in
                pageOffsets[id] = offsetY
                guard i == index else { return }
                let delta = offsetY - oldY
                if delta > 24, titleCollapsed {
                    titleCollapsed = false
                } else if delta < -24, !titleCollapsed {
                    titleCollapsed = true
                }
            }
            .onChange(of: commentsScrollTrigger) { _, _ in
                guard i == index else { return }
                withAnimation {
                    proxy.scrollTo("comments-\(id)", anchor: .top)
                }
                DispatchQueue.main.asyncAfter(
                    deadline: .now() + 0.35) {
                    withAnimation {
                        proxy.scrollTo("comments-\(id)",
                                       anchor: .top)
                    }
                }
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

    /// 段落加载完成回调：问题标题/序列定位、当前段状态刷新。
    private func handleLoaded(id: String, answer: Answer) {
        authorIDs[id] = answer.author?.id
        if let title = answer.question?.title, !title.isEmpty {
            loadedQuestionTitle = title
        }
        if id == answerID, questionID == nil,
           let qid = answer.question?.id, !qid.isEmpty {
            questionID = qid
            Task { await prepareSequence() }
        }
        if id == currentID {
            refreshCurrentState()
            recordHistory(answer)
        }
    }

    /// 从缓存刷新当前段的互动状态（浮动胶囊用）。
    private func refreshCurrentState() {
        let answer = AnswerCache.shared.cached(currentID)
        currentAnswer = answer
        collected = answer?.isCollected ?? false
        voted = (answer?.relationship?.voting ?? 0) > 0
        voteCount = answer?.voteupCount ?? 0
        // 回答接口的 is_favorited 经常不返回，已收藏也显示空心；
        // 向收藏夹接口核实一次，以收藏夹状态为准。
        if answer != nil, !collected, session.isLoggedIn,
           !verifiedCollectedIDs.contains(currentID) {
            verifiedCollectedIDs.insert(currentID)
            let targetID = currentID
            Task {
                let folders = try? await session.api
                    .collectionStatus(contentType: "answer",
                                      contentID: targetID)
                if folders?.contains(where: \.isFavorited) == true,
                   currentID == targetID {
                    collected = true
                }
            }
        }
    }

    private func recordHistory(_ answer: Answer) {
        BrowseHistory.record(
            kind: "answer", contentID: answer.id,
            title: answer.question?.title ?? "回答",
            authorName: answer.author?.name,
            questionID: answer.question?.id)
    }

    /// 只预载左右相邻回答进缓存，翻过去直接渲染不转圈。
    private func preloadNeighbors() {
        let neighbors = [index - 1, index + 1]
            .filter { ids.indices.contains($0) }
            .map { ids[$0] }
            .filter { AnswerCache.shared.cached($0) == nil }
        guard !neighbors.isEmpty else { return }
        Task {
            for id in neighbors {
                _ = try? await session.api.answer(id: id)
            }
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
            suppressNextHaptic =
                (fetched.firstIndex(of: answerID) ?? 0) != index
            pageID = answerID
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

    /// 右下角浮动胶囊：评论 + 更多菜单（赞同/收藏/复制链接/分享），
    /// 作用于当前页回答，贴右下角，底部留 24。
    private func floatingActions(_ answer: Answer) -> some View {
        HStack(spacing: 0) {
            Button {
                commentsScrollTrigger += 1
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
            .buttonStyle(AccentPressStyle())
            .accessibilityLabel("评论")
            Divider()
                .frame(height: 24)
            Menu {
                Button {
                    toggleTray(answer)
                } label: {
                    Label(FloatingTrayStore.shared.contains(
                            answerID: currentID)
                          ? "移出浮窗" : "加入浮窗",
                          systemImage: "rectangle.stack")
                }
                Button {
                    handleCollect()
                } label: {
                    Label(collected ? "已收藏" : "收藏",
                          systemImage: collected ? "star.fill" : "star")
                }
                Button {
                    Task { await toggleVote() }
                } label: {
                    Label(voted ? "已赞同 \(Format.count(voteCount))"
                                : "赞同 \(Format.count(voteCount))",
                          systemImage: voted ? "arrowtriangle.up.fill"
                                             : "arrowtriangle.up")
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
        .glassCapsule()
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

    /// 加入/移出浮窗暂存（右下角浮窗按钮点开列表重看）。
    private func toggleTray(_ answer: Answer) {
        let store = FloatingTrayStore.shared
        if store.contains(answerID: currentID) {
            store.remove(answerID: currentID)
            session.showToast("已移出浮窗")
        } else {
            store.add(answerID: currentID,
                      title: shareTitle(answer),
                      authorName: answer.author?.name ?? "",
                      thumbnail: answer.thumbnail
                          ?? Self.firstImageURL(in: answer.content))
            session.showToast("已加入浮窗")
        }
    }

    /// 正文里第一张图（详情接口 thumbnail 为空时的兜底）。
    private static func firstImageURL(in html: String) -> String? {
        for attr in ["data-original", "data-actualsrc", "src"] {
            if let r = html.range(of: "\(attr)=\""),
               let end = html[r.upperBound...].firstIndex(of: "\"") {
                let url = String(html[r.upperBound..<end])
                if url.hasPrefix("http") { return url }
            }
        }
        return nil
    }

    private func answerURL(_ answer: Answer) -> String {
        if let qid = answer.question?.id, !qid.isEmpty {
            return "https://www.zhihu.com/question/\(qid)/answer/\(currentID)"
        }
        return "https://www.zhihu.com/answer/\(currentID)"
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
        let targetID = currentID
        Task {
            do {
                let folder = try await session.api.collectToDefault(
                    contentType: "answer", contentID: targetID)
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
                if currentID == targetID { collected = false }
                session.showToast("收藏失败")
            }
        }
    }

    private func toggleVote() async {
        guard session.requireLogin() else { return }
        let target = !voted
        let targetID = currentID
        voted = target
        voteCount += target ? 1 : -1
        do {
            try await session.api.voteAnswer(id: targetID, up: target)
        } catch {
            if currentID == targetID {
                voted = !target
                voteCount += target ? -1 : 1
            }
            session.showToast("操作失败")
        }
    }

    private func syncCacheState() {
        guard currentAnswer?.id == currentID,
              var cached = AnswerCache.shared.cached(currentID)
        else { return }
        cached.voteupCount = voteCount
        cached.topFavorited = collected
        if cached.relationship == nil {
            cached.relationship = Relationship()
        }
        cached.relationship?.voting = voted ? 1 : 0
        cached.relationship?.isFavorited = collected
        AnswerCache.shared.put(cached)
    }
}

/// 分页中的单个回答页：作者行+正文+IP/页码，
/// 数据走 AnswerCache（预载命中直接渲染，无转圈）。
struct AnswerSectionView: View {
    let answerID: String
    /// 页码（如「2 / 548」），小字显示在 IP 属地右边
    var pageText: String? = nil
    var onLoaded: ((Answer) -> Void)?
    @Environment(SessionStore.self) private var session
    @Environment(\.pushRoute) private var push
    @State private var answer: Answer?
    @State private var error: String?

    /// 缓存命中时首帧直接渲染，不闪占位。
    private var displayAnswer: Answer? {
        answer ?? AnswerCache.shared.cached(answerID)
    }

    var body: some View {
        Group {
            if let answer = displayAnswer {
                VStack(alignment: .leading, spacing: 16) {
                    // 问题标题只在顶部标题栏显示，正文不再重复
                    AuthorHeader(author: answer.author,
                                 time: answer.createdTime,
                                 showFollowButton: true)
                    RichTextView(html: answer.content.isEmpty
                                 ? answer.excerpt : answer.content) { url in
                        LinkOpener(push: push).open(url)
                    }
                    // IP 属地行：页码小字紧跟在属地右边；
                    // 无属地时页码单独占该行，保持布局稳定
                    if (answer.ipInfo?.isEmpty == false)
                        || answer.updatedTime > 0
                        || pageText != nil {
                        HStack(spacing: 8) {
                            if let ip = answer.ipInfo, !ip.isEmpty {
                                Text(ip)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            if answer.updatedTime > 0 {
                                Text("编辑于 \(Format.date(answer.updatedTime))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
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
            } else if let error {
                VStack(alignment: .leading, spacing: 8) {
                    Text(error)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Button("重试") { Task { await load() } }
                        .font(.subheadline)
                }
                .frame(maxWidth: .infinity, minHeight: 200,
                       alignment: .topLeading)
                .padding(16)
            } else {
                // 预载未命中时的轻占位：无转圈，高度近似一段回答，
                // 加载完高度变化尽量不跳动已滚过的位置。
                Text("加载中…")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 320,
                           alignment: .topLeading)
                    .padding(16)
            }
        }
        .task { await load() }
    }

    private func load() async {
        guard answer == nil else { return }
        if let hit = AnswerCache.shared.cached(answerID) {
            answer = hit
            onLoaded?(hit)
            return
        }
        do {
            let a = try await session.api.answer(id: answerID)
            answer = a
            error = nil
            onLoaded?(a)
        } catch {
            self.error = (error as? APIError)?.errorDescription
                ?? error.localizedDescription
        }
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
    @State private var scrollToComments = 0

    private var articleNavTitle: String {
        if let title = article?.title, !title.isEmpty {
            return title
        }
        return "文章"
    }

    var body: some View {
        Group {
            if let article {
                ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(article.title).font(.title3.bold())
                        AuthorHeader(author: article.author, time: article.created)
                        RichTextView(html: article.content.isEmpty
                                     ? article.excerpt
                                     : article.content) { url in
                            LinkOpener(push: push).open(url)
                        }
                        DetailActionBar(
                            voteCount: voteCount, voted: voted,
                            collected: collected,
                            commentCount: article.commentCount,
                            onVote: { Task { await toggleVote() } },
                            onCollect: { handleCollect() },
                            onComments: { scrollToComments += 1 })
                    }
                    .padding(16)
                    InlineCommentsView(
                        resource: .articles, resourceID: articleID,
                        totalCount: article.commentCount,
                        contentAuthorID: article.author?.id)
                        .id("article-comments")
                }
                .onChange(of: scrollToComments) { _, _ in
                    withAnimation {
                        proxy.scrollTo("article-comments",
                                       anchor: .top)
                    }
                }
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
            if !collected, session.isLoggedIn {
                let folders = try? await session.api
                    .collectionStatus(contentType: "article",
                                      contentID: articleID)
                if folders?.contains(where: \.isFavorited)
                    == true {
                    collected = true
                }
            }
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
    @Environment(SessionStore.self) private var session
    @State private var fetchedContent: String?
    @State private var fetchedAuthor: Author?
    @State private var loading = false
    @State private var loadFailed = false
    @State private var scrollToComments = 0

    private var displayContent: String? {
        // 详情接口拉到的正文优先：列表卡片的正文可能缺视频段
        if let fetchedContent, !fetchedContent.isEmpty {
            return fetchedContent
        }
        return content
    }

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                AuthorHeader(author: author ?? fetchedAuthor)
                if let displayContent, !displayContent.isEmpty {
                    RichTextView(html: displayContent) { url in
                        LinkOpener(push: push).open(url)
                    }
                } else if loading {
                    LoadingView()
                } else if loadFailed {
                    EmptyStateView(text: "想法内容加载失败")
                } else {
                    LoadingView()
                }
                Button {
                    scrollToComments += 1
                } label: {
                    Label("查看评论", systemImage: "text.bubble")
                }
                .buttonStyle(.bordered)
            }
            .padding(16)
            InlineCommentsView(
                resource: .pins, resourceID: pinID,
                contentAuthorID: (author ?? fetchedAuthor)?.id)
                .id("pin-comments")
        }
        .onChange(of: scrollToComments) { _, _ in
            withAnimation {
                proxy.scrollTo("pin-comments", anchor: .top)
            }
        }
        }
        .navigationTitle("想法")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarVisibility(.hidden, for: .tabBar)
        .task { await loadIfNeeded() }
    }

    /// 通知/历史/站内链接进来时没有正文，拉想法详情补齐；
    /// 有正文时也记一条浏览历史。
    private func loadIfNeeded() async {
        // 始终拉详情补齐视频段（列表正文可能只有文本），
        // 拉到前先显示列表正文；失败保留列表正文。
        guard !loading, fetchedContent == nil else { return }
        loading = true
        defer { loading = false }
        do {
            let target = try await session.api.pin(id: pinID)
            fetchedAuthor = target.author
            let segments = target.pinSegments ?? []
            let html = segments.contains(where: \.isVideo)
                ? APIClient.pinHTML(segments)
                : (target.contentText
                   ?? APIClient.pinHTML(segments))
            fetchedContent = html.isEmpty ? nil : html
            loadFailed = fetchedContent == nil
                && (content?.isEmpty ?? true)
            if let fetchedContent {
                recordHistory(html: fetchedContent,
                              authorName: target.author?.name)
            }
        } catch {
            loadFailed = content?.isEmpty ?? true
        }
    }

    private func recordHistory(html: String, authorName: String?) {
        let title = APIClient.plainText(html)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        BrowseHistory.record(
            kind: "pin", contentID: pinID,
            title: title.isEmpty ? "想法" : String(title.prefix(60)),
            authorName: authorName)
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
    @AppStorage("homeListStyle") private var homeListStyle = "dashed"
    @AppStorage("otherListsFollowCard")
    private var otherListsFollowCard = true
    private var isCardStyle: Bool {
        homeListStyle == "card" && otherListsFollowCard
    }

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
                                if !q.topics.isEmpty {
                                    ScrollView(.horizontal,
                                               showsIndicators: false) {
                                        HStack(spacing: 8) {
                                            ForEach(q.topics, id: \.id) { topic in
                                                Text(topic.name)
                                                    .font(.caption)
                                                    .padding(.horizontal, 10)
                                                    .padding(.vertical, 5)
                                                    .background(
                                                        Theme.accent
                                                            .opacity(0.12),
                                                        in: Capsule())
                                                    .foregroundStyle(
                                                        Theme.accent)
                                            }
                                        }
                                    }
                                }
                                if let detail = q.detail ?? q.excerpt,
                                   !detail.isEmpty {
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
                                    .padding(.horizontal,
                                             isCardStyle ? 14 : 0)
                                    .padding(.vertical,
                                             isCardStyle ? 14 : 0)
                                    .background {
                                        if isCardStyle {
                                            RoundedRectangle(
                                                cornerRadius: 12)
                                                .fill(Theme.cardBackground)
                                        }
                                    }
                            }
                            .buttonStyle(.plain)
                            .listRowInsets(isCardStyle
                                ? EdgeInsets(top: 6, leading: 16,
                                             bottom: 6, trailing: 16)
                                : EdgeInsets(top: 0, leading: 16,
                                             bottom: 0, trailing: 16))
                            .listRowSeparator(isCardStyle
                                              ? .hidden : .automatic)
                            .listRowBackground(Color.clear)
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
                .scrollContentBackground(.hidden)
                .background(isCardStyle ? Theme.pageBackground
                            : Color(uiColor: .systemBackground))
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
            HStack(alignment: .top, spacing: 12) {
                Text(APIClient.plainText(
                    answer.excerpt.isEmpty ? answer.content : answer.excerpt))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(4)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                RowThumbnail(url: answer.thumbnail
                             ?? APIClient.firstImageURL(
                                 in: answer.content)
                             ?? APIClient.firstImageURL(
                                 in: answer.excerpt))
            }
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

/// 横向分页时把左边缘触摸让给系统右滑返回：
/// 找到分页 UIScrollView，给它的 pan 手势设 delegate，
/// 起点在左边缘 28pt 内的触摸不接收，interactivePop
/// 才能开始；其余区域照常翻页。
struct EdgePopPriorityView: UIViewRepresentable {
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        weak var scrollView: UIScrollView?
        weak var originalDelegate: UIGestureRecognizerDelegate?

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldReceive touch: UITouch) -> Bool {
            // 原 delegate 的判断也要算，不能只看边缘。
            if let originalDelegate,
               originalDelegate !== self,
               !(originalDelegate.gestureRecognizer?(
                   gestureRecognizer, shouldReceive: touch) ?? true) {
                return false
            }
            guard let window = touch.window else { return true }
            let x = touch.location(in: window).x
            return x > 28
        }

        // pan 的原 delegate 多半管着嵌套滚动的方向仲裁，
        // 直接替换会把它丢掉；除 shouldReceive 外的
        // delegate 方法全部转发回原 delegate。
        override func responds(to aSelector: Selector!) -> Bool {
            if super.responds(to: aSelector) { return true }
            return originalDelegate?.responds(to: aSelector) ?? false
        }

        @objc func edgePan(
            _ gesture: UIScreenEdgePanGestureRecognizer) {
            guard gesture.state == .ended,
                  let host = gesture.view,
                  gesture.translation(in: host).x > 60
            else { return }
            func findNav(_ vc: UIViewController?)
                -> UINavigationController? {
                guard let vc else { return nil }
                if let nav = vc as? UINavigationController,
                   nav.viewControllers.count > 1 { return nav }
                for child in vc.children {
                    if let nav = findNav(child) { return nav }
                }
                return findNav(vc.presentedViewController)
            }
            let root = host.window?.rootViewController
            _ = findNav(root)?.popViewController(animated: true)
        }

        override func forwardingTarget(
            for aSelector: Selector!) -> Any? {
            originalDelegate
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        DispatchQueue.main.async {
            guard let scrollView = Self.findPagingScrollView(from: view)
            else { return }
            let coordinator = context.coordinator
            let pan = scrollView.panGestureRecognizer
            if pan.delegate !== coordinator {
                coordinator.originalDelegate = pan.delegate
                coordinator.scrollView = scrollView
                pan.delegate = coordinator
            }
            // 兜底：左边缘手势直接 pop，分页 pan 等它失败
            if let host = view.window?.rootViewController?.view,
               host.gestureRecognizers?.contains(where: {
                   $0.name == "zhijianEdgePop"
               }) != true {
                let edge = UIScreenEdgePanGestureRecognizer(
                    target: coordinator,
                    action: #selector(Coordinator.edgePan(_:)))
                edge.edges = .left
                edge.name = "zhijianEdgePop"
                edge.delegate = coordinator
                host.addGestureRecognizer(edge)
                pan.require(toFail: edge)
            }
        }
    }

    static func dismantleUIView(_ view: UIView,
                                coordinator: Coordinator) {
        guard let pan = coordinator.scrollView?.panGestureRecognizer,
              pan.delegate === coordinator else { return }
        pan.delegate = coordinator.originalDelegate
    }

    /// 探针是 ScrollView 的兄弟节点：爬祖先、BFS 子树，
    /// 取横向可滚（contentSize 宽 > 框宽）的最大 UIScrollView。
    private static func findPagingScrollView(
        from view: UIView) -> UIScrollView? {
        var ancestor: UIView? = view.superview
        while let current = ancestor {
            var queue = [current]
            var best: UIScrollView?
            while !queue.isEmpty {
                let node = queue.removeFirst()
                if let scroll = node as? UIScrollView,
                   scroll.bounds.width > 200,
                   scroll.contentSize.width
                       > scroll.bounds.width + 1 {
                    if best == nil
                        || scroll.bounds.height
                            > (best?.bounds.height ?? 0) {
                        best = scroll
                    }
                }
                queue.append(contentsOf: node.subviews)
            }
            if let best { return best }
            ancestor = current.superview
        }
        return nil
    }
}

// MARK: - UIPageViewController 回答分页
struct AnswerPagerView: UIViewControllerRepresentable {
    let ids: [String]
    @Binding var index: Int
    let page: (String, Int) -> AnyView

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context)
        -> UIPageViewController {
        let vc = UIPageViewController(
            transitionStyle: .scroll,
            navigationOrientation: .horizontal)
        vc.dataSource = context.coordinator
        vc.delegate = context.coordinator
        vc.view.backgroundColor = .systemBackground
        if ids.indices.contains(index) {
            vc.setViewControllers(
                [context.coordinator.controller(at: index)],
                direction: .forward, animated: false)
        }
        DispatchQueue.main.async {
            context.coordinator.establishEdgePrecedence(vc)
        }
        return vc
    }

    func updateUIViewController(_ vc: UIPageViewController,
                                context: Context) {
        context.coordinator.parent = self
        context.coordinator.establishEdgePrecedence(vc)
        guard let visible = vc.viewControllers?.first
                as? AnswerPageHost,
              !context.coordinator.transitioning,
              ids.indices.contains(index),
              visible.answerID != ids[index] else { return }
        vc.setViewControllers(
            [context.coordinator.controller(at: index)],
            direction: .forward, animated: false)
    }

    final class Coordinator: NSObject,
        UIPageViewControllerDataSource,
        UIPageViewControllerDelegate {
        var parent: AnswerPagerView
        var transitioning = false
        private var hosts: [String: AnswerPageHost] = [:]
        private weak var relatedNav: UINavigationController?
        private weak var relatedPan: UIPanGestureRecognizer?

        init(_ parent: AnswerPagerView) { self.parent = parent }

        func controller(at i: Int) -> AnswerPageHost {
            let id = parent.ids[i]
            if let cached = hosts[id] {
                cached.rootView = parent.page(id, i)
                return cached
            }
            let host = AnswerPageHost(
                answerID: id, rootView: parent.page(id, i))
            host.view.backgroundColor = .systemBackground
            hosts[id] = host
            return host
        }

        func establishEdgePrecedence(
            _ vc: UIPageViewController) {
            guard let scroll = vc.view.subviews
                    .compactMap({ $0 as? UIScrollView }).first,
                  let nav = vc.navigationController,
                  let pop = nav.interactivePopGestureRecognizer
            else { return }
            let pan = scroll.panGestureRecognizer
            guard relatedNav !== nav || relatedPan !== pan
            else { return }
            if nav.viewControllers.count > 1 {
                pop.isEnabled = true
            }
            pan.require(toFail: pop)
            if #available(iOS 26.0, *),
               let contentPop =
                   nav.interactiveContentPopGestureRecognizer {
                pan.require(toFail: contentPop)
            }
            relatedNav = nav
            relatedPan = pan
        }

        func pageViewController(
            _ vc: UIPageViewController,
            viewControllerBefore viewController: UIViewController
        ) -> UIViewController? {
            guard let host = viewController as? AnswerPageHost,
                  let i = parent.ids.firstIndex(of: host.answerID),
                  i > 0 else { return nil }
            return controller(at: i - 1)
        }

        func pageViewController(
            _ vc: UIPageViewController,
            viewControllerAfter viewController: UIViewController
        ) -> UIViewController? {
            guard let host = viewController as? AnswerPageHost,
                  let i = parent.ids.firstIndex(of: host.answerID),
                  i + 1 < parent.ids.count else { return nil }
            return controller(at: i + 1)
        }

        func pageViewController(
            _ vc: UIPageViewController,
            willTransitionTo pending: [UIViewController]) {
            transitioning = true
        }

        func pageViewController(
            _ vc: UIPageViewController,
            didFinishAnimating finished: Bool,
            previousViewControllers: [UIViewController],
            transitionCompleted completed: Bool) {
            transitioning = false
            guard completed,
                  let host = vc.viewControllers?.first
                      as? AnswerPageHost,
                  let i = parent.ids.firstIndex(
                      of: host.answerID) else { return }
            parent.index = i
        }
    }
}

final class AnswerPageHost: UIHostingController<AnyView> {
    let answerID: String
    init(answerID: String, rootView: AnyView) {
        self.answerID = answerID
        super.init(rootView: rootView)
    }
    @MainActor required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
