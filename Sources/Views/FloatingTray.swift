import SwiftUI

/// 浮窗条目：暂存的回答（标题+作者+id），本地持久化。
struct TrayItem: Codable, Identifiable, Equatable {
    var id: String { "answer-\(answerID)" }
    let answerID: String
    let title: String
    let authorName: String
    /// 回答封面图（列表缩略图预览；旧条目无此字段）。
    let thumbnail: String?
    let addedAt: Date
}

/// 浮窗暂存：回答页胶囊「更多」里加入，全局浮窗按钮点开列表，
/// 点条目重新打开回答。重启保留（UserDefaults JSON）。
@Observable
final class FloatingTrayStore {
    static let shared = FloatingTrayStore()
    private(set) var items: [TrayItem] = []
    /// 是否在设置二级页（通用/外观/内容）：浮窗按钮不显示。
    var settingsActive = false
    private let key = "floatingTrayItems"

    private init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let decoded = try? JSONDecoder().decode(
               [TrayItem].self, from: data) {
            items = decoded
        }
    }

    func contains(answerID: String) -> Bool {
        items.contains { $0.answerID == answerID }
    }

    /// 加入浮窗（已在则移到最前），返回是否新加入。
    @discardableResult
    func add(answerID: String, title: String,
             authorName: String, thumbnail: String? = nil) -> Bool {
        let existed = contains(answerID: answerID)
        items.removeAll { $0.answerID == answerID }
        items.insert(TrayItem(answerID: answerID, title: title,
                              authorName: authorName,
                              thumbnail: thumbnail,
                              addedAt: Date()), at: 0)
        save()
        return !existed
    }

    func remove(answerID: String) {
        items.removeAll { $0.answerID == answerID }
        save()
    }

    func clear() {
        items = []
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(items) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

/// 全局浮窗按钮：有暂存条目时显示，带数量角标，可拖动贴边、记住位置；
/// 平时吸附在屏幕边缘只露出一半，拖动时滑出，松手再吸回去。
struct FloatingTrayButton: View {
    var store = FloatingTrayStore.shared
    @State private var showPanel = false
    @AppStorage("trayButtonX") private var buttonX = -1.0
    @AppStorage("trayButtonY") private var buttonY = -1.0
    @State private var drag: CGSize = .zero
    @State private var dragged = false
    /// 平时吸附边缘只露一半；拖动中滑出完整按钮。
    @State private var docked = true
    /// 拖动起点中心（含吸附偏移），拖动中位置=起点+位移，严格跟手。
    @State private var dragStart: CGPoint?

    var body: some View {
        GeometryReader { geo in
            if !store.items.isEmpty && !store.settingsActive {
                let baseX: CGFloat = buttonX < 0
                    ? geo.size.width - 40 : CGFloat(buttonX)
                let baseY: CGFloat = buttonY < 0
                    ? geo.size.height - 170 : CGFloat(buttonY)
                let isRight = baseX > geo.size.width / 2
                let dockOffset: CGFloat = docked
                    ? (isRight ? 38 : -38) : 0
                Button {
                    if !dragged { showPanel = true }
                } label: {
                    Image(systemName: "rectangle.stack")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 48, height: 48)
                        .glassCircle()
                        .shadow(color: .black.opacity(0.18),
                                radius: 6, y: 2)
                        .contentShape(Rectangle())
                }
                .buttonStyle(AccentPressStyle())
                .accessibilityLabel("浮窗，\(store.items.count) 条")
                .position(
                    x: (dragStart?.x ?? baseX + dockOffset)
                        + drag.width,
                    y: (dragStart?.y ?? baseY) + drag.height)
                .simultaneousGesture(
                    DragGesture(minimumDistance: 4,
                                coordinateSpace: .global)
                        .onChanged {
                            if dragStart == nil {
                                dragStart = CGPoint(
                                    x: baseX + dockOffset, y: baseY)
                                docked = false
                            }
                            drag = $0.translation
                        }
                        .onEnded { value in
                            dragged = true
                            let start = dragStart
                                ?? CGPoint(x: baseX, y: baseY)
                            let x = start.x + value.translation.width
                            let y = min(max(start.y
                                            + value.translation.height,
                                            80),
                                        geo.size.height - 80)
                            // 贴最近的左右边，动画滑过去再吸附露一半
                            withAnimation(.easeInOut(duration: 0.25)) {
                                buttonX = Double(
                                    x < geo.size.width / 2
                                        ? 40 : geo.size.width - 40)
                                buttonY = Double(y)
                                dragStart = nil
                                drag = .zero
                            }
                            DispatchQueue.main.asyncAfter(
                                deadline: .now() + 0.1) {
                                dragged = false
                            }
                            DispatchQueue.main.asyncAfter(
                                deadline: .now() + 0.6) {
                                withAnimation(
                                    .easeInOut(duration: 0.25)) {
                                    docked = true
                                }
                            }
                        })
            }
        }
        .sheet(isPresented: $showPanel) {
            FloatingTrayPanel()
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }
}

/// 浮窗列表：点条目打开回答（条目保留），左滑删除，右上角清空。
struct FloatingTrayPanel: View {
    var store = FloatingTrayStore.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(store.items) { item in
                    Button {
                        dismiss()
                        // 等面板收起再跳转，避免导航被面板吞掉
                        DispatchQueue.main.asyncAfter(
                            deadline: .now() + 0.35) {
                            NotificationCenter.default.post(
                                name: .zhijianOpenRoute,
                                object: Route.answer(
                                    id: item.answerID,
                                    title: item.title,
                                    context: nil))
                        }
                    } label: {
                        HStack(spacing: 10) {
                            if let thumb = item.thumbnail,
                               !thumb.isEmpty,
                               let url = URL(string: thumb) {
                                AsyncImage(url: url) { image in
                                    image.resizable()
                                        .scaledToFill()
                                } placeholder: {
                                    Color.secondary.opacity(0.15)
                                }
                                .frame(width: 64, height: 48)
                                .clipShape(RoundedRectangle(
                                    cornerRadius: 6))
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.title)
                                    .font(.subheadline)
                                    .foregroundStyle(.primary)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                                if !item.authorName.isEmpty {
                                    Text("\(item.authorName)的回答")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .cardRowStyle()
                }
                .onDelete { offsets in
                    for offset in offsets {
                        store.remove(
                            answerID: store.items[offset].answerID)
                    }
                }
            }
            .cardListStyle()
            .navigationTitle("浮窗")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("清空") {
                        store.clear()
                        dismiss()
                    }
                }
            }
        }
    }
}
