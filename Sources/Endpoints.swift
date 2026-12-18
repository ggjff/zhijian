import Foundation

/// 端点层：include 串与路径抄自 huamurui/zhihu-minus-minus（GPL-3.0）。
/// 公开读接口在登录态被风控时回退游客接口；写操作/私有接口绝不走游客。
/// 设置里的默认收藏夹（收藏时先入此夹，浮窗可改选）。
enum DefaultCollection {
    static let idKey = "defaultCollectionID"
    static let nameKey = "defaultCollectionName"
}


/// 回答内存缓存：预览/预载/正文共用，滑动切换直接命中不再转圈。
/// 线程安全（NSLock），同步 peek 供视图首帧渲染。
final class AnswerCache: @unchecked Sendable {
    static let shared = AnswerCache()
    private let lock = NSLock()
    private var store: [String: Answer] = [:]
    private var order: [String] = []
    private var inFlight: [String: Task<Answer, Error>] = [:]
    private let capacity = 60

    func cached(_ id: String) -> Answer? {
        lock.lock(); defer { lock.unlock() }
        return store[id]
    }

    func put(_ answer: Answer) {
        guard !answer.id.isEmpty else { return }
        lock.lock(); defer { lock.unlock() }
        if store[answer.id] == nil { order.append(answer.id) }
        store[answer.id] = answer
        while order.count > capacity {
            store.removeValue(forKey: order.removeFirst())
        }
    }

    func task(for id: String) -> Task<Answer, Error>? {
        lock.lock(); defer { lock.unlock() }
        return inFlight[id]
    }

    func setTask(_ task: Task<Answer, Error>, for id: String) {
        lock.lock(); defer { lock.unlock() }
        inFlight[id] = task
    }

    func clearTask(for id: String) {
        lock.lock(); defer { lock.unlock() }
        inFlight.removeValue(forKey: id)
    }
}

extension APIClient {

    // MARK: 信息流

    enum FeedTab: String, CaseIterable, Sendable {
        case recommend = "推荐"
        case hot = "热榜"
        case following = "关注"
    }

    struct FeedPage: Sendable {
        var cards: [FeedCard]
        var nextURL: String?
        var isEnd: Bool
    }

    private func feedPage(from data: Data, rankOffset: Int,
                          tab: FeedTab) throws -> FeedPage {
        let resp: ListResponse<RawFeedItem>
        do {
            resp = try JSONDecoder().decode(ListResponse<RawFeedItem>.self, from: data)
        } catch {
            throw APIError.decode(String(describing: error).prefix(120).description)
        }
        var cards: [FeedCard] = []
        for (i, item) in resp.data.enumerated() {
            if let card = Self.normalize(item, rank: rankOffset + i + 1,
                                         tab: tab) {
                cards.append(card)
            }
        }
        let paging = resp.paging
        var nextURL = (paging?.next.isEmpty == false)
            ? paging?.next : nil
        var isEnd = paging?.isEnd ?? true
        // Web 动态接口 paging.next 不前进：按 offset 自行续页，
        // 直到返回空页为止，避免关注页停在最近几条。
        if tab == .following, resp.data.count >= 10 {
            let offset = rankOffset + resp.data.count
            nextURL = ZhihuURL.make(
                ZhihuURL.web, "/api/v3/moments",
                [("limit", "50"), ("offset", String(offset))])
                .absoluteString
            isEnd = false
        }
        if resp.data.isEmpty { isEnd = true }
        return FeedPage(cards: cards, nextURL: nextURL,
                        isEnd: isEnd)
    }

    func feed(tab: FeedTab, nextURL: String? = nil,
              rankOffset: Int = 0) async throws -> FeedPage {
        if let nextURL, let url = URL(string: nextURL), APIClient.isAllowed(url) {
            let headers = Self.appHeaders(for: url)
            let data = try await getData(url, extraHeaders: headers)
            // offset 分页的下一页 offset 从 URL 里读，
            // 否则 rankOffset 恒 0 会反复拉同一页。
            let urlOffset = URLComponents(url: url,
                                          resolvingAgainstBaseURL: false)?
                .queryItems?.first { $0.name == "offset" }?
                .value.flatMap(Int.init)
            return try feedPage(from: data,
                                rankOffset: urlOffset ?? rankOffset,
                                tab: tab)
        }
        switch tab {
        case .recommend:
            if await isLoggedIn {
                do {
                    let url = ZhihuURL.make(ZhihuURL.web,
                        "/api/v3/feed/topstory/recommend", [("limit", "10")])
                    return try feedPage(from: try await getData(url),
                                        rankOffset: 0, tab: .recommend)
                } catch let e as APIError where e.isRiskControl {
                    return try await guestRecommend()
                }
            }
            return try await guestRecommend()
        case .hot:
            let url = ZhihuURL.make(ZhihuURL.web,
                "/api/v3/feed/topstory/hot-lists/total", [("limit", "50")])
            do {
                return try feedPage(from: try await getData(url),
                                    rankOffset: 0, tab: .hot)
            } catch let e as APIError where e.isRiskControl {
                // 热榜是公开读：去掉登录 cookie 再试一次
                return try feedPage(
                    from: try await getData(url, auth: .guest),
                    rankOffset: 0, tab: .hot)
            }
        case .following:
            if await isLoggedIn {
                let url = ZhihuURL.make(ZhihuURL.web, "/api/v3/moments",
                                        [("limit", "50"),
                                         ("offset", "0")])
                return try feedPage(from: try await getData(url),
                                    rankOffset: 0, tab: .following)
            }
            let url = Self.appMomentsURL()
            let data = try await getData(url, extraHeaders: Self.appHeaders(for: url))
            return try feedPage(from: data, rankOffset: 0, tab: .following)
        }
    }

