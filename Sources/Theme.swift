import SwiftUI

enum Theme {
    /// 知乎蓝
    static let accent = Color(red: 0, green: 0.4, blue: 1)
    static let cardBackground = Color(uiColor: .secondarySystemGroupedBackground)
    static let pageBackground = Color(uiColor: .systemGroupedBackground)
}

enum Format {
    static func count(_ n: Int) -> String {
        if n >= 10000 {
            let v = Double(n) / 10000
            return String(format: v >= 100 ? "%.0f万" : "%.1f万", v)
                .replacingOccurrences(of: ".0万", with: "万")
        }
        return "\(n)"
    }

    static func time(_ ts: Int) -> String {
        guard ts > 0 else { return "" }
        let date = Date(timeIntervalSince1970: TimeInterval(ts))
        let diff = Date().timeIntervalSince(date)
        if diff < 60 { return "刚刚" }
        if diff < 3600 { return "\(Int(diff / 60)) 分钟前" }
        if diff < 86400 { return "\(Int(diff / 3600)) 小时前" }
        if diff < 86400 * 30 { return "\(Int(diff / 86400)) 天前" }
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    /// 绝对日期（编辑日期等）：yyyy.MM.dd。
    static func date(_ ts: Int) -> String {
        guard ts > 0 else { return "" }
        let f = DateFormatter()
        f.dateFormat = "yyyy.MM.dd"
        return f.string(
            from: Date(timeIntervalSince1970: TimeInterval(ts)))
    }
}

/// 知乎站内链接 -> 路由；外链返回 nil 走系统打开。
enum ZhihuLink {
    /// link.zhihu.com/?target= 跳转链解包为真实目标。
    static func unwrapped(_ url: URL) -> URL {
        guard url.host?.contains("link.zhihu.com") == true,
              let comps = URLComponents(url: url,
                                        resolvingAgainstBaseURL: false),
              let target = comps.queryItems?
                .first(where: { $0.name == "target" })?.value,
              let real = URL(string: target) else { return url }
        return real
    }

    /// 直链视频在富文本 HTML 里的标记链接：
    /// zhijian://direct-video?data=<base64url(JSON)>，
    /// payload 含 streams/cover/title，点开直接播直链。
    struct DirectVideoPayload: Codable {
        var streams: [VideoStream]
        var cover: String?
        var title: String?
    }

    static func directVideoURL(streams: [VideoStream],
                               cover: String?,
                               title: String?) -> URL? {
        let payload = DirectVideoPayload(streams: streams,
                                         cover: cover, title: title)
        guard let data = try? JSONEncoder().encode(payload) else {
            return nil
        }
        let b64 = data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return URL(string: "zhijian://direct-video?data=\(b64)")
    }

    static func directVideoPayload(
        from url: URL) -> DirectVideoPayload? {
        guard url.scheme == "zhijian", url.host == "direct-video",
              let comps = URLComponents(url: url,
                                        resolvingAgainstBaseURL: false),
              var b64 = comps.queryItems?
                .first(where: { $0.name == "data" })?.value
        else { return nil }
        b64 = b64.replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while b64.count % 4 != 0 { b64 += "=" }
        guard let data = Data(base64Encoded: b64) else { return nil }
        return try? JSONDecoder().decode(DirectVideoPayload.self,
                                         from: data)
    }

