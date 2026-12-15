import Foundation
import SwiftUI

/// 知乎正文 HTML -> 块级模型。宽容解析：未知标签降级为文本。
enum RichBlock: Identifiable, Sendable {
    case paragraph(AttributedString)
    case heading(AttributedString, level: Int)
    case quote(AttributedString)
    case listItem(AttributedString, ordered: Bool, index: Int)
    case code(String)
    case image(url: String, caption: String?)
    case divider
    case linkCard(title: String, url: String)

    var id: String {
        switch self {
        case .paragraph(let s): return "p-\(s.characters.count)-\(String(s.characters.prefix(24)))"
        case .heading(let s, let l): return "h\(l)-\(String(s.characters.prefix(24)))"
        case .quote(let s): return "q-\(String(s.characters.prefix(24)))"
        case .listItem(let s, _, let i): return "li\(i)-\(String(s.characters.prefix(24)))"
        case .code(let s): return "code-\(s.prefix(24))"
        case .image(let u, _): return "img-\(u)"
        case .divider: return "divider"
        case .linkCard(_, let u): return "card-\(u)"
        }
    }
}

enum RichTextParser {
    private struct InlineStyle {
        var bold = false
        var italic = false
        var link: URL?
        var code = false
    }

    /// 把 HTML 切成块。实现思路：先按块级标签切分，再逐块做行内解析。
    static func parse(_ html: String, fontScale: Double = 1.0,
                      baseStyle: UIFont.TextStyle = .body) -> [RichBlock] {
        var blocks: [RichBlock] = []
        var rest = html
        // 统一换行
        rest = rest.replacingOccurrences(of: "\r\n", with: "\n")

        let blockTags = ["p", "h1", "h2", "h3", "h4", "h5", "h6",
                         "blockquote", "pre", "figure", "hr", "ul", "ol", "div"]
        var buffer = ""
        var i = rest.startIndex
        var listCounter = 0
        var inOrderedList = false

        func flushBuffer() {
            let text = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
            buffer = ""
            guard !text.isEmpty else { return }
            // buffer 里可能混着 img / a 卡片
            appendInlineBlocks(text, fontScale: fontScale, baseStyle: baseStyle, into: &blocks)
        }

        while i < rest.endIndex {
            if rest[i] == "<" {
                guard let close = rest[i...].firstIndex(of: ">") else { break }
                let tagInner = String(rest[rest.index(after: i)..<close])
                let parsed = parseTag(tagInner)
                let name = parsed.name
                if blockTags.contains(name) {
                    if parsed.isClosing {
                        if name == "ul" || name == "ol" {
                            inOrderedList = false
                            listCounter = 0
                        }
                        i = rest.index(after: close)
                        continue
                    }
                    flushBuffer()
                    if name == "hr" {
                        blocks.append(.divider)
                        i = rest.index(after: close)
                        continue
                    }
                    if name == "ul" || name == "ol" {
                        inOrderedList = name == "ol"
                        listCounter = 0
                        i = rest.index(after: close)
                        continue
                    }
                    // 找到配对的闭合标签（同名嵌套简单计数）
                    let contentStart = rest.index(after: close)
                    if let (inner, after) = extractInner(rest, from: contentStart, tag: name) {
                        appendBlock(tag: name, inner: inner, attrs: parsed.attrs,
                                    ordered: inOrderedList, fontScale: fontScale,
                                    baseStyle: baseStyle, into: &blocks)
                        i = after
                        continue
                    } else {
                        i = contentStart
                        continue
                    }
                } else if name == "li" && !parsed.isClosing {
                    flushBuffer()
                    listCounter += 1
                    let contentStart = rest.index(after: close)
                    if let (inner, after) = extractInner(rest, from: contentStart, tag: "li") {
                        let attr = inline(inner, fontScale: fontScale, baseStyle: baseStyle)
                        if !attr.characters.isEmpty {
                            blocks.append(.listItem(attr, ordered: inOrderedList,
                                                    index: listCounter))
                        }
                        i = after
                        continue
                    }
                    i = contentStart
                    continue
                } else if name == "br" {
                    buffer += "\n"
                    i = rest.index(after: close)
                    continue
                } else {
                    // 行内标签原样进 buffer，行内解析时处理
                    buffer += String(rest[i...close])
                    i = rest.index(after: close)
                    continue
                }
            } else {
                buffer.append(rest[i])
                i = rest.index(after: i)
            }
        }
        flushBuffer()
        if blocks.isEmpty {
            // 解析失败降级为纯文本，绝不白屏
            let text = decodeEntities(stripTags(html))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty {
                return [.paragraph(AttributedString(text))]
            }
        }
        return blocks
    }

