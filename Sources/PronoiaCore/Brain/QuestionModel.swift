import Foundation

/// A second opinion on "is this a question to answer?" from a small on-device
/// text classifier (Create ML, BERT embeddings; trained from `Models/`). It only
/// adds questions the rules miss ("Remind me what the deadline was"); the rules'
/// pleasantry list still has the last word, and early answers stay rules-only.
///
/// The app sets `score` at launch when the model ships in the bundle; without
/// it (tests, a build without the model) the rules work alone.
public enum QuestionModel {
    /// Chance (0…1) that a line needs an answer. Lines go in as said; `normalize` is applied here.
    public static var score: (@Sendable (String) -> Double)? {
        get { lock.withLock { scorer } }
        set { lock.withLock { scorer = newValue; cache = nil } }
    }
    /// 0.8 caught 3 of the 5 questions the rules missed on fresh meeting lines, with no false answer.
    public static let threshold = 0.8
    /// Confidence given to a line only the model calls a question: enough to
    /// answer on its own (0.65), not enough to start an early answer (0.75).
    static let confidence = 0.7

    private static let lock = NSLock()
    nonisolated(unsafe) private static var scorer: (@Sendable (String) -> Double)?
    nonisolated(unsafe) private static var cache: (line: String, asks: Bool)?

    /// The same text shape the model was trained on: lowercase, straight
    /// apostrophes, "don 't" → "don't", punctuation dropped.
    public static func normalize(_ text: String) -> String {
        var s = text.lowercased().replacingOccurrences(of: "’", with: "'")
        s = s.replacingOccurrences(of: #"\s+(n't|'s|'re|'ve|'ll|'d|'m)\b"#, with: "$1", options: .regularExpression)
        s = s.replacingOccurrences(of: "[^a-z0-9' ]+", with: " ", options: .regularExpression)
        return s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    /// Whether the model calls this sentence a question (false when no model is loaded).
    static func asks(_ sentence: String) -> Bool {
        let line = normalize(sentence)
        guard QuestionExtractor.wordCount(line) >= AutoAnswerGate.minWords else { return false }
        let (score, cached): ((@Sendable (String) -> Double)?, (line: String, asks: Bool)?) = lock.withLock { (scorer, cache) }
        guard let score else { return false }
        if let cached, cached.line == line { return cached.asks }
        let asks = score(line) >= threshold
        lock.withLock { cache = (line, asks) }
        return asks
    }
}