    static func route(for url: URL) -> Route? {
        if let payload = directVideoPayload(from: url),
           !payload.streams.isEmpty {
            return .directVideo(streams: payload.streams,
                                cover: payload.cover,
                                title: payload.title)
        }
        let url = unwrapped(url)
        // 外部跳转协议：zhijian://open?url=<知乎链接>
        // 或 zhijian://question/{qid}/answer/{aid} 直达。
        if url.scheme == "zhijian" {
            if url.host == "open",
               let comps = URLComponents(
                   url: url, resolvingAgainstBaseURL: false),
               let target = comps.queryItems?
                   .first(where: { $0.name == "url" })?.value,
               let real = URL(string: target) {
                return route(for: real)
            }
            if let host = url.host {
                var comps = URLComponents()
                comps.scheme = "https"
                comps.host = "www.zhihu.com"
                comps.path = "/" + host + url.path
                if let real = comps.url {
                    return route(for: real)
                }
            }
            return nil
        }
        // 没装官方 App 时可认领 zhihu:// 跳转：
        // zhihu://answers/{id}、zhihu://questions/{qid}/answers/{aid} 等
        if url.scheme == "zhihu", let host = url.host {
            // zhihu://www.zhihu.com/... 时 host 是域名，只取路径
            var segs = url.path.split(separator: "/").map(String.init)
            if !host.contains("zhihu.com") { segs.insert(host, at: 0) }
            let singular = ["answers": "answer", "questions": "question",
                            "articles": "p", "article": "p",
                            "pins": "pin", "videos": "zvideo",
                            "org": "people", "member": "people"]
            let mapped = segs.map { singular[$0] ?? $0 }
            var comps = URLComponents()
            comps.scheme = "https"
            comps.host = "www.zhihu.com"
            comps.path = "/" + mapped.joined(separator: "/")
            if let real = comps.url { return route(for: real) }
            return nil
        }
        guard let host = url.host, host.contains("zhihu.com") else { return nil }
        let parts = url.path.split(separator: "/").map(String.init)
        // /question/{qid}/answer/{aid}
        if parts.count >= 4, parts[0] == "question", parts[2] == "answer" {
            return .answer(id: parts[3], title: nil,
                           context: AnswerContext(questionID: parts[1]))
        }
        if parts.count >= 2 {
            switch parts[0] {
            case "question": return .question(id: parts[1])
            case "answer": return .answer(id: parts[1], title: nil, context: nil)
            case "p": return .article(id: parts[1])
            case "people", "org", "member":
                return .member(key: parts[1])
            case "pin": return .pin(id: parts[1], content: nil, author: nil)
            case "zvideo", "video": return .video(id: parts[1])
            default: break
            }
        }
        return nil
    }
}

/// 回答左右滑动的上下文：同问题回答序列。
/// answerIDs 为空时只带 questionID，详情页自行拉取序列定位当前回答。
struct AnswerContext: Hashable {
    var questionID: String?
    var answerIDs: [String] = []
    var index: Int = 0
    var sortBy: String = "default"
    var totalCount: Int = 0
    /// 已加载条数（下一页 offset）；0 表示用 answerIDs.count
    var loadedCount: Int = 0
    var isEnd: Bool = false
}

extension View {
    /// 液态玻璃圆形（iOS 26+）；低版本回退底色。
    @ViewBuilder
    func glassCircle() -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular.interactive(), in: Circle())
        } else {
            self.background(Color(uiColor: .systemBackground), in: Circle())
        }
    }

    /// 液态玻璃胶囊（iOS 26+，新 SDK 编译）；低版本回退底色。
    @ViewBuilder
    func glassCapsule() -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular.interactive(), in: Capsule())
        } else {
            self.background(Color(uiColor: .systemBackground), in: Capsule())
        }
    }
}

enum Route: Hashable {
    case search
    case history
    case notifications
    case relations(key: String, name: String, tab: Int)
    case collections
    case collection(id: String, title: String)
    case answer(id: String, title: String?, context: AnswerContext?)
    case article(id: String)
    case question(id: String)
    case member(key: String)
    case pin(id: String, content: String?, author: Author?)
    case video(id: String)
    /// 直链视频（想法 playlist / 正文 <video src>），不走 zvideo 接口
    case directVideo(streams: [VideoStream], cover: String?,
                     title: String?)
    case comments(resource: String, id: String, count: Int)
}