    private static func appendBlock(
        tag: String, inner: String, attrs: [String: String],
        ordered: Bool, fontScale: Double, baseStyle: UIFont.TextStyle,
        into blocks: inout [RichBlock]
    ) {
        switch tag {
        case "h1", "h2", "h3", "h4", "h5", "h6":
            let level = Int(tag.dropFirst()) ?? 2
            let attr = inline(inner, fontScale: fontScale, baseStyle: baseStyle)
            if !attr.characters.isEmpty {
                blocks.append(.heading(attr, level: level))
            }
        case "blockquote":
            // 引言里可能嵌 p，先拆图再拼文本
            let sub = parse(inner, fontScale: fontScale, baseStyle: baseStyle)
            var merged = AttributedString()
            for b in sub {
                switch b {
                case .paragraph(let s), .heading(let s, _), .quote(let s):
                    if !merged.characters.isEmpty { merged += AttributedString("\n") }
                    merged += s
                case .image(let u, let cap):
                    if !merged.characters.isEmpty {
                        blocks.append(.quote(merged))
                        merged = AttributedString()
                    }
                    blocks.append(.image(url: u, caption: cap))
                default:
                    break
                }
            }
            if !merged.characters.isEmpty {
                blocks.append(.quote(merged))
            }
        case "pre":
            let text = decodeEntities(stripTags(inner))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { blocks.append(.code(text)) }
        case "figure":
            if let img = firstImage(in: inner) {
                blocks.append(.image(url: img.url, caption: img.caption))
            } else {
                appendInlineBlocks(inner, fontScale: fontScale, baseStyle: baseStyle, into: &blocks)
            }
        default: // p / div
            appendInlineBlocks(inner, fontScale: fontScale, baseStyle: baseStyle, into: &blocks)
        }
    }

    /// 一段 HTML 里混着文本和图片/链接卡时，按图切开。
    /// 评论图片是 <a href="图片URL">查看图片</a> 形式，一并切成图片块。
    private static func appendInlineBlocks(_ html: String, fontScale: Double,
                                           baseStyle: UIFont.TextStyle,
                                           into blocks: inout [RichBlock]) {
        // 表情图 <img class="sticker" alt="[doge]"> 换回占位符文本，
        // 由 EmojiText 行内渲染小图，不单独成块。
        var rest = replaceStickerImages(html)
        while true {
            let imgRange = findTag(rest, name: "img")
            let anchor = findImageAnchor(rest)
            // 取位置更靠前的一个
            let useAnchor: Bool
            switch (imgRange, anchor) {
            case (nil, nil): useAnchor = false
            case (nil, _): useAnchor = true
            case (_, nil): useAnchor = false
            case let (i?, a?): useAnchor = a.range.lowerBound < i.lowerBound
            }
            if useAnchor, let anchor {
                let before = String(rest[..<anchor.range.lowerBound])
                appendParagraph(before, fontScale: fontScale, baseStyle: baseStyle, into: &blocks)
                blocks.append(.image(url: anchor.url, caption: nil))
                rest = String(rest[anchor.range.upperBound...])
                continue
            }
            if let imgRange {
                let before = String(rest[..<imgRange.lowerBound])
                appendParagraph(before, fontScale: fontScale, baseStyle: baseStyle, into: &blocks)
                let tagText = String(rest[imgRange])
                let attrs = parseTag(String(tagText.dropFirst().dropLast())).attrs
                let src = attrs["data-original"] ?? attrs["data-actualsrc"]
                    ?? attrs["src"] ?? ""
                let alt = attrs["alt"]
                if !src.isEmpty, !src.hasPrefix("data:") {
                    blocks.append(.image(url: normalizeImageURL(src),
                                         caption: (alt?.isEmpty == false) ? alt : nil))
                }
                rest = String(rest[imgRange.upperBound...])
                continue
            }
            break
        }
        appendParagraph(rest, fontScale: fontScale, baseStyle: baseStyle, into: &blocks)
    }

/// 把表情 img 标签替换成 alt 占位符（如 [doge]）；普通图片不动。
    private static func replaceStickerImages(_ html: String) -> String {
        var result = ""
        var rest = html
        while let range = findTag(rest, name: "img") {
            let tagText = String(rest[range])
            let attrs = parseTag(String(tagText.dropFirst().dropLast())).attrs
            let classes = (attrs["class"] ?? "").split(separator: " ")
                .map(String.init)
            let alt = attrs["alt"]?.trimmingCharacters(in: .whitespaces) ?? ""
            let isSticker = classes.contains("sticker")
                || classes.contains("emoji")
                || classes.contains("emoticon")
                || attrs["data-emoticon"] != nil
                || (alt.hasPrefix("[") && alt.hasSuffix("]")
                    && alt != "[图片]")
            result += rest[..<range.lowerBound]
            result += isSticker && !alt.isEmpty ? alt : tagText
            rest = String(rest[range.upperBound...])
        }
        result += rest
        return result
    }

