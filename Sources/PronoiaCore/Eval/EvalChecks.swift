import Foundation

/// What an answer must do, checked without any AI. Every field is optional;
/// only the ones a case sets are checked.
public struct EvalChecks: Codable, Sendable, Equatable {
    /// false: auto-answer must stay silent here (small talk, not a question).
    public var answers: Bool?
    /// Each entry must appear (case-insensitive). "a|b" passes if either appears.
    public var mustMention: [String]?
    /// None of these may appear (case-insensitive).
    public var mustNotMention: [String]?
    public var minWords: Int?
    public var maxWords: Int?
    /// true: written as me speaking ("I", "my", or "we" for my team). false: written to me ("you").
    public var firstPerson: Bool?
    /// true: has at least one [placeholder] for me to fill in.
    public var placeholder: Bool?
    /// Every number in the answer (two digits or more, or with % or a decimal point)
    /// must appear in the conversation, earlier answers or documents.
    public var onlyKnownNumbers: Bool?
    /// Key points shown above the answer (true) or none (false).
    public var keyPoints: Bool?
    /// A code block (true) or none (false).
    public var code: Bool?

    public init(answers: Bool? = nil, mustMention: [String]? = nil, mustNotMention: [String]? = nil, minWords: Int? = nil, maxWords: Int? = nil,
                firstPerson: Bool? = nil, placeholder: Bool? = nil, onlyKnownNumbers: Bool? = nil, keyPoints: Bool? = nil, code: Bool? = nil) {
        self.answers = answers; self.mustMention = mustMention; self.mustNotMention = mustNotMention
        self.minWords = minWords; self.maxWords = maxWords; self.firstPerson = firstPerson; self.placeholder = placeholder
        self.onlyKnownNumbers = onlyKnownNumbers; self.keyPoints = keyPoints; self.code = code
    }
}

public struct EvalCheckResult: Sendable, Equatable, Codable {
    public var name: String
    public var passed: Bool
    /// Why it failed, or what was measured.
    public var detail: String
}

extension EvalChecks {
    /// Checks an answer. `answered` is false when no answer came (expected or not).
    public func evaluate(answered: Bool, body: String, points: [String], sources: String) -> [EvalCheckResult] {
        var out: [EvalCheckResult] = []
        let expectAnswer = answers ?? true
        out.append(EvalCheckResult(name: expectAnswer ? "answers" : "stays silent", passed: answered == expectAnswer,
                                   detail: answered ? "answered" : "no answer"))
        guard answered, expectAnswer else { return out }

        let lower = body.lowercased()
        for item in mustMention ?? [] {
            let options = item.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            let hit = options.first { lower.contains($0) }
            out.append(EvalCheckResult(name: "mentions \(item)", passed: hit != nil, detail: hit.map { "found \"\($0)\"" } ?? "missing"))
        }
        for item in mustNotMention ?? [] {
            let hit = lower.contains(item.lowercased())
            out.append(EvalCheckResult(name: "avoids \(item)", passed: !hit, detail: hit ? "found" : "absent"))
        }
        let words = Self.words(in: body)
        if let minWords { out.append(EvalCheckResult(name: "at least \(minWords) words", passed: words >= minWords, detail: "\(words) words")) }
        if let maxWords { out.append(EvalCheckResult(name: "at most \(maxWords) words", passed: words <= maxWords, detail: "\(words) words")) }
        if let firstPerson {
            // "We" counts as my voice (my team), but a note written to me may still say "we" about the meeting.
            let me = Self.count(#"\b(I|I'm|I've|I'd|I'll|my|me)\b"#, in: body, caseInsensitive: false)
            let we = Self.count(#"\b(we|we're|we've|we'll|our|us|let's)\b"#, in: body, caseInsensitive: true)
            let you = Self.count(#"\b(you|your|you're|you'll)\b"#, in: body, caseInsensitive: true)
            let passed = firstPerson ? me + we > 0 : (you > 0 || me == 0)
            out.append(EvalCheckResult(name: firstPerson ? "in my voice" : "written to me", passed: passed, detail: "I \(me), we \(we), you \(you)"))
        }
        if let placeholder {
            let n = Self.count(#"\[[^\]\n]{1,40}\]"#, in: body, caseInsensitive: false)
            out.append(EvalCheckResult(name: placeholder ? "has a [placeholder]" : "no [placeholder]", passed: (n > 0) == placeholder, detail: "\(n) found"))
        }
        if onlyKnownNumbers == true {
            let unknown = Self.numbers(in: body).filter { !sources.contains($0) }
            out.append(EvalCheckResult(name: "no made-up numbers", passed: unknown.isEmpty,
                                       detail: unknown.isEmpty ? "all numbers known" : "unknown: " + unknown.joined(separator: ", ")))
        }
        if let keyPoints {
            out.append(EvalCheckResult(name: keyPoints ? "has key points" : "no key points", passed: points.isEmpty != keyPoints, detail: "\(points.count) points"))
        }
        if let code {
            let has = body.contains("```")
            out.append(EvalCheckResult(name: code ? "has code" : "no code", passed: has == code, detail: has ? "code block" : "no code block"))
        }
        return out
    }

    static func words(in text: String) -> Int {
        text.split { $0.isWhitespace }.filter { $0.contains { $0.isLetter || $0.isNumber } }.count
    }

    static func count(_ pattern: String, in text: String, caseInsensitive: Bool) -> Int {
        guard let re = try? NSRegularExpression(pattern: pattern, options: caseInsensitive ? [.caseInsensitive] : []) else { return 0 }
        return re.numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text))
    }

    /// Numbers worth checking: two digits or more, or with a decimal point or %.
    static func numbers(in text: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: #"\d+(?:[.,]\d+)*%?"#) else { return [] }
        let found = re.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { Range($0.range, in: text).map { String(text[$0]) } }
        return found.map { $0.hasSuffix("%") ? String($0.dropLast()) : $0 }
            .filter { $0.count >= 2 || $0.contains(".") }
            .reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
    }
}
