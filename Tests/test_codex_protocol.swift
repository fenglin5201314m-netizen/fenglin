import Foundation

// Run from LocalAgent/:
// mkdir -p Build
// swiftc -swift-version 5 -parse-as-library Core/CodexProtocol.swift \
//   Tests/test_codex_protocol.swift -o Build/test-codex && Build/test-codex
@main
struct CodexProtocolTests {
    static var checks = 0
    static func check(_ value: Bool, _ message: String) {
        checks += 1
        precondition(value, message)
    }
    static func rejects(_ message: String, _ expected: CodexProtocolError? = nil,
                        _ operation: () throws -> Void) {
        do { try operation(); preconditionFailure("Accepted: " + message) }
        catch {
            checks += 1
            if let expected = expected {
                precondition((error as? CodexProtocolError) == expected, message)
            }
        }
    }
    static func decode(_ text: String) throws -> CodexEnvelope {
        let decoder = CodexLineDecoder()
        let result = try decoder.append(Data((text + "\n").utf8))
        try decoder.finish()
        return result[0]
    }
    static func object(_ e: CodexEnvelope) throws -> [String: JSONValue] {
        let encoded = try e.encodedLine()
        guard case .object(let o) = try JSONDecoder().decode(JSONValue.self, from: encoded) else {
            preconditionFailure("object expected")
        }
        check(encoded.last == 0x0A, "LF framing")
        check(o["jsonrpc"] == nil, "official format does not require jsonrpc")
        check(try decode(String(decoding: encoded.dropLast(), as: UTF8.self)) == e, "envelope roundtrip")
        return o
    }
    static func params(_ e: CodexEnvelope, _ method: String) throws -> [String: JSONValue] {
        let o = try object(e)
        check(o["method"] == .string(method), "method " + method)
        guard case .object(let p)? = o["params"] else { preconditionFailure("params expected") }
        return p
    }
    static func main() throws {
        let value: JSONValue = .object([
            "null": .null, "bool": .bool(true), "int": .integer(Int64.max),
            "min": .integer(Int64.min), "float": .number(1.25),
            "array": .array([.string("汉字🦊"), .bool(false)])
        ])
        let encoded = try JSONEncoder().encode(value)
        check(try JSONDecoder().decode(JSONValue.self, from: encoded) == value, "typed JSON roundtrip")
        rejects("nonfinite JSON") { _ = try JSONEncoder().encode(JSONValue.number(.infinity)) }
        check(try decode("{\"id\":1,\"method\":\"x\",\"params\":null}") ==
              .request(id: .integer(1), method: "x", params: .null), "request")
        check(try decode("{\"method\":\"thread/started\",\"params\":{\"unknown\":true}}") ==
              .notification(method: "thread/started", params: .object(["unknown": .bool(true)])), "notification")
        check(try decode("{\"id\":\"r\",\"result\":null}") ==
              .response(id: .string("r"), result: .null), "null response")
        check(try decode("{\"id\":-1,\"error\":{\"code\":-32601,\"message\":\"unknown\",\"data\":null}}") ==
              .failure(id: .integer(-1), error: CodexRPCError(code: -32601, message: "unknown", data: .null)), "error")
        _ = try decode("{\"jsonrpc\":\"2.0\",\"id\":1,\"result\":{}}")
        for bad in ["[]", "null", "{}", "{\"id\":null,\"result\":1}",
                    "{\"id\":true,\"result\":1}", "{\"id\":1.5,\"result\":1}",
                    "{\"id\":1,\"result\":1,\"error\":{}}", "{\"method\":3}",
                    "{\"method\":\"x\",\"result\":1}", "{\"id\":1}",
                    "{\"id\":1,\"error\":{\"code\":1.5,\"message\":\"x\"}}",
                    "{\"method\":\"x\",\"jsonrpc\":\"1.0\"}", "not JSON", ""] {
            rejects("bad envelope") { _ = try decode(bad) }
        }

        let cwd = try CodexWorkingDirectory("/tmp/project")
        let thread = try CodexIdentifier("thread-1")
        let turn = try CodexIdentifier("turn-1")
        let client = CodexClientInfo(name: try CodexIdentifier("local_agent"),
                                     version: try CodexIdentifier("0.1"))
        let initParams = try params(CodexProtocol.initialize(id: .integer(1), client: client), "initialize")
        check(initParams["clientInfo"] == .object(["name": .string("local_agent"), "version": .string("0.1")]), "clientInfo")
        check(initParams["capabilities"] == .object(["experimentalApi": .bool(false)]), "capabilities")
        check(try object(CodexProtocol.initialized()) == ["method": .string("initialized")], "initialized")
        let start = try params(CodexProtocol.threadStart(id: .integer(2), cwd: cwd), "thread/start")
        check(start == ["cwd": .string(cwd.path), "approvalPolicy": .string("untrusted"),
                        "sandbox": .string("read-only")], "thread defaults")
        let resume = try params(CodexProtocol.threadResume(id: .integer(3), threadID: thread, cwd: cwd,
                                                          approval: .onRequest), "thread/resume")
        check(resume["threadId"] == .string(thread.value), "resume requires threadId")
        check(resume["approvalPolicy"] == .string("on-request"), "approval spelling")
        check(resume["sandbox"] == .string("read-only"), "resume does not inherit elevated sandbox")
        let list = try params(CodexProtocol.threadList(id: .string("list"), limit: UInt32.max,
                                                      cursor: try CodexIdentifier("opaque"), archived: true), "thread/list")
        check(list["limit"] == .integer(4294967295), "uint32 limit")
        check(list["cursor"] == .string("opaque") && list["archived"] == .bool(true), "list filters")
        let input = try CodexTextInput("Explain this code\n不要执行")
        let turnParams = try params(CodexProtocol.turnStart(id: .integer(4), threadID: thread, cwd: cwd, input: input), "turn/start")
        check(turnParams["threadId"] == .string(thread.value), "turn requires threadId")
        check(turnParams["sandbox"] == nil, "turn does not use thread sandbox string")
        check(turnParams["sandboxPolicy"] == .object(["type": .string("readOnly"), "networkAccess": .bool(false)]), "turn readOnly policy")
        check(turnParams["input"] == .array([.object(["type": .string("text"), "text": .string(input.text),
                                                       "text_elements": .array([])])]), "official text input")
        let interrupt = try params(CodexProtocol.turnInterrupt(id: .integer(5), threadID: thread, turnID: turn), "turn/interrupt")
        check(interrupt == ["threadId": .string(thread.value), "turnId": .string(turn.value)], "interrupt required fields")
        check(!CodexProtocol.runtimeIntegrationAvailable, "not a working engine")
        rejects("relative cwd") { _ = try CodexWorkingDirectory("relative") }
        rejects("NUL cwd") { _ = try CodexWorkingDirectory("/tmp/\0x") }
        rejects("blank id") { _ = try CodexIdentifier(" \n") }
        rejects("control id") { _ = try CodexIdentifier("a\nb") }
        rejects("blank input") { _ = try CodexTextInput("\n ") }
        rejects("oversized input") { _ = try CodexTextInput(String(repeating: "a", count: 128 * 1024 + 1)) }
        try approvals()
        try framing()
        print("PASS Codex 0.174.0 protocol foundation (\(checks) checks; no runtime integration)")
    }

