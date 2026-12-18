import Foundation

// MARK: - 宽容解码小工具（知乎接口字段类型经常飘）

/// id 可能是字符串也可能是数字，统一成 String。
struct FlexID: Decodable, Hashable, Sendable {
    let value: String
    init(_ value: String) { self.value = value }
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let s = try? c.decode(String.self) {
            value = s
        } else if let n = try? c.decode(Int64.self) {
            value = String(n)
        } else if let d = try? c.decode(Double.self) {
            value = String(Int64(d))
        } else {
            value = ""
        }
    }
}

/// Int 可能是数字也可能是数字字符串。
struct FlexInt: Decodable, Sendable {
    let value: Int
    init(_ value: Int) { self.value = value }
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let n = try? c.decode(Int.self) {
            value = n
        } else if let d = try? c.decode(Double.self) {
            value = Int(d)
        } else if let s = try? c.decode(String.self) {
            value = Int(s) ?? 0
        } else {
            value = 0
        }
    }
}

/// Bool 可能是 true/false 也可能是 0/1。
struct FlexBool: Decodable, Sendable {
    let value: Bool
    init(_ value: Bool) { self.value = value }
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let b = try? c.decode(Bool.self) {
            value = b
        } else if let n = try? c.decode(Int.self) {
            value = n != 0
        } else {
            value = false
        }
    }
}

extension KeyedDecodingContainer {
    func flexID(_ key: Key) -> String? {
        ((try? decodeIfPresent(FlexID.self, forKey: key)) ?? nil)?.value
    }
    func flexInt(_ key: Key) -> Int? {
        ((try? decodeIfPresent(FlexInt.self, forKey: key)) ?? nil)?.value
    }
    func flexBool(_ key: Key) -> Bool? {
        ((try? decodeIfPresent(FlexBool.self, forKey: key)) ?? nil)?.value
    }
    func string(_ key: Key) -> String? {
        (try? decodeIfPresent(String.self, forKey: key)) ?? nil
    }
}

// MARK: - 基础模型

struct Paging: Decodable, Sendable {
    var isEnd: Bool = true
    var next: String = ""
    var totals: Int?

    enum CodingKeys: String, CodingKey {
        case isEnd = "is_end"
        case next, totals
    }
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        isEnd = c.flexBool(.isEnd) ?? true
        next = c.string(.next) ?? ""
        totals = c.flexInt(.totals)
    }
}

struct Author: Decodable, Sendable, Hashable {
    var id: String = ""
    var name: String = ""
    var avatarURL: String?
    var headline: String?
    var urlToken: String?
    var isFollowing: Bool = false
    var isOrg: Bool = false
    /// 广告主（过滤与推荐用）
    var isAdvertiser: Bool = false

    enum CodingKeys: String, CodingKey {
        case id, name, headline
        case avatarURL = "avatar_url"
        case urlToken = "url_token"
        case isFollowing = "is_following"
        case isOrg = "is_org"
        case isAdvertiser = "is_advertiser"
    }
    init() {}
    init(id: String, name: String, avatarURL: String?, headline: String?,
         urlToken: String?, isFollowing: Bool) {
        self.id = id
        self.name = name
        self.avatarURL = avatarURL
        self.headline = headline
        self.urlToken = urlToken
        self.isFollowing = isFollowing
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.flexID(.id) ?? ""
        name = c.string(.name) ?? ""
        avatarURL = c.string(.avatarURL)
        headline = c.string(.headline)
        urlToken = c.string(.urlToken)
        isFollowing = c.flexBool(.isFollowing) ?? false
        isOrg = c.flexBool(.isOrg) ?? false
        isAdvertiser = c.flexBool(.isAdvertiser) ?? false
    }
    /// 跳转主页用的标识：优先 url_token，没有就用 id。
    var profileKey: String? {
        if let t = urlToken, !t.isEmpty { return t }
        return id.isEmpty ? nil : id
    }
}

struct Topic: Decodable, Sendable, Hashable {
    var id: String = ""
    var name: String = ""
    enum CodingKeys: String, CodingKey { case id, name }
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.flexID(.id) ?? ""
        name = c.string(.name) ?? ""
    }
}

struct PaidInfo: Decodable, Sendable {
    var isPaid: Bool = false
    enum CodingKeys: String, CodingKey { case isPaid = "is_paid" }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        isPaid = c.flexBool(.isPaid) ?? false
    }
}

struct Relationship: Decodable, Sendable {
    var voting: Int = 0
    var isFavorited: Bool = false
    var isFollowing: Bool = false
    var isAuthor: Bool = false
    enum CodingKeys: String, CodingKey {
        case voting
        case isFavorited = "is_favorited"
        case isFollowing = "is_following"
        case isAuthor = "is_author"
    }
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        voting = c.flexInt(.voting) ?? 0
        isFavorited = c.flexBool(.isFavorited) ?? false
        isFollowing = c.flexBool(.isFollowing) ?? false
        isAuthor = c.flexBool(.isAuthor) ?? false
    }
}

// MARK: - 问题 / 回答 / 文章

struct Question: Decodable, Sendable, Identifiable {
    var id: String = ""
    var title: String = ""
    var detail: String?
    var excerpt: String?
    var answerCount: Int = 0
    var commentCount: Int = 0
    var followerCount: Int = 0
    var visitCount: Int = 0
    var topics: [Topic] = []
    var author: Author?
    var relationship: Relationship?
    var created: Int = 0

    enum CodingKeys: String, CodingKey {
        case id, title, detail, excerpt, topics, author, relationship, created
        case answerCount = "answer_count"
        case commentCount = "comment_count"
        case followerCount = "follower_count"
        case visitCount = "visit_count"
    }
    init() {}
    init(id: String, title: String) {
        self.id = id
        self.title = title
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.flexID(.id) ?? ""
        title = c.string(.title) ?? ""
        detail = c.string(.detail)
        excerpt = c.string(.excerpt)
        answerCount = c.flexInt(.answerCount) ?? 0
        commentCount = c.flexInt(.commentCount) ?? 0
        followerCount = c.flexInt(.followerCount) ?? 0
        visitCount = c.flexInt(.visitCount) ?? 0
        topics = (try? c.decodeIfPresent([Topic].self, forKey: .topics)) ?? []
        author = try? c.decodeIfPresent(Author.self, forKey: .author)
        relationship = try? c.decodeIfPresent(Relationship.self, forKey: .relationship)
        created = c.flexInt(.created) ?? 0
    }
}

