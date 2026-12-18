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
    @State private var editingFolder: CollectionFolder?
    @State private var showCreate = false
    @State private var deletingFolder: CollectionFolder?
    /// 默认收藏夹（收藏时先入此夹），空为未设置。
    /// 设置里不再单设「收藏」入口，选择器放本页顶部。
    @AppStorage(DefaultCollection.idKey)
    private var defaultCollectionID = ""
    @AppStorage(DefaultCollection.nameKey)
    private var defaultCollectionName = ""

    var body: some View {
        Group {
            if !folders.isEmpty {
                List {
                    Picker("默认收藏夹",
                           selection: $defaultCollectionID) {
                        Text("未设置（用第一个）").tag("")
                        if !defaultCollectionID.isEmpty,
                           !folders.contains(
                               where: { $0.id == defaultCollectionID }) {
                            Text(defaultCollectionName.isEmpty
                                 ? "默认收藏夹"
                                 : defaultCollectionName)
                                .tag(defaultCollectionID)
                        }
                        ForEach(folders) { folder in
                            Text(folder.title.isEmpty
                                 ? "未命名收藏夹" : folder.title)
                                .tag(folder.id)
                        }
                    }
                    .onChange(of: defaultCollectionID) { _, newID in
                        defaultCollectionName = folders
                            .first { $0.id == newID }?.title ?? ""
                    }
                    .cardRowStyle()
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
                        .cardRowStyle()
                        .swipeActions(edge: .trailing) {
                            if !folder.isDefault {
                                Button(role: .destructive) {
                                    deletingFolder = folder
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                            Button {
                                editingFolder = folder
                            } label: {
                                Label("编辑", systemImage: "pencil")
                            }
                            .tint(Theme.accent)
                        }
                        .onAppear {
                            if folder.id == folders.last?.id {
                                Task { await load(first: false) }
                            }
                        }
                    }
                    if loading {
                        LoadMoreFooter()
                            .plainListRow()
                    }
                }
                .cardListStyle()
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
        .cardPageBackground()
        .navigationTitle("我的收藏夹")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showCreate = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("新建收藏夹")
            }
        }
        .sheet(isPresented: $showCreate) {
            CollectionFormView(folder: nil) {
                Task { await load(first: true) }
            }
        }
        .sheet(item: $editingFolder) { folder in
            CollectionFormView(folder: folder) {
                Task { await load(first: true) }
            }
        }
        .confirmationDialog(
            "删除收藏夹「\(deletingFolder?.title ?? "")」？",
            isPresented: Binding(
                get: { deletingFolder != nil },
                set: { if !$0 { deletingFolder = nil } }),
            titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                if let folder = deletingFolder {
                    Task { await delete(folder) }
                }
                deletingFolder = nil
            }
            Button("取消", role: .cancel) { deletingFolder = nil }
        } message: {
            Text("收藏夹里的内容会一并取消收藏，此操作不可恢复。")
        }
        .task { await load(first: true) }
    }

    private func delete(_ folder: CollectionFolder) async {
        guard session.requireLogin() else { return }
        do {
            try await session.api.deleteCollection(id: folder.id)
            folders.removeAll { $0.id == folder.id }
            session.showToast("已删除收藏夹")
        } catch {
            session.showToast("删除失败")
        }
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
    @AppStorage("homeListStyle") private var homeListStyle = "dashed"
    @AppStorage("otherListsFollowCard")
    private var otherListsFollowCard = true

    var body: some View {
        Group {
            if !cards.isEmpty {
                List {
                    ForEach(cards) { card in
                        FeedCardRow(card: card, style: otherListsFollowCard ? homeListStyle : "dashed")
                            .feedCardRowStyle()
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    Task { await remove(card) }
                                } label: {
                                    Label("移出", systemImage: "star.slash")
                                }
                            }
                            .onAppear {
                                if card.id == cards.last?.id {
                                    Task { await load(first: false) }
                                }
                            }
                    }
                    if loading {
                        LoadMoreFooter()
                            .plainListRow()
                    }
                }
                .cardListStyle()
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
        .cardPageBackground()
        .navigationTitle(title.isEmpty ? "收藏夹" : title)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load(first: true) }
    }

    /// 移出收藏夹：card.id 形如 "answer-123"。
    private func remove(_ card: FeedCard) async {
        guard session.requireLogin() else { return }
        let parts = card.id.split(separator: "-", maxSplits: 1)
        guard parts.count == 2 else { return }
        do {
            try await session.api.removeFromCollection(
                collectionID: collectionID,
                contentID: String(parts[1]),
                contentType: String(parts[0]))
            cards.removeAll { $0.id == card.id }
            session.showToast("已移出收藏夹")
        } catch {
            session.showToast("移出失败")
        }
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
        card.thumbnail = c.thumbnail ?? c.imageURL
            ?? APIClient.firstImageURL(in: c.contentText)
            ?? APIClient.firstImageURL(in: c.excerpt)
        card.createdTime = c.createdTime
        card.linkURL = c.url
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
            if card.excerpt.isEmpty {
                card.excerpt = APIClient.plainText(
                    c.contentText
                        ?? APIClient.pinExcerptText(c.pinSegments ?? []))
            }
            card.pinContent = c.contentText
                ?? c.pinSegments.map(APIClient.pinHTML)
            card.hasVideo = c.pinSegments?
                .contains(where: \.isVideo) ?? false
            card.videoStreams = c.pinSegments?
                .flatMap(\.streams) ?? []
            card.videoID = c.pinSegments?
                .compactMap(\.videoID).first
            if card.thumbnail == nil {
                card.thumbnail = c.pinSegments?
                    .first(where: { $0.videoCover != nil })?.videoCover
                    ?? c.pinSegments?.compactMap(\.anyImageURL).first
                    ?? APIClient.firstImageURL(in: card.pinContent)
            }
        case "zvideo", "video":
            card.kind = .video
            card.title = c.title ?? c.excerptTitle ?? ""
        case "people", "member":
            card.kind = .people
            card.title = c.name ?? c.author?.name ?? ""
            card.linkURL = c.url
        case "topic":
            card.kind = .topic
            card.title = c.name ?? c.title ?? ""
            card.linkURL = c.url
                ?? "https://www.zhihu.com/topic/\(c.id)"
        default:
            // 未知类型不丢：降级可点卡片（专栏/课程等）
            card.kind = .unknown
            card.title = c.title ?? c.excerptTitle ?? c.name ?? ""
            if card.title.isEmpty && card.excerpt.isEmpty {
                return nil
            }
        }
        return card
    }
}