    /// 找第一个指向图片的 <a>：链接文字为「查看图片」，或 href 是直链图片
    /// （扩展名 jpg/png/webp/gif，或 pic*.zhimg.com 图床）。普通链接不匹配。
    private static func findImageAnchor(
        _ html: String
    ) -> (range: Range<String.Index>, url: String)? {
        var searchFrom = html.startIndex
        while let lt = html[searchFrom...].firstIndex(of: "<") {
            guard let gt = html[lt...].firstIndex(of: ">") else { return nil }
            let inner = String(html[html.index(after: lt)..<gt])
            let parsed = parseTag(inner)
            let afterOpen = html.index(after: gt)
            guard parsed.name == "a", !parsed.isClosing,
                  let href = parsed.attrs["href"], !href.isEmpty else {
                searchFrom = afterOpen
                continue
            }
            // 配对 </a>
            guard let closeStart = html[afterOpen...]
                    .range(of: "</a>", options: .caseInsensitive)?.lowerBound,
                  let closeEnd = html[closeStart...].firstIndex(of: ">")
            else {
                searchFrom = afterOpen
                continue
            }
            let linkText = decodeEntities(
                stripTags(String(html[afterOpen..<closeStart])))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let url = normalizeImageURL(href)
            if linkText == "查看图片" || isDirectImageURL(url) {
                return (lt..<html.index(after: closeEnd), url)
            }
            searchFrom = html.index(after: closeEnd)
        }
        return nil
    }

    private static func isDirectImageURL(_ url: String) -> Bool {
        guard let parsed = URL(string: url),
              let host = parsed.host?.lowercased() else { return false }
        let ext = parsed.pathExtension.lowercased()
        if ["jpg", "jpeg", "png", "webp", "gif"].contains(ext) {
            return true
        }
        return host.hasPrefix("pic") && host.hasSuffix(".zhimg.com")
    }

    private static func appendParagraph(_ html: String, fontScale: Double,
                                        baseStyle: UIFont.TextStyle,
                                        into blocks: inout [RichBlock]) {
        // 链接卡：整段就是一个带 data-draft-title 的 a，或 class 含 link-card
        let trimmed = html.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("<a"), trimmed.contains("data-draft-title") {
            if let href = attrValue(trimmed, "href"),
               let title = attrValue(trimmed, "data-draft-title") {
                blocks.append(.linkCard(title: decodeEntities(title), url: href))
                return
            }
        }
        let attr = inline(html, fontScale: fontScale, baseStyle: baseStyle)
        let text = String(attr.characters)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty {
            blocks.append(.paragraph(attr))
        }
    }