    static func approvals() throws {
        for kind in ["command", "writeStdin", "humanCommand", "future-unknown-kind"] {
            let request = CodexEnvelope.request(id: .string("callback-" + kind),
                method: "item/commandExecution/requestApproval", params: .object([
                    "threadId": .string("t"), "turnId": .string("u"), "itemId": .string("i"),
                    "startedAtMs": .integer(1), "kind": .string(kind),
                    "approvalId": .string("opaque-callback"), "command": .null,
                    "proposedExecpolicyAmendment": .array([.string("unknown")])
                ]))
            let denial = try CodexProtocol.denyServerRequest(request)
            check(denial == .response(id: .string("callback-" + kind),
                                     result: .object(["decision": .string("decline")])), "deny every command kind")
            _ = try object(denial)
        }
        let file = CodexEnvelope.request(id: .integer(10), method: "item/fileChange/requestApproval", params: nil)
        check(try CodexProtocol.denyServerRequest(file) == .response(id: .integer(10),
              result: .object(["decision": .string("decline")])), "deny even uninterpreted file params")
        for method in ["execCommandApproval", "applyPatchApproval"] {
            let denial = try CodexProtocol.denyServerRequest(.request(id: .integer(11), method: method, params: nil))
            check(denial == .response(id: .integer(11), result: .object([
                "decision": .object(["denied": .object(["rejection": .string("Unsupported by protocol-only client")])])
            ])), "legacy denial union")
            _ = try object(denial)
        }
        for method in ["item/permissions/requestApproval", "unknown/future/method"] {
            let reply = try CodexProtocol.denyServerRequest(.request(id: .integer(12), method: method, params: nil))
            check(reply == .failure(id: .integer(12), error: CodexRPCError(code: -32601,
                  message: "Unsupported server request")), "unknown result schema -> method error")
            _ = try object(reply)
        }
        rejects("notification is not approval request", .invalidEnvelope) {
            _ = try CodexProtocol.denyServerRequest(.notification(method: "anything", params: nil))
        }
    }

