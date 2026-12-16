import SwiftUI
import UIKit

/// 从 background 挂的探针视图找同层 SwiftUI ScrollView 的底层
/// UIScrollView：探针与滚动视图是兄弟节点，不在祖先链上，
/// 要逐级祖先向下搜子树，取面积最大的滚动视图（正文主滚动）。
func findMainScrollView(from view: UIView) -> UIScrollView? {
    func search(_ root: UIView) -> UIScrollView? {
        var best: UIScrollView?
        var stack = [root]
        while let candidate = stack.popLast() {
            if let scrollView = candidate as? UIScrollView,
               scrollView.frame.height > 200 {
                if best == nil
                    || scrollView.frame.height
                        > (best?.frame.height ?? 0) {
                    best = scrollView
                }
            }
            stack.append(contentsOf: candidate.subviews)
        }
        return best
    }
    var current: UIView? = view.superview
    while let ancestor = current {
        if let found = search(ancestor) {
            return found
        }
        current = ancestor.superview
    }
    return nil
}

/// 左右滑动切换：给底层 UIScrollView 加一个可与滚动同时识别的
/// 横向拖动手势。SwiftUI DragGesture 在 ScrollView 上会被滚动
/// 手势吞掉不触发，所以走 UIKit 手势。左边缘 28pt 起手不处理，
/// 留给系统右滑返回。
struct HorizontalSwipeView: UIViewRepresentable {
    var enabled: Bool
    var onSwipe: (CGFloat) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        context.coordinator.onSwipe = onSwipe
        context.coordinator.enabled = enabled
        DispatchQueue.main.async {
            context.coordinator.attach(from: view)
        }
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.onSwipe = onSwipe
        context.coordinator.enabled = enabled
        DispatchQueue.main.async {
            context.coordinator.attach(from: uiView)
        }
    }

    final class Coordinator: NSObject,
                             UIGestureRecognizerDelegate {
        var onSwipe: ((CGFloat) -> Void)?
        var enabled = false
        private var startX: CGFloat = 0

        func attach(from view: UIView) {
            guard let scrollView = findMainScrollView(from: view)
            else { return }
            let exists = scrollView.gestureRecognizers?
                .contains { $0.name == "zhijianHorizontalSwipe" }
                ?? false
            if !exists {
                let pan = UIPanGestureRecognizer(
                    target: self,
                    action: #selector(handle(_:)))
                pan.name = "zhijianHorizontalSwipe"
                pan.delegate = self
                pan.cancelsTouchesInView = false
                scrollView.addGestureRecognizer(pan)
            }
        }

        @objc private func handle(_ pan: UIPanGestureRecognizer) {
            guard enabled, let view = pan.view else { return }
            switch pan.state {
            case .began:
                startX = pan.location(in: view).x
            case .ended:
                let t = pan.translation(in: view)
                guard startX > 28, abs(t.x) > 80,
                      abs(t.x) > abs(t.y) * 2 else { return }
                onSwipe?(t.x)
            default:
                break
            }
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith other:
                UIGestureRecognizer) -> Bool { true }
    }
}

/// 给所在 SwiftUI ScrollView 的底层 UIScrollView 加滑动阻尼：
/// decelerationRate 设为 .fast，甩动距离明显变短，
/// 不会一甩滑过好几个回答、停在半截。
struct ScrollDampingView: UIViewRepresentable {
    var enabled = true
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        DispatchQueue.main.async { apply(from: view) }
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        DispatchQueue.main.async { apply(from: uiView) }
    }

    private func apply(from view: UIView) {
        findMainScrollView(from: view)?.decelerationRate =
            enabled ? .fast : .normal
    }
}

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

