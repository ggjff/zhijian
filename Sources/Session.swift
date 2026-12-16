import Foundation
import Observation
import Security
import WebKit

enum Keychain {
    private static let service = "com.ggjff.zhijian"
    private static let account = "zhihu-cookie"

    static func save(_ value: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
        guard !value.isEmpty else { return }
        var attributes = query
        attributes[kSecValueData as String] = Data(value.utf8)
        attributes[kSecAttrAccessible as String] =
            kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(attributes as CFDictionary, nil)
    }

    static func load() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    static func clear() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

/// 40352 人机验证的呈现闸门：API 层请求验证时挂起，UI 弹 sheet，
/// 用户完成后收割 cookie 并恢复；取消则返回 false，API 抛风控错误不循环。
@MainActor
@Observable
final class VerificationGate {
    private(set) var pendingURL: URL?
    private var continuation: CheckedContinuation<Bool, Never>?

    func present(url: URL) async -> Bool {
        if continuation != nil { return false }
        pendingURL = url
        return await withCheckedContinuation { cont in
            continuation = cont
        }
    }

    func finish(completed: Bool) {
        pendingURL = nil
        continuation?.resume(returning: completed)
        continuation = nil
    }
}

@MainActor
@Observable
final class SessionStore {
    enum State: Equatable {
        case checking
        case guest
        case loggedIn
    }

    private(set) var state: State = .checking
    private(set) var me: Member?
    var toast: String?
    var showLogin = false

    let api = APIClient()
    let verificationGate = VerificationGate()
    private var toastTask: Task<Void, Never>?

    var isLoggedIn: Bool { state == .loggedIn }

    private var bootstrapTask: Task<Void, Never>?

    init() {
        bootstrapTask = Task { await bootstrap() }
    }

    /// 等 cookie/处理器就绪，避免冷启动首请求裸奔。
    func ready() async {
        await bootstrapTask?.value
    }

    private func bootstrap() async {
        let saved = Keychain.load() ?? ""
        await api.setCookie(saved)
        await api.setHandlers(
            onCookieChanged: { cookie in
                Keychain.save(cookie)
            },
            verification: { [weak self] url in
                guard let self else { return false }
                let ok = await self.verificationGate.present(url: url)
                if ok {
                    let web = await Self.harvestWebCookies()
                    await self.api.absorbWebCookies(web)
                }
                return ok
            },
            webCookies: {
                await Self.harvestWebCookies()
            })
        await restore()
    }

    /// 启动恢复：有 z_c0 才验 /me；失败只降级游客，不反复打接口。
    func restore() async {
        guard await api.isLoggedIn else {
            state = .guest
            return
        }
        do {
            me = try await api.me()
            state = .loggedIn
        } catch {
            state = .guest
            me = nil
        }
    }

    func loginCompleted(cookie: String) async {
        await api.absorbWebCookies(cookie)
        showLogin = false
        await restore()
        if state == .loggedIn {
            showToast("登录成功")
        } else {
            showToast("登录状态未确认，请重试")
        }
    }

    func logout() async {
        await api.clearCookies()
        Keychain.clear()
        me = nil
        state = .guest
        // 清 WebView cookie，避免下次登录直接串号
        let store = WKWebsiteDataStore.default()
        let cookies = await store.httpCookieStore.allCookies()
        for c in cookies where c.domain.contains("zhihu.com") {
            await store.httpCookieStore.deleteCookie(c)
        }
        FeedSnapshotStore.clearAll()
        showToast("已退出登录")
    }

    /// 刷新 /me（未读通知数等）；失败静默保留旧值。
    func refreshMe() async {
        guard isLoggedIn else { return }
        if let fresh = try? await api.me() {
            me = fresh
        }
    }

    /// 全部已读后本地清零角标，不等下次刷新。
    func clearUnreadNotifications() {
        guard var m = me else { return }
        m.defaultNotificationsCount = 0
        m.followNotificationsCount = 0
        m.voteThankNotificationsCount = 0
        me = m
    }

    func requireLogin() -> Bool {
        if isLoggedIn { return true }
        showLogin = true
        return false
    }

    func showToast(_ text: String) {
        toast = text
        toastTask?.cancel()
        toastTask = Task {
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            if !Task.isCancelled { toast = nil }
        }
    }

    /// 从 WKWebView cookie 仓收割全部 zhihu.com cookie 拼成 Cookie 串。
    static func harvestWebCookies() async -> String {
        let cookies = await WKWebsiteDataStore.default()
            .httpCookieStore.allCookies()
        return cookies
            .filter { $0.domain.contains("zhihu.com") }
            .map { "\($0.name)=\($0.value)" }
            .joined(separator: "; ")
    }

    static func hasLoginCookie(_ cookie: String) -> Bool {
        APIClient.cookieValue(cookie, "z_c0") != nil
    }
}

// MARK: - 信息流快照缓存（冷启动秒开，7 天过期，按账号/游客分开）

enum FeedSnapshotStore {
    private struct Snapshot: Codable {
        var savedAt: Date
        var cards: [CardDTO]
    }
    private struct CardDTO: Codable {
        var id: String
        var kind: String
        var title: String
        var excerpt: String
        var authorName: String?
        var authorAvatar: String?
        var authorToken: String?
        var questionID: String?
        var voteCount: Int
        var commentCount: Int
        var answerCount: Int
        var followerCount: Int
        var thumbnail: String?
        var hotValue: String?
        var rank: Int?
        var pinContent: String?
        var hasVideo: Bool?
        var linkURL: String?
    }

