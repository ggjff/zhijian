import SwiftUI

/// 浏览历史：本地记录，最新在前，可删单条/清空。
struct HistoryView: View {
    @Environment(\.pushRoute) private var push
    @State private var entries: [HistoryEntry] = []
    @State private var showClearConfirm = false

    var body: some View {
        Group {
            if entries.isEmpty {
                EmptyStateView(text: "暂无浏览历史")
            } else {
                List {
                    ForEach(entries) { entry in
                        Button {
                            push(entry.route)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(entry.title)
                                    .font(.headline)
                                    .multilineTextAlignment(.leading)
                                    .lineLimit(2)
                                HStack(spacing: 8) {
                                    Text(entry.kindLabel)
                                    if let author = entry.authorName,
                                       !author.isEmpty {
                                        Text(author)
                                    }
                                    Text(Format.time(Int(entry.viewedAt)))
                                }
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 4)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .cardRowStyle()
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                BrowseHistory.remove(id: entry.id)
                                entries.removeAll { $0.id == entry.id }
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                }
                .cardListStyle()
            }
        }
        .cardPageBackground()
        .navigationTitle("浏览历史")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !entries.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("清空") { showClearConfirm = true }
                }
            }
        }
        .confirmationDialog("清空浏览历史？",
                            isPresented: $showClearConfirm,
                            titleVisibility: .visible) {
            Button("清空", role: .destructive) {
                BrowseHistory.clear()
                entries = []
            }
            Button("取消", role: .cancel) {}
        }
        .onAppear { entries = BrowseHistory.load() }
    }
}