    static func framing() throws {
        let wire = try CodexEnvelope.notification(method: "汉字🦊", params: .null).encodedLine()
        let d = CodexLineDecoder()
        var received: [CodexEnvelope] = []
        for byte in wire { received += try d.append(Data([byte])) }
        check(received == [.notification(method: "汉字🦊", params: .null)], "split UTF8 byte boundaries")
        try d.finish()
        check(d.totalBytes == wire.count, "byte accounting")
        check(try CodexLineDecoder().append(wire + wire).count == 2, "coalesced lines")
        check(try decode("{\"method\":\"x\"}\r") == .notification(method: "x", params: nil), "CRLF")
        let badUTF8 = CodexLineDecoder()
        rejects("invalid UTF8", .malformedUTF8) {
            _ = try badUTF8.append(Data([0x7B, 0xFF, 0x7D, 0x0A]))
        }
        rejects("failed decoder cannot resume", .decoderFailed) { _ = try badUTF8.append(wire) }
        let truncated = CodexLineDecoder()
        _ = try truncated.append(Data([0x7B]))
        rejects("EOF is not a frame delimiter", .incompleteLine) { try truncated.finish() }
        rejects("failure sticky at EOF", .decoderFailed) { try truncated.finish() }

        let prefix = "{\"method\":\""
        let suffix = "\"}"
        let max = CodexLineDecoder.maximumLineBytes
        let exact = prefix + String(repeating: "x", count: max - prefix.utf8.count - suffix.utf8.count) + suffix
        let boundary = CodexLineDecoder()
        check(try boundary.append(Data(exact.utf8)).isEmpty, "accept exactly 256KiB before LF")
        check(try boundary.append(Data([10])).count == 1, "parse exact 256KiB line")
        try boundary.finish()
        let overflow = CodexLineDecoder()
        _ = try overflow.append(Data(repeating: 32, count: max))
        rejects("reject next byte before line growth", .lineTooLarge) {
            _ = try overflow.append(Data([32]))
        }
        rejects("single oversized chunk line", .lineTooLarge) {
            _ = try CodexLineDecoder().append(Data(repeating: 32, count: max + 1))
        }
        rejects("outbound oversized line", .lineTooLarge) {
            _ = try CodexEnvelope.notification(method: String(repeating: "a", count: max), params: nil).encodedLine()
        }
        let total = CodexLineDecoder.maximumStreamBytes
        let stream = CodexLineDecoder()
        // 32 complete frames, each exactly 256KiB INCLUDING LF -> exactly 8MiB.
        let segment = Data((prefix + String(repeating: "x", count: max - 1 - prefix.utf8.count - suffix.utf8.count) + suffix + "\n").utf8)
        for _ in 0..<32 { check(try stream.append(segment).count == 1, "bounded multi-frame stream") }
        check(stream.totalBytes == total, "accept exactly 8MiB")
        rejects("8MiB plus one byte", .streamTooLarge) { _ = try stream.append(Data([10])) }
        let tooBig = CodexLineDecoder()
        rejects("reject whole input count before buffering", .streamTooLarge) {
            _ = try tooBig.append(Data(repeating: 0, count: total + 1))
        }
        check(tooBig.totalBytes == 0, "oversized chunk not accounted or copied")
    }
}