/// 阅读字号：设置「正文字号」缩放系数（小 0.9 / 标准 1.0 / 大 1.12 / 特大 1.25），
/// 作用于回答/文章正文与评论，信息流卡片不缩放。
/// 以系统 Dynamic Type 的 textStyle 字号为基准乘系数，保留系统字号偏好。
enum ReadingFont {
    static let scaleKey = "fontScale"

    /// 当前存储的系数；未设置（0）按标准 1.0。供解析器在 init 时取初值。
    static var storedScale: Double {
        let v = UserDefaults.standard.double(forKey: scaleKey)
        return v > 0 ? v : 1.0
    }

    static func font(_ style: UIFont.TextStyle, scale: Double,
                     weight: Font.Weight = .regular,
                     design: Font.Design = .default) -> Font {
        let base = UIFont.preferredFont(forTextStyle: style).pointSize
        return .system(size: base * CGFloat(scale),
                       weight: weight, design: design)
    }

    static func body(scale: Double) -> Font {
        font(.body, scale: scale)
    }
}


/// 按压反馈：图标变主题色，不半透明。
struct AccentPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(configuration.isPressed
                             ? Theme.accent : Color.primary)
    }
}


/// 卡片视图开关（设置「卡片视图」，与首页/我的页共用）：
/// card = 分组灰底 + 圆角卡片行；其余 = 空白底 + 实线分割。
struct CardPageBackground: ViewModifier {
    @AppStorage("homeListStyle") private var homeListStyle = "dashed"
    func body(content: Content) -> some View {
        content.background(homeListStyle == "card"
                           ? Theme.pageBackground
                           : Color(uiColor: .systemBackground))
    }
}

/// 列表页统一：plain 列表 + 跟随卡片开关的页底色。
struct CardListStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .modifier(CardPageBackground())
    }
}

/// 普通内容行：卡片时圆角 12 卡底、行内边距 6/16、隐藏分隔线；
/// 非卡片时空白底、系统实线分隔。行内原有纵向 padding 保留，
/// 卡片时再补 8，接近信息流卡片的 14 内边距。
struct CardRowStyle: ViewModifier {
    @AppStorage("homeListStyle") private var homeListStyle = "dashed"
    @AppStorage("otherListsFollowCard")
    private var otherListsFollowCard = true
    private var isCard: Bool {
        homeListStyle == "card" && otherListsFollowCard
    }
    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, isCard ? 14 : 0)
            .padding(.vertical, isCard ? 8 : 0)
            .background {
                if isCard {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(Theme.cardBackground)
                }
            }
            .listRowInsets(isCard
                           ? EdgeInsets(top: 6, leading: 16,
                                        bottom: 6, trailing: 16)
                           : EdgeInsets(top: 0, leading: 16,
                                        bottom: 0, trailing: 16))
            .listRowSeparator(isCard ? .hidden : .automatic)
            .listRowBackground(Color.clear)
    }
}

/// FeedCardRow 行（卡片底/实线已在行内）：只管行内边距与分隔，
/// 非卡片时内边距为零（行内自带 16 横向 padding 与底部分割线）。
struct FeedCardRowStyle: ViewModifier {
    @AppStorage("homeListStyle") private var homeListStyle = "dashed"
    @AppStorage("otherListsFollowCard")
    private var otherListsFollowCard = true
    private var isCard: Bool {
        homeListStyle == "card" && otherListsFollowCard
    }
    func body(content: Content) -> some View {
        content
            .listRowInsets(isCard
                           ? EdgeInsets(top: 6, leading: 16,
                                        bottom: 6, trailing: 16)
                           : EdgeInsets())
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }
}

extension View {
    func cardPageBackground() -> some View {
        modifier(CardPageBackground())
    }
    func cardListStyle() -> some View {
        modifier(CardListStyle())
    }
    func cardRowStyle() -> some View {
        modifier(CardRowStyle())
    }
    func feedCardRowStyle() -> some View {
        modifier(FeedCardRowStyle())
    }
    /// 加载更多/空状态等非内容行：不进卡片、不留分隔线。
    func plainListRow() -> some View {
        self.listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }
}