    private func guestRecommend() async throws -> FeedPage {
        let url = Self.appRecommendURL()
        do {
            let data = try await getData(url, extraHeaders: Self.appHeaders(for: url))
            return try feedPage(from: data, rankOffset: 0, tab: .recommend)
        } catch let e as APIError where e.isRiskControl {
            let fallback = ZhihuURL.make(ZhihuURL.web,
                "/api/v3/explore/guest/feeds",
                [("limit", "15"), ("ws_qiangzhisafe", "0")])
            return try feedPage(from: try await getData(fallback),
                                rankOffset: 0, tab: .recommend)
        }
    }

    static func appRecommendURL() -> URL {
        ZhihuURL.make(ZhihuURL.appAPI, "/topstory/recommend", [
            ("action", "down"), ("ad_interval", "-10"), ("after_id", "0"),
            ("end_offset", "0"), ("page_number", "1"), ("start_type", "cold"),
            ("refresh_scene", "0"), ("device", "pad"),
            ("short_container_setting_value", "0"),
            ("include_guide_relation", "false"),
            ("is_feed_first_request", "1"),
        ])
    }

    static func appMomentsURL(offset: Int = 0) -> URL {
        ZhihuURL.make(ZhihuURL.appAPI, "/moments_v3", [
            ("action", "down"), ("ad_index", "7"), ("ad_slot_position", "7"),
            ("feed_type", "timeline"),
            ("moment_start_offset", String(offset)),
            ("offset", String(offset)),
            ("page_num", String(offset / 10 + 1)),
            ("session_id", ""),
        ])
    }

    static func appHeaders(for url: URL) -> [String: String] {
        switch url.path {
        case "/topstory/recommend":
            return ["x-api-version": "3.1.8", "x-page-id": "44",
                    "x-close-recommend": "0", "x-feed-prefetch": "0"]
        case "/moments_v3":
            return ["x-api-version": "3.0.93", "x-page-id": "43",
                    "x-moments-ab-param": "follow_tab=1"]
        default:
            if url.host == "api.zhihu.com" {
                return ["x-api-version": "3.0.93", "x-page-id": "172"]
            }
            return [:]
        }
    }

    /// 正文 HTML 里第一张图（列表缩略图兜底）。
    static func firstImageURL(in html: String?) -> String? {
        guard let html,
              let r = html.range(of: "<img") else { return nil }
        let tail = html[r.lowerBound...]
        for attr in ["src=\"", "data-original=\"", "src='"] {
            if let a = tail.range(of: attr) {
                let rest = tail[a.upperBound...]
                let quote: Character = attr.hasSuffix("'") ? "'" : "\""
                if let end = rest.firstIndex(of: quote) {
                    let u = String(rest[..<end])
                    if u.hasPrefix("http") { return u }
                }
            }
        }
        return nil
    }

