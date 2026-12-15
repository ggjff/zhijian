import Foundation

enum APIError: LocalizedError, Sendable {
    case http(Int, String)
    case riskControl(code: Int, message: String)
    case needsLogin
    case decode(String)
    case network(String)
    case blocked(String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .http(let code, let msg):
            return msg.isEmpty ? "请求失败（\(code)）" : msg
        case .riskControl(_, let msg):
            return msg.isEmpty ? "触发知乎风控，请稍后再试" : msg
        case .needsLogin:
            return "登录已过期，请重新登录"
        case .decode(let msg):
            return "数据解析失败：\(msg)"
        case .network(let msg):
            return "网络错误：\(msg)"
        case .blocked(let msg):
            return msg
        case .cancelled:
            return "已取消"
        }
    }

    /// 公开读接口遇到这些错误时可回退游客接口。
    var isRiskControl: Bool {
        switch self {
        case .riskControl, .needsLogin: return true
        case .http(let code, _): return code == 401 || code == 403
        default: return false
        }
    }
}

/// 每请求显式声明身份模式：游客 / 有账号用账号 / 必须账号。
enum AuthMode: Sendable {
    case guest
    case accountIfAvailable
    case accountRequired
}

/// 知乎 API 客户端。防风控体系：
/// - 节奏：相邻请求最小间隔 250ms；相同 GET 在途去重；
///   429/5xx/网络错误指数退避重试（仅 GET，写操作绝不重试）。
/// - Cookie 滚动：Set-Cookie 合并持久化（含 __zse_ck）；同名取域名/路径
///   更具体的；z_c0 永不被空值覆盖。
/// - 40362：从 WKWebView cookie 仓刷新 __zse_ck 重试一次，仍失败走验证。
/// - 风控检测集：redirect 非空 / 40352 / 403 且消息含「网络环境存在异常」
///   或「验证」；redirect 缺失时用官方风控页兜底。就地 WebView 验证，
///   熔断：验证期间同类请求挂起等待、只弹一个 sheet，完成后恢复；
///   取消则抛错不循环。
/// - 401 分诊：error.code=100 或 HTTP 401 = 登录过期（needsLogin），
///   不误标风控；停下当前流程提示重新登录，不反复打。
/// - URL allowlist：发 cookie 前校验 scheme/host/path，paging.next 同样校验。
/// - 指纹一致：固定桌面 UA、x-zse-93/96、X-Udid 取 d_c0 前段、Referer 按上下文。
actor APIClient {
    private var cookie: String = ""
    private let session: URLSession
    private var lastRequestAt: Date = .distantPast
    private var inFlight: [String: Task<Data, Error>] = [:]
    private var verificationTask: Task<Bool, Never>?

    private var onCookieChanged: (@Sendable (String) -> Void)?
    private var verificationHandler: (@Sendable (URL) async -> Bool)?
    private var webCookieProvider: (@Sendable () async -> String?)?

    private static let userAgent =
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/146.0.0.0 Safari/537.36"
    private static let riskControlFallbackURL =
        URL(string: "https://www.zhihu.com/account/risk_control/")!

    init() {
        let config = URLSessionConfiguration.default
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.timeoutIntervalForRequest = 15
        config.urlCache = URLCache(memoryCapacity: 16 << 20,
                                   diskCapacity: 64 << 20)
        session = URLSession(configuration: config)
    }

    func setCookie(_ value: String) { cookie = value }

    /// 清除接口 URLCache（内存 + 磁盘），设置页「清除缓存」用。
    func clearCache() {
        session.configuration.urlCache?.removeAllCachedResponses()
    }
    func currentCookie() -> String { cookie }
    var isLoggedIn: Bool { Self.cookieValue(cookie, "z_c0") != nil }

    func setHandlers(
        onCookieChanged: @escaping @Sendable (String) -> Void,
        verification: @escaping @Sendable (URL) async -> Bool,
        webCookies: @escaping @Sendable () async -> String?
    ) {
        self.onCookieChanged = onCookieChanged
        self.verificationHandler = verification
        self.webCookieProvider = webCookies
    }

    static func cookieValue(_ cookie: String, _ name: String) -> String? {
        for part in cookie.split(separator: ";") {
            let kv = part.split(separator: "=", maxSplits: 1)
            guard kv.count == 2 else { continue }
            if kv[0].trimmingCharacters(in: .whitespaces) == name {
                let v = kv[1].trimmingCharacters(in: .whitespaces)
                return v.isEmpty ? nil : v
            }
        }
        return nil
    }

    // MARK: - URL allowlist

    static func isAllowed(_ url: URL) -> Bool {
        guard url.scheme == "https", let host = url.host else { return false }
        switch host {
        case "www.zhihu.com", "daily.zhihu.com":
            return url.path.hasPrefix("/api/")
        case "api.zhihu.com":
            return url.path.hasPrefix("/topstory/")
                || url.path.hasPrefix("/moments")
                || url.path.hasPrefix("/questions/")
        default:
            return false
        }
    }

    // MARK: - 底层请求

    private func pace() async {
        let now = Date()
        let wait = 0.25 - now.timeIntervalSince(lastRequestAt)
        lastRequestAt = wait > 0 ? now.addingTimeInterval(wait) : now
        if wait > 0 {
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
        }
    }

    private func buildRequest(
        url: URL, method: String, body: Data?,
        extraHeaders: [String: String], referer: String?,
        auth: AuthMode
    ) -> URLRequest {
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.httpBody = body
        req.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue(referer ?? "https://www.zhihu.com/",
                     forHTTPHeaderField: "Referer")
        req.setValue("fetch", forHTTPHeaderField: "x-requested-with")
        for (k, v) in extraHeaders { req.setValue(v, forHTTPHeaderField: k) }
        if auth != .guest, !cookie.isEmpty {
            req.setValue(cookie, forHTTPHeaderField: "Cookie")
            if let xsrf = Self.cookieValue(cookie, "_xsrf") {
                req.setValue(xsrf, forHTTPHeaderField: "x-xsrftoken")
            }
            if let dc0 = Self.cookieValue(cookie, "d_c0") {
                req.setValue(dc0.split(separator: "|").first.map(String.init) ?? dc0,
                             forHTTPHeaderField: "X-Udid")
                if url.host != "zhuanlan.zhihu.com" {
                    let path = url.path + (url.query.map { "?" + $0 } ?? "")
                    req.setValue(ZSE96.signature(path: path, dc0: dc0),
                                 forHTTPHeaderField: "x-zse-96")
                    req.setValue(ZSE96.version, forHTTPHeaderField: "x-zse-93")
                }
            }
        }
        return req
    }

    private func rollCookies(from response: HTTPURLResponse, url: URL) {
        guard let fields = response.allHeaderFields as? [String: String] else { return }
        let setCookies = HTTPCookie.cookies(
            withResponseHeaderFields: fields, for: url)
        guard !setCookies.isEmpty else { return }
        // 同名 cookie 取域名+路径更具体的
        var best: [String: HTTPCookie] = [:]
        for c in setCookies {
            if let existing = best[c.name] {
                let newScore = c.domain.count + c.path.count
                let oldScore = existing.domain.count + existing.path.count
                if newScore < oldScore { continue }
            }
            best[c.name] = c
        }
        var jar: [(String, String)] = []
        var index: [String: Int] = [:]
        for part in cookie.split(separator: ";") {
            let kv = part.split(separator: "=", maxSplits: 1)
            guard kv.count == 2 else { continue }
            let name = kv[0].trimmingCharacters(in: .whitespaces)
            let value = kv[1].trimmingCharacters(in: .whitespaces)
            if !name.isEmpty, !value.isEmpty {
                index[name] = jar.count
                jar.append((name, value))
            }
        }
        for c in best.values {
            let expired = c.expiresDate.map { $0 <= Date() } ?? false
            if c.value.isEmpty || expired {
                // z_c0 永不被空值/过期覆盖（退出登录走显式清理）
                if c.name == "z_c0" { continue }
                if let i = index[c.name] { jar[i].1 = "" }
            } else if let i = index[c.name] {
                jar[i].1 = c.value
            } else {
                index[c.name] = jar.count
                jar.append((c.name, c.value))
            }
        }
        let merged = jar.filter { !$0.1.isEmpty }
            .map { "\($0.0)=\($0.1)" }.joined(separator: "; ")
        if merged != cookie {
            cookie = merged
            onCookieChanged?(merged)
        }
    }

    private struct ErrorBody: Decodable {
        struct Detail: Decodable {
            var code: Int?
            var message: String?
            var redirect: String?
        }
        var error: Detail?
    }

    /// 熔断：同一时间只弹一个验证 sheet，其余请求挂起等同一结果。
    private func runVerification(url: URL) async -> Bool {
        if let existing = verificationTask {
            return await existing.value
        }
        guard let handler = verificationHandler else { return false }
        let task = Task<Bool, Never> { await handler(url) }
        verificationTask = task
        let ok = await task.value
        verificationTask = nil
        return ok
    }

    private func send(
        url: URL, method: String, body: Data?,
        extraHeaders: [String: String], referer: String?,
        auth: AuthMode, verificationRetried: Bool, antiCrawlRetried: Bool,
        backoffAttempt: Int
    ) async throws -> Data {
        guard Self.isAllowed(url) else {
            throw APIError.blocked("链接不在允许范围内，已拦截")
        }
        if auth == .accountRequired, !isLoggedIn {
            throw APIError.needsLogin
        }
        // 验证进行中：同类（带账号）请求挂起，验证完再发，避免连环触发
        if auth != .guest, let pending = verificationTask {
            _ = await pending.value
        }
        await pace()
        let req = buildRequest(url: url, method: method, body: body,
                               extraHeaders: extraHeaders, referer: referer,
                               auth: auth)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: req)
        } catch let e as URLError where e.code == .cancelled {
            throw APIError.cancelled
        } catch {
            if method == "GET", backoffAttempt < 2 {
                try? await Task.sleep(
                    nanoseconds: UInt64(pow(2.0, Double(backoffAttempt)) * 1_000_000_000))
                return try await send(
                    url: url, method: method, body: body,
                    extraHeaders: extraHeaders, referer: referer,
                    auth: auth,
                    verificationRetried: verificationRetried,
                    antiCrawlRetried: antiCrawlRetried,
                    backoffAttempt: backoffAttempt + 1)
            }
            throw APIError.network(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else {
            throw APIError.network("无响应")
        }
        if auth != .guest { rollCookies(from: http, url: url) }

        if (200..<300).contains(http.statusCode) { return data }

        let detail = (try? JSONDecoder().decode(ErrorBody.self, from: data))?.error
        let code = detail?.code ?? 0
        let message = detail?.message ?? ""
        let redirect = detail?.redirect

        // 401 分诊：code=100 / HTTP 401 是登录过期，不是风控
        if code == 100 || http.statusCode == 401 {
            throw APIError.needsLogin
        }
        // 反爬 cookie 过期：先从 WebView cookie 仓刷新 __zse_ck 重试一次
        if code == 40362, !antiCrawlRetried, let provider = webCookieProvider {
            if let web = await provider(),
               let ck = Self.cookieValue(web, "__zse_ck"),
               ck != Self.cookieValue(cookie, "__zse_ck") {
                mergeCookie(name: "__zse_ck", value: ck)
                return try await send(
                    url: url, method: method, body: body,
                    extraHeaders: extraHeaders, referer: referer,
                    auth: auth,
                    verificationRetried: verificationRetried,
                    antiCrawlRetried: true, backoffAttempt: 0)
            }
            // 刷新不到新 cookie，落到下面的验证流程
        }
        // 风控检测集
        let looksLikeRisk = code == 40352 || code == 40362
            || (redirect?.isEmpty == false)
            || (http.statusCode == 403
                && (message.contains("网络环境存在异常")
                    || message.contains("验证")))
        if looksLikeRisk, !verificationRetried {
            let verifyURL = redirect.flatMap { URL(string: $0) }
                ?? Self.riskControlFallbackURL
            if await runVerification(url: verifyURL) {
                return try await send(
                    url: url, method: method, body: body,
                    extraHeaders: extraHeaders, referer: referer,
                    auth: auth, verificationRetried: true,
                    antiCrawlRetried: antiCrawlRetried, backoffAttempt: 0)
            }
            throw APIError.riskControl(code: code, message: "需要完成人机验证")
        }
        if method == "GET", backoffAttempt < 2,
           http.statusCode == 429 || http.statusCode >= 500 {
            try? await Task.sleep(
                nanoseconds: UInt64(pow(2.0, Double(backoffAttempt)) * 1_000_000_000))
            return try await send(
                url: url, method: method, body: body,
                extraHeaders: extraHeaders, referer: referer,
                auth: auth,
                verificationRetried: verificationRetried,
                antiCrawlRetried: antiCrawlRetried,
                backoffAttempt: backoffAttempt + 1)
        }
        if code != 0 {
            throw APIError.riskControl(code: code, message: message)
        }
        throw APIError.http(http.statusCode, message)
    }

    private func mergeCookie(name: String, value: String) {
        guard !value.isEmpty else { return }
        var parts: [String] = []
        var replaced = false
        for part in cookie.split(separator: ";") {
            let kv = part.split(separator: "=", maxSplits: 1)
            guard kv.count == 2 else { continue }
            let n = kv[0].trimmingCharacters(in: .whitespaces)
            if n == name {
                parts.append("\(name)=\(value)")
                replaced = true
            } else {
                parts.append("\(n)=\(kv[1].trimmingCharacters(in: .whitespaces))")
            }
        }
        if !replaced { parts.append("\(name)=\(value)") }
        cookie = parts.joined(separator: "; ")
        onCookieChanged?(cookie)
    }

    /// 登录/验证后从 WebView 收割的 cookie 并入本地（游客会话同样合并，
    /// __zse_ck 等反爬 cookie 对游客读也有用）；空值不覆盖。
    func absorbWebCookies(_ webCookie: String) {
        for part in webCookie.split(separator: ";") {
            let kv = part.split(separator: "=", maxSplits: 1)
            guard kv.count == 2 else { continue }
            let name = kv[0].trimmingCharacters(in: .whitespaces)
            let value = kv[1].trimmingCharacters(in: .whitespaces)
            if !name.isEmpty, !value.isEmpty {
                mergeCookie(name: name, value: value)
            }
        }
    }

    func clearCookies() {
        cookie = ""
        onCookieChanged?("")
    }

    // MARK: - 对外请求（GET 去重）

    func getData(
        _ url: URL, extraHeaders: [String: String] = [:],
        referer: String? = nil, auth: AuthMode = .accountIfAvailable
    ) async throws -> Data {
        let key = "\(auth)|\(url.absoluteString)"
        if let existing = inFlight[key] {
            return try await existing.value
        }
        let task = Task<Data, Error> {
            try await self.send(
                url: url, method: "GET", body: nil,
                extraHeaders: extraHeaders, referer: referer,
                auth: auth, verificationRetried: false,
                antiCrawlRetried: false, backoffAttempt: 0)
        }
        inFlight[key] = task
        defer { inFlight[key] = nil }
        return try await task.value
    }

    func get<T: Decodable & Sendable>(
        _ url: URL, extraHeaders: [String: String] = [:],
        referer: String? = nil, auth: AuthMode = .accountIfAvailable
    ) async throws -> T {
        let data = try await getData(url, extraHeaders: extraHeaders,
                                     referer: referer, auth: auth)
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw APIError.decode(String(describing: error).prefix(120).description)
        }
    }

    /// 写操作：必须账号，绝不自动重试、绝不走游客。
    @discardableResult
    func mutate(
        _ url: URL, method: String = "POST", jsonBody: [String: String]? = nil,
        referer: String? = nil
    ) async throws -> Data {
        var headers: [String: String] = [:]
        var body: Data?
        if let jsonBody {
            body = try? JSONSerialization.data(withJSONObject: jsonBody)
            headers["Content-Type"] = "application/json"
        }
        return try await send(
            url: url, method: method, body: body,
            extraHeaders: headers, referer: referer,
            auth: .accountRequired, verificationRetried: false,
            antiCrawlRetried: false, backoffAttempt: 0)
    }

    /// 写操作（表单体，如不感兴趣反馈）。
    @discardableResult
    func mutateForm(
        _ url: URL, method: String = "POST",
        form: [(String, String)]
    ) async throws -> Data {
        var comps = URLComponents()
        comps.queryItems = form.map { URLQueryItem(name: $0.0, value: $0.1) }
        let body = comps.percentEncodedQuery?.data(using: .utf8)
        return try await send(
            url: url, method: method, body: body,
            extraHeaders: ["Content-Type":
                "application/x-www-form-urlencoded;charset=UTF-8"],
            referer: nil,
            auth: .accountRequired, verificationRetried: false,
            antiCrawlRetried: false, backoffAttempt: 0)
    }

    /// 写操作（JSON 对象体，可带布尔等非字符串字段，如新建收藏夹）。
    @discardableResult
    func mutate(
        _ url: URL, method: String = "POST",
        jsonObject: [String: Any]
    ) async throws -> Data {
        let body = try? JSONSerialization.data(withJSONObject: jsonObject)
        return try await send(
            url: url, method: method, body: body,
            extraHeaders: ["Content-Type": "application/json"],
            referer: nil,
            auth: .accountRequired, verificationRetried: false,
            antiCrawlRetried: false, backoffAttempt: 0)
    }
}

// MARK: - URL 构造

enum ZhihuURL {
    static let web = "https://www.zhihu.com"
    static let apiV4 = "https://www.zhihu.com/api/v4"
    static let appAPI = "https://api.zhihu.com"

    static func make(_ base: String, _ path: String,
                     _ query: [(String, String)] = []) -> URL {
        var comps = URLComponents(string: base + path)!
        if !query.isEmpty {
            comps.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) }
        }
        return comps.url!
    }

    /// include 串含逗号/分号/方括号，URLComponents 会正确编码；
    /// 签名用编码后的 path?query，与实际发送一致。
    static func v4(_ path: String, _ query: [(String, String)] = []) -> URL {
        make(apiV4, path, query)
    }
}