struct Answer: Decodable, Sendable, Identifiable {
    var id: String = ""
    var question: Question?
    var author: Author?
    var content: String = ""
    var excerpt: String = ""
    var voteupCount: Int = 0
    var commentCount: Int = 0
    var favlistsCount: Int = 0
    var createdTime: Int = 0
    var updatedTime: Int = 0
    var relationship: Relationship?
    var thumbnail: String?
    var ipInfo: String?
    /// 收藏状态在不同接口可能出现在顶层 / relationship / virtuals
    var topFavorited: Bool = false
    var virtuals: Relationship?
    var isCollected: Bool {
        topFavorited || relationship?.isFavorited == true
            || virtuals?.isFavorited == true
    }

    enum CodingKeys: String, CodingKey {
        case id, question, author, content, excerpt, relationship, thumbnail
        case virtuals
        case topFavorited = "is_favorited"
        case voteupCount = "voteup_count"
        case commentCount = "comment_count"
        case favlistsCount = "favlists_count"
        case createdTime = "created_time"
        case updatedTime = "updated_time"
        case ipInfo = "ip_info"
    }
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.flexID(.id) ?? ""
        question = try? c.decodeIfPresent(Question.self, forKey: .question)
        author = try? c.decodeIfPresent(Author.self, forKey: .author)
        content = c.string(.content) ?? ""
        excerpt = c.string(.excerpt) ?? ""
        voteupCount = c.flexInt(.voteupCount) ?? 0
        commentCount = c.flexInt(.commentCount) ?? 0
        favlistsCount = c.flexInt(.favlistsCount) ?? 0
        createdTime = c.flexInt(.createdTime) ?? 0
        updatedTime = c.flexInt(.updatedTime) ?? 0
        relationship = try? c.decodeIfPresent(Relationship.self, forKey: .relationship)
        thumbnail = c.string(.thumbnail)
        ipInfo = c.string(.ipInfo)
        topFavorited = c.flexBool(.topFavorited) ?? false
        virtuals = try? c.decodeIfPresent(Relationship.self, forKey: .virtuals)
    }
}

struct Article: Decodable, Sendable, Identifiable {
    var id: String = ""
    var title: String = ""
    var content: String = ""
    var excerpt: String = ""
    var author: Author?
    var voteupCount: Int = 0
    var commentCount: Int = 0
    var favlistsCount: Int = 0
    var created: Int = 0
    var updated: Int = 0
    var relationship: Relationship?
    var imageURL: String?
    var topFavorited: Bool = false
    var virtuals: Relationship?
    var isCollected: Bool {
        topFavorited || relationship?.isFavorited == true
            || virtuals?.isFavorited == true
    }

    enum CodingKeys: String, CodingKey {
        case id, title, content, excerpt, author, relationship, created, updated
        case virtuals
        case topFavorited = "is_favorited"
        case voteupCount = "voteup_count"
        case commentCount = "comment_count"
        case favlistsCount = "favlists_count"
        case imageURL = "image_url"
    }
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.flexID(.id) ?? ""
        title = c.string(.title) ?? ""
        content = c.string(.content) ?? ""
        excerpt = c.string(.excerpt) ?? ""
        author = try? c.decodeIfPresent(Author.self, forKey: .author)
        voteupCount = c.flexInt(.voteupCount) ?? 0
        commentCount = c.flexInt(.commentCount) ?? 0
        favlistsCount = c.flexInt(.favlistsCount) ?? 0
        created = c.flexInt(.created) ?? 0
        updated = c.flexInt(.updated) ?? 0
        relationship = try? c.decodeIfPresent(Relationship.self, forKey: .relationship)
        imageURL = c.string(.imageURL)
        topFavorited = c.flexBool(.topFavorited) ?? false
        virtuals = try? c.decodeIfPresent(Relationship.self, forKey: .virtuals)
    }
}

/// 可直接播放的视频直链（想法 playlist、正文 <video src> 等），
/// 不是 zvideo 内容页，不走 /api/v4/zvideos 接口。
struct VideoStream: Codable, Hashable, Sendable {
    var url: String
    var width: Int = 0
    var height: Int = 0
    /// 清晰度标识：fhd/hd/sd/ld 或接口给的 format/quality 原文
    var quality: String?

    var label: String {
        switch quality?.lowercased() {
        case "fhd": return "1080p"
        case "hd": return "720p"
        case "sd": return "480p"
        case "ld": return "流畅"
        default:
            if height > 0 { return "\(height)p" }
            if let quality, !quality.isEmpty {
                return quality.uppercased()
            }
            return "原画"
        }
    }
    /// 与设置默认清晰度（fhd/hd/sd/ld）对齐的档位 key
    var qualityKey: String {
        if let q = quality?.lowercased(),
           ["fhd", "hd", "sd", "ld"].contains(q) { return q }
        switch height {
        case 900...: return "fhd"
        case 600...: return "hd"
        case 400...: return "sd"
        case 1...: return "ld"
        default: return "hd"
        }
    }
}

/// 视频（/api/v4/zvideos/{id}）：playlist 按清晰度给 mp4 直链。
struct ZVideo: Decodable, Sendable, Identifiable {
    var id: String = ""
    var title: String = ""
    var descriptionText: String = ""
    var excerpt: String = ""
    var author: Author?
    var imageURL: String?
    var playCount: Int = 0
    var voteupCount: Int = 0
    var commentCount: Int = 0
    var publishedAt: Int = 0
    var video: VideoInfo?

