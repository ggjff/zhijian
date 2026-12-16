import ImageIO
import SwiftUI
import UIKit

enum GIFSettingsKeys {
    static let autoplay = "gifAutoplay"
}

/// 已解析的动图帧（NSCache 共享，避免列表里重复解码同一 GIF）。
final class GIFAnimation {
    let frames: [UIImage]
    let durations: [TimeInterval]
    init(frames: [UIImage], durations: [TimeInterval]) {
        self.frames = frames
        self.durations = durations
    }
}

/// GIF 动图：ImageIO 逐帧解码 + 按帧时长循环，零第三方依赖。
/// 数据不是 GIF 时退化为静态图（靠数据头嗅探，不只看 URL 后缀）。
/// 离屏（滚动不可见）/切后台/设置关闭自动播放时暂停，只显示当前帧。
struct AnimatedImageView: View {
    let url: String
    /// 解码降采样上限（长边像素）；正文图 1600，全屏查看可放大。
    var maxPixelSize: Int = 1600
    var placeholderHeight: CGFloat = 180
    /// 全屏查看等不在滚动容器里的场景传 false，避免误判离屏暂停。
    var pausesOffscreen: Bool = true

    @AppStorage(GIFSettingsKeys.autoplay) private var autoplay = true
    @Environment(\.scenePhase) private var scenePhase
    @State private var animation: GIFAnimation?
    @State private var loadedURL: String?
    @State private var frameIndex = 0
    @State private var failed = false
    @State private var isVisible = true

    private var isPlaying: Bool {
        autoplay && (!pausesOffscreen || isVisible)
            && scenePhase == .active
            && (animation?.frames.count ?? 0) > 1
    }

    var body: some View {
        Group {
            if let animation, !animation.frames.isEmpty {
                Image(uiImage: animation.frames[
                    min(frameIndex, animation.frames.count - 1)])
                    .resizable()
                    .scaledToFit()
            } else if failed {
                placeholder(icon: "photo.badge.exclamationmark")
            } else {
                placeholder(icon: nil)
            }
        }
        .onScrollVisibilityChange(threshold: 0.1) { visible in
            isVisible = visible
        }
        .task(id: "\(url)|\(isPlaying)") {
            if loadedURL != url {
                await load()
            }
            await playLoop()
        }
    }

    private func placeholder(icon: String?) -> some View {
        ZStack {
            Color.secondary.opacity(0.12)
            if let icon {
                Image(systemName: icon).foregroundStyle(.secondary)
            } else {
                ProgressView()
            }
        }
        .frame(height: placeholderHeight)
    }

    private func load() async {
        failed = false
        frameIndex = 0
        guard let u = URL(string: url) else {
            failed = true
            loadedURL = url
            return
        }
        let maxPixel = maxPixelSize
        let result = await Task.detached(priority: .userInitiated) {
            await Self.fetchAnimation(url: u, maxPixelSize: maxPixel)
        }.value
        guard !Task.isCancelled else { return }
        if let result {
            animation = result
        } else {
            failed = true
        }
        loadedURL = url
    }

    private func playLoop() async {
        guard isPlaying, let animation else {
            if !autoplay { frameIndex = 0 }
            return
        }
        while !Task.isCancelled {
            let delay = animation.durations[
                min(frameIndex, animation.durations.count - 1)]
            do {
                try await Task.sleep(for: .seconds(delay))
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            frameIndex = (frameIndex + 1) % animation.frames.count
        }
    }

    // MARK: - 下载与解码（后台）

    private static let cache: NSCache<NSString, GIFAnimation> = {
        let c = NSCache<NSString, GIFAnimation>()
        c.totalCostLimit = 64 << 20
        return c
    }()

    /// 帧数上限：超过则抽帧（被抽掉的帧时长累加到保留帧）。
    private static let maxFrames = 100
    /// 数据过大只显示首帧，避免解码爆内存。
    private static let maxDataBytes = 25 << 20
    /// 全部帧总像素预算，超过则进一步降采样。
    private static let maxTotalPixels = 80_000_000

    private static func fetchAnimation(url: URL,
                                       maxPixelSize: Int) async
        -> GIFAnimation? {
        let key = "\(url.absoluteString)|\(maxPixelSize)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        guard let (data, _) = try? await URLSession.shared.data(from: url),
              !data.isEmpty else { return nil }
        guard let animation = decode(data: data, maxPixelSize: maxPixelSize)
        else { return nil }
        let cost = animation.frames.reduce(0) { sum, image in
            sum + Int(image.size.width * image.size.height) * 4
        }
        cache.setObject(animation, forKey: key, cost: cost)
        return animation
    }

    private static func decode(data: Data, maxPixelSize: Int)
        -> GIFAnimation? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil)
        else { return nil }
        let count = CGImageSourceGetCount(source)
        guard count > 0 else { return nil }
        let isGIF = data.count >= 4
            && data.prefix(4).elementsEqual(Array("GIF8".utf8))

