import Foundation

/// 浏览历史条目：本地存储，不上传。
struct HistoryEntry: Codable, Identifiable, Hashable {
    /// answer / article / question / pin
    var kind: String
    var contentID: String
    var title: String
    var authorName: String?
    /// 回答所属问题 id，打开时带上下文
    var questionID: String?
    var viewedAt: Double

    var id: String { "\(kind)-\(contentID)" }

    var kindLabel: String {
        switch kind {
        case "answer": return "回答"
        case "article": return "文章"
        case "question": return "问题"
        case "pin": return "想法"
        case "video": return "视频"
        default: return "内容"
        }
    }

    var route: Route {
        switch kind {
        case "answer":
            return .answer(id: contentID, title: title,
                           context: questionID.map {
                               AnswerContext(questionID: $0)
                           })
        case "article":
            return .article(id: contentID)
        case "question":
            return .question(id: contentID)
        case "pin":
            return .pin(id: contentID, content: nil, author: nil)
        case "video":
            return .video(id: contentID)
        default:
            return .question(id: contentID)
        }
    }
}

enum BrowseHistory {
    /// 设置开关 key（默认开）
    static let enabledKey = "recordBrowseHistory"
    private static let storageKey = "browseHistory"
    private static let cap = 200

    static var isEnabled: Bool {
        // 未设置过时默认开
        UserDefaults.standard.object(forKey: enabledKey) == nil
            || UserDefaults.standard.bool(forKey: enabledKey)
    }

    static func load() -> [HistoryEntry] {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let entries = try? JSONDecoder().decode(
                  [HistoryEntry].self, from: data) else {
            return []
        }
        return entries
    }

    private static func save(_ entries: [HistoryEntry]) {
        if let data = try? JSONEncoder().encode(entries) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }

    /// 记录一次浏览：同内容去重置顶，最多保留 200 条。
    static func record(kind: String, contentID: String, title: String,
                       authorName: String? = nil,
                       questionID: String? = nil) {
        guard isEnabled, !contentID.isEmpty else { return }
        let cleanTitle = title.trimmingCharacters(
            in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else { return }
        var entries = load()
        entries.removeAll { $0.kind == kind && $0.contentID == contentID }
        entries.insert(HistoryEntry(
            kind: kind, contentID: contentID, title: cleanTitle,
            authorName: authorName, questionID: questionID,
            viewedAt: Date().timeIntervalSince1970), at: 0)
        if entries.count > cap {
            entries = Array(entries.prefix(cap))
        }
        save(entries)
    }

    static func remove(id: String) {
        save(load().filter { $0.id != id })
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: storageKey)
    }
}
