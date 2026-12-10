import Foundation

// This repository holds a part of Pronoia's core. The types below are small
// stand-ins for ones in the full app that are left out here.

public enum AnswerSession {
    /// Streams an answer's text for a list of messages, from one model or a chain of them.
    public typealias Streamer = @Sendable ([ChatMessage]) -> AsyncThrowingStream<String, Error>
}

/// What a reference document is, so the prompt knows how to read it.
public enum DocumentKind: String, CaseIterable, Sendable, Codable {
    case agenda, notes, other

    public var name: String { rawValue.capitalized }

    /// A guess from the file name; the user can change it.
    public static func guess(fromName name: String) -> DocumentKind {
        let n = name.lowercased()
        if n.contains("agenda") { return .agenda }
        if n.contains("notes") { return .notes }
        return .other
    }
}

/// A file the user added so answers can rely on it. Only its text is kept.
public struct ReferenceDocument: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var name: String
    public var text: String
    public var kind: DocumentKind

    public init(id: UUID = UUID(), name: String, text: String, kind: DocumentKind? = nil) {
        self.id = id
        self.name = name
        self.text = text
        self.kind = kind ?? DocumentKind.guess(fromName: name)
    }
}

extension ReferenceDocument {
    public var tokens: Int { ContextBuilder.tokens(text) }
    /// Too long to send whole: only the passages that match the question go.
    public var isLong: Bool { tokens > ReferencePacker.wholeDocumentLimit }
}

public enum ContextBuilder {
    /// A rough token count (4 bytes a token), good enough for budgets.
    public static func tokens(_ text: String) -> Int { text.utf8.count / 4 + 1 }
}
