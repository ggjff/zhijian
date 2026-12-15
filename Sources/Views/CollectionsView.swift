import SwiftUI

/// 我的收藏夹列表。
struct CollectionsView: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.pushRoute) private var push
    @State private var folders: [CollectionFolder] = []
    @State private var offset = 0
    @State private var isEnd = false
    @State private var loading = false
    @State private var loaded = false
    @State private var error: String?

    var body: some View {
        Group {
            if !folders.isEmpty {
                List {
                    ForEach(folders) { folder in
                        Button {
                            push(.collection(id: folder.id,
                                              title: folder.title))
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: folder.isDefault
                                      ? "star.fill" : "folder")
                                    .foregroundStyle(folder.isDefault
                                                     ? Color.orange
                                                     : Theme.accent)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(folder.title.isEmpty
                                         ? "未命名收藏夹" : folder.title)
                                        .font(.headline)
                                        .multilineTextAlignment(.leading)
                                    Text(folderMeta(folder))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    if let desc = folder.descriptionText,
                                       !desc.isEmpty {
                                        Text(APIClient.plainText(desc))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
                                            .multilineTextAlignment(.leading)
                                    }
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .onAppear {
                            if folder.id == folders.last?.id {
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
            } else if loading || !loaded {
                LoadingView()
            } else if let error {
                ErrorView(message: error) {
                    Task { await load(first: true) }
                }
            } else {
                EmptyStateView(text: "暂无收藏夹")
            }
        }
        .background(Theme.pageBackground)
        .navigationTitle("我的收藏夹")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load(first: true) }
    }

    private func folderMeta(_ folder: CollectionFolder) -> String {
        var parts = ["\(folder.count) 条内容"]
        parts.append(folder.isPublic ? "公开" : "私密")
        if folder.isDefault { parts.append("默认") }
        return parts.joined(separator: " · ")
    }

    private func load(first: Bool) async {
        guard !loading else { return }
        if !first && isEnd { return }
        loading = true
        defer { loading = false }
        await session.ready()
        guard let key = session.me?.profileKey, !key.isEmpty else {
            error = "登录后查看我的收藏夹"
            loaded = true
            return
        }
        do {
            let page = try await session.api.myCollections(
                userKey: key, offset: first ? 0 : offset)
            if first {
                folders = page.data.filter { !$0.id.isEmpty }
                offset = page.data.count
            } else {
                let known = Set(folders.map(\.id))
                folders += page.data.filter {
                    !$0.id.isEmpty && !known.contains($0.id)
                }
                offset += page.data.count
            }
            isEnd = page.paging?.isEnd ?? true
            error = nil
        } catch {
            if folders.isEmpty {
                self.error = (error as? APIError)?.errorDescription
                    ?? error.localizedDescription
            } else {
                isEnd = true
            }
        }
        loaded = true
    }
}

/// 单个收藏夹的内容列表，卡片复用信息流样式。
struct CollectionDetailView: View {
    let collectionID: String
    let title: String
    @Environment(SessionStore.self) private var session
    @State private var cards: [FeedCard] = []
    @State private var offset = 0
    @State private var isEnd = false
    @State private var loading = false
    @State private var loaded = false
    @State private var error: String?

    var body: some View {
        Group {
            if !cards.isEmpty {
                List {
                    ForEach(cards) { card in
                        FeedCardRow(card: card)
                            .listRowInsets(EdgeInsets(
                                top: 6, leading: 16,
                                bottom: 6, trailing: 16))
                            .listRowSeparator(.hidden)
                            .listRowBackground(Color.clear)
                            .onAppear {
                                if card.id == cards.last?.id {
                                    Task { await load(first: false) }
                                }
                            }
                    }
                    if loading {
                        LoadMoreFooter()
                            .listRowBackground(Color.clear)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .refreshable { await load(first: true) }
            } else if loading || !loaded {
                LoadingView()
            } else if let error {
                ErrorView(message: error) {
                    Task { await load(first: true) }
                }
            } else {
                EmptyStateView(text: "这个收藏夹是空的")
            }
        }
        .background(Theme.pageBackground)
        .navigationTitle(title.isEmpty ? "收藏夹" : title)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load(first: true) }
    }

    private func load(first: Bool) async {
        guard !loading else { return }
        if !first && isEnd { return }
        loading = true
        defer { loading = false }
        do {
            let page = try await session.api.collectionItems(
                id: collectionID, offset: first ? 0 : offset)
            let newCards = page.data.compactMap(Self.card(from:))
            if first {
                cards = newCards
                offset = page.data.count
            } else {
                let known = Set(cards.map(\.id))
                cards += newCards.filter { !known.contains($0.id) }
                offset += page.data.count
            }
            isEnd = page.paging?.isEnd ?? true
            error = nil
        } catch {
            if cards.isEmpty {
                self.error = (error as? APIError)?.errorDescription
                    ?? error.localizedDescription
            } else {
                isEnd = true
            }
        }
        loaded = true
    }

    private static func card(from item: CollectionItem) -> FeedCard? {
        let c = item.content
        guard !c.id.isEmpty else { return nil }
        var card = FeedCard(id: "\(c.type)-\(c.id)", kind: .unknown)
        card.author = c.author
        card.excerpt = APIClient.plainText(c.excerpt ?? "")
        card.voteCount = max(c.voteupCount, c.likeCount)
        card.commentCount = c.commentCount
        card.answerCount = c.answerCount
        card.thumbnail = c.thumbnail
        card.createdTime = c.createdTime
        switch c.type {
        case "answer":
            card.kind = .answer
            card.title = c.question?.title ?? c.excerptTitle ?? ""
            card.questionID = c.question?.id
        case "article":
            card.kind = .article
            card.title = c.title ?? c.excerptTitle ?? ""
        case "question":
            card.kind = .question
            card.title = c.title ?? ""
            card.questionID = c.id
        case "pin":
            card.kind = .pin
            card.title = c.excerptTitle ?? c.title ?? ""
            if card.excerpt.isEmpty, let text = c.contentText {
                card.excerpt = APIClient.plainText(text)
            }
            card.pinContent = c.contentText
                ?? c.pinSegments.map(APIClient.pinHTML)
        case "zvideo", "video":
            card.kind = .video
            card.title = c.title ?? c.excerptTitle ?? ""
        default:
            return nil
        }
        return card
    }
}