    struct VideoInfo: Decodable, Sendable {
        var width: Int = 0
        var height: Int = 0
        var duration: Double = 0
        var thumbnail: String?
        var playlist: [String: Quality] = [:]
        enum CodingKeys: String, CodingKey {
            case width, height, duration, thumbnail, playlist
        }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            width = c.flexInt(.width) ?? 0
            height = c.flexInt(.height) ?? 0
            duration = (try? c.decodeIfPresent(Double.self, forKey: .duration)) ?? 0
            thumbnail = c.string(.thumbnail)
            playlist = (try? c.decodeIfPresent(
                [String: Quality].self, forKey: .playlist)) ?? [:]
        }
    }
    struct Quality: Decodable, Sendable {
        var url: String?
        var width: Int = 0
        var height: Int = 0
        enum CodingKeys: String, CodingKey {
            case url, width, height
            case playURL = "play_url"
        }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            url = c.string(.url) ?? c.string(.playURL)
            width = c.flexInt(.width) ?? 0
            height = c.flexInt(.height) ?? 0
        }
    }
    /// 可播清晰度，高到低：fhd/hd/sd/ld，其余按高度排后面。
    var qualities: [(key: String, label: String, url: URL)] {
        let order = ["fhd", "hd", "sd", "ld"]
        let labels = ["fhd": "1080p", "hd": "720p", "sd": "480p", "ld": "流畅"]
        guard let playlist = video?.playlist else { return [] }
        var out: [(String, String, URL)] = []
        for key in order {
            if let q = playlist[key], let raw = q.url,
               let url = URL(string: raw) {
                out.append((key, labels[key] ?? key.uppercased(), url))
            }
        }
        for (key, q) in playlist.sorted(by: { $0.value.height > $1.value.height })
        where !order.contains(key) {
            if let raw = q.url, let url = URL(string: raw) {
                out.append((key, q.height > 0 ? "\(q.height)p" : key.uppercased(), url))
            }
        }
        return out
    }

    enum CodingKeys: String, CodingKey {
        case id, title, excerpt, author, video
        case descriptionText = "description"
        case imageURL = "image_url"
        case playCount = "play_count"
        case voteupCount = "voteup_count"
        case commentCount = "comment_count"
        case publishedAt = "published_at"
    }
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.flexID(.id) ?? ""
        title = c.string(.title) ?? ""
        descriptionText = c.string(.descriptionText) ?? ""
        excerpt = c.string(.excerpt) ?? ""
        author = try? c.decodeIfPresent(Author.self, forKey: .author)
        imageURL = c.string(.imageURL)
        playCount = c.flexInt(.playCount) ?? 0
        voteupCount = c.flexInt(.voteupCount) ?? 0
        commentCount = c.flexInt(.commentCount) ?? 0
        publishedAt = c.flexInt(.publishedAt) ?? 0
        video = try? c.decodeIfPresent(VideoInfo.self, forKey: .video)
    }
}

/// 收藏夹（/people/{url_token}/collections）
struct CollectionFolder: Decodable, Sendable, Identifiable, Hashable {
    var id: String = ""
    var title: String = ""
    var descriptionText: String?
    var isPublic: Bool = false
    var isDefault: Bool = false
    var itemCount: Int = 0
    var answerCount: Int = 0
    var followerCount: Int = 0
    var updatedTime: Int = 0
    /// 收藏状态接口里：该内容是否已在此收藏夹
    var isFavorited: Bool = false

    enum CodingKeys: String, CodingKey {
        case id, title
        case descriptionText = "description"
        case isPublic = "is_public"
        case isDefault = "is_default"
        case itemCount = "item_count"
        case answerCount = "answer_count"
        case followerCount = "follower_count"
        case updatedTime = "updated_time"
        case isFavorited = "is_favorited"
    }
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.flexID(.id) ?? ""
        title = c.string(.title) ?? ""
        descriptionText = c.string(.descriptionText)
        isPublic = c.flexBool(.isPublic) ?? false
        isDefault = c.flexBool(.isDefault) ?? false
        itemCount = c.flexInt(.itemCount) ?? 0
        answerCount = c.flexInt(.answerCount) ?? 0
        followerCount = c.flexInt(.followerCount) ?? 0
        updatedTime = c.flexInt(.updatedTime) ?? 0
        isFavorited = c.flexBool(.isFavorited) ?? false
    }
    /// 条目数：item_count 为准，没有时用 answer_count 兜底
    var count: Int { itemCount > 0 ? itemCount : answerCount }
}

/// 收藏夹条目内容（/collections/{id}/items 的 data[].content）
struct CollectionContent: Decodable, Sendable {
    var id: String = ""
    var type: String = ""
    var title: String?
    var excerptTitle: String?
    var excerpt: String?
    var author: Author?
    var question: Question?
    var thumbnail: String?
    var imageURL: String?
    var name: String?
    var url: String?
    var voteupCount: Int = 0
    var likeCount: Int = 0
    var commentCount: Int = 0
    var answerCount: Int = 0
    var createdTime: Int = 0
    /// pin 正文：字符串 HTML 或 segment 数组，二选一
    var contentText: String?
    var pinSegments: [RawFeedTarget.PinSegment]?

    enum CodingKeys: String, CodingKey {
        case id, type, title, excerpt, author, question, thumbnail, url, content
        case name
        case imageURL = "image_url"
        case excerptTitle = "excerpt_title"
        case voteupCount = "voteup_count"
        case likeCount = "like_count"
        case commentCount = "comment_count"
        case answerCount = "answer_count"
        case createdTime = "created_time"
        case created
    }
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.flexID(.id) ?? ""
        type = c.string(.type) ?? ""
        title = c.string(.title)
        excerptTitle = c.string(.excerptTitle)
        excerpt = c.string(.excerpt)
        author = try? c.decodeIfPresent(Author.self, forKey: .author)
        question = try? c.decodeIfPresent(Question.self, forKey: .question)
        thumbnail = c.string(.thumbnail)
        imageURL = c.string(.imageURL)
        name = c.string(.name)
        url = c.string(.url)
        voteupCount = c.flexInt(.voteupCount) ?? 0
        likeCount = c.flexInt(.likeCount) ?? 0
        commentCount = c.flexInt(.commentCount) ?? 0
        answerCount = c.flexInt(.answerCount) ?? 0
        createdTime = c.flexInt(.createdTime) ?? c.flexInt(.created) ?? 0
        if let s = c.string(.content) {
            contentText = s
        } else {
            pinSegments = try? c.decodeIfPresent(
                [RawFeedTarget.PinSegment].self, forKey: .content)
        }
    }
}

struct CollectionItem: Decodable, Sendable, Identifiable {
    var content: CollectionContent = CollectionContent()
    var created: String?
    var id: String { "\(content.type)-\(content.id)" }
    enum CodingKeys: String, CodingKey { case content, created }
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        content = (try? c.decodeIfPresent(
            CollectionContent.self, forKey: .content)) ?? CollectionContent()
        created = c.string(.created)
    }
}