    static func normalize(_ item: RawFeedItem, rank: Int,
                          tab: FeedTab) -> FeedCard? {
        guard let t = item.target else { return nil }
        // 纯广告卡没有可渲染的目标类型，始终丢弃；
        // 其余推广/营销与质量过滤走「过滤与推荐」开关。
        if t.type == "ad" || item.type == "ad" { return nil }
        var card = FeedCard(id: "", kind: .unknown)
        card.author = t.author ?? item.actors?.first
        card.actionText = item.actionText
        card.voteCount = max(t.voteupCount, t.likeCount)
        card.commentCount = t.commentCount
        card.thumbnail = t.thumbnail ?? t.imageURL ?? t.imageArea?.url
            ?? firstImageURL(in: t.contentText)
            ?? firstImageURL(in: t.excerpt)
        card.createdTime = t.createdTime != 0 ? t.createdTime : t.created

        switch t.type {
        case "answer":
            card.kind = .answer
            card.id = "answer-\(t.id)"
            card.title = t.question?.title ?? t.excerptTitle ?? ""
            card.questionID = t.question?.id
            card.excerpt = Self.plainText(t.excerpt ?? t.excerptNew ?? "")
        case "article":
            card.kind = .article
            card.id = "article-\(t.id)"
            card.title = t.title ?? ""
            card.excerpt = Self.plainText(t.excerpt ?? t.excerptNew ?? "")
        case "question":
            card.kind = .question
            card.id = "question-\(t.id)"
            card.title = t.title ?? ""
            card.excerpt = Self.plainText(t.excerpt ?? "")
            card.answerCount = t.answerCount
            card.followerCount = t.followerCount
        case "pin":
            card.kind = .pin
            card.id = "pin-\(t.id)"
            let segments = t.pinSegments ?? []
            card.excerpt = Self.plainText(
                t.contentText ?? Self.pinExcerptText(segments))
            card.pinContent = t.contentText ?? Self.pinHTML(segments)
            card.hasVideo = segments.contains(where: \.isVideo)
        card.videoStreams = segments.flatMap(\.streams)
        card.videoID = segments.compactMap(\.videoID).first
            card.videoStreams = segments.flatMap(\.streams)
            card.videoID = segments.compactMap(\.videoID).first
            if card.thumbnail == nil {
                card.thumbnail = segments
                    .first(where: { $0.videoCover != nil })?.videoCover
                    ?? segments.first(where: {
                        $0.type == "image"
                    }).flatMap {
                        $0.url ?? $0.thumbnail ?? $0.anyImageURL
                    }
                    ?? segments.compactMap(\.anyImageURL).first
                    ?? firstImageURL(in: card.pinContent)
            }
        case "zvideo", "video":
            card.kind = .video
            card.id = "video-\(t.id)"
            card.title = t.title ?? t.excerptTitle ?? ""
            card.excerpt = Self.plainText(t.excerpt ?? "")
        case "people", "member":
            card.kind = .people
            card.id = "people-\(t.id)"
            card.title = t.name ?? t.author?.name ?? ""
            card.excerpt = Self.plainText(
                t.headline ?? t.excerpt ?? "")
            if card.author == nil, let name = t.name {
                card.author = Author(
                    id: t.id, name: name, avatarURL: t.avatarURL,
                    headline: t.headline, urlToken: t.urlToken,
                    isFollowing: false)
            }
            card.thumbnail = card.thumbnail ?? t.avatarURL
            card.linkURL = t.urlToken.map {
                "https://www.zhihu.com/people/\($0)"
            } ?? t.url
        case "topic":
            card.kind = .topic
            card.id = "topic-\(t.id)"
            card.title = t.name ?? t.title ?? ""
            card.excerpt = Self.plainText(t.excerpt ?? "")
            card.linkURL = t.url
                ?? "https://www.zhihu.com/topic/\(t.id)"
        default:
            // 热榜条目：target 带 title_area/link
            if let title = t.titleArea?.text {
                card.kind = .question
                card.title = title
                card.excerpt = t.excerptArea?.text ?? ""
                card.hotValue = t.metricsArea?.text
                card.rank = rank
                if let link = t.link?.url,
                   let qid = Self.questionID(from: link) {
                    card.id = "hot-\(qid)"
                    card.questionID = qid
                } else {
                    card.id = "hot-\(rank)-\(title)"
                }
                return card
            }
            // 未知类型（专栏/课程/直播/圆桌等）不整条丢弃：
            // 有标题或摘要就降级成可点卡片，点开走站内路由/外链。
            let fallbackTitle = t.title ?? t.excerptTitle ?? t.name ?? ""
            let fallbackExcerpt = Self.plainText(
                t.excerpt ?? t.excerptNew ?? t.headline ?? "")
            guard !t.id.isEmpty,
                  !fallbackTitle.isEmpty || !fallbackExcerpt.isEmpty
            else { return nil }
            card.kind = .unknown
            card.id = "\(t.type)-\(t.id)"
            card.title = fallbackTitle
            card.excerpt = fallbackExcerpt
            card.linkURL = t.url ?? t.link?.url
            card.answerCount = t.answerCount
            card.followerCount = t.followerCount
        }
        if card.id.hasSuffix("-") || card.id.isEmpty { return nil }
        if FeedFilter.shouldFilter(Self.filterSignals(item, target: t,
                                                       card: card),
                                   tab: tab,
                                   rules: FeedFilterRules.current) {
            return nil
        }
        return card
    }

    /// 从原始条目提取过滤信号（字段依据见 FeedFilter.swift 注释）。
    static func filterSignals(_ item: RawFeedItem, target t: RawFeedTarget,
                              card: FeedCard) -> FeedFilterSignals {
        var s = FeedFilterSignals()
        s.kind = card.kind
        s.voteCount = card.voteCount
        s.answerCount = t.rawAnswerCount
        s.followerCount = t.rawFollowerCount
        s.isPaid = t.paidInfo != nil
            || t.answerType?.uppercased() == "PAID"
        s.isAdPromotion = item.promotionExtraIsCard
        s.isLabeled = t.isLabeled
        let author = t.author ?? item.actors?.first
        s.isOrgAuthor = author?.isOrg ?? false
        s.isAdvertiser = author?.isAdvertiser ?? false
        s.isFollowingAuthor = author?.isFollowing ?? false
        s.upvotedByFollowee = t.upvotedByFollowee
        s.htmlTexts = [t.contentText, t.excerpt, t.excerptNew]
            .compactMap { $0 }
        s.urls = [t.url].compactMap { $0 }
        for seg in t.pinSegments ?? [] {
            if let c = seg.content { s.htmlTexts.append(c) }
            if let u = seg.url { s.urls.append(u) }
        }
        return s
    }

    /// pin 摘要文本：只取文本段，视频/图片段的 id、URL 不进正文。
    static func pinExcerptText(
        _ segments: [RawFeedTarget.PinSegment]) -> String {
        segments.compactMap { s -> String? in
            if s.isVideo || s.type == "image" { return nil }
            if let text = s.ownText ?? s.title ?? s.name,
               !text.isEmpty { return text }
            // content 若是 URL/纯数字 id 不进摘要
            guard let content = s.content, !content.isEmpty,
                  !content.hasPrefix("http"),
                  !content.allSatisfy(\.isNumber) else { return nil }
            return content
        }.joined(separator: "\n")
    }

