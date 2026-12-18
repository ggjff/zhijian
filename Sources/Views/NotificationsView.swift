import SwiftUI

/// 通知中心：全部/赞同/评论/关注分类，未读标记，全部已读。
/// 私有接口，只走登录态（accountRequired），不回退游客。
struct NotificationsView: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.pushRoute) private var push
    @State private var entry: APIClient.NotificationEntry = .all
    @State private var items: [NotificationItem] = []
    @State private var nextURL: String?
    @State private var isEnd = false
    @State private var loading = false
    @State private var loaded = false
    @State private var error: String?
    @State private var markingRead = false
    /// 切换分类时递增，丢弃旧分类的在途响应。
    @State private var generation = 0

    var body: some View {
        VStack(spacing: 0) {
            Picker("分类", selection: $entry) {
                ForEach(APIClient.NotificationEntry.allCases, id: \.self) {
                    Text($0.label).tag($0)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            Divider()
            content
        }
        .cardPageBackground()
        .navigationTitle("通知")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("全部已读") {
                    Task { await markAllRead() }
                }
                .disabled(markingRead || items.allSatisfy { $0.isRead })
            }
        }
        .task(id: entry) {
            generation += 1
            await load(first: true, generation: generation)
        }
    }

    @ViewBuilder
    private var content: some View {
        if items.isEmpty && loading {
            LoadingView()
        } else if items.isEmpty, let error {
            ErrorView(message: error) {
                Task { await load(first: true, generation: generation) }
            }
        } else if items.isEmpty && loaded {
            EmptyStateView(text: "暂无通知")
        } else {
            List {
                ForEach(items) { item in
                    VStack(alignment: .leading, spacing: 8) {
                        Button {
                            open(item)
                        } label: {
                            NotificationRow(item: item)
                        }
                        .buttonStyle(.plain)
                        if let vid = Self.videoID(for: item) {
                            // 视频通知当前页内联播放，不跳转
                            InlineVideoView(videoID: vid, cover: nil,
                                            title: nil)
                            Button {
                                push(.comments(resource: "zvideos",
                                               id: vid, count: 0))
                            } label: {
                                Label("评论",
                                      systemImage: "text.bubble")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    .cardRowStyle()
                    .onAppear {
                        if item.id == items.last?.id {
                            Task {
                                await load(first: false,
                                           generation: generation)
                            }
                        }
                    }
                }
                if loading && !items.isEmpty {
                    LoadMoreFooter()
                        .plainListRow()
                }
            }
            .cardListStyle()
            .refreshable {
                await load(first: true, generation: generation)
            }
        }
    }

    private func load(first: Bool, generation gen: Int) async {
        if first {
            items = []
            nextURL = nil
            isEnd = false
            loaded = false
            error = nil
        } else {
            guard !loading, !isEnd, nextURL != nil else { return }
        }
        loading = true
        defer { if gen == generation { loading = false } }
        do {
            let page = try await session.api.notifications(
                entry: entry, nextURL: first ? nil : nextURL)
            guard gen == generation else { return }
            if first {
                items = page.data
            } else {
                let seen = Set(items.map { $0.id })
                items += page.data.filter { !seen.contains($0.id) }
            }
            nextURL = (page.paging?.next.isEmpty == false)
                ? page.paging?.next : nil
            isEnd = page.paging?.isEnd ?? (nextURL == nil)
            loaded = true
            error = nil
        } catch {
            guard gen == generation else { return }
            if items.isEmpty {
                self.error = (error as? APIError)?.errorDescription
                    ?? error.localizedDescription
            } else {
                session.showToast("加载失败")
            }
            loaded = true
        }
    }

    private func markAllRead() async {
        guard !markingRead else { return }
        markingRead = true
        defer { markingRead = false }
        do {
            try await session.api.markAllNotificationsRead()
            for i in items.indices { items[i].isRead = true }
            session.clearUnreadNotifications()
            session.showToast("已全部标为已读")
        } catch {
            session.showToast("操作失败")
        }
    }

    private func open(_ item: NotificationItem) {
        // 视频通知已在行内内联播放，点行不跳转
        if Self.videoID(for: item) != nil { return }
        if let route = Self.route(for: item) {
            push(route)
        } else {
            session.showToast("暂不支持打开这类通知")
        }
    }

    /// 通知指向的 zvideo id（有则行内内联播放）。
    static func videoID(for item: NotificationItem) -> String? {
        let target = item.effectiveTarget
        if let target {
            if (target.type == "zvideo" || target.type == "video"),
               !target.id.isEmpty {
                return target.id
            }
            if let vid = target.zvideoID, !vid.isEmpty { return vid }
            for link in [target.link, target.url] {
                guard let link, !link.isEmpty else { continue }
                let absolute = link.hasPrefix("/")
                    ? "https://www.zhihu.com" + link : link
                if let url = URL(string: absolute),
                   let route = ZhihuLink.route(for: url),
                   case .video(let id) = route {
                    return id
                }
            }
        }
        return nil
    }

    /// 通知目标 -> 路由：先解析 link/url，再按 target.type/id 兜底。
    static func route(for item: NotificationItem) -> Route? {
        let target = item.effectiveTarget
        for link in [target?.link, target?.url] {
            guard let link, !link.isEmpty else { continue }
            let absolute = link.hasPrefix("/")
                ? "https://www.zhihu.com" + link : link
            if let url = URL(string: absolute),
               let route = ZhihuLink.route(for: url) {
                return route
            }
        }
        if let target, !target.id.isEmpty {
            switch target.type {
            case "answer":
                return .answer(id: target.id, title: target.questionTitle,
                               context: target.questionID.map {
                                   AnswerContext(questionID: $0)
                               })
            case "article":
                return .article(id: target.id)
            case "question":
                return .question(id: target.id)
            case "pin":
                return .pin(id: target.id, content: nil, author: nil)
            case "zvideo", "video":
                return .video(id: target.id)
            case "member", "people":
                return .member(key: target.id)
            case "comment":
                // 评论通知按携带的父内容 id 进对应详情
                if let aid = target.answerID, !aid.isEmpty {
                    return .answer(id: aid, title: target.questionTitle,
                                   context: target.questionID.map {
                                       AnswerContext(questionID: $0)
                                   })
                }
                if let aid = target.articleID, !aid.isEmpty {
                    return .article(id: aid)
                }
                if let pid = target.pinID, !pid.isEmpty {
                    return .pin(id: pid, content: nil, author: nil)
                }
                if let vid = target.zvideoID, !vid.isEmpty {
                    return .video(id: vid)
                }
                if let qid = target.questionID, !qid.isEmpty {
                    return .question(id: qid)
                }
            default:
                break
            }
        }
        // 目标无路由时试 actor 链接（关注/系统通知等）
        if let link = item.actor?.link, !link.isEmpty {
            let absolute = link.hasPrefix("/")
                ? "https://www.zhihu.com" + link : link
            if let url = URL(string: absolute),
               let route = ZhihuLink.route(for: url) {
                return route
            }
        }
        // 关注通知：进对方主页。
        if item.type == "FOLLOW_USER",
           let token = item.actor?.urlToken, !token.isEmpty {
            return .member(key: token)
        }
        return nil
    }
}

private struct NotificationRow: View {
    let item: NotificationItem

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            AvatarView(url: item.actor?.avatarURL, size: 40)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(item.actor?.name ?? "系统通知")
                        .font(.subheadline.bold())
                        .lineLimit(1)
                    if !item.isRead {
                        Circle()
                            .fill(Theme.accent)
                            .frame(width: 8, height: 8)
                    }
                    Spacer()
                    Text(Format.time(item.createTime))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(actionText)
                    .font(.subheadline)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                if let quote = item.quote {
                    Text(APIClient.plainText(quote))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            Theme.pageBackground,
                            in: RoundedRectangle(cornerRadius: 6))
                }
            }
        }
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .opacity(item.isRead ? 0.75 : 1)
    }

    private var actionText: String {
        let verb = APIClient.plainText(item.verb)
        let body = APIClient.plainText(item.body)
        if verb.isEmpty || body.hasPrefix(verb) { return body }
        return "\(verb) \(body)"
    }
}
