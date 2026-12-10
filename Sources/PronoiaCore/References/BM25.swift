import Foundation

/// Keyword ranking (BM25) over a set of texts. Runs on this Mac, with no model
/// and no network: names, technologies and numbers in a question are usually
/// enough to find the right piece. Shared by document excerpts and Chat's call search.
public struct BM25: Sendable {
    static let k1 = 1.2, b = 0.75

    public struct Hit: Equatable, Sendable {
        public var index: Int
        public var score: Double
        /// `score` over what a piece holding each query word once would score (0...1):
        /// comparable across questions and collections, unlike `score`.
        public var strength: Double
    }

    private let termCounts: [[String: Int]]
    /// Word stems per text, for checking that a text holds the question's words.
    private let stems: [Set<String>]
    private let lengths: [Int]
    private let documentFrequency: [String: Int]
    private let averageLength: Double
    /// Words are matched by their stem ("idempotent" finds "idempotency").
    private let stemmed: Bool

    public init(texts: [String], stemmed: Bool = false) {
        self.stemmed = stemmed
        termCounts = texts.map { Dictionary(Self.terms($0).map { (stemmed ? Self.stem($0) : $0, 1) }, uniquingKeysWith: +) }
        lengths = termCounts.map { $0.values.reduce(0, +) }
        stems = termCounts.map { Set($0.keys.map(Self.stem)) }
        var df: [String: Int] = [:]
        for counts in termCounts { for term in counts.keys { df[term, default: 0] += 1 } }
        documentFrequency = df
        averageLength = max(1, Double(lengths.reduce(0, +)) / Double(max(1, lengths.count)))
    }

    public var count: Int { termCounts.count }

    private func idf(_ term: String) -> Double {
        let n = Double(termCounts.count), df = Double(documentFrequency[term] ?? 0)
        return log(1 + (n - df + 0.5) / (df + 0.5))
    }

    /// Texts with a score above zero, best first.
    /// - Parameter focus: when given, a text must hold at least two of its words
    ///   (one, if it has only one).
    public func rank(_ query: String, focus: String? = nil) -> [Hit] {
        let queryTerms = Set(Self.terms(query).map { stemmed ? Self.stem($0) : $0 })
        guard !queryTerms.isEmpty, !termCounts.isEmpty else { return [] }
        let focusTerms = Set(Self.terms(focus ?? "").map(Self.stem))
        let needed = min(2, focusTerms.count)
        // A word no text holds still counts in the ideal: the question asked for it.
        let ideal = queryTerms.reduce(0.0) { $0 + idf($1) }
        var hits: [Hit] = []
        for (i, counts) in termCounts.enumerated() {
            var score = 0.0
            for term in queryTerms {
                guard let tf = counts[term].map(Double.init) else { continue }
                score += idf(term) * tf * (Self.k1 + 1) / (tf + Self.k1 * (1 - Self.b + Self.b * Double(lengths[i]) / averageLength))
            }
            if needed > 0, focusTerms.filter({ stems[i].contains($0) }).count < needed { continue }
            if score > 0 { hits.append(Hit(index: i, score: score, strength: ideal > 0 ? min(1, score / ideal) : 0)) }
        }
        return hits.sorted { $0.score > $1.score }
    }

    static let stopWords: Set<String> = [
        "the", "a", "an", "and", "or", "but", "of", "to", "in", "on", "at", "for", "with", "by", "from", "as", "is", "are",
        "was", "were", "be", "been", "it", "its", "this", "that", "these", "those", "you", "your", "we", "our", "they",
        "their", "i", "me", "my", "he", "she", "him", "her", "what", "which", "who", "how", "why", "when", "where", "do",
        "does", "did", "can", "could", "would", "should", "will", "have", "has", "had", "about", "tell", "so", "if", "not",
        "no", "yes", "just", "like", "there", "here", "also", "some", "any", "all", "more", "most", "very", "into", "than",
        "then", "them", "us", "am", "okay", "ok", "um", "uh", "yeah", "well", "know", "think", "really", "maybe",
    ]

    /// The first five letters of a longer word, so word forms match:
    /// "reconcile" and "reconciliation", "deploy" and "deployment".
    static func stem(_ term: String) -> String { term.count > 5 ? String(term.prefix(5)) : term }

    /// Lowercased words and numbers, without common words. "C++" and "node.js" stay one term.
    public static func terms(_ text: String) -> [String] {
        text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "+#.")).inverted)
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".")) }
            .filter { !$0.isEmpty && !stopWords.contains($0) && ($0.count > 1 || $0.first!.isNumber) }
    }
}
