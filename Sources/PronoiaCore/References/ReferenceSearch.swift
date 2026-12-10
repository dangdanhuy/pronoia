import Foundation

/// A piece of a long document, about 300 tokens.
public struct ReferenceChunk: Equatable, Sendable {
    public var documentID: UUID
    public var documentName: String
    /// Position in its document, for putting excerpts back in order.
    public var index: Int
    public var text: String
}

/// Keyword search (BM25) over the pieces of long documents. Runs on this Mac,
/// with no model and no network: names, technologies and numbers in a question
/// are usually enough to find the right part of an agenda, spec or slide deck.
public struct ReferenceIndex {
    public static let chunkChars = 1200

    public let chunks: [ReferenceChunk]
    private let bm25: BM25

    public init(documents: [ReferenceDocument]) {
        chunks = documents.flatMap(Self.chunks)
        bm25 = BM25(texts: chunks.map(\.text))
    }

    /// The best-matching pieces that fit in `tokens`, best first.
    /// - Parameter focus: the question itself. When given, a piece must hold at
    ///   least two of its words (one, if it has only one), so words from the rest
    ///   of the query ("thanks for joining") cannot pull in an unrelated piece.
    public func search(_ query: String, focus: String? = nil, tokens: Int) -> [ReferenceChunk] {
        var out: [ReferenceChunk] = []
        var used = 0
        for hit in bm25.rank(query, focus: focus) {
            let cost = ContextBuilder.tokens(chunks[hit.index].text) + 8
            if used + cost > tokens { continue }
            used += cost
            out.append(chunks[hit.index])
        }
        return out
    }

    /// Lines grouped into pieces of about `chunkChars`; a very long line is split on sentences.
    public static func chunks(of document: ReferenceDocument) -> [ReferenceChunk] {
        var pieces: [String] = []
        var current = ""
        func push() {
            let t = current.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { pieces.append(t) }
            current = ""
        }
        for line in document.text.components(separatedBy: "\n") {
            for part in split(line) {
                if current.count + part.count + 1 > chunkChars { push() }
                current += (current.isEmpty ? "" : "\n") + part
            }
        }
        push()
        return pieces.enumerated().map { ReferenceChunk(documentID: document.id, documentName: document.name, index: $0, text: $1) }
    }

    private static func split(_ line: String) -> [String] {
        guard line.count > chunkChars else { return [line] }
        var parts: [String] = []
        var current = ""
        for sentence in line.components(separatedBy: ". ") {
            let s = sentence + ". "
            if current.count + s.count > chunkChars, !current.isEmpty { parts.append(current); current = "" }
            if s.count > chunkChars {
                var rest = Substring(s)
                while !rest.isEmpty { parts.append(String(rest.prefix(chunkChars))); rest = rest.dropFirst(chunkChars) }
            } else {
                current += s
            }
        }
        if !current.isEmpty { parts.append(current) }
        return parts
    }

    static var stopWords: Set<String> { BM25.stopWords }
    static func stem(_ term: String) -> String { BM25.stem(term) }
    public static func terms(_ text: String) -> [String] { BM25.terms(text) }
}

/// What of the call's documents goes into one prompt: short documents whole
/// (they stay the same all call, so they are cached with the system prompt),
/// and the parts of long documents that match the newest question.
public final class ReferencePacker {
    /// A document up to this many tokens is sent whole; a longer one is searched.
    public static let wholeDocumentLimit = 4_000
    /// Share of the source's budget whole documents may take before they are cut.
    public static let wholeShare = 0.6
    /// Share of the budget for excerpts, and a cap.
    public static let excerptShare = 0.25
    public static let maxExcerptTokens = 2_000
    /// Each section of the prompt keeps at least this much for the call itself.
    public static let minConversation = 1_000

    public struct Pack: Equatable, Sendable {
        /// Short documents, for the system prompt.
        public var whole: String?
        /// Matching parts of long documents, for the user message.
        public var excerpts: String?
        /// Tokens both take; the conversation gets the rest of the budget.
        public var tokens: Int
        /// Whole documents were cut to fit this source.
        public var truncated: Bool

        public static let empty = Pack(whole: nil, excerpts: nil, tokens: 0, truncated: false)
    }

    private var cacheKey = ""
    private var cached: ReferenceIndex?

    public init() {}

    /// - Parameter focus: the question or typed request. Without one (a recap, a
    ///   follow-up) no excerpts are sent: there is nothing to match them against.
    public func pack(documents: [ReferenceDocument], query: String, focus: String? = nil, budget: Int) -> Pack {
        guard !documents.isEmpty else { return .empty }
        let short = documents.filter { !$0.isLong }
        let long = documents.filter(\.isLong)

        var whole: String?
        var truncated = false
        if !short.isEmpty {
            var text = short.map { "<document name=\"\($0.name)\" kind=\"\($0.kind.name)\">\n\($0.text)\n</document>" }.joined(separator: "\n")
            let limit = max(300, Int(Double(budget) * Self.wholeShare))
            if ContextBuilder.tokens(text) > limit {
                text = String(text.prefix(limit * 4)) + "\n(…cut to fit this AI source)"
                truncated = true
            }
            whole = text
        }
        let wholeTokens = whole.map(ContextBuilder.tokens) ?? 0

        var excerpts: String?
        if !long.isEmpty {
            let room = min(Self.maxExcerptTokens, Int(Double(budget) * Self.excerptShare), budget - wholeTokens - Self.minConversation)
            if room > 200, let focus, !ReferenceIndex.terms(focus).isEmpty {
                let found = index(long).search(query, focus: focus, tokens: room)
                    .sorted { ($0.documentName, $0.index) < ($1.documentName, $1.index) }
                if !found.isEmpty {
                    excerpts = found.map { "<excerpt from=\"\($0.documentName)\">\n\($0.text)\n</excerpt>" }.joined(separator: "\n")
                }
            }
        }
        let tokens = wholeTokens + (excerpts.map(ContextBuilder.tokens) ?? 0)
        return Pack(whole: whole, excerpts: excerpts, tokens: tokens, truncated: truncated)
    }

    /// About how much of `budget` the documents take in any prompt (for the summary's timing).
    public static func reserve(documents: [ReferenceDocument], budget: Int) -> Int {
        let short = documents.filter { !$0.isLong }.reduce(0) { $0 + $1.tokens + 8 }
        let whole = min(short, max(300, Int(Double(budget) * wholeShare)))
        let excerpts = documents.contains(where: \.isLong) ? min(maxExcerptTokens, Int(Double(budget) * excerptShare)) : 0
        return whole + excerpts
    }

    /// Built once per set of long documents.
    private func index(_ long: [ReferenceDocument]) -> ReferenceIndex {
        let key = long.map { "\($0.id):\($0.text.count)" }.joined(separator: ",")
        if key == cacheKey, let cached { return cached }
        let index = ReferenceIndex(documents: long)
        cacheKey = key
        cached = index
        return index
    }
}