        // 非 GIF 或数据过大：只取首帧静态显示。
        guard isGIF, count > 1, data.count <= maxDataBytes else {
            guard let image = frameImage(source, index: 0,
                                         maxPixelSize: maxPixelSize)
            else { return nil }
            return GIFAnimation(frames: [image], durations: [0])
        }

        // 按总像素预算决定实际降采样尺寸。
        var pixelLimit = maxPixelSize
        if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)
            as NSDictionary?,
           let w = (props[kCGImagePropertyPixelWidth as String]
                    as? NSNumber)?.intValue,
           let h = (props[kCGImagePropertyPixelHeight as String]
                    as? NSNumber)?.intValue, w > 0, h > 0 {
            let longest = max(w, h)
            let scale = min(1.0, Double(maxPixelSize) / Double(longest))
            let perFrame = Double(w) * Double(h) * scale * scale
            let kept = min(count, maxFrames)
            if perFrame * Double(kept) > Double(maxTotalPixels) {
                let shrink = (Double(maxTotalPixels)
                              / (perFrame * Double(kept))).squareRoot()
                pixelLimit = max(240, Int(Double(maxPixelSize) * shrink))
            }
        }

        let stride = max(1, (count + maxFrames - 1) / maxFrames)
        var frames: [UIImage] = []
        var durations: [TimeInterval] = []
        var index = 0
        while index < count {
            // 本帧时长 = 被抽掉的后续帧时长之和，保持总时长不变。
            var delay: TimeInterval = 0
            for skipped in index..<min(index + stride, count) {
                delay += frameDelay(source, index: skipped)
            }
            if let image = frameImage(source, index: index,
                                      maxPixelSize: pixelLimit) {
                frames.append(image)
                durations.append(max(delay, 0.02))
            }
            index += stride
        }
        guard !frames.isEmpty else { return nil }
        if frames.count == 1 { durations = [0] }
        return GIFAnimation(frames: frames, durations: durations)
    }

    private static func frameImage(_ source: CGImageSource, index: Int,
                                   maxPixelSize: Int) -> UIImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        if let cg = CGImageSourceCreateThumbnailAtIndex(
            source, index, options as CFDictionary) {
            return UIImage(cgImage: cg)
        }
        if let cg = CGImageSourceCreateImageAtIndex(source, index, nil) {
            return UIImage(cgImage: cg)
        }
        return nil
    }

    private static func frameDelay(_ source: CGImageSource,
                                   index: Int) -> TimeInterval {
        guard let props = CGImageSourceCopyPropertiesAtIndex(
                source, index, nil) as NSDictionary?,
              let gif = props[kCGImagePropertyGIFDictionary as String]
                as? NSDictionary else {
            return 0.1
        }
        let delay = (gif[kCGImagePropertyGIFUnclampedDelayTime as String]
                     as? NSNumber)?.doubleValue
            ?? (gif[kCGImagePropertyGIFDelayTime as String]
                as? NSNumber)?.doubleValue
            ?? 0.1
        // 过小的 delay 按浏览器惯例抬到 0.1s，避免快到看不清还吃 CPU。
        return delay < 0.02 ? 0.1 : min(delay, 5)
    }
}
