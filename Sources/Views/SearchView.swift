import SwiftUI

/// 搜索历史：UserDefaults 持久化，去重提前，最多 20 条。
enum SearchHistory {
    private static let key = "searchHistory"
    private static let limit = 20

    static func load() -> [String] {
        UserDefaults.standard.stringArray(forKey: key) ?? []
    }

    @discardableResult
    static func record(_ query: String) -> [String] {
        var history = load().filter { $0 != query }
        history.insert(query, at: 0)
        history = Array(history.prefix(limit))
        UserDefaults.standard.set(history, forKey: key)
        return history
    }

    static func save(_ history: [String]) {
        UserDefaults.standard.set(history, forKey: key)
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: key)
    }
}

/// 搜索页：从主页右上角推入。弹出回主页即销毁状态，下次进来是干净页面；
/// 从结果 push 进详情时本页留在导航栈里，返回时结果保留。
struct SearchView: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.pushRoute) private var push
    @State private var query = ""
    @State private var items: [SearchItem] = []
    @State private var offset = 0
    @State private var isEnd = true
    @State private var loading = false
    @State private var searched = false
    @State private var error: String?
    /// 搜索代次：清空/新搜索时递增，丢弃已过期的在途响应。
    @State private var searchGeneration = 0
    /// 设置开关：显示搜索历史（默认开）。关时不显示、也不再记录。
    @AppStorage("showSearchHistory") private var showSearchHistory = true
    @AppStorage("homeListStyle") private var homeListStyle = "dashed"
    @State private var history: [String] = SearchHistory.load()
    @FocusState private var searchFocused: Bool

    var body: some View {
        Group {
            if items.isEmpty && loading {
                LoadingView(text: "搜索中…")
            } else if items.isEmpty, let error {
                ErrorView(message: error) { Task { await search(first: true) } }
            } else if items.isEmpty {
                if searched {
                    EmptyStateView(text: "没有找到相关内容")
                } else if showSearchHistory && !history.isEmpty {
                    // 初始状态显示搜索历史；reset 只清结果，不清历史。
                    historyList
                } else {
                    EmptyStateView(text: "搜索问题、回答、文章、用户")
                }
            } else {
                List {
                    ForEach(items) { item in
                        Group {
                            if item.object?.type == "zvideo"
                                || item.object?.type == "video" {
                                // 视频结果当前页内联播放，不跳转
                                SearchRow(item: item, inlineVideo: true)
                            } else {
                                Button {
                                    open(item)
                                } label: {
                                    SearchRow(item: item)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .cardRowStyle()
                        .onAppear {
                            if item.id == items.last?.id {
                                Task { await search(first: false) }
                            }
                        }
                    }
                    if loading {
                        LoadMoreFooter()
                            .plainListRow()
                    }
                }
                .cardListStyle()
                .contentMargins(.top, 0, for: .scrollContent)
            }
        }
        // 自绘搜索栏：.searchable 与 List 顶部 inset 叠加会在搜索框下
        // 留一大块空白占位，改 safeAreaInset 固定顶部消除。
        .cardPageBackground()
        .safeAreaInset(edge: .top, spacing: 0) {
            searchBar
        }
        .navigationTitle("搜索")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: query) { _, newValue in
            // 清空输入（包括点搜索框的取消/清除）即清掉结果，回到初始状态。
            if newValue.trimmingCharacters(in: .whitespaces).isEmpty {
                reset()
            }
        }
        .onAppear {
            // 每次出现刷新历史（设置开关/清空可能在别处改过）。
            history = SearchHistory.load()
            // 首次进来自动聚焦弹键盘；从详情返回时 query 非空不抢焦点。
            if query.isEmpty {
                searchFocused = true
            }
        }
    }

    private var searchBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("搜索知乎", text: $query)
                .focused($searchFocused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .onSubmit {
                    Task { await search(first: true) }
                }
            if !query.isEmpty {
                Button {
                    query = ""
                    searchFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 36)
        .background(
            Color(uiColor: .tertiarySystemFill),
            in: RoundedRectangle(cornerRadius: 10))
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(homeListStyle == "card"
                    ? Theme.pageBackground
                    : Color(uiColor: .systemBackground))
    }

    private var historyList: some View {
        List {
            Section {
                ForEach(history, id: \.self) { term in
                    Button {
                        query = term
                        Task { await search(first: true, term: term) }
                    } label: {
                        Label(term, systemImage: "clock.arrow.circlepath")
                            .lineLimit(1)
                            .foregroundStyle(.primary)
                    }
                    .buttonStyle(.plain)
                    .cardRowStyle()
                }
                .onDelete { offsets in
                    history.remove(atOffsets: offsets)
                    SearchHistory.save(history)
                }
            } header: {
                HStack {
                    Text("搜索历史")
                    Spacer()
                    Button("清空") {
                        SearchHistory.clear()
                        history = []
                    }
                    .font(.caption)
                }
            }
        }
        .cardListStyle()
        .contentMargins(.top, 0, for: .scrollContent)
    }

    private func reset() {
        searchGeneration += 1
        if !query.isEmpty { query = "" }
        items = []
        offset = 0
        isEnd = true
        loading = false
        searched = false
        error = nil
    }

    private func search(first: Bool, term: String? = nil) async {
        let q = (term ?? query).trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty, !loading else { return }
        if !first, isEnd { return }
        if first {
            // 新搜索立刻清掉旧结果，加载中只显示 loading，不闪上次结果。
            searchGeneration += 1
            items = []
            offset = 0
            isEnd = true
            searched = false
            error = nil
        }
        let generation = searchGeneration
        loading = true
        do {
            let page = try await session.api.search(
                query: q, offset: first ? 0 : offset)
            // 期间被清空/发起了新搜索，丢弃过期响应。
            guard generation == searchGeneration else { return }
            loading = false
            // search_v3 首条常是非内容卡片（相关搜索等），object 非空但
            // 标题/摘要全空，渲染成顶部空白行；只保留可打开且有标题的。
            let objects = page.data.filter { item in
                guard let obj = item.object else { return false }
                let supported = ["answer", "article", "question",
                                 "people", "member", "pin",
                                 "zvideo", "video", "topic", "column"]
                guard supported.contains(obj.type) else { return false }
                let title = APIClient.plainText(obj.displayTitle)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let excerpt = APIClient.plainText(
                    obj.excerpt ?? obj.content
                        ?? APIClient.pinExcerptText(obj.pinSegments ?? []))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                return !title.isEmpty || !excerpt.isEmpty
            }
            if first {
                items = objects
                offset = page.data.count
            } else {
                let known = Set(items.map(\.id))
                items += objects.filter { !known.contains($0.id) }
                offset += page.data.count
            }
            isEnd = page.paging?.isEnd ?? true
            searched = true
            error = nil
            // 搜索成功才记历史；开关关时不记录（已有历史保留，重新打开还能看到）。
            if first && showSearchHistory {
                history = SearchHistory.record(q)
            }
        } catch {
            guard generation == searchGeneration else { return }
            loading = false
            if items.isEmpty {
                self.error = (error as? APIError)?.errorDescription
                    ?? error.localizedDescription
            }
        }
    }

    private func open(_ item: SearchItem) {
        guard let obj = item.object else { return }
        switch obj.type {
        case "answer":
            push(.answer(id: obj.id, title: obj.question?.title,
                         context: AnswerContext(questionID: obj.question?.id)))
        case "article":
            push(.article(id: obj.id))
        case "question":
            push(.question(id: obj.id))
        case "people", "member":
            push(.member(key: obj.urlToken ?? obj.id))
        case "pin":
            push(.pin(id: obj.id,
                      content: obj.content
                        ?? obj.pinSegments.map(APIClient.pinHTML),
                      author: obj.author))
        case "zvideo", "video":
            break // 视频结果内联播放，不跳转
        case "topic":
            if let u = URL(string: obj.url
                ?? "https://www.zhihu.com/topic/\(obj.id)") {
                LinkOpener(push: push).open(u)
            }
        case "column":
            if let u = URL(string: obj.url
                ?? "https://zhuanlan.zhihu.com/\(obj.id)") {
                LinkOpener(push: push).open(u)
            }
        default:
            if let raw = obj.url, let u = URL(string: raw) {
                LinkOpener(push: push).open(u)
            }
        }
    }
}

struct SearchRow: View {
    let item: SearchItem
    var inlineVideo: Bool = false
    @Environment(\.pushRoute) private var push

    var body: some View {
        let obj = item.object
        VStack(alignment: .leading, spacing: 8) {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(APIClient.plainText(
                    (obj?.displayTitle.isEmpty == false)
                        ? (obj?.displayTitle ?? "")
                        : (obj?.excerpt ?? obj?.content
                            ?? APIClient.pinExcerptText(
                                obj?.pinSegments ?? []))))
                    .font(.headline)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if let excerpt = obj?.excerpt, !excerpt.isEmpty {
                    Text(APIClient.plainText(excerpt))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                HStack(spacing: 12) {
                    Text(kindLabel)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    if let author = obj?.author?.name {
                        Text(author)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .layoutPriority(-1)
                    }
                    if let votes = obj?.voteupCount, votes > 0 {
                        CountLabel(text: Format.count(votes), systemImage: "arrowtriangle.up")
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    if let answers = obj?.answerCount, answers > 0 {
                        Text("\(Format.count(answers)) 回答")
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    if let followers = obj?.followerCount, followers > 0 {
                        Text("\(Format.count(followers)) 关注")
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                }
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if obj?.type == "people" || obj?.type == "member" {
                AvatarView(url: obj?.avatarURL, size: 44)
            } else if !inlineVideo, let thumb = obj?.thumbnail, let u = URL(string: thumb) {
                AsyncImage(url: u) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFill()
                    default:
                        Color.secondary.opacity(0.12)
                    }
                }
                .frame(width: 84, height: 63)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay {
                    if obj?.type == "zvideo" || obj?.type == "video"
                        || (obj?.pinSegments?
                            .contains(where: \.isVideo) ?? false) {
                        Image(systemName: "play.circle.fill")
                            .foregroundStyle(.white.opacity(0.92))
                            .shadow(radius: 4)
                    }
                }
            }
        }
        if inlineVideo, let obj {
            InlineVideoView(videoID: obj.id, cover: obj.thumbnail,
                            title: nil)
            Button {
                push(.comments(resource: "zvideos", id: obj.id,
                               count: obj.commentCount))
            } label: {
                Label(obj.commentCount > 0
                      ? "\(Format.count(obj.commentCount)) 评论" : "评论",
                      systemImage: "text.bubble")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
        }
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }

    private var kindLabel: String {
        switch item.object?.type {
        case "answer": return "回答"
        case "article": return "文章"
        case "question": return "问题"
        case "people", "member": return "用户"
        case "pin": return "想法"
        case "zvideo", "video": return "视频"
        case "topic": return "话题"
        case "column": return "专栏"
        default: return "内容"
        }
    }
}
