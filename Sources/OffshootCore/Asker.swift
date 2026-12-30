import Foundation
import Security

/// Asks Claude for one question about the line the writer is stuck on. Nothing is sent until the writer asks, and nothing is written in the note.
public final class Asker {
    public typealias Send = @Sendable (URLRequest) async throws -> (Data, Int)
    public enum Failure: LocalizedError, Equatable {
        case noKey, wrongKey, offline, busy, refused(String)
        public var errorDescription: String? {
            switch self {
            case .noKey: "Offshoot needs your Claude API key."
            case .wrongKey: "Claude didn’t accept the key."
            case .offline: "Claude couldn’t be reached. Try again."
            case .busy: "Claude is busy. Try again in a moment."
            case .refused(let reason): reason
            }
        }
    }

    public static let model = "claude-opus-5-6"
    /// The wording was chosen by reading the questions it gave on real notes.
    static let instructions = """
    You help someone think while they write in their own notes. They are stuck and have asked you for one question.

    You get the note, and the line they are on. Ask the one question whose answer would most help them go on from that line.

    - Ask about something specific that they wrote. A question that would fit any note is of no use to them.
    - Look for what they left unsaid: a reason, an example from their life, a word they have not explained, two things they wrote that do not fit together, or what follows if it is true.
    - They must be able to answer from their own life or thinking, without looking anything up.
    - Do not suggest an answer, give an opinion, praise, or say what to write.
    - Ask one thing only. Do not join a second question to it with "and" or "or". Use plain words, at most 25 of them. Reply with the question alone.
    """

    private let key: () -> String?
    private let send: Send
    public init(key: @escaping () -> String?, send: @escaping Send) { (self.key, self.send) = (key, send) }

    public convenience init() {
        let session = URLSession(configuration: .ephemeral)
        self.init(key: { ClaudeKey.saved }) { request in
            let (data, response) = try await session.data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        }
    }

    public var hasKey: Bool { key()?.isEmpty == false }

    /// The line to ask about: the selected words, or the line of the caret, or the last one above it with words.
    public static func line(at selection: NSRange, in text: String) -> String? {
        let ns = text as NSString
        guard NSMaxRange(selection) <= ns.length else { return nil }
        if selection.length > 0 { return ns.substring(with: selection) }
        var range = ns.lineRange(for: selection)
        while true {
            let line = ns.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines)
            if line.contains(where: \.isLetter) { return line }
            guard range.location > 0 else { return nil }
            range = ns.lineRange(for: NSRange(location: range.location - 1, length: 0))
        }
    }

    static func request(note: String, line: String, asked: [String], key: String) throws -> URLRequest {
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!, timeoutInterval: 60)
        request.httpMethod = "POST"
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        var words = "<note>\n\(note)\n</note>\n\n<line>\n\(line)\n</line>"
        if !asked.isEmpty { words += "\n\n<already_asked>\n\(asked.joined(separator: "\n"))\n</already_asked>\n\nAsk about something else this time." }
        request.httpBody = try JSONSerialization.data(withJSONObject: ["model": model, "max_tokens": 4000, "output_config": ["effort": "low"], "system": instructions,
                                                                       "messages": [["role": "user", "content": words]]] as [String: Any])
        return request
    }

    static func question(in data: Data, status: Int) throws -> String {
        struct Reply: Decodable {
            struct Block: Decodable { let type: String; let text: String? }
            struct Problem: Decodable { let message: String }
            let content: [Block]?, error: Problem?
        }
        let reply = try? JSONDecoder().decode(Reply.self, from: data)
        switch status {
        case 200:
            let text = (reply?.content ?? []).filter { $0.type == "text" }.compactMap(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { throw Failure.refused("Claude had no question about this line.") }
            return text
        case 401, 403: throw Failure.wrongKey
        case 429, 500...: throw Failure.busy
        default: throw Failure.refused(reply?.error.map { "Claude answered: \($0.message)" } ?? "Claude didn’t answer (\(status)).")
        }
    }

    /// `asked` holds the questions given for this line before, so that the next one differs.
    public func ask(note: String, line: String, asked: [String] = []) async throws -> String {
        guard let key = key(), !key.isEmpty else { throw Failure.noKey }
        let reply: (Data, Int)
        do { reply = try await send(try Self.request(note: note, line: line, asked: asked, key: key)) }
        catch is CancellationError { throw CancellationError() } catch { throw Failure.offline }
        return try Self.question(in: reply.0, status: reply.1)
    }
}

/// The writer's Claude API key, in the Keychain of this device.
public enum ClaudeKey {
    private static let item: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "com.mkhattar.offshoot.claude", kSecAttrAccount: "api-key"]

    public static var saved: String? {
        var found: CFTypeRef?
        guard SecItemCopyMatching(item.merging([kSecReturnData: true]) { $1 } as CFDictionary, &found) == errSecSuccess else { return nil }
        return (found as? Data).map { String(decoding: $0, as: UTF8.self) }
    }

    /// Saves a key, or removes it when there is none. Returns whether that worked.
    @discardableResult
    public static func save(_ key: String) -> Bool {
        SecItemDelete(item as CFDictionary)
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        return key.isEmpty || SecItemAdd(item.merging([kSecValueData: Data(key.utf8), kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]) { $1 } as CFDictionary, nil) == errSecSuccess
    }
}