    private static func firstImage(in html: String) -> (url: String, caption: String?)? {
        guard let r = findTag(html, name: "img") else { return nil }
        let tagText = String(html[r])
        let attrs = parseTag(String(tagText.dropFirst().dropLast())).attrs
        let src = attrs["data-original"] ?? attrs["data-actualsrc"]
            ?? attrs["src"] ?? ""
        guard !src.isEmpty, !src.hasPrefix("data:") else { return nil }
        var caption: String?
        if let capRange = findTag(html, name: "figcaption"),
           let (inner, _) = extractInner(html, from: capRange.upperBound, tag: "figcaption") {
            let t = decodeEntities(stripTags(inner))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { caption = t }
        }
        return (normalizeImageURL(src), caption)
    }

    static func normalizeImageURL(_ src: String) -> String {
        var s = decodeEntities(src)
        if s.hasPrefix("//") { s = "https:" + s }
        return s
    }

    // MARK: 行内解析

    static func inline(_ html: String, fontScale: Double = 1.0,
                       baseStyle: UIFont.TextStyle = .body) -> AttributedString {
        var result = AttributedString()
        var style = InlineStyle()
        var styleStack: [InlineStyle] = []
        var i = html.startIndex
        var textBuffer = ""

        func flush() {
            guard !textBuffer.isEmpty else { return }
            var piece = AttributedString(decodeEntities(textBuffer))
            textBuffer = ""
            if style.bold {
                piece.font = ReadingFont.font(baseStyle, scale: fontScale, weight: .bold)
            }
            if style.italic {
                piece.font = ReadingFont.font(baseStyle, scale: fontScale,
                                              weight: style.bold ? .bold : .regular).italic()
            }
            if style.code {
                piece.font = ReadingFont.font(baseStyle, scale: fontScale, design: .monospaced)
                piece.backgroundColor = Color.secondary.opacity(0.15)
            }
            if let link = style.link {
                piece.link = link
                piece.foregroundColor = Theme.accent
            }
            result += piece
        }

        while i < html.endIndex {
            if html[i] == "<", let close = html[i...].firstIndex(of: ">") {
                let tagInner = String(html[html.index(after: i)..<close])
                let parsed = parseTag(tagInner)
                flush()
                switch parsed.name {
                case "b", "strong":
                    if parsed.isClosing {
                        style = styleStack.popLast() ?? InlineStyle()
                    } else {
                        styleStack.append(style); style.bold = true
                    }
                case "i", "em":
                    if parsed.isClosing {
                        style = styleStack.popLast() ?? InlineStyle()
                    } else {
                        styleStack.append(style); style.italic = true
                    }
                case "code":
                    if parsed.isClosing {
                        style = styleStack.popLast() ?? InlineStyle()
                    } else {
                        styleStack.append(style); style.code = true
                    }
                case "a":
                    if parsed.isClosing {
                        style = styleStack.popLast() ?? InlineStyle()
                    } else {
                        styleStack.append(style)
                        if let href = parsed.attrs["href"],
                           let url = URL(string: decodeEntities(href)) {
                            style.link = url
                        }
                    }
                case "br":
                    result += AttributedString("\n")
                case "img":
                    // 行内公式图等：用 alt 文本占位
                    if let alt = parsed.attrs["alt"], !alt.isEmpty {
                        var piece = AttributedString(decodeEntities(alt))
                        piece.font = ReadingFont.font(baseStyle, scale: fontScale).italic()
                        result += piece
                    }
                default:
                    break
                }
                i = html.index(after: close)
            } else {
                textBuffer.append(html[i])
                i = html.index(after: i)
            }
        }
        flush()
        return result
    }

    // MARK: 标签工具

    struct ParsedTag {
        var name: String
        var isClosing: Bool
        var attrs: [String: String]
    }