/// 新建 / 编辑收藏夹表单。
struct CollectionFormView: View {
    /// nil 为新建，非 nil 为编辑
    let folder: CollectionFolder?
    var onSaved: () -> Void
    @Environment(SessionStore.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var descriptionText: String
    @State private var isPublic: Bool
    @State private var saving = false

    init(folder: CollectionFolder?, onSaved: @escaping () -> Void) {
        self.folder = folder
        self.onSaved = onSaved
        _title = State(initialValue: folder?.title ?? "")
        _descriptionText = State(
            initialValue: folder?.descriptionText ?? "")
        _isPublic = State(initialValue: folder?.isPublic ?? true)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("名称") {
                    TextField("收藏夹名称", text: $title)
                }
                Section("描述") {
                    TextField("简单介绍一下这个收藏夹（可选）",
                              text: $descriptionText, axis: .vertical)
                        .lineLimit(3...6)
                }
                Section {
                    Toggle("公开", isOn: $isPublic)
                        .tint(Theme.accent)
                } footer: {
                    Text(isPublic ? "其他人可以看到这个收藏夹"
                                  : "只有自己可以看到这个收藏夹")
                }
            }
            .navigationTitle(folder == nil ? "新建收藏夹" : "编辑收藏夹")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if saving {
                        ProgressView()
                    } else {
                        Button("保存") {
                            Task { await save() }
                        }
                        .disabled(title.trimmingCharacters(
                            in: .whitespaces).isEmpty)
                    }
                }
            }
        }
    }

    private func save() async {
        guard session.requireLogin() else { return }
        saving = true
        defer { saving = false }
        let cleanTitle = title.trimmingCharacters(in: .whitespaces)
        do {
            if let folder {
                try await session.api.updateCollection(
                    id: folder.id, title: cleanTitle,
                    description: descriptionText, isPublic: isPublic)
                session.showToast("已保存")
            } else {
                try await session.api.createCollection(
                    title: cleanTitle, description: descriptionText,
                    isPublic: isPublic)
                session.showToast("已新建收藏夹")
            }
            onSaved()
            dismiss()
        } catch {
            session.showToast("保存失败")
        }
    }
}