struct ListResponse<T: Decodable & Sendable>: Decodable, Sendable {
    var data: [T] = []
    var paging: Paging?
    enum CodingKeys: String, CodingKey { case data, paging }
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        data = (try? c.decodeIfPresent([T].self, forKey: .data)) ?? []
        paging = try? c.decodeIfPresent(Paging.self, forKey: .paging)
    }
}

// MARK: - 信息流（归一化卡片）

enum FeedKind: String, Sendable {
    case answer, article, question, pin, video, people, topic, unknown
}

struct FeedCard: Identifiable, Sendable, Hashable {
    var id: String
    var kind: FeedKind
    var title: String = ""
    var excerpt: String = ""
    var author: Author?
    var questionID: String?
    var voteCount: Int = 0
    var commentCount: Int = 0
    var answerCount: Int = 0
    var followerCount: Int = 0
    var thumbnail: String?
    var actionText: String?
    var rank: Int?
    var hotValue: String?
    var createdTime: Int = 0
    /// pin 的正文 HTML（详情页直接渲染，不再请求）
    var pinContent: String?
    /// pin 内含视频（卡片缩略图加播放标识）
    var hasVideo: Bool = false
    var videoStreams: [VideoStream] = []
    var videoID: String?
    /// 未知类型（专栏/话题/课程等）降级卡片的打开链接
    var linkURL: String?
}

/// feed 接口原始条目，只取归一化需要的字段。
struct RawFeedItem: Decodable, Sendable {
    var type: String?
    var target: RawFeedTarget?
    var actors: [Author]?
    var actionText: String?
    var brief: String?
    /// promotion_extra.is_card == true：广告平台推广卡标记。
    /// 实测为 JSON 字符串，也可能是对象，只保留明确的 is_card。
    var promotionExtraIsCard: Bool = false

    enum CodingKeys: String, CodingKey {
        case type, target, actors, brief
        case actionText = "action_text"
        case promotionExtra = "promotion_extra"
    }
    private struct PromotionExtra: Decodable {
        var isCard: Bool = false
        enum CodingKeys: String, CodingKey { case isCard = "is_card" }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            isCard = c.flexBool(.isCard) ?? false
        }
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        type = c.string(.type)
        target = try? c.decodeIfPresent(RawFeedTarget.self, forKey: .target)
        actors = try? c.decodeIfPresent([Author].self, forKey: .actors)
        actionText = c.string(.actionText)
        brief = c.string(.brief)
        if let obj = try? c.decodeIfPresent(PromotionExtra.self,
                                             forKey: .promotionExtra) {
            promotionExtraIsCard = obj.isCard
        } else if let str = c.string(.promotionExtra),
                  let data = str.data(using: .utf8),
                  let obj = try? JSONDecoder().decode(PromotionExtra.self,
                                                       from: data) {
            promotionExtraIsCard = obj.isCard
        }
    }
}

struct RawFeedTarget: Decodable, Sendable {
    var id: String = ""
    var type: String = ""
    var title: String?
    var excerptTitle: String?
    var excerpt: String?
    var excerptNew: String?
    var contentText: String?
    var author: Author?
    var question: Question?
    var voteupCount: Int = 0
    var likeCount: Int = 0
    var commentCount: Int = 0
    var answerCount: Int = 0
    var followerCount: Int = 0
    var thumbnail: String?
    var imageURL: String?
    var createdTime: Int = 0
    var created: Int = 0
    var url: String?
    // people/topic 目标字段
    var name: String?
    var avatarURL: String?
    var urlToken: String?
    var headline: String?
    // 热榜字段
    var titleArea: TextArea?
    var excerptArea: TextArea?
    var imageArea: ImageArea?
    var metricsArea: TextArea?
    var link: LinkArea?
    // pin 内容可能是字符串也可能是 segment 数组
    var pinSegments: [PinSegment]?
    var paidInfo: PaidInfo?
    /// 回答类型 NORMAL / PAID（盐选信号）
    var answerType: String?
    /// 推广/利益声明标记
    var isLabeled: Bool = false
    /// 关注者赞同信号（过滤豁免）
    var upvotedByFollowee: Bool = false
    /// 质量判定用原始计数，接口没返回为 nil（与卡片上的 0 区分）
    var rawAnswerCount: Int?
    var rawFollowerCount: Int?

    struct TextArea: Decodable, Sendable {
        var text: String?
    }
    struct ImageArea: Decodable, Sendable {
        var url: String?
    }
    struct LinkArea: Decodable, Sendable {
        var url: String?
    }
    struct PinSegment: Decodable, Sendable {
        var type: String?
        var content: String?
        var ownText: String?
        var thumbnail: String?
        var url: String?
        /// 真 zvideo id：只认 video_id/zvideo_id 字段、video/zvideo
        /// 嵌套字典的 id、或 url 里的 /zvideo/{id}。
        /// segment 自身 id 是段落 id，不是视频内容页 id，
        /// 当 zvideo 路由会「资源不存在」，绝不能用。
        var explicitVideoID: String?
        var nestedVideoURL: String?
        var cover: String?
        /// 想法视频自带的播放直链（playlist 数组），直接播不走 zvideo 接口
        var streams: [VideoStream] = []
        /// link/topic/vote 等段的标题/名称（形状容错）
        var title: String?
        var name: String?
        /// 段内任意位置的图片 URL（形状容错兜底）
        var anyImageURL: String?

        /// playlist 元素：url/play_url 直链 + 宽高 + format/quality
        private struct PlaylistItem: Decodable {
            var stream: VideoStream?
            enum CodingKeys: String, CodingKey {
                case url, width, height, format, quality, definition
                case playURL = "play_url"
                case playUrl = "playUrl"
                case src
            }
            init(from decoder: Decoder) throws {
                // 元素也可能直接是直链字符串
                if let single = try? decoder.singleValueContainer(),
                   let raw = try? single.decode(String.self) {
                    stream = raw.isEmpty ? nil : VideoStream(url: raw)
                    return
                }
                let c = try decoder.container(keyedBy: CodingKeys.self)
                let raw = c.string(.url) ?? c.string(.playURL)
                    ?? c.string(.playUrl) ?? c.string(.src)
                guard let raw, !raw.isEmpty else { stream = nil; return }
                stream = VideoStream(
                    url: raw,
                    width: c.flexInt(.width) ?? 0,
                    height: c.flexInt(.height) ?? 0,
                    quality: c.string(.format) ?? c.string(.quality)
                        ?? c.string(.definition))
            }
        }

