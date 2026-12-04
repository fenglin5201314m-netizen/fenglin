import Foundation

@main
struct ConversationTests {
    static func main() throws {
        var checks = 0
        func expect(_ condition: @autoclosure () -> Bool) {
            precondition(condition()); checks += 1
        }
        let original = [ChatMessage(role: "user", content: "  写一个\n小工具  "),
                        ChatMessage(role: "assistant", content: "已收到需求")]
        var archive = ConversationArchive(legacyMessages: original)
        expect(archive.activeMessages.count == 2)
        expect(archive.summaries.first?.title == "写一个 小工具")
        let firstID = archive.activeID
        try archive.create()
        expect(archive.activeID != firstID)
        expect(archive.activeMessages.isEmpty)
        let secondID = archive.activeID
        try archive.updateCurrent([ChatMessage(role: "user", content: "第二个任务")])
        try archive.select(firstID)
        expect(archive.activeMessages.map(\.content) == original.map(\.content))
        try archive.select(secondID)
        expect(archive.activeMessages.first?.content == "第二个任务")
        let encoded = try JSONEncoder().encode(archive)
        let decoded = try JSONDecoder().decode(ConversationArchive.self, from: encoded).validated()
        expect(decoded.activeID == secondID)
        expect(decoded.conversations.count == 2)
        var malformed = decoded
        malformed.conversations.append(malformed.conversations[0])
        do { _ = try malformed.validated(); preconditionFailure("duplicate IDs accepted") }
        catch { checks += 1 }
        var missing = decoded
        missing.activeID = UUID()
        do { _ = try missing.validated(); preconditionFailure("missing active accepted") }
        catch { checks += 1 }
        while archive.conversations.count < ConversationArchive.maximumSessions { try archive.create() }
        let preserved = archive.conversations.count
        do { try archive.create(); preconditionFailure("session limit ignored") }
        catch { checks += 1 }
        expect(archive.conversations.count == preserved)
        try archive.select(firstID)
        expect(archive.activeMessages.count == 2)
        let long = String(repeating: "中", count: 100)
        expect(ConversationArchive.title(for: [ChatMessage(role: "user", content: long)]).count == 40)
        expect(ConversationArchive.title(for: []).isEmpty == false)
        print("conversations: \(checks) assertions PASS")
    }
}
