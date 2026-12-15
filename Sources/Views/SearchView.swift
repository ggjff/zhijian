import SwiftUI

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

    var body: some View {
        Group {
            if items.isEmpty && loading {
                LoadingView(text: "搜索中…")
            } else if items.isEmpty, let error {
                ErrorView(message: error) { Task { await search(first: true) } }
            } else if items.isEmpty {
                EmptyStateView(text: searched ? "没有找到相关内容" : "搜索问题、回答、文章、用户")
            } else {
                List {
                    ForEach(items) { item in
                        Button {
                            open(item)
                        } label: {
                            SearchRow(item: item)
                        }
                        .buttonStyle(.plain)
                        .onAppear {
                            if item.id == items.last?.id {
                                Task { await search(first: false) }
                            }
                        }
                    }
                    if loading {
                        LoadMoreFooter()
                    }
                }
                .listStyle(.plain)
            }
        }
        .navigationTitle("搜索")
        .searchable(text: $query, prompt: "搜索知乎")
        .onSubmit(of: .search) {
            Task { await search(first: true) }
        }
    }

    private func search(first: Bool) async {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty, !loading else { return }
        if !first, isEnd { return }
        loading = true
        defer { loading = false }
        do {
            let page = try await session.api.search(
                query: q, offset: first ? 0 : offset)
            let objects = page.data.filter { $0.object != nil }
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
        } catch {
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
            push(.pin(id: obj.id, content: obj.content, author: obj.author))
        default:
            break
        }
    }
}

struct SearchRow: View {
    let item: SearchItem

    var body: some View {
        let obj = item.object
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(APIClient.plainText(obj?.displayTitle ?? ""))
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
                    if let author = obj?.author?.name {
                        Text(author).lineLimit(1)
                    }
                    if let votes = obj?.voteupCount, votes > 0 {
                        Label(Format.count(votes), systemImage: "arrowtriangle.up")
                    }
                    if let answers = obj?.answerCount, answers > 0 {
                        Text("\(Format.count(answers)) 回答")
                    }
                    if let followers = obj?.followerCount, followers > 0 {
                        Text("\(Format.count(followers)) 关注")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if obj?.type == "people" || obj?.type == "member" {
                AvatarView(url: obj?.avatarURL, size: 44)
            } else if let thumb = obj?.thumbnail, let u = URL(string: thumb) {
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
        case "topic": return "话题"
        default: return ""
        }
    }
}
