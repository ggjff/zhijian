import Foundation

/// 「过滤与推荐」本地过滤管线，规则与信号移植自
/// huamurui/zhihu-minus-minus 的 utils/feedFilter.ts +
/// utils/contentFilterSignals.ts + utils/recommendFeed.ts（GPL-3.0）。
/// 推广/营销与质量过滤只作用于推荐流；关注流是用户自己关注的
/// 动态、热榜是榜单，都不过滤（关注流套过滤会把更早的动态
/// 大批滤掉，只剩两条）。
enum FeedFilterKeys {
    static let blockPaid = "filterBlockPaid"
    static let blockAdPlatform = "filterBlockAdPlatform"
    static let blockZhihuSchool = "filterBlockZhihuSchool"
    static let blockWeChat = "filterBlockWeChat"
    static let blockLabeled = "filterBlockLabeled"
    static let blockOrgAuthor = "filterBlockOrgAuthor"
    static let blockAdvertiser = "filterBlockAdvertiser"
    static let enableQuality = "filterEnableQuality"
    /// loose 宽松 / standard 标准 / strict 严格
    static let qualityLevel = "filterQualityLevel"
    static let longPressUninterested = "filterLongPressUninterested"
}

struct FeedFilterRules: Sendable {
    var blockPaid = true
    var blockAdPlatform = true
    var blockZhihuSchool = true
    var blockWeChat = true
    var blockLabeled = true
    var blockOrgAuthor = true
    var blockAdvertiser = true
    var enableQuality = true
    var qualityLevel = "standard"

    /// 从 UserDefaults 读当前开关；未设置过默认全开（与设置页默认一致）。
    static var current: FeedFilterRules {
        let d = UserDefaults.standard
        func on(_ key: String) -> Bool {
            d.object(forKey: key) == nil ? true : d.bool(forKey: key)
        }
        var r = FeedFilterRules()
        r.blockPaid = on(FeedFilterKeys.blockPaid)
        r.blockAdPlatform = on(FeedFilterKeys.blockAdPlatform)
        r.blockZhihuSchool = on(FeedFilterKeys.blockZhihuSchool)
        r.blockWeChat = on(FeedFilterKeys.blockWeChat)
        r.blockLabeled = on(FeedFilterKeys.blockLabeled)
        r.blockOrgAuthor = on(FeedFilterKeys.blockOrgAuthor)
        r.blockAdvertiser = on(FeedFilterKeys.blockAdvertiser)
        r.enableQuality = on(FeedFilterKeys.enableQuality)
        r.qualityLevel = d.string(forKey: FeedFilterKeys.qualityLevel)
            ?? "standard"
        return r
    }
}

/// 一条信息流内容的过滤信号，拿不到的信号视为没有。
struct FeedFilterSignals: Sendable {
    var kind: FeedKind = .unknown
    var voteCount: Int = 0
    /// 问题类型质量判定用，接口没返回时为 nil（缺失即保留，避免误杀）。
    var answerCount: Int?
    var followerCount: Int?
    /// answer_type == PAID 或 paid_info 非空
    var isPaid = false
    /// feed 外层 promotion_extra.is_card == true
    var isAdPromotion = false
    /// target.is_labeled 推广/利益声明标记
    var isLabeled = false
    /// author.is_org 机构号
    var isOrgAuthor = false
    /// author.is_advertiser 广告主
    var isAdvertiser = false
    /// author.is_following（推荐流豁免依据）
    var isFollowingAuthor = false
    /// relationship.upvoted_followee_ids 非空（推荐流豁免依据）
    var upvotedByFollowee = false
    /// 正文/摘要 HTML，查营销链接域名
    var htmlTexts: [String] = []
    /// 内容自身链接与 pin segment 链接
    var urls: [String] = []
}