/// 回答详情：同问题回答连续滚动（官方 App 同款），
/// 正文滚到底「上拉查看」分隔后直接接下一个回答，无页面切换。
/// 无内嵌评论区，段落即作者行+正文+IP/页码，拼接更简单。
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
    /// 边缘下滑按钮的纵向位置（0~1，可拖到屏幕边缘任意位置，记住位置）。
    @AppStorage("nextAnswerButtonY") private var nextButtonY = 0.75
    @State private var nextButtonDragY: CGFloat?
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
    /// 初始定位（scrollTo 当前段）完成前不追踪滚动位置，
    /// 避免定位过程中误判当前回答。
    @State private var trackingEnabled = false
    /// prepareSequence 替换序列后需要重新定位到当前段。
    @State private var pendingSequenceScroll = false
    /// 正在自动整屏吸附到的段落，避免吸附动画中重复触发。
    @State private var snappingTo: Int?
    /// 手指是否正在拖动滚动：拖动中不吸附，松手后再判定，
    /// 避免吸附动画和手势打架导致抖动/反复震动。
    @State private var scrollInteracting = false
    @State private var lastTops: [Int: CGFloat] = [:]
    /// 开始拖动时的段落：松手时若已切段，吸附到新段顶部。
    @State private var indexBeforeInteraction = 0
    /// 设置开关：回答切换吸附时震动（默认开）。
    @AppStorage("answerSwitchHaptic")
    private var answerSwitchHaptic = true
    /// 回答切换方式：vertical=上下滑动吸附，horizontal=左右滑动切换。
    @AppStorage("answerSwitchMode")
    private var answerSwitchMode = "vertical"
    private var verticalMode: Bool {
        answerSwitchMode != "horizontal"
    }
    private var visibleSections: [(Int, String)] {
        if verticalMode {
            return Array(ids.enumerated())
        }
        guard ids.indices.contains(index) else { return [] }
        return [(index, ids[index])]
    }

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

    private var currentID: String { ids[index] }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            GeometryReader { geo in
            ScrollViewReader { proxy in
            ZStack {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        // 上下模式：全部回答纵向连续排布；
                        // 左右模式：只渲染当前回答，上下滑动
                        // 只滚当前回答内部，左右滑动才切换。
                        ForEach(visibleSections,
                                id: \.1) { i, id in
                            // 每段至少占满一屏：「上拉查看」钉在
                            // 段落最底部，下一段完全在折叠线以下，
                            // 不露出作者/正文。长回答自然更高。
                            VStack(spacing: 0) {
                            AnswerSectionView(
                                answerID: id,
                                pageText: ids.count > 1
                                    ? (total > 0
                                        ? "\(i + 1) / \(total)"
                                        : "第 \(i + 1) 个回答")
                                    : nil,
                                onLoaded: { answer in
                                    handleLoaded(id: id,
                                                 answer: answer)
                                })
                            Spacer(minLength: 0)
                            // 左右滑动模式不显示「上拉查看」。
                            if verticalMode,
                               i < ids.count - 1 || !isEnd {
                                nextDivider {
                                    if i + 1 < ids.count {
                                        withAnimation(.easeInOut(
                                            duration: 0.35)) {
                                            proxy.scrollTo(
                                                ids[i + 1],
                                                anchor: .top)
                                        }
                                        titleCollapsed = false
                                    }
                                }
                            }
                            }
                            .frame(minHeight: geo.size.height,
                                   alignment: .top)
                            .id(id)
                            .background(GeometryReader { g in
                                Color.clear.preference(
                                    key: AnswerSectionTopKey.self,
                                    value: [i: g.frame(
                                        in: .named("answerScroll"))
                                        .minY])
                            })
                        }
                        if verticalMode, isEnd, ids.count > 1 {
                            Text("已经是最后一个回答")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 24)
                        } else if !isEnd {
                            Color.clear.frame(height: 1)
                                .onAppear {
                                    Task { await loadMore() }
                                }
                        }
                    }
                }
                .background(ScrollDampingView(
                    enabled: verticalMode))
                .coordinateSpace(name: "answerScroll")
                .onPreferenceChange(AnswerSectionTopKey.self) { tops in
                    updateCurrent(tops: tops, proxy: proxy,
                                  viewportHeight: geo.size.height)
                }
                .onScrollPhaseChange { oldPhase, newPhase in
                    scrollInteracting = newPhase == .interacting
                    if newPhase == .interacting,
                       oldPhase != .interacting {
                        indexBeforeInteraction = index
                    }
                    if verticalMode, newPhase == .idle,
                       snappingTo == nil {
                        // 惯性滚动停稳后兜底：当前回答顶部还没
                        // 对齐且已占屏过半，吸附到顶部整屏显示。
                        if let top = lastTops[index],
                           top > 1, top < geo.size.height / 2 {
                            snap(to: index, anchor: .top,
                                 proxy: proxy)
                        } else {
                            _ = maybeSnap(
                                tops: lastTops, proxy: proxy,
                                viewportHeight: geo.size.height)
                        }
                    }
                    if verticalMode, oldPhase == .interacting,
                       newPhase != .interacting {
                        // 松手这一刻判定吸附：拖动中已切段则
                        // 吸附到新段顶部，否则看相邻段是否过半。
                        if index != indexBeforeInteraction,
                           snappingTo == nil,
                           let top = lastTops[index],
                           (top > 1
                            && top < geo.size.height / 2)
                            || (index < indexBeforeInteraction
                                && (lastTops[indexBeforeInteraction]
                                    ?? 0) > geo.size.height / 2) {
                            snap(to: index, anchor: .top,
                                 proxy: proxy)
                        } else {
                            _ = maybeSnap(
                                tops: lastTops, proxy: proxy,
                                viewportHeight: geo.size.height)
                        }
                    }
                }
                // 左右滑动切换回答（左右模式）：左滑下一个、
                // 右滑上一个；左边缘起手留给系统右滑返回。
                .background(HorizontalSwipeView(
                    enabled: !verticalMode) { dx in
                    if dx < 0 {
                        if answerSwitchHaptic {
                            UIImpactFeedbackGenerator(style: .light)
                                .impactOccurred()
                        }
                        goNext(proxy: proxy)
                    } else if index > 0 {
                        if answerSwitchHaptic {
                            UIImpactFeedbackGenerator(style: .light)
                                .impactOccurred()
                        }
                        titleCollapsed = false
                        index -= 1
                    }
                })
                .onChange(of: index) { _, newIndex in
                    // 左右模式切换回答后回到新回答顶部。
                    if !verticalMode,
                       ids.indices.contains(newIndex) {
                        proxy.scrollTo(ids[newIndex],
                                       anchor: .top)
                    }
                }
                // 屏幕右边缘下滑按钮：点按滚到下一个回答段落，
                // 可上下拖到边缘任意位置，位置记住。
                // 左右滑动模式不显示下一个回答按钮。
                if verticalMode,
                   index < ids.count - 1 || !isEnd {
                    nextAnswerButton(containerHeight: geo.size.height) {
                        goNext(proxy: proxy)
                    }
                    .position(
                        x: geo.size.width - 34,
                        y: nextButtonDragY
                            ?? (40 + CGFloat(nextButtonY)
                                * max(0, geo.size.height - 80)))
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if let currentAnswer {
                    floatingActions(currentAnswer)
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
            .task {
                // 初始定位到进入时的回答段（无动画），
                // 定位完成后再开启滚动追踪。
                if index > 0 {
                    proxy.scrollTo(currentID, anchor: .top)
                }
                refreshCurrentState()
                try? await Task.sleep(nanoseconds: 350_000_000)
                trackingEnabled = true
            }
            .onChange(of: ids) { _, _ in
                if pendingSequenceScroll {
                    pendingSequenceScroll = false
                    trackingEnabled = false
                    proxy.scrollTo(currentID, anchor: .top)
                    refreshCurrentState()
                    Task {
                        try? await Task.sleep(
                            nanoseconds: 350_000_000)
                        trackingEnabled = true
                    }
                }
                preloadNeighbors()
            }
            }
            }
        }
        .background(Theme.pageBackground)
        .toolbarVisibility(.hidden, for: .navigationBar)
        // 系统右划返回：跟手视差、露出上一页（自绘位移会露白底）
        .enableInteractivePop()
        .toolbarVisibility(.hidden, for: .tabBar)
        .task {
            await prepareSequence()
            preloadNeighbors()
        }
        .onChange(of: index) { _, newIndex in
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

    /// 段落间「上拉查看」分隔（官方 App 同款），点按滚到下一段。
    private func nextDivider(action: @escaping () -> Void) -> some View {
        Button(action: action) {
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

    /// 按各段顶部位置判定当前回答：最后一个顶部已越过
    /// 视口上部阈值的段落即当前段；同时驱动标题折叠。
    /// 上滑时下一段占屏过半、或下滑时上一段占屏过半，
    /// 自动整屏吸附到那一段，并在吸附这一刻轻震一下。
    private func updateCurrent(tops: [Int: CGFloat],
                               proxy: ScrollViewProxy,
                               viewportHeight: CGFloat) {
        guard trackingEnabled, !tops.isEmpty,
              viewportHeight > 0 else { return }
        lastTops = tops
        if !scrollInteracting,
           maybeSnap(tops: tops, proxy: proxy,
                     viewportHeight: viewportHeight) {
            return
        }
        let passed = tops.filter { $0.value <= 160 }
        if let current = passed.keys.max(),
           ids.indices.contains(current), current != index {
            index = current
        }
        // 标题折叠：当前段已上滑一段则折叠，
        // 回到整个列表顶部再展开（阈值拉开防跳动）。
        if let firstTop = tops[0], firstTop >= -6 {
            if titleCollapsed { titleCollapsed = false }
        } else if let top = tops[index], top < -56,
                  !titleCollapsed {
            titleCollapsed = true
        }
    }

    /// 相邻段占屏过半则吸附过去；返回是否触发了吸附。
    private func maybeSnap(tops: [Int: CGFloat],
                           proxy: ScrollViewProxy,
                           viewportHeight: CGFloat) -> Bool {
        guard verticalMode, trackingEnabled, snappingTo == nil,
              viewportHeight > 0 else { return false }
        if index + 1 < ids.count,
           let nextTop = tops[index + 1],
           nextTop > 1, nextTop < viewportHeight / 2 {
            snap(to: index + 1, anchor: .top, proxy: proxy)
            return true
        }
        if index > 0, let currentTop = tops[index],
           currentTop > viewportHeight / 2,
           currentTop < viewportHeight - 1 {
            // 上一段顶部对齐视口顶部，从头整屏显示。
            snap(to: index - 1, anchor: .top, proxy: proxy)
            return true
        }
        return false
    }

    /// 整屏吸附到目标段：吸附开始这一刻轻震一下。
    private func snap(to target: Int, anchor: UnitPoint,
                      proxy: ScrollViewProxy) {
        snappingTo = target
        index = target
        titleCollapsed = false
        if answerSwitchHaptic {
            UIImpactFeedbackGenerator(style: .light)
                .impactOccurred()
        }
        withAnimation(.easeInOut(duration: 0.35)) {
            proxy.scrollTo(ids[target], anchor: anchor)
        }
        Task {
            try? await Task.sleep(nanoseconds: 500_000_000)
            if snappingTo == target {
                snappingTo = nil
            }
        }
    }

    /// 段落加载完成回调：问题标题/序列定位、当前段状态刷新。
    private func handleLoaded(id: String, answer: Answer) {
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

    /// 滚到下一个回答段落；已到已加载末尾且还有更多时先加载再滚。
    private func goNext(proxy: ScrollViewProxy) {
        if !verticalMode {
            // 左右模式：直接切到下一个回答并回到顶部。
            if index < ids.count - 1 {
                titleCollapsed = false
                index += 1
            } else if !isEnd {
                Task {
                    await loadMore()
                    if index < ids.count - 1 {
                        titleCollapsed = false
                        index += 1
                    }
                }
            }
            return
        }
        if index < ids.count - 1 {
            titleCollapsed = false
            withAnimation(.easeInOut(duration: 0.35)) {
                proxy.scrollTo(ids[index + 1], anchor: .top)
            }
        } else if !isEnd {
            Task {
                await loadMore()
                if index < ids.count - 1 {
                    titleCollapsed = false
                    withAnimation(.easeInOut(duration: 0.35)) {
                        proxy.scrollTo(ids[index + 1],
                                       anchor: .top)
                    }
                }
            }
        }
    }

    /// 预载上/下两个回答进缓存，滚到时直接渲染不转圈。
    private func preloadNeighbors() {
        let neighbors = [index - 1, index + 1, index + 2]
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

    /// 边缘下滑按钮：点按滚到下一段，上下拖动改变位置。
    private func nextAnswerButton(containerHeight: CGFloat,
                                  action: @escaping () -> Void)
        -> some View {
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
                            action()
                        } else if let y = nextButtonDragY {
                            let range = max(1, containerHeight - 80)
                            nextButtonY = Double(
                                min(max(0, (y - 40) / range), 1))
                        }
                        nextButtonDragY = nil
                    })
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
        pendingSequenceScroll = true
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

    /// 右下角浮动胶囊：评论 + 更多菜单（赞同/收藏/复制链接/分享），
    /// 作用于当前段落；与右边缘下滑按钮错开：贴右下角，底部留 24。
    private func floatingActions(_ answer: Answer) -> some View {
        HStack(spacing: 0) {
            Button {
                push(.comments(resource: "answers", id: currentID,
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

/// 各回答段顶部在滚动视口中的位置（段序号 -> minY），
/// 父级据此判定当前段与标题折叠。
private struct AnswerSectionTopKey: PreferenceKey {
    static var defaultValue: [Int: CGFloat] = [:]
    static func reduce(value: inout [Int: CGFloat],
                       nextValue: () -> [Int: CGFloat]) {
        value.merge(nextValue()) { _, new in new }
    }
}

/// 连续滚动中的单个回答段落：作者行+正文+IP/页码，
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
                        || pageText != nil {
                        HStack(spacing: 8) {
                            if let ip = answer.ipInfo, !ip.isEmpty {
                                Text(ip)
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

    private var displayContent: String? {
        if let content, !content.isEmpty { return content }
        return fetchedContent
    }

    var body: some View {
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
        .task { await loadIfNeeded() }
    }

    /// 通知/历史/站内链接进来时没有正文，拉想法详情补齐；
    /// 有正文时也记一条浏览历史。
    private func loadIfNeeded() async {
        if let displayContent, !displayContent.isEmpty {
            recordHistory(html: displayContent,
                          authorName: author?.name)
            return
        }
        guard !loading else { return }
        loading = true
        defer { loading = false }
        do {
            let target = try await session.api.pin(id: pinID)
            fetchedAuthor = target.author
            let html = target.contentText
                ?? APIClient.pinHTML(target.pinSegments ?? [])
            fetchedContent = html.isEmpty ? nil : html
            loadFailed = fetchedContent == nil
            if let fetchedContent {
                recordHistory(html: fetchedContent,
                              authorName: target.author?.name)
            }
        } catch {
            loadFailed = true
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
