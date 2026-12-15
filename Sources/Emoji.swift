import Foundation
import SwiftUI
import UIKit

/// 知乎表情目录：公开接口 sticker-groups 返回 placeholder（[doge]）
/// 到图片 URL 的映射。首次加载后缓存到 UserDefaults，图片按需下载
/// 并缩放到行内尺寸缓存。目录拉不到时占位符保持纯文本。
@MainActor
final class EmojiCatalogue: ObservableObject {
    static let shared = EmojiCatalogue()

    /// "[doge]" -> 图片 URL（或 data:image/png;base64,...）
    @Published private(set) var map: [String: String] = [:]
    /// 已下载并缩放好的行内图片，key 为 placeholder + 尺寸
    @Published private(set) var images: [String: UIImage] = [:]

    private var loadingCatalogue = false
    private var loadingImages: Set<String> = []
    private let cacheKey = "emojiCatalogueV1"
    private let catalogueURL = URL(
        string: "https://www.zhihu.com/api/v4/sticker-groups/1114161698310770688")!

    private init() {
        if let data = UserDefaults.standard.data(forKey: cacheKey),
           let cached = try? JSONDecoder().decode([String: String].self,
                                                  from: data) {
            map = cached
        }
    }

    func loadIfNeeded() {
        guard !loadingCatalogue else { return }
        loadingCatalogue = true
        Task {
            defer { loadingCatalogue = false }
            var request = URLRequest(url: catalogueURL)
            request.setValue(
                "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
                    + "AppleWebKit/537.36 (KHTML, like Gecko) "
                    + "Chrome/126.0 Safari/537.36",
                forHTTPHeaderField: "User-Agent")
            request.timeoutInterval = 10
            guard let (data, response) = try? await URLSession.shared
                    .data(for: request),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let parsed = Self.parse(data), !parsed.isEmpty
            else { return }
            map = parsed
            if let encoded = try? JSONEncoder().encode(parsed) {
                UserDefaults.standard.set(encoded, forKey: cacheKey)
            }
        }
    }

    private static func parse(_ data: Data) -> [String: String]? {
        struct Body: Decodable {
            struct Group: Decodable {
                struct Sticker: Decodable {
                    var placeholder: String?
                    var staticImageURL: String?
                    enum CodingKeys: String, CodingKey {
                        case placeholder
                        case staticImageURL = "static_image_url"
                    }
                }
                var stickers: [Sticker]?
            }
            var data: Group?
        }
        guard let body = try? JSONDecoder().decode(Body.self, from: data),
              let stickers = body.data?.stickers else { return nil }
        var result: [String: String] = [:]
        for sticker in stickers {
            guard let placeholder = sticker.placeholder,
                  placeholder.hasPrefix("["), placeholder.hasSuffix("]"),
                  placeholder.count <= 34,
                  let source = sticker.staticImageURL, !source.isEmpty
            else { continue }
            if source.hasPrefix("data:") {
                // 目录自带的小 PNG，只接受 png data URI 且限大小
                if source.hasPrefix("data:image/png;base64,"),
                   source.count <= 256 * 1024 {
                    result[placeholder] = source
                }
            } else if source.hasPrefix("https://") {
                result[placeholder] = source
            }
        }
        return result
    }

    /// 取行内尺寸的表情图；没有则触发下载，下载完通过 @Published 刷新。
    func image(for placeholder: String, size: CGFloat) -> UIImage? {
        let key = "\(placeholder)@\(Int(size.rounded()))"
        if let cached = images[key] { return cached }
        guard let source = map[placeholder],
              !loadingImages.contains(key) else { return nil }
        loadingImages.insert(key)
        Task {
            defer { loadingImages.remove(key) }
            let data: Data?
            if source.hasPrefix("data:") {
                data = Data(base64Encoded:
                    String(source.dropFirst("data:image/png;base64,".count)))
            } else if let url = URL(string: source) {
                data = try? await URLSession.shared.data(from: url).0
            } else {
                data = nil
            }
            guard let data, let raw = UIImage(data: data) else { return }
            images[key] = Self.scaled(raw, to: size)
        }
        return nil
    }

    private static func scaled(_ image: UIImage, to size: CGFloat) -> UIImage {
        let target = CGSize(width: size, height: size)
        let format = UIGraphicsImageRendererFormat()
        format.scale = UIScreen.main.scale
        return UIGraphicsImageRenderer(size: target, format: format)
            .image { _ in image.draw(in: CGRect(origin: .zero, size: target)) }
    }
}

/// 带表情占位符的文本：[doge] 等已知表情替换为行内小图，
/// 未知 [xxx] 保持原文。图片未下载好时先显示占位符文字。
struct EmojiText: View {
    let attributed: AttributedString
    var font: Font
    var lineSpacing: CGFloat = 0
    /// 表情边长（pt），约字高 1.2 倍由调用方按字号算
    var emojiSize: CGFloat = 20

    @ObservedObject private var catalogue = EmojiCatalogue.shared

    var body: some View {
        composed
            .font(font)
            .lineSpacing(lineSpacing)
            .onAppear { catalogue.loadIfNeeded() }
    }

    private var composed: Text {
        let plain = String(attributed.characters)
        guard plain.contains("[") else { return Text(attributed) }
        var result = Text("")
        var cursor = plain.startIndex
        var found = false
        while let open = plain[cursor...].firstIndex(of: "["),
              let close = plain[open...].firstIndex(of: "]") {
            let token = String(plain[open...close])
            if catalogue.map[token] != nil {
                found = true
                result = result + textSlice(plain, cursor..<open)
                if let image = catalogue.image(for: token, size: emojiSize) {
                    result = result + Text(Image(uiImage: image))
                } else {
                    result = result + Text(token)
                }
                cursor = plain.index(after: close)
            } else {
                // 未知占位符：整段保留，继续往后找
                result = result + textSlice(plain, cursor...close)
                cursor = plain.index(after: close)
            }
        }
        result = result + textSlice(plain, cursor..<plain.endIndex)
        return found ? result : Text(attributed)
    }

    /// 按字符偏移切 AttributedString，保留粗体/链接等行内属性。
    private func textSlice(_ plain: String,
                           _ range: Range<String.Index>) -> Text {
        let start = plain.distance(from: plain.startIndex,
                                   to: range.lowerBound)
        let end = plain.distance(from: plain.startIndex,
                                 to: range.upperBound)
        guard end > start else { return Text("") }
        let chars = attributed.characters
        let lower = chars.index(chars.startIndex, offsetBy: start)
        let upper = chars.index(chars.startIndex, offsetBy: end)
        return Text(AttributedString(attributed[lower..<upper]))
    }

    private func textSlice(_ plain: String,
                           _ range: ClosedRange<String.Index>) -> Text {
        textSlice(plain, range.lowerBound..<plain.index(after: range.upperBound))
    }
}
