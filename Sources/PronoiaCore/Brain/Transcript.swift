import Foundation

/// Which side of the call a line came from. The system-audio channel is
/// them (everyone else) and the microphone is me: no diarization.
public enum Speaker: String, Sendable, Equatable, Codable {
    case them
    case me

    public var tag: String { self == .them ? "[THEM]" : "[ME]" }
}

public struct Turn: Sendable, Equatable, Codable {
    public var speaker: Speaker
    public var text: String
    public var time: Date
    public var isFinal: Bool

    public init(speaker: Speaker, text: String, time: Date, isFinal: Bool) {
        self.speaker = speaker
        self.text = text
        self.time = time
        self.isFinal = isFinal
    }
}

/// Role-tagged rolling transcript. An interim replaces the previous interim of
/// the same speaker; a final replaces that interim and is kept.
public final class TranscriptStore {
    public private(set) var turns: [Turn] = []
    public let retention: TimeInterval

    /// `.infinity` keeps a whole call (sessions); the default suits short-lived checks.
    public init(retention: TimeInterval = 600) {
        self.retention = retention
    }

    public func add(_ turn: Turn) {
        let text = turn.text.trimmingCharacters(in: .whitespacesAndNewlines)
        // A line with no letters or digits ("." or "…") is recognizer noise, not speech.
        guard text.contains(where: { $0.isLetter || $0.isNumber }) else { return }
        var turn = turn
        turn.text = text
        // A live line updates IN PLACE so the display does not reorder while
        // two people talk; only a new utterance is appended.
        if let last = turns.lastIndex(where: { $0.speaker == turn.speaker }), !turns[last].isFinal {
            turns[last] = turn
        } else {
            turns.append(turn)
        }
        prune(now: turn.time)
    }

    /// Drops the unfinished line of one speaker (a microphone line that turned out to be echo).
    public func removeInterim(of speaker: Speaker) {
        if let idx = turns.lastIndex(where: { $0.speaker == speaker && !$0.isFinal }) { turns.remove(at: idx) }
    }

    public func reset() { turns.removeAll() }

    /// Puts back the lines of a saved call (all final), e.g. to continue it.
    public func restore(_ saved: [Turn]) { turns = saved }

    /// Turns from the last `seconds`, oldest first.
    public func recent(seconds: TimeInterval, now: Date) -> [Turn] {
        turns.filter { now.timeIntervalSince($0.time) <= seconds }
    }

    /// Prompt-ready lines: `[THEM] text` / `[ME] text`.
    public func formatted(seconds: TimeInterval, now: Date) -> String {
        recent(seconds: seconds, now: now)
            .map { "\($0.speaker.tag) \($0.text)" }
            .joined(separator: "\n")
    }

    private func prune(now: Date) {
        turns.removeAll { now.timeIntervalSince($0.time) > retention }
    }
}