        private struct VideoRef: Decodable {
            var id: String?
            var url: String?
            var thumbnail: String?
            var cover: String?
            var streams: [VideoStream] = []
            enum CodingKeys: String, CodingKey {
                case id, url, thumbnail, cover, playlist
                case videoID = "video_id"
                case zvideoID = "zvideo_id"
                case coverURL = "cover_url"
                case playList = "play_list"
            }
            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                id = c.flexID(.videoID) ?? c.flexID(.zvideoID)
                    ?? c.flexID(.id)
                url = c.string(.url)
                thumbnail = c.string(.thumbnail)
                cover = c.string(.cover) ?? c.string(.coverURL)
                let items = (try? c.decodeIfPresent(
                    [PlaylistItem].self, forKey: .playlist)) ?? nil
                    ?? (try? c.decodeIfPresent(
                        [PlaylistItem].self, forKey: .playList)) ?? nil
                streams = (items ?? []).compactMap(\.stream)
            }
        }

        enum CodingKeys: String, CodingKey {
            case type, content, thumbnail, url, video, zvideo, cover
            case title, name, playlist, image
            case thumbnailURL = "thumbnail_url"
            case imageURL = "image_url"
            case originalURL = "original_url"
            case videoURL = "video_url"
            case ownText = "own_text"
            case videoID = "video_id"
            case zvideoID = "zvideo_id"
            case coverURL = "cover_url"
            case playList = "play_list"
        }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            type = c.string(.type)
            // content 可能是字符串或视频字典；纯数字是段落内容，
            // 不是 zvideo id，不再当视频标识。
            content = c.string(.content)
            ownText = c.string(.ownText)
            thumbnail = c.string(.thumbnail) ?? c.string(.thumbnailURL)
                ?? c.string(.imageURL)
            url = c.string(.url) ?? c.string(.originalURL)
                ?? c.string(.image)
            explicitVideoID = c.flexID(.videoID) ?? c.flexID(.zvideoID)
            cover = c.string(.cover) ?? c.string(.coverURL)
            title = c.string(.title)
            name = c.string(.name)
            // playlist：段顶层，或 video/zvideo/content 嵌套字典里
            let topItems = (try? c.decodeIfPresent(
                [PlaylistItem].self, forKey: .playlist)) ?? nil
                ?? (try? c.decodeIfPresent(
                    [PlaylistItem].self, forKey: .playList)) ?? nil
            streams = (topItems ?? []).compactMap(\.stream)
            // video/zvideo 嵌套字典的 id 才是视频 id；
            // content 字典的 id 含义不明，只取它的 playlist/封面。
            let nested = (try? c.decodeIfPresent(VideoRef.self,
                                                 forKey: .video)) ?? nil
                ?? (try? c.decodeIfPresent(VideoRef.self,
                                           forKey: .zvideo)) ?? nil
            let contentRef = (try? c.decodeIfPresent(
                VideoRef.self, forKey: .content)) ?? nil
            if explicitVideoID == nil {
                explicitVideoID = nested?.id
            }
            nestedVideoURL = nested?.url ?? contentRef?.url
            if streams.isEmpty {
                streams = nested?.streams ?? []
            }
            if streams.isEmpty {
                streams = contentRef?.streams ?? []
            }
            if thumbnail == nil {
                thumbnail = nested?.thumbnail ?? contentRef?.thumbnail
            }
            if cover == nil { cover = nested?.cover ?? contentRef?.cover }
            if explicitVideoID?.isEmpty == true { explicitVideoID = nil }
            if content?.isEmpty == true { content = nil }
            // url 本身就是 mp4/m3u8 直链时也算一条 stream
            if streams.isEmpty, isVideoType, let url,
               Self.isDirectStreamURL(url) {
                streams = [VideoStream(url: url)]
            }
            if streams.isEmpty, let vu = c.string(.videoURL),
               Self.isDirectStreamURL(vu) {
                streams = [VideoStream(url: vu)]
            }
            // 图片段形状多变：整段递归找 zhimg 图片 URL 兜底
            if thumbnail == nil && cover == nil {
                anyImageURL = Self.findImageURL(in: decoder)
            }
        }

        private static func findImageURL(
            in decoder: Decoder) -> String? {
            struct AnyJSON: Decodable {
                var value: Any?
                init(from decoder: Decoder) throws {
                    if let c = try? decoder.container(
                        keyedBy: DynamicKey.self) {
                        var dict: [String: Any] = [:]
                        for key in c.allKeys {
                            if let v = try? c.decode(
                                AnyJSON.self, forKey: key) {
                                dict[key.stringValue] = v.value
                            }
                        }
                        value = dict
                    } else if var c = try? decoder
                        .unkeyedContainer() {
                        var arr: [Any] = []
                        while !c.isAtEnd {
                            if let v = try? c.decode(AnyJSON.self) {
                                arr.append(v.value as Any)
                            } else { break }
                        }
                        value = arr
                    } else if let c = try? decoder
                        .singleValueContainer(),
                        let str = try? c.decode(String.self) {
                        value = str
                    } else {
                        value = nil
                    }
                }
                struct DynamicKey: CodingKey {
                    var stringValue: String
                    var intValue: Int? { nil }
                    init?(stringValue: String) {
                        self.stringValue = stringValue
                    }
                    init?(intValue: Int) { nil }
                }
            }
            guard let root = try? AnyJSON(from: decoder).value
            else { return nil }
            func walk(_ v: Any?) -> String? {
                if let str = v as? String {
                    let low = str.lowercased()
                    if low.hasPrefix("http")
                        && (low.contains("zhimg.com")
                            || low.hasSuffix(".jpg")
                            || low.hasSuffix(".png")
                            || low.hasSuffix(".webp")
                            || low.contains(".jpg?")
                            || low.contains(".png?")
                            || low.contains(".webp?")) {
                        return str
                    }
                    return nil
                }
                if let dict = v as? [String: Any] {
                    // 优先图片相关键
                    for key in ["original_url", "image_url",
                                "thumbnail_url", "thumbnail",
                                "cover_url", "cover", "url",
                                "image", "original", "pic_url",
                                "src"] {
                        if let hit = walk(dict[key]) { return hit }
                    }
                    for (k, val) in dict
                    where k != "avatar_url" && k != "author" {
                        if let hit = walk(val) { return hit }
                    }
                    return nil
                }
                if let arr = v as? [Any] {
                    for item in arr {
                        if let hit = walk(item) { return hit }
                    }
                }
                return nil
            }
            return walk(root)
        }

        var isVideoType: Bool {
            type == "video" || type == "zvideo"
        }

        static func isDirectStreamURL(_ string: String) -> Bool {
            let path = URL(string: string)?.path.lowercased() ?? ""
            return path.hasSuffix(".mp4") || path.hasSuffix(".m3u8")
                || path.hasSuffix(".mov")
        }

        /// 从 URL 里抠 /zvideo/{id}（只认 zvideo，不认 /video/）
        static func videoID(fromURL string: String?) -> String? {
            guard let string,
                  let comps = URLComponents(string: string) else {
                return nil
            }
            let parts = comps.path.split(separator: "/").map(String.init)
            for (i, part) in parts.enumerated()
            where part == "zvideo" && i + 1 < parts.count {
                let candidate = parts[i + 1]
                if candidate.allSatisfy(\.isNumber) { return candidate }
            }
            return nil
        }

        /// 真 zvideo id；没有就是 nil（想法视频通常只有 playlist）
        var videoID: String? {
            if let explicitVideoID, !explicitVideoID.isEmpty {
                return explicitVideoID
            }
            return Self.videoID(fromURL: url)
                ?? Self.videoID(fromURL: nestedVideoURL)
                ?? Self.videoID(fromURL: content)
        }

        var isVideo: Bool {
            isVideoType || !streams.isEmpty || videoID != nil
        }

        var videoCover: String? { thumbnail ?? cover }
    }

    enum CodingKeys: String, CodingKey {
        case id, type, title, excerpt, author, question, thumbnail, url, content
        case name, headline
        case avatarURL = "avatar_url"
        case urlToken = "url_token"
        case excerptTitle = "excerpt_title"
        case excerptNew = "excerpt_new"
        case voteupCount = "voteup_count"
        case likeCount = "like_count"
        case commentCount = "comment_count"
        case answerCount = "answer_count"
        case followerCount = "follower_count"
        case imageURL = "image_url"
        case createdTime = "created_time"
        case created
        case titleArea = "title_area"
        case excerptArea = "excerpt_area"
        case imageArea = "image_area"
        case metricsArea = "metrics_area"
        case link
        case paidInfo = "paid_info"
        case answerType = "answer_type"
        case isLabeled = "is_labeled"
        case relationship
    }
    private struct FilterRelationship: Decodable {
        var upvotedFolloweeIDs: [FlexID]?
        var upvotedFollowees: [FlexID]?
        enum CodingKeys: String, CodingKey {
            case upvotedFolloweeIDs = "upvoted_followee_ids"
            case upvotedFollowees = "upvoted_followees"
        }
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.flexID(.id) ?? ""
        type = c.string(.type) ?? ""
        title = c.string(.title)
        excerptTitle = c.string(.excerptTitle)
        excerpt = c.string(.excerpt)
        excerptNew = c.string(.excerptNew)
        author = try? c.decodeIfPresent(Author.self, forKey: .author)
        question = try? c.decodeIfPresent(Question.self, forKey: .question)
        voteupCount = c.flexInt(.voteupCount) ?? 0
        likeCount = c.flexInt(.likeCount) ?? 0
        commentCount = c.flexInt(.commentCount) ?? 0
        answerCount = c.flexInt(.answerCount) ?? 0
        followerCount = c.flexInt(.followerCount) ?? 0
        thumbnail = c.string(.thumbnail)
        imageURL = c.string(.imageURL)
        createdTime = c.flexInt(.createdTime) ?? 0
        created = c.flexInt(.created) ?? 0
        url = c.string(.url)
        name = c.string(.name)
        avatarURL = c.string(.avatarURL)
        urlToken = c.string(.urlToken)
        headline = c.string(.headline)
        titleArea = try? c.decodeIfPresent(TextArea.self, forKey: .titleArea)
        excerptArea = try? c.decodeIfPresent(TextArea.self, forKey: .excerptArea)
        imageArea = try? c.decodeIfPresent(ImageArea.self, forKey: .imageArea)
        metricsArea = try? c.decodeIfPresent(TextArea.self, forKey: .metricsArea)
        link = try? c.decodeIfPresent(LinkArea.self, forKey: .link)
        paidInfo = try? c.decodeIfPresent(PaidInfo.self, forKey: .paidInfo)
        answerType = c.string(.answerType)
        isLabeled = c.flexBool(.isLabeled) ?? false
        rawAnswerCount = c.flexInt(.answerCount)
        rawFollowerCount = c.flexInt(.followerCount)
        if let rel = try? c.decodeIfPresent(FilterRelationship.self,
                                             forKey: .relationship) {
            upvotedByFollowee = !(rel.upvotedFolloweeIDs?.isEmpty ?? true)
                || !(rel.upvotedFollowees?.isEmpty ?? true)
        }
        if let s = c.string(.content) {
            contentText = s
        } else {
            pinSegments = try? c.decodeIfPresent([PinSegment].self, forKey: .content)
        }
    }
}