/// 收藏时选择收藏夹：列出全部收藏夹，已包含当前内容的打勾，
/// 点一行切换收藏/移出，可多选，完成后点「完成」关闭。
struct CollectionPickerView: View {
    let contentType: String
    let contentID: String
    /// 收藏状态变化回调：任一收藏夹包含即为已收藏
    var onChange: (Bool) -> Void
    @Environment(SessionStore.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var folders: [CollectionFolder] = []
    @State private var loading = true
    @State private var error: String?
    @State private var busyIDs: Set<String> = []
    @State private var showCreate = false

    var body: some View {
        NavigationStack {
            Group {
                if loading {
                    LoadingView(text: "加载收藏夹…")
                } else if let error {
                    ErrorView(message: error) {
                        Task { await load() }
                    }
                } else if folders.isEmpty {
                    EmptyStateView(text: "还没有收藏夹，点右上角新建")
                } else {
                    List {
                        ForEach(folders) { folder in
                            Button {
                                Task { await toggle(folder) }
                            } label: {
                                HStack(spacing: 12) {
                                    VStack(alignment: .leading,
                                           spacing: 2) {
                                        Text(folder.title)
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        Text("\(folder.count) 条内容")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if busyIDs.contains(folder.id) {
                                        ProgressView()
                                    } else if folder.isFavorited {
                                        Image(systemName: "checkmark")
                                            .font(.body.weight(.semibold))
                                            .foregroundStyle(Theme.accent)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(busyIDs.contains(folder.id))
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("选择收藏夹")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        showCreate = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("新建收藏夹")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .sheet(isPresented: $showCreate) {
                CollectionFormView(folder: nil) {
                    Task { await load() }
                }
            }
            .task { await load() }
        }
        .presentationDetents([.medium, .large])
    }

    private func load() async {
        loading = true
        error = nil
        do {
            folders = try await session.api.collectionStatus(
                contentType: contentType, contentID: contentID)
            onChange(folders.contains { $0.isFavorited })
        } catch {
            self.error = (error as? APIError)?.errorDescription
                ?? error.localizedDescription
        }
        loading = false
    }

    private func toggle(_ folder: CollectionFolder) async {
        guard session.requireLogin() else { return }
        guard !busyIDs.contains(folder.id) else { return }
        busyIDs.insert(folder.id)
        defer { busyIDs.remove(folder.id) }
        do {
            if folder.isFavorited {
                try await session.api.removeFromCollection(
                    collectionID: folder.id, contentID: contentID,
                    contentType: contentType)
                session.showToast("已从「\(folder.title)」移出")
            } else {
                try await session.api.addToCollection(
                    collectionID: folder.id, contentID: contentID,
                    contentType: contentType)
                session.showToast("已收藏到「\(folder.title)」")
            }
            if let index = folders.firstIndex(
                where: { $0.id == folder.id }) {
                folders[index].isFavorited.toggle()
                folders[index].itemCount +=
                    folders[index].isFavorited ? 1 : -1
            }
            onChange(folders.contains { $0.isFavorited })
        } catch {
            session.showToast(
                folder.isFavorited ? "移出失败" : "收藏失败")
        }
    }
}