    static func parseTag(_ inner: String) -> ParsedTag {
        var s = inner.trimmingCharacters(in: .whitespaces)
        var closing = false
        if s.hasPrefix("/") {
            closing = true
            s = String(s.dropFirst()).trimmingCharacters(in: .whitespaces)
        }
        if s.hasSuffix("/") { s = String(s.dropLast()) }
        let nameEnd = s.firstIndex(where: { $0 == " " || $0 == "\t" || $0 == "\n" })
            ?? s.endIndex
        let name = String(s[..<nameEnd]).lowercased()
        var attrs: [String: String] = [:]
        let rest = String(s[nameEnd...])
        // attr="value" / attr='value' / attr=value
        let pattern = #"([a-zA-Z0-9_-]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))"#
        if let regex = try? NSRegularExpression(pattern: pattern) {
            let ns = rest as NSString
            for m in regex.matches(in: rest, range: NSRange(location: 0, length: ns.length)) {
                let key = ns.substring(with: m.range(at: 1)).lowercased()
                var value = ""
                for g in 2...4 where m.range(at: g).location != NSNotFound {
                    value = ns.substring(with: m.range(at: g))
                    break
                }
                attrs[key] = value
            }
        }
        return ParsedTag(name: name, isClosing: closing, attrs: attrs)
    }

    static func attrValue(_ html: String, _ name: String) -> String? {
        guard let r = findTag(html, name: "a") else { return nil }
        return parseTag(String(html[r].dropFirst().dropLast())).attrs[name]
    }

    /// 找第一个 <name ...> 的范围。
    static func findTag(_ html: String, name: String) -> Range<String.Index>? {
        var searchFrom = html.startIndex
        while let lt = html[searchFrom...].firstIndex(of: "<") {
            guard let gt = html[lt...].firstIndex(of: ">") else { return nil }
            let inner = String(html[html.index(after: lt)..<gt])
            let parsed = parseTag(inner)
            if parsed.name == name && !parsed.isClosing {
                return lt..<html.index(after: gt)
            }
            searchFrom = html.index(after: gt)
        }
        return nil
    }

    /// 从 contentStart 找配对 </tag>，返回内层 HTML 和闭合标签之后的位置。
    static func extractInner(
        _ html: String, from start: String.Index, tag: String
    ) -> (String, String.Index)? {
        var depth = 1
        var i = start
        while i < html.endIndex {
            guard let lt = html[i...].firstIndex(of: "<"),
                  let gt = html[lt...].firstIndex(of: ">") else {
                return nil
            }
            let inner = String(html[html.index(after: lt)..<gt])
            let parsed = parseTag(inner)
            if parsed.name == tag {
                if parsed.isClosing {
                    depth -= 1
                    if depth == 0 {
                        return (String(html[start..<lt]), html.index(after: gt))
                    }
                } else if !inner.hasSuffix("/") {
                    depth += 1
                }
            }
            i = html.index(after: gt)
        }
        return nil
    }

    static func stripTags(_ html: String) -> String {
        html.replacingOccurrences(of: "<br\\s*/?>", with: "\n",
                                  options: .regularExpression)
            .replacingOccurrences(of: "<[^>]+>", with: "",
                                  options: .regularExpression)
    }

    static func decodeEntities(_ s: String) -> String {
        var out = s
        let map: [(String, String)] = [
            ("&nbsp;", " "), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"),
            ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"),
            ("&hellip;", "…"), ("&mdash;", "—"), ("&ndash;", "–"),
            ("&ldquo;", "“"), ("&rdquo;", "”"),
            ("&lsquo;", "‘"), ("&rsquo;", "’"),
        ]
        for (k, v) in map { out = out.replacingOccurrences(of: k, with: v) }
        // 数字实体 &#123; / &#x1F600;
        if out.contains("&#") {
            let pattern = #"&#(x[0-9a-fA-F]+|\d+);"#
            if let regex = try? NSRegularExpression(pattern: pattern) {
                var result = ""
                var last = out.startIndex
                let ns = out as NSString
                for m in regex.matches(in: out, range: NSRange(location: 0, length: ns.length)) {
                    guard let r = Range(m.range, in: out) else { continue }
                    result += out[last..<r.lowerBound]
                    let code = ns.substring(with: m.range(at: 1))
                    let value: UInt32? = code.hasPrefix("x")
                        ? UInt32(code.dropFirst(), radix: 16)
                        : UInt32(code)
                    if let value, let scalar = UnicodeScalar(value) {
                        result.append(Character(scalar))
                    }
                    last = r.upperBound
                }
                result += out[last...]
                out = result
            }
        }
        return out
    }
}

