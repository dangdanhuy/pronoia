import Foundation

/// Drops a microphone final that is mostly what the other side just said
/// (speakers feeding the mic). Dropped at 3+ words and
/// at least 70% of the word pairs heard from them in the last 8 s.
public enum EchoGuard {
    public static let windowSeconds: TimeInterval = 8
    public static let threshold = 0.7
    public static let minWords = 3

    static func words(_ text: String) -> [String] {
        text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }

    static func pairs(_ words: [String]) -> Set<String> {
        guard words.count >= 2 else { return [] }
        return Set((0..<(words.count - 1)).map { words[$0] + " " + words[$0 + 1] })
    }

    /// A 2-word microphone line is echo when that exact phrase was just said by the
    /// them (within `shortWindowSeconds`). One word is never dropped: a real "yes" is too common.
    public static let shortWindowSeconds: TimeInterval = 3

    public static func isEcho(micText: String, theirTurns: [Turn], now: Date) -> Bool {
        let mic = words(micText)
        if mic.count == 2 {
            let phrase = mic.joined(separator: " ")
            return theirTurns.contains { turn in
                turn.speaker == .them
                    && now.timeIntervalSince(turn.time) <= shortWindowSeconds
                    && words(turn.text).joined(separator: " ").contains(phrase)
            }
        }
        guard mic.count >= minWords else { return false }
        let micPairs = pairs(mic)
        guard !micPairs.isEmpty else { return false }
        var heard = Set<String>()
        for turn in theirTurns where turn.speaker == .them && now.timeIntervalSince(turn.time) <= windowSeconds {
            heard.formUnion(pairs(words(turn.text)))
        }
        let shared = micPairs.filter { heard.contains($0) }.count
        return Double(shared) / Double(micPairs.count) >= threshold
    }
}

/// Reconnect schedule for a streaming STT socket: 1 s doubling to 30 s, at most
/// 10 attempts, then latched off; fresh audio after 15 s revives it once.
public struct ReconnectPolicy {
    public let base: TimeInterval = 1
    public let cap: TimeInterval = 30
    public let maxAttempts = 10
    public let reviveAfter: TimeInterval = 15

    public private(set) var attempts = 0
    public private(set) var exhaustedAt: Date?

    public init() {}

    /// Delay before the next try, or nil when the budget is used up.
    public mutating func nextDelay(now: Date) -> TimeInterval? {
        guard attempts < maxAttempts else {
            if exhaustedAt == nil { exhaustedAt = now }
            return nil
        }
        let delay = min(cap, base * pow(2, Double(attempts)))
        attempts += 1
        return delay
    }

    public mutating func reset() {
        attempts = 0
        exhaustedAt = nil
    }

    /// True once when audio is flowing again and the budget has been spent for 15 s.
    public mutating func shouldRevive(now: Date) -> Bool {
        guard let at = exhaustedAt, now.timeIntervalSince(at) >= reviveAfter else { return false }
        reset()
        return true
    }
}
