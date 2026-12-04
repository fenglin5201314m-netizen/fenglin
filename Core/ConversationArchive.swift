import Foundation

struct ChatSessionSummary: Identifiable, Sendable {
    let id: UUID
    let title: String
    let updatedAt: Date
}
struct SavedConversation: Codable, Sendable {
    var id: UUID
    var title: String
    var updatedAt: Date
    var messages: [ChatMessage]
}
struct ConversationArchive: Codable, Sendable {
    var formatVersion = 1
    var activeID: UUID
    var conversations: [SavedConversation]

    static let maximumSessions = 50
    static let maximumBytes = 80 * 1024 * 1024
    init(legacyMessages: [ChatMessage] = []) {
        let first = SavedConversation(id: UUID(), title: Self.title(for: legacyMessages),
            updatedAt: Date(), messages: legacyMessages)
        activeID = first.id; conversations = [first]
    }
    static func title(for messages: [ChatMessage]) -> String {
        guard let text = messages.first(where: { $0.role == "user" })?.content else { return "新会话" }
        let plain = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return plain.isEmpty ? "新会话" : String(plain.prefix(40))
    }
    var activeMessages: [ChatMessage] { conversations.first(where: { $0.id == activeID })?.messages ?? [] }
    var summaries: [ChatSessionSummary] {
        conversations.map { ChatSessionSummary(id: $0.id, title: $0.title, updatedAt: $0.updatedAt) }
            .sorted { $0.updatedAt > $1.updatedAt }
    }
    mutating func updateCurrent(_ messages: [ChatMessage]) throws {
        guard let index = conversations.firstIndex(where: { $0.id == activeID }) else {
            throw AgentFailure.message("当前会话索引失效，未覆盖历史记录。")
        }
        conversations[index].messages = messages
        conversations[index].title = Self.title(for: messages)
        conversations[index].updatedAt = Date()
    }
    mutating func create() throws {
        guard conversations.count < Self.maximumSessions else {
            throw AgentFailure.message("已达到 50 个会话上限；本版不会自动删除旧记录。")
        }
        let fresh = SavedConversation(id: UUID(), title: "新会话", updatedAt: Date(), messages: [])
        conversations.append(fresh); activeID = fresh.id
    }
    mutating func select(_ id: UUID) throws {
        guard conversations.contains(where: { $0.id == id }) else { throw AgentFailure.message("会话不存在。") }
        activeID = id
    }
    func validated() throws -> Self {
        guard formatVersion == 1, !conversations.isEmpty,
              conversations.count <= Self.maximumSessions,
              Set(conversations.map(\.id)).count == conversations.count,
              conversations.contains(where: { $0.id == activeID }),
              conversations.allSatisfy({ $0.messages.count <= 5000 && $0.title.utf8.count <= 1024 &&
                  $0.messages.allSatisfy({ ["user", "assistant"].contains($0.role) && $0.content.utf8.count <= 2 * 1024 * 1024 }) }) else {
            throw AgentFailure.message("会话历史格式不受支持，未覆盖原记录。")
        }
        return self
    }
}
