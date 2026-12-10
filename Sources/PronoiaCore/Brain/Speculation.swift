import Foundation

/// When to answer on its own (no ⌘1): the other side finished a line that reads
/// as a real question and then stayed quiet for a moment.
public enum AutoAnswerGate {
    /// Quiet time after the other side's last words before answering.
    public static let silenceSeconds: TimeInterval = 1.0
    public static let minWords = 3
    /// "Tell me about yourself." scores 0.65; pleasantries are capped at 0.5.
    public static let minConfidence = 0.65

    /// - Parameter lastAnswered: the question answered on its own last time (not answered twice).
    public static func shouldAnswer(_ question: ExtractedQuestion, lastAnswered: String?) -> Bool {
        guard QuestionExtractor.wordCount(question.text) >= minWords,
              QuestionExtractor.hasQuestionSignal(question.text),
              question.confidence >= minConfidence else { return false }
        if let lastAnswered, SpeculativeGate.canAdopt(early: lastAnswered, final: question.text) { return false }
        return true
    }
}

/// Rules for starting an answer BEFORE the question is finished:
/// wait until the other side has said enough of a real
/// question, let it settle for 350 ms, throttle to one start per 3 s, and
/// reuse the early answer when the final text matches it.
public enum SpeculativeGate {
    public static let minWords = 7
    public static let minConfidence = 0.75
    public static let stableSeconds: TimeInterval = 0.35
    public static let cooldownSeconds: TimeInterval = 3
    public static let adoptThreshold = 0.75

    public static func shouldSpeculate(on text: String) -> Bool {
        QuestionExtractor.wordCount(text) >= minWords
            && QuestionExtractor.hasQuestionSignal(text)
            && QuestionExtractor.confidence(for: text) >= minConfidence
    }

    static func words(_ text: String) -> Set<String> {
        Set(text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty })
    }

    /// Jaccard overlap of the word sets.
    public static func similarity(_ a: String, _ b: String) -> Double {
        let x = words(a), y = words(b)
        guard !x.isEmpty, !y.isEmpty else { return 0 }
        return Double(x.intersection(y).count) / Double(x.union(y).count)
    }

    public static func canAdopt(early: String, final: String) -> Bool {
        similarity(early, final) >= adoptThreshold
    }
}