// MARK: - 评论

struct Comment: Decodable, Sendable, Identifiable {
    var id: String = ""
    var content: String = ""
    var author: Author?
    var replyToAuthor: Author?
    var likeCount: Int = 0
    var liked: Bool = false
    var childCommentCount: Int = 0
    var childComments: [Comment] = []
    var createdTime: Int = 0
    var addressText: String?

    enum CodingKeys: String, CodingKey {
        case id, content, author
        case replyToAuthor = "reply_to_author"
        case likeCount = "like_count"
        case voteCount = "vote_count"
        case liked
        case relationship
        case childCommentCount = "child_comment_count"
        case childComments = "child_comments"
        case createdTime = "created_time"
        case addressText = "address_text"
        case commentTag = "comment_tag"
        case imageURL = "image_url"
        case stickerURL = "sticker_url"
    }
    private struct Tag: Decodable {
        var type: String?
        var text: String?
    }
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.flexID(.id) ?? ""
        content = c.string(.content) ?? ""
        // 评论图片可能只在字段里不在正文 HTML，补成 img 块不丢
        for key in [CodingKeys.imageURL, .stickerURL] {
            if let img = c.string(key), !img.isEmpty,
               !content.contains(img) {
                content += "<p><img src=\"\(img)\"></p>"
            }
        }
        author = Comment.decodeAuthor(c, .author)
        replyToAuthor = Comment.decodeAuthor(c, .replyToAuthor)
        likeCount = c.flexInt(.likeCount) ?? c.flexInt(.voteCount) ?? 0
        if let b = c.flexBool(.liked) {
            liked = b
        } else if let rel = try? c.decodeIfPresent(Relationship.self, forKey: .relationship) {
            liked = rel.voting > 0
        }
        childCommentCount = c.flexInt(.childCommentCount) ?? 0
        childComments = (try? c.decodeIfPresent([Comment].self, forKey: .childComments)) ?? []
        createdTime = c.flexInt(.createdTime) ?? 0
        addressText = c.string(.addressText)
        if addressText == nil,
           let tags = try? c.decodeIfPresent([Tag].self, forKey: .commentTag) {
            addressText = tags.first(where: { $0.type == "ip_info" })?.text
        }
    }

    var ipLabel: String? { addressText }

    /// v5 作者结构扁平化：author 可能是 {member: {...}} 也可能直接是 member。
    private struct AuthorWrapper: Decodable {
        var member: Author?
        var direct: Author?
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            member = try? c.decodeIfPresent(Author.self, forKey: .member)
            direct = try? Author(from: decoder)
        }
        enum CodingKeys: String, CodingKey { case member }
    }
    private static func decodeAuthor(
        _ c: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys
    ) -> Author? {
        guard let w = try? c.decodeIfPresent(AuthorWrapper.self, forKey: key) else {
            return nil
        }
        if let m = w.member, !m.name.isEmpty { return m }
        return w.direct
    }
}

