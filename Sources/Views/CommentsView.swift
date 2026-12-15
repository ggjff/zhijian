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
                            .onAppear {
                                if comment.id == comments.last?.id {
                                    Task { await load(first: false) }
                                }
                            }
                    }
                    if loading {
                        LoadMoreFooter()
                    }
                }
                .listStyle(.plain)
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

struct CommentRow: View {
    let comment: Comment
    @Environment(SessionStore.self) private var session
    @Environment(\.pushRoute) private var push
    @State private var liked: Bool
    @State private var likeCount: Int
    @State private var children: [Comment] = []
    @State private var childrenLoaded = false
    @State private var childrenLoading = false
    @State private var expanded = false

    init(comment: Comment) {
        self.comment = comment
        _liked = State(initialValue: comment.liked)
        _likeCount = State(initialValue: comment.likeCount)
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
                    }
                }
                .buttonStyle(.plain)
                Spacer()
                if comment.createdTime > 0 {
                    Text(Format.time(comment.createdTime))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Text(RichTextParser.inline(comment.content))
                .font(.body)
                .lineSpacing(4)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 18) {
                Button {
                    Task { await toggleLike() }
                } label: {
                    Label(Format.count(likeCount),
                          systemImage: liked ? "hand.thumbsup.fill" : "hand.thumbsup")
                }
                .foregroundStyle(liked ? Theme.accent : .secondary)
                if let ip = comment.ipLabel, !ip.isEmpty {
                    Text(ip)
                }
                Spacer()
                if comment.childCommentCount > 0 {
                    Button(expanded ? "收起回复"
                           : "查看 \(comment.childCommentCount) 条回复") {
                        Task { await toggleChildren() }
                    }
                    .foregroundStyle(Theme.accent)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            if expanded {
                if childrenLoading {
                    ProgressView().padding(.leading, 36)
                }
                ForEach(children) { child in
                    ChildCommentRow(comment: child)
                        .padding(.leading, 36)
                }
            }
        }
        .padding(.vertical, 6)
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
            session.showToast("回复加载失败")
        }
    }
}

struct ChildCommentRow: View {
    let comment: Comment
    @Environment(\.pushRoute) private var push

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                AvatarView(url: comment.author?.avatarURL, size: 20)
                Text(comment.author?.name ?? "知乎用户")
                    .font(.caption.bold())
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
            Text(RichTextParser.inline(comment.content))
                .font(.subheadline)
                .lineSpacing(3)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 4)
    }
}
