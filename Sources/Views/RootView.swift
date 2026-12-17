import SwiftUI

struct RootView: View {
    @Environment(SessionStore.self) private var session
    @State private var selectedTab = 0
    /// 外观设置：system 跟随系统 / light 浅色 / dark 深色
    @AppStorage("appearance") private var appearance = "system"

    private var colorScheme: ColorScheme? {
        switch appearance {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }

    var body: some View {
        @Bindable var session = session
        TabView(selection: $selectedTab) {
            TabStack(tag: 0, selectedTab: $selectedTab) { HomeView() }
                .tabItem { Label("首页", systemImage: "house") }
                .tag(0)
            TabStack(tag: 1, selectedTab: $selectedTab) { MeView() }
                .tabItem { Label("我的", systemImage: "person") }
                .tag(1)
        }
        .onOpenURL { url in
            // zhihu:// 跳转开关（设置里可关；关了不处理）
            if url.scheme == "zhihu",
               UserDefaults.standard.object(
                   forKey: "handleZhihuScheme") != nil,
               !UserDefaults.standard.bool(
                   forKey: "handleZhihuScheme") {
                return
            }
            // zhijian:// / zhihu:// 外部跳转
            if let route = ZhihuLink.route(for: url) {
                NotificationCenter.default.post(
                    name: .zhijianOpenRoute, object: route)
            }
        }
        .sheet(isPresented: $session.showLogin) {
            LoginView()
        }
        .sheet(item: Binding(
            get: { session.verificationGate.pendingURL.map { VerificationItem(url: $0) } },
            set: { item in
                if item == nil {
                    session.verificationGate.finish(completed: false)
                }
            }
        )) { item in
            VerificationView(url: item.url)
        }
        .overlay {
            FloatingTrayButton()
        }
        .overlay(alignment: .bottom) {
            if let toast = session.toast {
                Text(toast)
                    .font(.subheadline)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .glassCapsule()
                    .shadow(radius: 6)
                    .padding(.bottom, 64)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.25), value: session.toast)
        .preferredColorScheme(colorScheme)
        .task {
            // 缓存超过上限自动清理
            await CacheManager.enforceLimit(api: session.api)
        }
    }
}

private struct VerificationItem: Identifiable {
    var url: URL
    var id: String { url.absoluteString }
}

extension Notification.Name {
    static let zhijianOpenRoute =
        Notification.Name("zhijianOpenRoute")
}

/// 每个 Tab 独立导航栈，统一注册 Route 目的地。
struct TabStack<Content: View>: View {
    var tag: Int = 0
    @Binding var selectedTab: Int
    @ViewBuilder var content: () -> Content
    @State private var path: [Route] = []

    var body: some View {
        NavigationStack(path: $path) {
            content()
                .navigationDestination(for: Route.self) { route in
                    RouteView(route: route)
                }
        }
        .environment(\.pushRoute) { route in
            path.append(route)
        }
        .onReceive(NotificationCenter.default.publisher(
            for: .zhijianOpenRoute)) { note in
            guard selectedTab == tag,
                  let route = note.object as? Route else { return }
            path.append(route)
        }
    }
}

struct RouteView: View {
    let route: Route

    var body: some View {
        switch route {
        case .search:
            SearchView()
        case .history:
            HistoryView()
        case .notifications:
            NotificationsView()
        case .relations(let key, let name, let tab):
            RelationsView(memberKey: key, memberName: name, initialTab: tab)
        case .collections:
            CollectionsView()
        case .collection(let id, let title):
            CollectionDetailView(collectionID: id, title: title)
        case .answer(let id, let title, let context):
            AnswerDetailView(answerID: id, questionTitle: title, context: context)
        case .article(let id):
            ArticleDetailView(articleID: id)
        case .question(let id):
            QuestionView(questionID: id)
        case .member(let key):
            ProfileView(memberKey: key)
        case .pin(let id, let content, let author):
            PinDetailView(pinID: id, content: content, author: author)
        case .video(let id):
            VideoDetailView(videoID: id)
        case .directVideo(let streams, let cover, let title):
            DirectVideoView(streams: streams, cover: cover,
                            title: title)
        case .comments(let resource, let id, let count):
            CommentsView(resource: APIClient.CommentResource(rawValue: resource) ?? .answers,
                         resourceID: id, totalCount: count)
        }
    }
}

// MARK: - 路由环境

private struct PushRouteKey: EnvironmentKey {
    static let defaultValue: (Route) -> Void = { _ in }
}

extension EnvironmentValues {
    var pushRoute: (Route) -> Void {
        get { self[PushRouteKey.self] }
        set { self[PushRouteKey.self] = newValue }
    }
}

/// 富文本/卡片链接打开：站内走路由，外链走系统。
struct LinkOpener {
    var push: (Route) -> Void
    func open(_ url: URL) {
        if let route = ZhihuLink.route(for: url) {
            push(route)
        } else {
            UIApplication.shared.open(ZhihuLink.unwrapped(url))
        }
    }
}