enum FeedFilter {
    /// 三档质量阈值（参考项目 feedFilter.ts，「标准」为 Zhihu++ 实测值）。
    private struct Thresholds {
        var answerVote: Int
        var articleVote: Int
        var pinVote: Int
        var questionAnswer: Int
        var questionFollower: Int
    }

    private static func thresholds(level: String) -> Thresholds {
        switch level {
        case "loose":
            return Thresholds(answerVote: 5, articleVote: 10, pinVote: 10,
                              questionAnswer: 3, questionFollower: 20)
        case "strict":
            return Thresholds(answerVote: 50, articleVote: 50, pinVote: 50,
                              questionAnswer: 10, questionFollower: 100)
        default:
            return Thresholds(answerVote: 10, articleVote: 20, pinVote: 20,
                              questionAnswer: 5, questionFollower: 50)
        }
    }

    static func shouldFilter(_ s: FeedFilterSignals,
                             tab: APIClient.FeedTab,
                             rules: FeedFilterRules) -> Bool {
        // 只过滤推荐流：关注流/热榜不过滤
        if tab != .recommend { return false }
        // 豁免最先（参考项目默认开）：推荐流里关注作者 / 关注者赞过的内容
        // 永不过滤。
        if s.isFollowingAuthor || s.upvotedByFollowee {
            return false
        }

        if rules.blockPaid, s.isPaid { return true }
        let marketing = marketingSignals(s, rules: rules)
        if rules.blockAdPlatform, s.isAdPromotion || marketing.adPlatform {
            return true
        }
        if rules.blockZhihuSchool, marketing.school { return true }
        if rules.blockWeChat, marketing.weChat { return true }
        if rules.blockLabeled, s.isLabeled { return true }
        if rules.blockOrgAuthor, s.isOrgAuthor { return true }
        if rules.blockAdvertiser, s.isAdvertiser { return true }

        // 质量过滤只用于推荐流
        if tab == .recommend, rules.enableQuality {
            let t = thresholds(level: rules.qualityLevel)
            switch s.kind {
            case .answer:
                if s.voteCount < t.answerVote { return true }
            case .article:
                if s.voteCount < t.articleVote { return true }
            case .pin:
                if s.voteCount < t.pinVote { return true }
            case .question:
                if let a = s.answerCount, let f = s.followerCount,
                   a < t.questionAnswer, f < t.questionFollower {
                    return true
                }
            default:
                break
            }
        }
        return false
    }

    /// 正文 HTML / 链接里的营销域名信号（参考项目 getMarketingSignals）。
    private static func marketingSignals(
        _ s: FeedFilterSignals, rules: FeedFilterRules
    ) -> (adPlatform: Bool, school: Bool, weChat: Bool) {
        var adPlatform = false
        var school = false
        var weChat = false
        guard rules.blockAdPlatform || rules.blockZhihuSchool
                || rules.blockWeChat else {
            return (adPlatform, school, weChat)
        }
        for html in s.htmlTexts {
            if rules.blockAdPlatform, html.contains("xg.zhihu.com") {
                adPlatform = true
            }
            if rules.blockZhihuSchool,
               html.contains("d.zhihu.com")
                || html.contains("data-edu-card-id")
                || html.contains("/xen/market/") {
                school = true
            }
            if rules.blockWeChat, html.contains("mp.weixin.qq.com") {
                weChat = true
            }
        }
        for raw in s.urls {
            guard let host = URL(string: raw)?.host else { continue }
            if rules.blockAdPlatform, host == "xg.zhihu.com" {
                adPlatform = true
            }
            if rules.blockZhihuSchool,
               host == "d.zhihu.com"
                || ((host == "www.zhihu.com" || host == "zhihu.com")
                    && (URL(string: raw)?.path.hasPrefix("/xen/market/")
                        ?? false)) {
                school = true
            }
            if rules.blockWeChat, host == "mp.weixin.qq.com" {
                weChat = true
            }
        }
        return (adPlatform, school, weChat)
    }
}
