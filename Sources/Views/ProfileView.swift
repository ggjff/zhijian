import SwiftUI

struct ProfileView: View {
    let memberKey: String
    @Environment(SessionStore.self) private var session
    @Environment(\.pushRoute) private var push
    @State private var member: Member?
    @State private var error: String?
    @State private var following = false
    @State private var tab = 0  // 0 回答 1 文章
    @State private var answers: [Answer] = []
    @State private var articles: [Article] = []
    @State private var answersOffset = 0
    @State private var articlesOffset = 0
    @State private var answersEnd = false
    @State private var articlesEnd = false
    @State private var loading = false

    var body: some View {
        Group {
            if let member {
                List {
                    Section {
                        header(member)
                    }
                    Section {
                        Picker("内容", selection: $tab) {
                            Text("回答").tag(0)
                            Text("文章").tag(1)
                        }
                        .pickerStyle(.segmented)
                        .listRowSeparator(.hidden)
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
                                .onAppear {
                                    if answer.id == answers.last?.id {
                                        Task { await loadAnswers(first: false) }
                                    }
                                }
                            }
                            if answers.isEmpty && !loading {
                                EmptyStateView(text: "暂无回答")
                                    .frame(height: 120)
                            }
                        } else {
                            ForEach(articles) { article in
                                Button {
                                    push(.article(id: article.id))
                                } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text(article.title)
                                            .font(.headline)
                                            .multilineTextAlignment(.leading)
                                        Text(APIClient.plainText(article.excerpt))
                                            .font(.subheadline)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(3)
                                            .multilineTextAlignment(.leading)
                                        HStack(spacing: 14) {
                                            Label(Format.count(article.voteupCount),
                                                  systemImage: "arrowtriangle.up")
                                            Label(Format.count(article.commentCount),
                                                  systemImage: "text.bubble")
                                        }
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    }
                                    .padding(.vertical, 6)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .onAppear {
                                    if article.id == articles.last?.id {
                                        Task { await loadArticles(first: false) }
                                    }
                                }
                            }
                            if articles.isEmpty && !loading {
                                EmptyStateView(text: "暂无文章")
                                    .frame(height: 120)
                            }
                        }
                        if loading {
                            LoadMoreFooter()
                        }
                    }
                }
                .listStyle(.plain)
                .refreshable { await loadAll() }
            } else if let error {
                ErrorView(message: error) { Task { await loadAll() } }
            } else {
                LoadingView()
            }
        }
        .navigationTitle(member?.name ?? "用户")
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadAll() }
        .onChange(of: tab) { _, newTab in
            Task {
                if newTab == 1 && articles.isEmpty {
                    await loadArticles(first: true)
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
                stat(Format.count(member.followerCount), "关注者")
                stat(Format.count(member.followingCount), "关注")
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

struct MeView: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.pushRoute) private var push
    /// 设置开关：显示搜索历史（默认开）。
    @AppStorage("showSearchHistory") private var showSearchHistory = true

    var body: some View {
        List {
            if let me = session.me, session.isLoggedIn {
                Section {
                    Button {
                        let key = me.profileKey
                        if !key.isEmpty {
                            push(.member(key: key))
                        }
                    } label: {
                        HStack(spacing: 14) {
                            AvatarView(url: me.avatarURL, size: 56)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(me.name).font(.headline)
                                if let headline = me.headline, !headline.isEmpty {
                                    Text(headline)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
                Section {
                    Button(role: .destructive) {
                        Task { await session.logout() }
                    } label: {
                        Text("退出登录")
                    }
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
            Section("设置") {
                Toggle("显示搜索历史", isOn: $showSearchHistory)
                    .tint(Theme.accent)
            }
            Section {
                LabeledContent("版本", value: "0.1.0")
                LabeledContent("协议", value: "GPL-3.0")
            } footer: {
                Text("知简是第三方开源客户端，与知乎官方无关。接口逻辑参考 huamurui/zhihu-minus-minus。")
            }
        }
        .navigationTitle("我的")
    }
}