// MARK: - 用户

struct Member: Decodable, Sendable, Identifiable {
    var id: String = ""
    var name: String = ""
    var avatarURL: String?
    var headline: String?
    var descriptionText: String?
    var coverURL: String?
    var urlToken: String?
    var answerCount: Int = 0
    var articlesCount: Int = 0
    var questionCount: Int = 0
    var pinsCount: Int = 0
    var followerCount: Int = 0
    var followingCount: Int = 0
    var voteupCount: Int = 0
    var thankedCount: Int = 0
    var favoritedCount: Int = 0
    var isFollowing: Bool = false
    /// 未读通知数（/me 返回，三类相加为角标总数）。
    var defaultNotificationsCount: Int = 0
    var followNotificationsCount: Int = 0
    var voteThankNotificationsCount: Int = 0
    var unreadNotificationCount: Int {
        defaultNotificationsCount + followNotificationsCount
            + voteThankNotificationsCount
    }

    enum CodingKeys: String, CodingKey {
        case id, name, headline
        case defaultNotificationsCount = "default_notifications_count"
        case followNotificationsCount = "follow_notifications_count"
        case voteThankNotificationsCount = "vote_thank_notifications_count"
        case avatarURL = "avatar_url"
        case descriptionText = "description"
        case coverURL = "cover_url"
        case urlToken = "url_token"
        case answerCount = "answer_count"
        case articlesCount = "articles_count"
        case questionCount = "question_count"
        case pinsCount = "pins_count"
        case followerCount = "follower_count"
        case followingCount = "following_count"
        case voteupCount = "voteup_count"
        case thankedCount = "thanked_count"
        case favoritedCount = "favorited_count"
        case isFollowing = "is_following"
    }
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.flexID(.id) ?? ""
        name = c.string(.name) ?? ""
        avatarURL = c.string(.avatarURL)
        headline = c.string(.headline)
        descriptionText = c.string(.descriptionText)
        coverURL = c.string(.coverURL)
        urlToken = c.string(.urlToken)
        answerCount = c.flexInt(.answerCount) ?? 0
        articlesCount = c.flexInt(.articlesCount) ?? 0
        questionCount = c.flexInt(.questionCount) ?? 0
        pinsCount = c.flexInt(.pinsCount) ?? 0
        followerCount = c.flexInt(.followerCount) ?? 0
        followingCount = c.flexInt(.followingCount) ?? 0
        voteupCount = c.flexInt(.voteupCount) ?? 0
        thankedCount = c.flexInt(.thankedCount) ?? 0
        favoritedCount = c.flexInt(.favoritedCount) ?? 0
        isFollowing = c.flexBool(.isFollowing) ?? false
        defaultNotificationsCount =
            c.flexInt(.defaultNotificationsCount) ?? 0
        followNotificationsCount =
            c.flexInt(.followNotificationsCount) ?? 0
        voteThankNotificationsCount =
            c.flexInt(.voteThankNotificationsCount) ?? 0
    }
    var profileKey: String {
        if let t = urlToken, !t.isEmpty { return t }
        return id
    }
    var asAuthor: Author {
        Author(id: id, name: name, avatarURL: avatarURL, headline: headline,
               urlToken: urlToken, isFollowing: isFollowing)
    }
}

// MARK: - 搜索

struct SearchItem: Decodable, Sendable, Identifiable {
    var id: String { "\(object?.type ?? "")-\(object?.id ?? "")" }
    var object: SearchObject?
    enum CodingKeys: String, CodingKey { case object }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        object = try? c.decodeIfPresent(SearchObject.self, forKey: .object)
    }
}

struct SearchObject: Decodable, Sendable {
    var id: String = ""
    var type: String = ""
    var name: String?
    var title: String?
    var excerpt: String?
    var excerptTitle: String?
    var headline: String?
    var avatarURL: String?
    var urlToken: String?
    var author: Author?
    var question: Question?
    var voteupCount: Int = 0
    var commentCount: Int = 0
    var followerCount: Int = 0
    var answerCount: Int = 0
    var thumbnail: String?
    var content: String?
    var url: String?
    /// pin 搜索结果 content 可能是 segment 数组
    var pinSegments: [RawFeedTarget.PinSegment]?
    var displayTitle: String {
        title ?? name ?? excerptTitle ?? question?.title ?? ""
    }