    static func pinHTML(_ segments: [RawFeedTarget.PinSegment]) -> String {
        var html = ""
        for s in segments {
            if s.isVideo {
                // 想法视频自带 playlist 直链：标记成直链播放，
                // 点击直接播，不进 zvideo 详情接口（segment id
                // 不是 zvideo id，路由过去会「资源不存在」）。
                // 只有真 zvideo id 才走 /zvideo/{id} 详情。
                let label0 = s.ownText.flatMap {
                    $0.isEmpty ? nil : $0
                } ?? s.title
                let href: String?
                if !s.streams.isEmpty {
                    href = ZhihuLink.directVideoURL(
                        streams: s.streams, cover: s.videoCover,
                        title: label0)?.absoluteString
                } else if let vid = s.videoID {
                    href = "https://www.zhihu.com/zvideo/\(vid)"
                } else {
                    href = s.url ?? s.nestedVideoURL
                }
                if let href {
                    if let cover = s.videoCover {
                        html += "<p><a href=\"\(href)\">"
                            + "<img src=\"\(cover)\"></a></p>"
                    }
                    let label = s.ownText.flatMap {
                        $0.isEmpty ? nil : $0
                    } ?? "播放视频"
                    html += "<p><a href=\"\(href)\">▶ \(label)</a></p>"
                }
                continue
            }
            switch s.type {
            case "image":
                if let u = s.url ?? s.thumbnail ?? s.anyImageURL {
                    html += "<p><img src=\"\(u)\"></p>"
                }
            default:
                // link/topic/vote/引用卡/未知类型：有链接渲染链接，
                // 有封面渲染图，有文本渲染文本，整段不丢。
                let label = [s.ownText, s.title, s.name]
                    .compactMap { $0 }
                    .first(where: { !$0.isEmpty })
                if let u = s.url, !u.isEmpty {
                    if let thumb = s.thumbnail ?? s.cover {
                        html += "<p><a href=\"\(u)\">"
                            + "<img src=\"\(thumb)\"></a></p>"
                    }
                    html += "<p><a href=\"\(u)\">\(label ?? u)</a></p>"
                } else if let thumb = s.thumbnail ?? s.cover {
                    html += "<p><img src=\"\(thumb)\"></p>"
                    if let label {
                        html += "<p>\(label)</p>"
                    }
                } else if let text = label ?? s.content,
                          !text.isEmpty,
                          !text.allSatisfy(\.isNumber) {
                    html += "<p>\(text)</p>"
                }
            }
        }
        return html
    }

    static func questionID(from urlString: String) -> String? {
        guard let comps = URLComponents(string: urlString) else { return nil }
        let parts = comps.path.split(separator: "/").map(String.init)
        if let i = parts.firstIndex(of: "question"), i + 1 < parts.count {
            return parts[i + 1]
        }
        return nil
    }

