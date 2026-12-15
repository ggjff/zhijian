import SwiftUI

/// 详情页底部操作条：赞同 / 收藏 / 评论
struct DetailActionBar: View {
    var voteCount: Int
    var voted: Bool
    var collected: Bool
    var commentCount: Int
    var onVote: () -> Void
    var onCollect: () -> Void
    var onComments: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button(action: onVote) {
                Label(Format.count(voteCount),
                      systemImage: voted ? "arrowtriangle.up.fill" : "arrowtriangle.up")
                    .frame(maxWidth: .infinity)
            }
            .foregroundStyle(voted ? Theme.accent : .primary)
            Button(action: onCollect) {
                Label("收藏", systemImage: collected ? "star.fill" : "star")
                    .frame(maxWidth: .infinity)
            }
            .foregroundStyle(collected ? Color.orange : .primary)
            Button(action: onComments) {
                Label(Format.count(commentCount), systemImage: "text.bubble")
                    .frame(maxWidth: .infinity)
            }
            .foregroundStyle(.primary)
        }
        .font(.subheadline)
        .padding(.vertical, 10)
        .background(.bar)
    }
}

struct AuthorHeader: View {
    let author: Author?
    var time: Int = 0
    @Environment(\.pushRoute) private var push

    var body: some View {
        if let author {
            Button {
                if let key = author.profileKey {
                    push(.member(key: key))
                }
            } label: {
                HStack(spacing: 10) {
                    AvatarView(url: author.avatarURL, size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(author.name).font(.subheadline.bold())
                        if let headline = author.headline, !headline.isEmpty {
                            Text(headline)
                                .font(.caption).foregroundStyle(.secondary)
                                .lineLimit(1)
                        } else if time > 0 {
                            Text(Format.time(time))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                }
            }
            .buttonStyle(.plain)
        }
    }
}

struct AnswerDetailView: View {
    let answerID: String
    var questionTitle: String?
    @Environment(SessionStore.self) private var session
    @Environment(\.pushRoute) private var push
    @State private var answer: Answer?
    @State private var error: String?
    @State private var voted = false
    @State private var collected = false
    @State private var voteCount = 0

    var body: some View {
        Group {
            if let answer {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if let q = answer.question {
                            Button {
                                push(.question(id: q.id))
                            } label: {
                                Text(q.title)
                                    .font(.title3.bold())
                                    .multilineTextAlignment(.leading)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                        } else if let questionTitle {
                            Text(questionTitle).font(.title3.bold())
                        }
                        AuthorHeader(author: answer.author, time: answer.createdTime)
                        RichTextView(html: answer.content) { url in
                            LinkOpener(push: push).open(url)
                        }
                        if let ip = answer.ipInfo, !ip.isEmpty {
                            Text(ip).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(16)
                }
                .safeAreaInset(edge: .bottom) {
                    DetailActionBar(
                        voteCount: voteCount, voted: voted,
                        collected: collected,
                        commentCount: answer.commentCount,
                        onVote: { Task { await toggleVote() } },
                        onCollect: { Task { await collect() } },
                        onComments: {
                            push(.comments(resource: "answers", id: answerID,
                                           count: answer.commentCount))
                        })
                }
            } else if let error {
                ErrorView(message: error) { Task { await load() } }
            } else {
                LoadingView()
            }
        }
        .navigationTitle("回答")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func load() async {
        guard answer == nil else { return }
        do {
            let a = try await session.api.answer(id: answerID)
            answer = a
            voted = (a.relationship?.voting ?? 0) > 0
            collected = a.relationship?.isFavorited ?? false
            voteCount = a.voteupCount
        } catch {
            self.error = (error as? APIError)?.errorDescription
                ?? error.localizedDescription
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

    private func collect() async {
        guard session.requireLogin() else { return }
        do {
            try await session.api.collectAnswer(id: answerID)
            collected = true
            session.showToast("已收藏")
        } catch {
            session.showToast("收藏失败")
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
                    }
                    .padding(16)
                }
                .safeAreaInset(edge: .bottom) {
                    DetailActionBar(
                        voteCount: voteCount, voted: voted,
                        collected: collected,
                        commentCount: article.commentCount,
                        onVote: { Task { await toggleVote() } },
                        onCollect: { Task { await collect() } },
                        onComments: {
                            push(.comments(resource: "articles", id: articleID,
                                           count: article.commentCount))
                        })
                }
            } else if let error {
                ErrorView(message: error) { Task { await load() } }
            } else {
                LoadingView()
            }
        }
        .navigationTitle("文章")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func load() async {
        guard article == nil else { return }
        do {
            let a = try await session.api.article(id: articleID)
            article = a
            voted = (a.relationship?.voting ?? 0) > 0
            collected = a.relationship?.isFavorited ?? false
            voteCount = a.voteupCount
        } catch {
            self.error = (error as? APIError)?.errorDescription
                ?? error.localizedDescription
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

    private func collect() async {
        guard session.requireLogin() else { return }
        do {
            try await session.api.collectArticle(id: articleID)
            collected = true
            session.showToast("已收藏")
        } catch {
            session.showToast("收藏失败")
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
                        ForEach(answers) { answer in
                            Button {
                                push(.answer(id: answer.id,
                                             title: question?.title))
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
                Label(Format.count(answer.voteupCount),
                      systemImage: "arrowtriangle.up")
                Label(Format.count(answer.commentCount),
                      systemImage: "text.bubble")
                if answer.createdTime > 0 {
                    Text(Format.time(answer.createdTime))
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}
