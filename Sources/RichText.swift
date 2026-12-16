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
    /// 内嵌视频：streams 为直链（想法 playlist/<video src>），
    /// id 为真 zvideo id（播放时拉详情取直链）；一律原地内联播放。
    case video(id: String?, streams: [VideoStream],
               cover: String?, title: String?)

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
        case .video(let id, let streams, _, _):
            return "video-\(id ?? streams.first?.url ?? "")"
        }
    }
}

enum RichTextParser {
    private struct InlineStyle {
        var bold = false
        var italic = false
        var link: URL?
        var code = false
        var underline = false
        var strikethrough = false
        var highlight = false
        var baseline: Double = 0
        var small = false
    }

    /// 把 HTML 切成块。实现思路：先按块级标签切分，再逐块做行内解析。
    static func parse(_ html: String, fontScale: Double = 1.0,
                      baseStyle: UIFont.TextStyle = .body) -> [RichBlock] {
        var blocks: [RichBlock] = []
        var rest = html
        // 统一换行
        rest = rest.replacingOccurrences(of: "\r\n", with: "\n")

        let blockTags = ["p", "h1", "h2", "h3", "h4", "h5", "h6",
                         "blockquote", "pre", "figure", "hr", "ul", "ol",
                         "div", "table", "video", "audio", "details",
                         "section", "article", "main", "header",
                         "footer", "nav", "aside", "summary"]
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
                        // li 里可能嵌图片/视频/链接卡：先切块，
                        // 文本段变列表项，媒体块原样保留不丢。
                        let sub = parse(inner, fontScale: fontScale,
                                        baseStyle: baseStyle)
                        if sub.isEmpty {
                            let attr = inline(inner, fontScale: fontScale,
                                              baseStyle: baseStyle)
                            if !attr.characters.isEmpty {
                                blocks.append(.listItem(
                                    attr, ordered: inOrderedList,
                                    index: listCounter))
                            }
                        } else {
                            for b in sub {
                                switch b {
                                case .paragraph(let s), .heading(let s, _),
                                     .quote(let s), .listItem(let s, _, _):
                                    if !s.characters.isEmpty {
                                        blocks.append(.listItem(
                                            s, ordered: inOrderedList,
                                            index: listCounter))
                                    }
                                default:
                                    blocks.append(b)
                                }
                            }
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
        blocks = mergeAdjacentVideos(blocks)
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


    /// 封面锚点与标题锚点常是同视频的两个 <a>，相邻同视频合并为一块。
    private static func mergeAdjacentVideos(
        _ blocks: [RichBlock]) -> [RichBlock] {
        var out: [RichBlock] = []
        for b in blocks {
            if case .video(let id, let streams, let cover, let title) = b,
               let last = out.last,
               case .video(let lastID, let lastStreams,
                           let lastCover, let lastTitle) = last,
               (id != nil && id == lastID)
                   || (!streams.isEmpty
                       && streams.first?.url == lastStreams.first?.url) {
                out[out.count - 1] = .video(
                    id: lastID ?? id,
                    streams: lastStreams.isEmpty ? streams : lastStreams,
                    cover: lastCover ?? cover,
                    title: lastTitle ?? title)
            } else {
                out.append(b)
            }
        }
        return out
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
                case .video, .linkCard, .listItem, .code, .divider:
                    if !merged.characters.isEmpty {
                        blocks.append(.quote(merged))
                        merged = AttributedString()
                    }
                    blocks.append(b)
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
            // 多图/图+文都保留：切块处理（视频锚点、图片、figcaption 文本）
            appendInlineBlocks(inner, fontScale: fontScale,
                               baseStyle: baseStyle, into: &blocks)
        case "table":
            let text = tableText(inner)
            if !text.isEmpty { blocks.append(.code(text)) }
        case "video", "audio":
            // <video src/poster>、内层多个 <source src>：
            // 直链原地内联播放；src 是 /zvideo/{id} 才拉详情取直链。
            let sources = allSourceSrcs(inner)
            let src = attrs["src"] ?? sources.first
            let poster = attrs["poster"]
            if let id = videoID(fromURL: src ?? "")
                ?? attrs["data-zvideo-id"] {
                blocks.append(.video(id: id, streams: [],
                                     cover: poster, title: nil))
            } else {
                var streams = sources.map { VideoStream(url: $0) }
                if let src, !src.isEmpty,
                   !streams.contains(where: { $0.url == src }) {
                    streams.insert(VideoStream(url: src), at: 0)
                }
                if !streams.isEmpty {
                    blocks.append(.video(
                        id: nil, streams: streams,
                        cover: poster.map(normalizeImageURL),
                        title: tag == "audio" ? "播放音频" : nil))
                } else {
                    appendInlineBlocks(inner, fontScale: fontScale,
                                       baseStyle: baseStyle, into: &blocks)
                }
            }
        case "details", "section", "article", "main", "header",
             "footer", "nav", "aside", "summary":
            // 容器标签递归切块，内部 p/img/video 不丢
            blocks.append(contentsOf: parse(
                inner, fontScale: fontScale, baseStyle: baseStyle))
        default: // p / div
            appendInlineBlocks(inner, fontScale: fontScale, baseStyle: baseStyle, into: &blocks)
        }
    }

    /// 表格降级为等宽文本：行换行、单元格以 | 分隔。
    private static func tableText(_ html: String) -> String {
        var rows: [String] = []
        var rest = html
        while let tr = findTag(rest, name: "tr") {
            let after = tr.upperBound
            guard let (inner, next) = extractInner(rest, from: after,
                                                   tag: "tr") else {
                break
            }
            var cells: [String] = []
            var cellRest = inner
            while true {
                let td = findTag(cellRest, name: "td")
                let th = findTag(cellRest, name: "th")
                let pick: (Range<String.Index>, String)?
                switch (td, th) {
                case let (a?, b?):
                    pick = a.lowerBound <= b.lowerBound ? (a, "td") : (b, "th")
                case let (a?, nil): pick = (a, "td")
                case let (nil, b?): pick = (b, "th")
                case (nil, nil): pick = nil
                }
                guard let (range, name) = pick,
                      let (cellInner, cellNext) = extractInner(
                        cellRest, from: range.upperBound, tag: name)
                else { break }
                let text = decodeEntities(stripTags(cellInner))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                cells.append(text)
                cellRest = String(cellRest[cellNext...])
            }
            if cells.isEmpty {
                let text = decodeEntities(stripTags(inner))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { rows.append(text) }
            } else {
                rows.append(cells.joined(separator: " | "))
            }
            rest = String(rest[next...])
        }
        if rows.isEmpty {
            return decodeEntities(stripTags(html))
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return rows.joined(separator: "\n")
    }

    private static func allSourceSrcs(_ html: String) -> [String] {
        var out: [String] = []
        var rest = html
        while let r = findTag(rest, name: "source") {
            if let src = parseTag(String(rest[r].dropFirst().dropLast()))
                .attrs["src"], !src.isEmpty {
                out.append(normalizeImageURL(src))
            }
            rest = String(rest[r.upperBound...])
        }
        return out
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
            let video = findVideoAnchor(rest)
            // 视频锚点（含封面 img）优先于其内部的 img/图片锚点
            if let video,
               imgRange == nil || video.range.lowerBound <= imgRange!.lowerBound,
               anchor == nil || video.range.lowerBound <= anchor!.range.lowerBound {
                let before = String(rest[..<video.range.lowerBound])
                appendParagraph(before, fontScale: fontScale, baseStyle: baseStyle, into: &blocks)
                blocks.append(.video(id: video.id,
                                     streams: video.streams,
                                     cover: video.cover,
                                     title: video.title))
                rest = String(rest[video.range.upperBound...])
                continue
            }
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


    /// 找第一个指向视频的 <a>，内嵌视频一律原地内联播放：
    /// - href 为 zhijian://direct-video 标记（想法 playlist 直链）
    /// - href 本身是 mp4/m3u8 直链，或带 data-playlist JSON
    /// - href 含 /zvideo/{id}（真 zvideo，播放时拉详情取直链）
    /// - class 含 video-box / data-draft-type=zvideo 且带 data-draft-id
    /// 封面取内层 img，标题取 data-draft-title 或链接文字。
    private static func findVideoAnchor(
        _ html: String
    ) -> (range: Range<String.Index>, id: String?,
          streams: [VideoStream], cover: String?, title: String?)? {
        var searchFrom = html.startIndex
        while let lt = html[searchFrom...].firstIndex(of: "<") {
            guard let gt = html[lt...].firstIndex(of: ">") else { return nil }
            let inner = String(html[html.index(after: lt)..<gt])
            let parsed = parseTag(inner)
            let afterOpen = html.index(after: gt)
            guard parsed.name == "a", !parsed.isClosing else {
                searchFrom = afterOpen
                continue
            }
            guard let closeStart = html[afterOpen...]
                    .range(of: "</a>", options: .caseInsensitive)?.lowerBound,
                  let closeEnd = html[closeStart...].firstIndex(of: ">")
            else {
                searchFrom = afterOpen
                continue
            }
            let range = lt..<html.index(after: closeEnd)
            let href = parsed.attrs["href"].map(decodeEntities) ?? ""
            let classes = (parsed.attrs["class"] ?? "").lowercased()
            let draftType = (parsed.attrs["data-draft-type"] ?? "")
                .lowercased()
            var id: String?
            var streams: [VideoStream] = []
            var payloadCover: String?
            var payloadTitle: String?
            if let u = URL(string: href),
               let payload = ZhihuLink.directVideoPayload(from: u) {
                streams = payload.streams
                payloadCover = payload.cover
                payloadTitle = payload.title
            } else if let playlist = parsed.attrs["data-playlist"]
                        .map(decodeEntities),
                      let parsedStreams = parsePlaylistJSON(playlist),
                      !parsedStreams.isEmpty {
                streams = parsedStreams
            } else if isDirectStreamURL(href) {
                streams = [VideoStream(url: normalizeImageURL(href))]
            } else {
                id = videoID(fromURL: href)
                if id == nil,
                   classes.contains("video")
                       || draftType == "zvideo" {
                    id = parsed.attrs["data-draft-id"]
                        ?? parsed.attrs["data-zvideo-id"]
                }
            }
            guard id != nil || !streams.isEmpty else {
                searchFrom = range.upperBound
                continue
            }
            let innerHTML = String(html[afterOpen..<closeStart])
            let cover = firstImage(in: innerHTML)?.url ?? payloadCover
            var title = parsed.attrs["data-draft-title"]
                .map(decodeEntities)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if title?.isEmpty != false {
                let text = decodeEntities(stripTags(innerHTML))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let cleaned = text.hasPrefix("▶")
                    ? String(text.dropFirst())
                        .trimmingCharacters(in: .whitespaces)
                    : text
                title = cleaned.isEmpty ? payloadTitle : cleaned
            }
            return (range, id, streams, cover, title)
        }
        return nil
    }

    static func isDirectStreamURL(_ string: String) -> Bool {
        let path = URL(string: string)?.path.lowercased() ?? ""
        return path.hasSuffix(".mp4") || path.hasSuffix(".m3u8")
            || path.hasSuffix(".mov")
    }

    /// data-playlist 属性里的 JSON 数组（url/play_url/width/height/
    /// format/quality），容错解析成直链列表。
    private static func parsePlaylistJSON(
        _ json: String) -> [VideoStream]? {
        guard let data = json.data(using: .utf8),
              let raw = try? JSONSerialization.jsonObject(with: data)
        else { return nil }
        let items: [Any]
        if let arr = raw as? [Any] {
            items = arr
        } else if let dict = raw as? [String: Any] {
            items = Array(dict.values)
        } else {
            return nil
        }
        var out: [VideoStream] = []
        for item in items {
            if let str = item as? String, !str.isEmpty {
                out.append(VideoStream(url: str))
            } else if let dict = item as? [String: Any],
                      let url = (dict["url"] as? String)
                          ?? (dict["play_url"] as? String)
                          ?? (dict["src"] as? String),
                      !url.isEmpty {
                out.append(VideoStream(
                    url: url,
                    width: (dict["width"] as? NSNumber)?.intValue ?? 0,
                    height: (dict["height"] as? NSNumber)?.intValue ?? 0,
                    quality: (dict["format"] as? String)
                        ?? (dict["quality"] as? String)))
            }
        }
        return out
    }

    /// 从 URL 抠 /zvideo/{id}（相对路径也认；/video/ 不是内容页）。
    private static func videoID(fromURL url: String) -> String? {
        let path = URL(string: url)?.path ?? url
        let parts = path.split(separator: "/").map(String.init)
        for (i, part) in parts.enumerated()
        where part == "zvideo" && i + 1 < parts.count {
            let id = parts[i + 1]
            if id.allSatisfy({ $0.isNumber }) { return id }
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

    /// 相对链接补全为知乎站内绝对链接；协议相对补 https。
    static func normalizedLinkURL(_ href: String) -> URL? {
        var s = decodeEntities(href)
            .trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("//") { s = "https:" + s }
        if s.hasPrefix("/") { s = "https://www.zhihu.com" + s }
        return URL(string: s)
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
            if style.small {
                piece.font = ReadingFont.font(.footnote, scale: fontScale,
                                              weight: style.bold ? .bold : .regular)
            }
            if style.underline { piece.underlineStyle = .single }
            if style.strikethrough { piece.strikethroughStyle = .single }
            if style.highlight {
                piece.backgroundColor = Color.yellow.opacity(0.35)
            }
            if style.baseline != 0 {
                piece.baselineOffset = CGFloat(style.baseline)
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
                        if let href = parsed.attrs["href"] {
                            style.link = normalizedLinkURL(href)
                        }
                    }
                case "u", "ins":
                    if parsed.isClosing {
                        style = styleStack.popLast() ?? InlineStyle()
                    } else {
                        styleStack.append(style); style.underline = true
                    }
                case "s", "del", "strike":
                    if parsed.isClosing {
                        style = styleStack.popLast() ?? InlineStyle()
                    } else {
                        styleStack.append(style)
                        style.strikethrough = true
                    }
                case "mark":
                    if parsed.isClosing {
                        style = styleStack.popLast() ?? InlineStyle()
                    } else {
                        styleStack.append(style); style.highlight = true
                    }
                case "sup":
                    if parsed.isClosing {
                        style = styleStack.popLast() ?? InlineStyle()
                    } else {
                        styleStack.append(style)
                        style.baseline = 6; style.small = true
                    }
                case "sub":
                    if parsed.isClosing {
                        style = styleStack.popLast() ?? InlineStyle()
                    } else {
                        styleStack.append(style)
                        style.baseline = -3; style.small = true
                    }
                case "small":
                    if parsed.isClosing {
                        style = styleStack.popLast() ?? InlineStyle()
                    } else {
                        styleStack.append(style); style.small = true
                    }
                case "br":
                    result += AttributedString("\n")
                case "img":
                    // 行内公式图等：alt / data-tex 文本占位，不丢公式
                    let formula = parsed.attrs["data-tex"]
                        ?? parsed.attrs["alt"]
                    if let formula, !formula.isEmpty {
                        var piece = AttributedString(
                            decodeEntities(formula))
                        piece.font = ReadingFont.font(
                            baseStyle, scale: fontScale).italic()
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
        case .video(let id, let streams, let cover, let title):
            // 内嵌视频原地内联播放，不跳转
            InlineVideoView(videoID: id, streams: streams,
                            cover: cover, title: title)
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