    static func plainText(_ html: String) -> String {
        var s = html
        s = s.replacingOccurrences(of: "<br\\s*/?>", with: "\n",
                                   options: .regularExpression)
        s = s.replacingOccurrences(of: "<[^>]+>", with: "",
                                   options: .regularExpression)
        s = s.replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: 问题 / 回答 / 文章

    static let questionInclude =
        "detail,excerpt,answer_count,comment_count,follower_count,visit_count,topics,relationship.is_following,relationship.is_author,relationship.is_anonymous,relationship.voting,relationship.is_thanked,relationship.is_nothelp,relationship.my_answer"

    func question(id: String) async throws -> Question {
        if await isLoggedIn {
            do {
                return try await get(ZhihuURL.v4("/questions/\(id)",
                    [("include", Self.questionInclude)]))
            } catch let e as APIError where e.isRiskControl {
                return try await guestQuestion(id: id)
            }
        }
        return try await guestQuestion(id: id)
    }

    private func guestQuestion(id: String) async throws -> Question {
        let url = ZhihuURL.make(ZhihuURL.appAPI, "/questions/\(id)",
            [("include", "read_count,query_info,voteup_count,voting,can_vote")])
        return try await get(url, extraHeaders: Self.appHeaders(for: url))
    }

    static let questionAnswersInclude =
        "data[*].content,excerpt,endorsements,answer_type,paid_info,content_need_truncated,voteup_count,comment_count,favlists_count,author.name,author.avatar_url,author.headline,author.is_following,relationship.voting,relationship.is_author,relationship.is_favorited,created_time,updated_time,ip_info,segment_infos,link_card_info"

    func questionAnswers(
        id: String, offset: Int, sortBy: String
    ) async throws -> ListResponse<Answer> {
        if await isLoggedIn {
            do {
                return try await get(ZhihuURL.v4("/questions/\(id)/answers", [
                    ("include", Self.questionAnswersInclude),
                    ("limit", "20"), ("offset", String(offset)),
                    ("sort_by", sortBy),
                ]))
            } catch let e as APIError where e.isRiskControl {
                return try await guestQuestionAnswers(id: id, offset: offset,
                                                      sortBy: sortBy)
            }
        }
        return try await guestQuestionAnswers(id: id, offset: offset, sortBy: sortBy)
    }

    private func guestQuestionAnswers(
        id: String, offset: Int, sortBy: String
    ) async throws -> ListResponse<Answer> {
        let url = ZhihuURL.make(ZhihuURL.appAPI, "/questions/\(id)/feeds", [
            ("include", "big_card_summary,media_detail,reaction_instruction,is_author,is_thanked,voting,is_favorited,favlists_count,reaction,label_info,content_text_length,reactions"),
            ("order", sortBy == "created" ? "updated" : "default"),
            ("show_detail", "1"), ("limit", "10"),
            ("offset", String(offset)),
        ])
        let data = try await getData(url, extraHeaders: [
            "x-api-version": "3.0.89", "x-page-id": "172",
        ])
        return try Self.normalizeAppQuestionFeeds(data)
    }

    /// 游客问题 feeds 的条目结构与 web 不同：data[].target 是回答，
    /// 顶层可能带 question。宽容归一化。
    static func normalizeAppQuestionFeeds(_ data: Data) throws -> ListResponse<Answer> {
        struct Item: Decodable {
            var target: Answer?
            var question: Question?
        }
        struct Resp: Decodable {
            var data: [Item]?
            var paging: Paging?
            var question: Question?
        }
        let resp: Resp
        do {
            resp = try JSONDecoder().decode(Resp.self, from: data)
        } catch {
            throw APIError.decode(String(describing: error).prefix(120).description)
        }
        var out = ListResponse<Answer>()
        out.paging = resp.paging
        out.data = (resp.data ?? []).compactMap { item in
            guard var a = item.target else { return nil }
            if a.question == nil { a.question = item.question ?? resp.question }
            return a
        }
        return out
    }

    static let answerInclude =
        "content,editable_content,paid_info,can_comment,excerpt,thumbnail,thanks_count,voteup_count,comment_count,visited_count,reaction,ip_info,question.topics,author.is_following,reaction.relation.voting,segment_infos,endorsements,favlists_count,relationship.is_favorited,is_favorited,virtuals.is_favorited"

    func answer(id: String) async throws -> Answer {
        if let hit = AnswerCache.shared.cached(id) { return hit }
        if let task = AnswerCache.shared.task(for: id) {
            return try await task.value
        }
        let task = Task { try await self.fetchAnswer(id: id) }
        AnswerCache.shared.setTask(task, for: id)
        defer { AnswerCache.shared.clearTask(for: id) }
        let answer = try await task.value
        AnswerCache.shared.put(answer)
        return answer
    }

    private func fetchAnswer(id: String) async throws -> Answer {
        do {
            return try await get(ZhihuURL.v4("/answers/\(id)",
                [("include", Self.answerInclude)]))
        } catch let e as APIError where e.isRiskControl {
            // 公开读回退：不带 cookie 再试
            return try await get(ZhihuURL.v4("/answers/\(id)",
                [("include", Self.answerInclude)]), auth: .guest)
        }
    }

    func article(id: String) async throws -> Article {
        let include =
            "author.is_following,endorsements,favlists_count,relationship.is_favorited,is_favorited,virtuals.is_favorited,reaction"
        do {
            return try await get(ZhihuURL.v4("/articles/\(id)",
                [("include", include)]))
        } catch let e as APIError where e.isRiskControl {
            return try await get(ZhihuURL.v4("/articles/\(id)",
                [("include", include)]), auth: .guest)
        }
    }

    func zvideo(id: String) async throws -> ZVideo {
        do {
            return try await get(ZhihuURL.v4("/zvideos/\(id)"))
        } catch let e as APIError where e.isRiskControl {
            return try await get(ZhihuURL.v4("/zvideos/\(id)"),
                                 auth: .guest)
        }
    }

    /// 想法详情（通知/历史/站内链接进来时无正文，靠此拉取）。
    /// 返回形状按 RawFeedTarget 容错解析（content segment 数组）。
    func pin(id: String) async throws -> RawFeedTarget {
        do {
            return try await get(ZhihuURL.v4("/pins/\(id)", [
                ("include", "content,thumbnail,comment_count,like_count,voteup_count,created_time,author,reaction"),
            ]))
        } catch let e as APIError where e.isRiskControl {
            return try await get(ZhihuURL.v4("/pins/\(id)", [
                ("include", "content,thumbnail,comment_count,like_count,voteup_count,created_time,author,reaction"),
            ]), auth: .guest)
        }
    }

    /// 想法网页兜底取图：接口段里只有图片 id 时，
    /// 从 www.zhihu.com/pin/{id} 页面 HTML 抠 zhimg 图片。
    func pinWebImages(id: String) async -> [String] {
        guard let url = URL(
            string: "https://www.zhihu.com/pin/\(id)"),
            let data = try? await getData(url),
            let html = String(data: data, encoding: .utf8)
        else { return [] }
        var seen = Set<String>()
        var out: [String] = []
        let pattern = #"https?:\\?/\\?/[a-z0-9.-]*zhimg\.com/[^"'\\\s<>]+"#
        guard let regex = try? NSRegularExpression(
            pattern: pattern) else { return [] }
        let ns = html as NSString
        for m in regex.matches(
            in: html, range: NSRange(location: 0, length: ns.length)) {
            var u = ns.substring(with: m.range)
                .replacingOccurrences(of: "\\/", with: "/")
                .replacingOccurrences(of: "&amp;", with: "&")
            if u.hasPrefix("http://") {
                u = "https://" + u.dropFirst(7)
            }
            let low = u.lowercased()
            if low.contains("avatar") || low.contains("/v2-")
                == false && !low.contains(".jpg")
                && !low.contains(".png")
                && !low.contains(".webp") { continue }
            if seen.insert(u).inserted { out.append(u) }
        }
        return out
    }

    /// 用户的想法列表（个人页「想法」tab）。
    func memberPins(
        key: String, offset: Int
    ) async throws -> ListResponse<RawFeedTarget> {
        let encoded = key.addingPercentEncoding(
            withAllowedCharacters: .urlPathAllowed) ?? key
        let url = ZhihuURL.v4("/members/\(encoded)/pins", [
            ("include", "data[*].content,thumbnail,comment_count,like_count,voteup_count,created_time,author"),
            ("limit", "20"), ("offset", String(offset)),
        ])
        do {
            return try await get(url)
        } catch let e as APIError where e.isRiskControl {
            return try await get(url, auth: .guest)
        }
    }

    /// RawFeedTarget pin -> 卡片（个人页想法列表用）。
    static func pinCard(from t: RawFeedTarget) -> FeedCard? {
        guard !t.id.isEmpty else { return nil }
        var card = FeedCard(id: "pin-\(t.id)", kind: .pin)
        card.author = t.author
        card.voteCount = max(t.voteupCount, t.likeCount)
        card.commentCount = t.commentCount
        card.thumbnail = t.thumbnail ?? t.imageURL
        card.createdTime = t.createdTime != 0 ? t.createdTime : t.created
        let segments = t.pinSegments ?? []
        card.excerpt = plainText(
            t.contentText ?? pinExcerptText(segments))
        card.pinContent = t.contentText ?? pinHTML(segments)
        card.hasVideo = segments.contains(where: \.isVideo)
        if card.thumbnail == nil {
            card.thumbnail = segments
                .first(where: { $0.videoCover != nil })?.videoCover
                ?? segments.first(where: {
                    $0.type == "image"
                }).flatMap {
                    $0.url ?? $0.thumbnail ?? $0.anyImageURL
                }
                ?? segments.compactMap(\.anyImageURL).first
                ?? segments.first(where: { $0.thumbnail != nil })?.thumbnail
                ?? firstImageURL(in: card.pinContent)
        }
        return card
    }

    // MARK: 评论

    enum CommentResource: String, Sendable {
        case answers, articles, questions, pins, zvideos
    }

    struct CommentPage: Sendable {
        var comments: [Comment]
        var nextOffset: String?
        var isEnd: Bool
        var total: Int
    }

    func rootComments(
        resource: CommentResource, id: String, offset: String = ""
    ) async throws -> CommentPage {
        let url = ZhihuURL.v4("/comment_v5/\(resource.rawValue)/\(id)/root_comment", [
            ("order_by", "score"), ("limit", "20"), ("offset", offset),
        ])
        do {
            return try await commentPage(url: url)
        } catch let e as APIError where e.isRiskControl {
            return try await commentPage(url: url, auth: .guest)
        }
    }

    func childComments(
        commentID: String, offset: String = ""
    ) async throws -> CommentPage {
        let url = ZhihuURL.v4("/comment_v5/comment/\(commentID)/child_comment", [
            ("order_by", "ts"), ("limit", "20"), ("offset", offset),
        ])
        do {
            return try await commentPage(url: url)
        } catch let e as APIError where e.isRiskControl {
            return try await commentPage(url: url, auth: .guest)
        }
    }

    private func commentPage(url: URL, auth: AuthMode = .accountIfAvailable) async throws -> CommentPage {
        let resp: ListResponse<Comment> = try await get(url, auth: auth)
        var nextOffset: String?
        if let next = resp.paging?.next, !next.isEmpty,
           let comps = URLComponents(string: next),
           let v = comps.queryItems?.first(where: { $0.name == "offset" })?.value,
           !v.isEmpty {
            nextOffset = v
        }
        return CommentPage(
            comments: resp.data,
            nextOffset: nextOffset,
            isEnd: resp.paging?.isEnd ?? (nextOffset == nil),
            total: resp.paging?.totals ?? 0)
    }

    func likeComment(id: String, like: Bool) async throws {
        try await mutate(ZhihuURL.v4("/comments/\(id)/like"),
                         method: like ? "POST" : "DELETE")
    }

    // MARK: 搜索

    func search(query: String, offset: Int) async throws -> ListResponse<SearchItem> {
        let url = ZhihuURL.v4("/search_v3", [
            ("t", "general"), ("q", query), ("correction", "1"),
            ("offset", String(offset)), ("limit", "20"),
            ("filter_fields", ""), ("lc_idx", "0"),
            ("show_all_topics", "0"), ("search_source", "Normal"),
        ])
        do {
            return try await get(url)
        } catch let e as APIError where e.isRiskControl {
            return try await get(url, auth: .guest)
        }
    }

    // MARK: 用户 / 我的

    static let memberInclude =
        "url_token,answer_count,articles_count,question_count,pins_count,follower_count,following_count,headline,cover_url,description,voteup_count,thanked_count,favorited_count,is_following,mutual_followees_count"

    func member(key: String) async throws -> Member {
        let encoded = key.addingPercentEncoding(
            withAllowedCharacters: .urlPathAllowed) ?? key
        do {
            return try await get(ZhihuURL.v4("/members/\(encoded)",
                [("include", Self.memberInclude)]))
        } catch let e as APIError where e.isRiskControl {
            return try await get(ZhihuURL.v4("/members/\(encoded)",
                [("include", Self.memberInclude)]), auth: .guest)
        }
    }

    func memberAnswers(key: String, offset: Int) async throws -> ListResponse<Answer> {
        let encoded = key.addingPercentEncoding(
            withAllowedCharacters: .urlPathAllowed) ?? key
        let include =
            "data[*].is_normal,admin_closed_comment,reward_info,is_collapsed,annotation_action,annotation_detail,collapse_reason,collapsed_by,suggest_edit,comment_count,can_comment,content,editable_content,attachment,voteup_count,favlists_count,reshipment_settings,comment_permission,created_time,updated_time,review_info,excerpt,endorsements,paid_info,reaction_instruction,is_labeled,label_info,relationship.is_authorized,voting,is_author,is_thanked,is_nothelp,is_favorited,reaction,vessay_info;data[*].author.badge[?(type=best_answerer)].topics;data[*].author.kvip_info;data[*].author.vip_info;data[*].question.has_publishing_draft,relationship"
        return try await get(ZhihuURL.v4("/members/\(encoded)/answers", [
            ("include", include), ("limit", "20"),
            ("offset", String(offset)), ("sort_by", "created"),
        ]))
    }

    func memberArticles(key: String, offset: Int) async throws -> ListResponse<Article> {
        let encoded = key.addingPercentEncoding(
            withAllowedCharacters: .urlPathAllowed) ?? key
        return try await get(ZhihuURL.v4("/members/\(encoded)/articles", [
            ("include", "data[*].favlists_count,reaction,relationship.is_favorited"),
            ("limit", "20"), ("offset", String(offset)),
            ("sort_by", "created"),
        ]))
    }


    /// 关注列表（followees）/ 粉丝列表（followers），公开读，风控回退游客。
    func memberRelations(
        key: String, followers: Bool, offset: Int
    ) async throws -> ListResponse<Member> {
        let encoded = key.addingPercentEncoding(
            withAllowedCharacters: .urlPathAllowed) ?? key
        let include =
            "data[*].answer_count,articles_count,gender,follower_count,is_followed,is_following,badge[?(type=best_answerer)].topics"
        let url = ZhihuURL.v4(
            "/members/\(encoded)/\(followers ? "followers" : "followees")", [
                ("include", include), ("limit", "20"),
                ("offset", String(offset)),
            ])
        do {
            return try await get(url)
        } catch let e as APIError where e.isRiskControl {
            return try await get(url, auth: .guest)
        }
    }

    func me() async throws -> Member {
        let include =
            "id,ad_type,email,account_status,is_bind_phone,available_message_types,default_notifications_count,follow_notifications_count,vote_thank_notifications_count,messages_count,is_org,avatar_url,name,url_token,headline,cover_url,draft_count,following_question_count,is_realname,is_force_renamed,renamed_fullname,is_destroy_waiting"
        return try await get(ZhihuURL.v4("/me", [("include", include)]), auth: .accountRequired)
    }

    // MARK: 收藏夹（私有接口，只走登录态）

    static let collectionInclude =
        "data[*].updated_time,answer_count,follower_count,creator,description,is_following,comment_count,created_time;data[*].creator.kvip_info;data[*].creator.vip_info"

    func myCollections(
        userKey: String, offset: Int
    ) async throws -> ListResponse<CollectionFolder> {
        let encoded = userKey.addingPercentEncoding(
            withAllowedCharacters: .urlPathAllowed) ?? userKey
        return try await get(ZhihuURL.v4(
            "/people/\(encoded)/collections", [
                ("limit", "20"), ("offset", String(offset)),
                ("include", Self.collectionInclude),
            ]), auth: .accountRequired)
    }

    func collectionItems(
        id: String, offset: Int
    ) async throws -> ListResponse<CollectionItem> {
        try await get(ZhihuURL.v4("/collections/\(id)/items", [
            ("limit", "20"), ("offset", String(offset)),
        ]), auth: .accountRequired)
    }

    // MARK: 写操作（不重试、不走游客）

    /// 不感兴趣（减少相似推荐）。接口形状抄参考实现，未真机验证。
    func markUninterested(id: String, isArticle: Bool) async throws {
        try await mutateForm(
            ZhihuURL.v4("/zrec-feedback/uninterested"),
            form: [("scene_code", "RECOMMEND"),
                   ("content_type", isArticle ? "2" : "1"),
                   ("content_token", id),
                   ("uninterested_type", "less_similar"),
                   ("feed_deliver_type", "Normal"),
                   ("desktop", "true")])
    }

    func voteAnswer(id: String, up: Bool) async throws {
        try await mutate(ZhihuURL.v4("/answers/\(id)/voters"),
                         jsonBody: ["type": up ? "up" : "neutral"])
    }

    func voteArticle(id: String, up: Bool) async throws {
        try await mutate(ZhihuURL.v4("/articles/\(id)/voters"),
                         jsonBody: ["type": up ? "up" : "neutral"])
    }

    func collectAnswer(id: String) async throws {
        try await mutate(ZhihuURL.v4("/collections/contents/answer/\(id)"))
    }

    func collectArticle(id: String) async throws {
        try await mutate(ZhihuURL.v4("/collections/contents/article/\(id)"))
    }


    // MARK: 收藏夹管理（写操作，不重试、不走游客）

    func createCollection(
        title: String, description: String, isPublic: Bool
    ) async throws {
        try await mutate(ZhihuURL.v4("/collections"), jsonObject: [
            "title": title,
            "description": description,
            "is_public": isPublic,
        ])
    }

    func updateCollection(
        id: String, title: String, description: String, isPublic: Bool
    ) async throws {
        try await mutate(ZhihuURL.v4("/collections/\(id)"),
                         method: "PUT", jsonObject: [
                            "title": title,
                            "description": description,
                            "is_public": isPublic,
                         ])
    }

    func deleteCollection(id: String) async throws {
        try await mutate(ZhihuURL.v4("/collections/\(id)"),
                         method: "DELETE")
    }

    /// 收藏到指定收藏夹（contentType: answer/article）。
    /// POST /collections/{id}/contents?content_id=&content_type=
    func addToCollection(
        collectionID: String, contentID: String, contentType: String
    ) async throws {
        try await mutate(ZhihuURL.v4(
            "/collections/\(collectionID)/contents", [
                ("content_id", contentID),
                ("content_type", contentType),
            ]))
    }

    /// 收藏到默认收藏夹，返回实际入的夹（供浮窗显示夹名）。
    /// 已设默认夹：直接加入；加入失败（夹已删等）或未设：
    /// 拉收藏状态列表，入默认夹（is_default）或第一个，并记为默认。
    /// 状态列表为空时回退快速收藏，夹名显示「默认收藏夹」。
    func collectToDefault(
        contentType: String, contentID: String
    ) async throws -> CollectionFolder {
        let defaults = UserDefaults.standard
        let savedID = defaults.string(forKey: DefaultCollection.idKey) ?? ""
        if !savedID.isEmpty {
            do {
                try await addToCollection(
                    collectionID: savedID, contentID: contentID,
                    contentType: contentType)
                var folder = CollectionFolder()
                folder.id = savedID
                folder.title = defaults.string(
                    forKey: DefaultCollection.nameKey) ?? ""
                if folder.title.isEmpty { folder.title = "默认收藏夹" }
                return folder
            } catch {
                // 默认夹可能已被删除，清掉后走下面的兜底
                defaults.removeObject(forKey: DefaultCollection.idKey)
                defaults.removeObject(forKey: DefaultCollection.nameKey)
            }
        }
        let folders = try await collectionStatus(
            contentType: contentType, contentID: contentID)
            .filter { !$0.id.isEmpty }
        guard let target = folders.first(where: { $0.isDefault })
            ?? folders.first else {
            if contentType == "article" {
                try await collectArticle(id: contentID)
            } else {
                try await collectAnswer(id: contentID)
            }
            var folder = CollectionFolder()
            folder.title = "默认收藏夹"
            return folder
        }
        if !target.isFavorited {
            try await addToCollection(
                collectionID: target.id, contentID: contentID,
                contentType: contentType)
        }
        defaults.set(target.id, forKey: DefaultCollection.idKey)
        defaults.set(target.title, forKey: DefaultCollection.nameKey)
        return target
    }

    /// 从收藏夹移出一条内容（contentType: answer/article/pin/question）。
    func removeFromCollection(
        collectionID: String, contentID: String, contentType: String
    ) async throws {
        try await mutate(ZhihuURL.v4(
            "/collections/\(collectionID)/contents/\(contentID)",
            [("content_type", contentType)]), method: "DELETE")
    }

    /// 内容被收藏的状态：各收藏夹及是否已收藏（分页拉全）。
    func collectionStatus(
        contentType: String, contentID: String
    ) async throws -> [CollectionFolder] {
        var all: [CollectionFolder] = []
        var seen = Set<String>()
        var offset = 0
        while true {
            let page: ListResponse<CollectionFolder> = try await get(
                ZhihuURL.v4(
                    "/collections/contents/\(contentType)/\(contentID)", [
                        ("limit", "20"), ("offset", String(offset)),
                    ]), auth: .accountRequired)
            for folder in page.data where !seen.contains(folder.id) {
                seen.insert(folder.id)
                all.append(folder)
            }
            if page.paging?.isEnd ?? true { break }
            offset += page.data.count
            if page.data.isEmpty { break }
        }
        return all
    }

    /// 取消收藏：从所有已收藏的收藏夹里移出。
    func uncollect(contentType: String, contentID: String) async throws {
        let folders = try await collectionStatus(
            contentType: contentType, contentID: contentID)
        for folder in folders where folder.isFavorited {
            try await removeFromCollection(
                collectionID: folder.id, contentID: contentID,
                contentType: contentType)
        }
    }

    func followMember(key: String, follow: Bool) async throws {
        let encoded = key.addingPercentEncoding(
            withAllowedCharacters: .urlPathAllowed) ?? key
        try await mutate(ZhihuURL.v4("/members/\(encoded)/followers"),
                         method: follow ? "POST" : "DELETE")
    }

    func followQuestion(id: String, follow: Bool) async throws {
        try await mutate(ZhihuURL.v4("/questions/\(id)/followers"),
                         method: follow ? "POST" : "DELETE")
    }

    // MARK: 通知中心（私有接口，只走登录态）

    enum NotificationEntry: String, CaseIterable, Sendable {
        case all, like, comment, follow
        var label: String {
            switch self {
            case .all: return "全部"
            case .like: return "赞同"
            case .comment: return "评论"
            case .follow: return "关注"
            }
        }
    }

    func notifications(
        entry: NotificationEntry, nextURL: String? = nil
    ) async throws -> ListResponse<NotificationItem> {
        if let nextURL, let url = URL(string: nextURL),
           APIClient.isAllowed(url) {
            return try await get(url, auth: .accountRequired)
        }
        return try await get(ZhihuURL.v4("/notifications/v2/recent", [
            ("limit", "20"), ("entry_name", entry.rawValue),
        ]), auth: .accountRequired)
    }

    /// 全部已读（写操作，不重试）。
    func markAllNotificationsRead() async throws {
        try await mutate(
            ZhihuURL.v4("/notifications/v2/timeline/actions/readall"),
            jsonObject: [:])
    }
}
