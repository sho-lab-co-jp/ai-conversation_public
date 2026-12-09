import SwiftUI

/// たまった会話の一覧。選ぶと、その会話を開いて続きから話せる。
struct HistoryView: View {
    let engine: ConversationEngine
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if engine.conversations.isEmpty {
                    ContentUnavailableView(
                        "履歴はまだありません",
                        systemImage: "clock",
                        description: Text("会話すると、ここに残ります。")
                    )
                } else {
                    List {
                        ForEach(engine.conversations) { conversation in
                            Button {
                                Task {
                                    await engine.openConversation(id: conversation.id)
                                    dismiss()
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(alignment: .firstTextBaseline) {
                                        Text(conversation.title)
                                            .font(.body.weight(.medium))
                                            .foregroundStyle(.primary)
                                            .lineLimit(2)
                                            .multilineTextAlignment(.leading)
                                        Spacer(minLength: 8)
                                        if conversation.id == engine.currentConversationID {
                                            Text("表示中")
                                                .font(.caption2.weight(.medium))
                                                .foregroundStyle(Theme.listening)
                                        }
                                    }
                                    HStack(alignment: .firstTextBaseline) {
                                        Text(conversation.updatedAt.formatted(date: .abbreviated, time: .shortened))
                                        Spacer(minLength: 8)
                                        if let cost = conversation.usage.costLabel {
                                            Text(cost)
                                                .font(.caption2)
                                                .foregroundStyle(.tertiary)
                                        }
                                    }
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                }
                                .padding(.vertical, 4)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("削除", role: .destructive) {
                                    Task { await engine.deleteConversation(id: conversation.id) }
                                }
                            }
                        }
                        .onDelete { offsets in
                            let ids = offsets.map { engine.conversations[$0].id }
                            Task {
                                for id in ids { await engine.deleteConversation(id: id) }
                            }
                        }
                    }
                }
            }
            .navigationTitle("会話の履歴")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("閉じる") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("新しい会話", systemImage: "plus") {
                        Task {
                            await engine.beginNewConversation()
                            dismiss()
                        }
                    }
                }
            }
        }
        .memoryFootprint()
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 520)
        #endif
    }
}
