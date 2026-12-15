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
}

/// 知乎站内链接 -> 路由；外链返回 nil 走系统打开。
enum ZhihuLink {
    static func route(for url: URL) -> Route? {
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
            case "people": return .member(key: parts[1])
            case "pin": return .pin(id: parts[1], content: nil, author: nil)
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
    case comments(resource: String, id: String, count: Int)
}
