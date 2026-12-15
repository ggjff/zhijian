import SwiftUI
import WebKit

/// 登录 WebView：打开知乎登录页，导航回首页且 cookie 仓出现 z_c0 时
/// 收割全部 zhihu.com cookie 交回 Session。也有手动「完成」兜底。
struct LoginView: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var checking = false

    var body: some View {
        NavigationStack {
            WebViewRepresentable(
                url: URL(string: "https://www.zhihu.com/signin")!,
                onNavigate: { url in
                    Task { await checkLogin(url: url) }
                })
            .navigationTitle("登录知乎")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        Task { await finishManually() }
                    }
                }
            }
        }
    }

    private func checkLogin(url: URL) async {
        guard !checking else { return }
        let path = url.path
        guard url.host?.contains("zhihu.com") == true,
              !path.contains("signin"), !path.contains("signup") else { return }
        checking = true
        defer { checking = false }
        // 给 cookie 落仓一点时间
        try? await Task.sleep(nanoseconds: 600_000_000)
        let cookie = await SessionStore.harvestWebCookies()
        if SessionStore.hasLoginCookie(cookie) {
            await session.loginCompleted(cookie: cookie)
            dismiss()
        }
    }

    private func finishManually() async {
        let cookie = await SessionStore.harvestWebCookies()
        if SessionStore.hasLoginCookie(cookie) {
            await session.loginCompleted(cookie: cookie)
            dismiss()
        } else {
            session.showToast("还没检测到登录状态")
        }
    }
}

/// 40352 人机验证 WebView：用户完成验证后点「完成」，收割 cookie 重试原请求。
struct VerificationView: View {
    let url: URL
    @Environment(SessionStore.self) private var session

    var body: some View {
        NavigationStack {
            WebViewRepresentable(url: url, onNavigate: { _ in })
                .navigationTitle("人机验证")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") {
                            session.verificationGate.finish(completed: false)
                        }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") {
                            session.verificationGate.finish(completed: true)
                        }
                    }
                }
        }
        .interactiveDismissDisabled()
    }
}

struct WebViewRepresentable: UIViewRepresentable {
    let url: URL
    var onNavigate: (URL) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onNavigate: onNavigate)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.customUserAgent =
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/146.0.0.0 Safari/537.36"
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.onNavigate = onNavigate
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var onNavigate: (URL) -> Void
        init(onNavigate: @escaping (URL) -> Void) {
            self.onNavigate = onNavigate
        }
        func webView(_ webView: WKWebView,
                     didFinish navigation: WKNavigation!) {
            if let url = webView.url {
                onNavigate(url)
            }
        }
        func webView(_ webView: WKWebView,
                     didCommit navigation: WKNavigation!) {
            if let url = webView.url {
                onNavigate(url)
            }
        }
    }
}