// MARK: - 富文本视图

struct RichTextView: View {
    let html: String
    var onOpenURL: (URL) -> Void = { _ in }
    @State private var blocks: [RichBlock]
    @State private var viewerImage: String?
    /// 设置「正文字号」系数；变化时重新解析（行内粗/斜字体在解析时定字号）。
    @AppStorage(ReadingFont.scaleKey) private var fontScale = 1.0

    init(html: String, onOpenURL: @escaping (URL) -> Void = { _ in }) {
        self.html = html
        self.onOpenURL = onOpenURL
        _blocks = State(initialValue: RichTextParser.parse(
            html, fontScale: ReadingFont.storedScale))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                blockView(block)
            }
        }
        .environment(\.openURL, OpenURLAction { url in
            onOpenURL(url)
            return .handled
        })
        .fullScreenCover(item: Binding(
            get: { viewerImage.map { ImageItem(url: $0) } },
            set: { viewerImage = $0?.url }
        )) { item in
            ImageViewer(url: item.url)
        }
        .onChange(of: fontScale) { _, newScale in
            blocks = RichTextParser.parse(html, fontScale: newScale)
        }
    }

    @ViewBuilder
    private func blockView(_ block: RichBlock) -> some View {
        switch block {
        case .paragraph(let s):
            EmojiText(attributed: s,
                      font: ReadingFont.body(scale: fontScale),
                      lineSpacing: 5 * fontScale,
                      emojiSize: 20 * fontScale)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        case .heading(let s, let level):
            Text(s)
                .font(level <= 2
                    ? ReadingFont.font(.title3, scale: fontScale, weight: .bold)
                    : ReadingFont.font(.headline, scale: fontScale, weight: .semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
        case .quote(let s):
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(Theme.accent.opacity(0.5))
                    .frame(width: 3)
                EmojiText(attributed: s,
                          font: ReadingFont.body(scale: fontScale),
                          lineSpacing: 5 * fontScale,
                          emojiSize: 20 * fontScale)
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        case .listItem(let s, let ordered, let index):
            HStack(alignment: .top, spacing: 8) {
                Text(ordered ? "\(index)." : "•")
                    .font(ReadingFont.body(scale: fontScale))
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 18, alignment: .trailing)
                EmojiText(attributed: s,
                          font: ReadingFont.body(scale: fontScale),
                          lineSpacing: 5 * fontScale,
                          emojiSize: 20 * fontScale)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        case .code(let s):
            ScrollView(.horizontal, showsIndicators: false) {
                Text(s)
                    .font(ReadingFont.font(.footnote, scale: fontScale, design: .monospaced))
                    .padding(12)
            }
            .background(Color.secondary.opacity(0.12),
                        in: RoundedRectangle(cornerRadius: 8))
        case .image(let url, let caption):
            VStack(alignment: .leading, spacing: 6) {
                Button {
                    viewerImage = url
                } label: {
                    CachedImage(url: url)
                        .frame(maxWidth: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                if let caption {
                    Text(caption).font(.caption).foregroundStyle(.secondary)
                }
            }
        case .divider:
            Divider().padding(.vertical, 4)
        case .linkCard(let title, let url):
            Button {
                if let u = URL(string: url) { onOpenURL(u) }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "link")
                        .foregroundStyle(Theme.accent)
                    Text(title).font(ReadingFont.font(.subheadline, scale: fontScale))
                        .multilineTextAlignment(.leading)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding(12)
                .background(Color.secondary.opacity(0.1),
                            in: RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain)
        }
    }
}

struct ImageItem: Identifiable {
    var url: String
    var id: String { url }
}