    enum CodingKeys: String, CodingKey {
        case id, type, name, title, excerpt, headline, author, question, content
        case url, thumbnail
        case imageURL = "image_url"
        case excerptTitle = "excerpt_title"
        case avatarURL = "avatar_url"
        case urlToken = "url_token"
        case voteupCount = "voteup_count"
        case commentCount = "comment_count"
        case followerCount = "follower_count"
        case answerCount = "answer_count"
        case thumbnailInfo = "thumbnail_info"
    }
    private struct ThumbnailInfo: Decodable {
        struct Thumb: Decodable { var url: String? }
        var thumbnails: [Thumb]?
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.flexID(.id) ?? ""
        type = c.string(.type) ?? ""
        name = c.string(.name)
        title = c.string(.title)
        excerpt = c.string(.excerpt)
        excerptTitle = c.string(.excerptTitle)
        headline = c.string(.headline)
        content = c.string(.content)
        if content == nil {
            pinSegments = try? c.decodeIfPresent(
                [RawFeedTarget.PinSegment].self, forKey: .content)
        }
        url = c.string(.url)
        thumbnail = c.string(.thumbnail) ?? c.string(.imageURL)
        avatarURL = c.string(.avatarURL)
        urlToken = c.string(.urlToken)
        author = try? c.decodeIfPresent(Author.self, forKey: .author)
        question = try? c.decodeIfPresent(Question.self, forKey: .question)
        voteupCount = c.flexInt(.voteupCount) ?? 0
        commentCount = c.flexInt(.commentCount) ?? 0
        followerCount = c.flexInt(.followerCount) ?? 0
        answerCount = c.flexInt(.answerCount) ?? 0
        if thumbnail == nil,
           let info = try? c.decodeIfPresent(ThumbnailInfo.self, forKey: .thumbnailInfo) {
            thumbnail = info.thumbnails?.first?.url
        }
        if thumbnail == nil {
            thumbnail = pinSegments?
                .first(where: { $0.videoCover != nil })?.videoCover
                ?? pinSegments?.compactMap(\.anyImageURL).first
                ?? pinSegments?.first(where: { $0.thumbnail != nil })?.thumbnail
                ?? APIClient.firstImageURL(in: content)
                ?? APIClient.firstImageURL(in: excerpt)
        }
    }
}

// MARK: - 通知中心

struct NotificationActor: Decodable, Sendable {
    var name: String?
    var avatarURL: String?
    var urlToken: String?
    var link: String?
    enum CodingKeys: String, CodingKey {
        case name, link
        case avatarURL = "avatar_url"
        case urlToken = "url_token"
    }
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = c.string(.name)
        avatarURL = c.string(.avatarURL)
        urlToken = c.string(.urlToken)
        link = c.string(.link)
    }
}

struct NotificationTarget: Decodable, Sendable {
    var id: String = ""
    var type: String = ""
    var text: String?
    var title: String?
    var content: String?
    var link: String?
    var url: String?
    var questionID: String?
    var questionTitle: String?
    var answerID: String?
    var articleID: String?
    var pinID: String?
    var zvideoID: String?
    enum CodingKeys: String, CodingKey {
        case id, type, text, title, content, link, url, question
        case answerID = "answer_id"
        case articleID = "article_id"
        case pinID = "pin_id"
        case zvideoID = "zvideo_id"
        case questionIDKey = "question_id"
    }
    private struct TargetQuestion: Decodable {
        var id: FlexID?
        var title: String?
    }
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.flexID(.id) ?? ""
        type = c.string(.type) ?? ""
        text = c.string(.text)
        title = c.string(.title)
        content = c.string(.content)
        link = c.string(.link)
        url = c.string(.url)
        if let q = try? c.decodeIfPresent(TargetQuestion.self, forKey: .question) {
            questionID = q.id?.value
            questionTitle = q.title
        }
        if questionID == nil { questionID = c.flexID(.questionIDKey) }
        answerID = c.flexID(.answerID)
        articleID = c.flexID(.articleID)
        pinID = c.flexID(.pinID)
        zvideoID = c.flexID(.zvideoID)
    }
}

struct NotificationContent: Decodable, Sendable {
    var verb: String?
    var text: String?
    var title: String?
    var subText: String?
    var extendText: String?
    var actors: [NotificationActor] = []
    var target: NotificationTarget?
    enum CodingKeys: String, CodingKey {
        case verb, text, title, actors, target, extend
        case subText = "sub_text"
    }
    private struct Extend: Decodable { var text: String? }
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        verb = c.string(.verb)
        text = c.string(.text)
        title = c.string(.title)
        subText = c.string(.subText)
        actors = (try? c.decodeIfPresent(
            [NotificationActor].self, forKey: .actors)) ?? []
        target = try? c.decodeIfPresent(
            NotificationTarget.self, forKey: .target)
        if let e = try? c.decodeIfPresent(Extend.self, forKey: .extend) {
            extendText = e.text
        }
    }
}

struct NotificationItem: Decodable, Sendable, Identifiable {
    var id: String = ""
    var type: String = ""
    var createTime: Int = 0
    var isRead: Bool = true
    var mergeCount: Int = 0
    /// content 可能是对象，也可能是纯字符串。
    var content: NotificationContent?
    var contentText: String?
    var actors: [NotificationActor] = []
    var target: NotificationTarget?

    enum CodingKeys: String, CodingKey {
        case id, type, content, actors, target
        case createTime = "create_time"
        case isRead = "is_read"
        case mergeCount = "merge_count"
    }
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.flexID(.id) ?? ""
        type = c.string(.type) ?? ""
        createTime = c.flexInt(.createTime) ?? 0
        isRead = c.flexBool(.isRead) ?? true
        mergeCount = c.flexInt(.mergeCount) ?? 0
        if let obj = try? c.decodeIfPresent(
            NotificationContent.self, forKey: .content) {
            content = obj
        } else {
            contentText = c.string(.content)
        }
        actors = (try? c.decodeIfPresent(
            [NotificationActor].self, forKey: .actors)) ?? []
        target = try? c.decodeIfPresent(
            NotificationTarget.self, forKey: .target)
    }

    var actor: NotificationActor? {
        content?.actors.first ?? actors.first
    }
    var verb: String { content?.verb ?? "" }
    /// 正文兜底链与参考实现一致。
    var body: String {
        if let contentText, !contentText.isEmpty { return contentText }
        let t = content?.target ?? target
        for candidate in [content?.extendText, content?.text,
                          content?.title, content?.subText,
                          t?.text, t?.title, t?.content] {
            if let candidate, !candidate.isEmpty { return candidate }
        }
        return "新的动态"
    }
    /// 引用目标文本（与正文相同则不重复显示）。
    var quote: String? {
        let t = content?.target ?? target
        guard let text = t?.text, !text.isEmpty, text != body else {
            return nil
        }
        return text
    }
    var effectiveTarget: NotificationTarget? {
        content?.target ?? target
    }
}