    private static func fileURL(tab: String, account: String) -> URL? {
        guard let dir = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask).first
        else { return nil }
        let folder = dir.appendingPathComponent("feed-snapshots", isDirectory: true)
        try? FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true)
        let safe = account.replacingOccurrences(of: "/", with: "_")
        return folder.appendingPathComponent("\(tab)-\(safe).json")
    }

    static func save(tab: String, account: String, cards: [FeedCard]) {
        guard let url = fileURL(tab: tab, account: account) else { return }
        let dto = cards.prefix(60).map { c in
            CardDTO(id: c.id, kind: c.kind.rawValue, title: c.title,
                    excerpt: c.excerpt, authorName: c.author?.name,
                    authorAvatar: c.author?.avatarURL,
                    authorToken: c.author?.urlToken,
                    questionID: c.questionID, voteCount: c.voteCount,
                    commentCount: c.commentCount, answerCount: c.answerCount,
                    followerCount: c.followerCount, thumbnail: c.thumbnail,
                    hotValue: c.hotValue, rank: c.rank, pinContent: c.pinContent,
                    hasVideo: c.hasVideo, linkURL: c.linkURL)
        }
        let snap = Snapshot(savedAt: Date(), cards: Array(dto))
        if let data = try? JSONEncoder().encode(snap) {
            try? data.write(to: url, options: .atomic)
        }
    }

    static func load(tab: String, account: String) -> [FeedCard]? {
        guard let url = fileURL(tab: tab, account: account),
              let data = try? Data(contentsOf: url),
              let snap = try? JSONDecoder().decode(Snapshot.self, from: data),
              Date().timeIntervalSince(snap.savedAt) < 7 * 24 * 3600
        else { return nil }
        return snap.cards.map { d in
            var card = FeedCard(id: d.id,
                                kind: FeedKind(rawValue: d.kind) ?? .unknown)
            card.title = d.title
            card.excerpt = d.excerpt
            if let name = d.authorName {
                card.author = Author(id: "", name: name,
                                     avatarURL: d.authorAvatar, headline: nil,
                                     urlToken: d.authorToken, isFollowing: false)
            }
            card.questionID = d.questionID
            card.voteCount = d.voteCount
            card.commentCount = d.commentCount
            card.answerCount = d.answerCount
            card.followerCount = d.followerCount
            card.thumbnail = d.thumbnail
            card.hotValue = d.hotValue
            card.rank = d.rank
            card.pinContent = d.pinContent
            card.hasVideo = d.hasVideo ?? false
            card.linkURL = d.linkURL
            return card
        }
    }

    static func clearAll() {
        guard let dir = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask).first
        else { return }
        try? FileManager.default.removeItem(
            at: dir.appendingPathComponent("feed-snapshots", isDirectory: true))
    }

    /// 快照目录占用（字节），供清除缓存统计。
    static func diskUsage() -> Int64 {
        guard let dir = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask).first
        else { return 0 }
        return CacheManager.directorySize(
            dir.appendingPathComponent("feed-snapshots", isDirectory: true))
    }
}

// MARK: - 缓存管理（设置页「清除缓存」）

/// 只清缓存：URLCache（接口 + AsyncImage 图片）、Library/Caches、
/// 临时目录、信息流快照。不动登录 Cookie/Keychain、搜索历史和设置。
enum CacheManager {
    /// 缓存上限（MB，设置页可调；0 表示不限制），默认 500MB。
    static let limitKey = "cacheLimitMB"
    static var limitBytes: Int64 {
        let mb = UserDefaults.standard.object(forKey: limitKey) as? Int
            ?? 500
        return Int64(mb) * 1024 * 1024
    }

    /// 超过上限自动清理（启动时和改上限时检查）。
    static func enforceLimit(api: APIClient) async {
        let limit = limitBytes
        guard limit > 0, totalSize() > limit else { return }
        await clear(api: api)
    }

    static func directorySize(_ url: URL) -> Int64 {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: url, includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in enumerator {
            total += Int64((try? file.resourceValues(
                forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }

    private static func cachesDirectory() -> URL? {
        FileManager.default.urls(for: .cachesDirectory,
                                 in: .userDomainMask).first
    }

    /// 当前缓存占用：Caches 目录（含 URLCache 磁盘缓存）+ 临时目录 + 快照。
    /// URLCache.shared 的磁盘部分也在 Caches 里，不重复计。
    static func totalSize() -> Int64 {
        var total = FeedSnapshotStore.diskUsage()
        if let caches = cachesDirectory() {
            total += directorySize(caches)
        }
        total += directorySize(FileManager.default.temporaryDirectory)
        return total
    }

    private static func removeContents(of dir: URL) {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: nil) else { return }
        for item in items {
            try? fm.removeItem(at: item)
        }
    }

    /// 清除全部缓存，返回清除前占用（字节）。
    @discardableResult
    static func clear(api: APIClient) async -> Int64 {
        let before = totalSize()
        URLCache.shared.removeAllCachedResponses()
        await api.clearCache()
        if let caches = cachesDirectory() {
            removeContents(of: caches)
        }
        removeContents(of: FileManager.default.temporaryDirectory)
        FeedSnapshotStore.clearAll()
        return before
    }

    static func format(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
