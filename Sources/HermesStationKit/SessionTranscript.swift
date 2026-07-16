import Foundation

public struct SessionTranscript: Decodable, Sendable {
    public let sessionId: String
    public let model: String?
    public let systemPrompt: String?
    public let messages: [TranscriptMessage]

    enum CodingKeys: String, CodingKey {
        case sessionId = "session_id"
        case model
        case systemPrompt = "system_prompt"
        case messages
    }
}

extension SessionTranscript {
    public var searchableText: String {
        ([systemPrompt] + messages.map(\.searchableText))
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }
}

public struct TranscriptMessage: Decodable, Identifiable, Sendable {
    public let id = UUID()
    public let role: String
    public let content: String?
    public let reasoning: String?
    public let toolCalls: [TranscriptToolCall]?
    public let toolCallId: String?
    public let finishReason: String?

    enum CodingKeys: String, CodingKey {
        case role
        case content
        case reasoning
        case toolCalls = "tool_calls"
        case toolCallId = "tool_call_id"
        case finishReason = "finish_reason"
    }
}

extension TranscriptMessage {
    public var searchableText: String? {
        let parts = [
            content,
            reasoning,
            toolCalls?.map(\.searchableText).joined(separator: "\n"),
            toolCallId,
            finishReason,
        ]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        guard !parts.isEmpty else { return nil }
        return parts.joined(separator: "\n")
    }
}

public struct TranscriptToolCall: Decodable, Identifiable, Sendable {
    public let id: String
    public let type: String?
    public let function: TranscriptToolFunction?

    enum CodingKeys: String, CodingKey {
        case id
        case type
        case function
    }
}

extension TranscriptToolCall {
    public var searchableText: String {
        [function?.name, function?.arguments, type, id]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }
}

public struct TranscriptToolFunction: Decodable, Sendable {
    public let name: String
    public let arguments: String?
}

public enum SessionTranscriptLoader {
    public static func load(from url: URL) -> SessionTranscript? {
        guard FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url) else {
            return nil
        }
        return try? JSONDecoder().decode(SessionTranscript.self, from: data)
    }
}
