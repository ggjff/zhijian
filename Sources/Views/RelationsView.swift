import SwiftUI

/// 关注 / 粉丝列表：分页加载，可关注/取消关注，点行进主页。
struct RelationsView: View {
    let memberKey: String
    let memberName: String
    @Environment(SessionStore.self) private var session
    @Environment(\.pushRoute) private var push
    @State private var tab: Int  // 0 关注 1 粉丝
    @State private var followees: [Member] = []
    @State private var followers: [Member] = []
    @State private var followeesOffset = 0
    @State private var followersOffset = 0
    @State private var followeesEnd = false
    @State private var followersEnd = false
    @State private var loading = false
    @State private var loadedTabs: Set<Int> = []
    @State private var error: String?
    /// 本地关注状态覆盖（memberKey -> 是否关注），接口返回后以本地为准
    @State private var followState: [String: Bool] = [:]

    init(memberKey: String, memberName: String, initialTab: Int) {
        self.memberKey = memberKey
        self.memberName = memberName
        _tab = State(initialValue: initialTab)
    }

    private var members: [Member] { tab == 0 ? followees : followers }

    var body: some View {
        VStack(spacing: 0) {
            Picker("关系", selection: $tab) {
                Text("关注").tag(0)
                Text("粉丝").tag(1)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            Group {
                if !members.isEmpty {
                    List {
                        ForEach(members) { member in
                            row(member)
                                .cardRowStyle()
                                .onAppear {
                                    if member.id == members.last?.id {
                                        Task { await load(tab: tab, first: false) }
                                    }
                                }
                        }
                        if loading {
                            LoadMoreFooter()
                                .plainListRow()
                        }
                    }
                    .cardListStyle()
                    .refreshable { await load(tab: tab, first: true) }
                } else if loading || !loadedTabs.contains(tab) {
                    LoadingView()
                } else if let error {
                    ErrorView(message: error) {
                        Task { await load(tab: tab, first: true) }
                    }
                } else {
                    EmptyStateView(text: tab == 0 ? "暂无关注" : "暂无粉丝")
                }
            }
        }
        .cardPageBackground()
        .navigationTitle(memberName.isEmpty ? "关注与粉丝" : memberName)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load(tab: tab, first: true) }
        .onChange(of: tab) { _, newTab in
            if !loadedTabs.contains(newTab) {
                Task { await load(tab: newTab, first: true) }
            }
        }
    }

    private func row(_ member: Member) -> some View {
        HStack(spacing: 12) {
            Button {
                let key = member.profileKey
                if !key.isEmpty {
                    push(.member(key: key))
                }
            } label: {
                HStack(spacing: 12) {
                    AvatarView(url: member.avatarURL, size: 44)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(member.name)
                            .font(.headline)
                            .lineLimit(1)
                        if let headline = member.headline,
                           !headline.isEmpty {
                            Text(headline)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Text("\(Format.count(member.followerCount)) 关注者 · \(Format.count(member.answerCount)) 回答")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            if session.me?.profileKey != member.profileKey {
                let following = followState[member.profileKey]
                    ?? member.isFollowing
                Button(following ? "已关注" : "关注") {
                    Task { await toggleFollow(member) }
                }
                .buttonStyle(.borderless)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(following ? Color.secondary : Theme.accent)
            }
        }
        .padding(.vertical, 4)
    }

    private func load(tab: Int, first: Bool) async {
        guard !loading else { return }
        if !first && (tab == 0 ? followeesEnd : followersEnd) { return }
        loading = true
        defer { loading = false }
        let offset = first ? 0
            : (tab == 0 ? followeesOffset : followersOffset)
        do {
            let page = try await session.api.memberRelations(
                key: memberKey, followers: tab == 1, offset: offset)
            let clean = page.data.filter { !$0.id.isEmpty }
            if tab == 0 {
                if first {
                    followees = clean
                    followeesOffset = page.data.count
                } else {
                    let known = Set(followees.map(\.id))
                    followees += clean.filter { !known.contains($0.id) }
                    followeesOffset += page.data.count
                }
                followeesEnd = page.paging?.isEnd ?? true
            } else {
                if first {
                    followers = clean
                    followersOffset = page.data.count
                } else {
                    let known = Set(followers.map(\.id))
                    followers += clean.filter { !known.contains($0.id) }
                    followersOffset += page.data.count
                }
                followersEnd = page.paging?.isEnd ?? true
            }
            error = nil
        } catch {
            if members.isEmpty {
                self.error = (error as? APIError)?.errorDescription
                    ?? error.localizedDescription
            } else if tab == 0 {
                followeesEnd = true
            } else {
                followersEnd = true
            }
        }
        loadedTabs.insert(tab)
    }

    private func toggleFollow(_ member: Member) async {
        guard session.requireLogin() else { return }
        let key = member.profileKey
        guard !key.isEmpty else { return }
        let target = !(followState[key] ?? member.isFollowing)
        followState[key] = target
        do {
            try await session.api.followMember(key: key, follow: target)
        } catch {
            followState[key] = !target
            session.showToast("操作失败")
        }
    }
}
