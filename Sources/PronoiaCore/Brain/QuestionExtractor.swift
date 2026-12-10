import Foundation

public struct ExtractedQuestion: Sendable, Equatable {
    public var text: String
    public var confidence: Double
    public var time: Date
}

/// Deterministic question extraction (no model call): the latest line from the other side in the last 180 s,
/// with a split question joined across turns within 8 s.
public enum QuestionExtractor {
    public static let windowSeconds: TimeInterval = 180
    public static let joinSeconds: TimeInterval = 8
    public static let maxJoinedTurns = 4

    static let interrogativeLeads = [
        "what", "why", "how", "when", "where", "who", "which", "whose",
        "can", "could", "would", "should", "do", "does", "did", "is", "are",
        "was", "were", "will", "have", "has", "tell me", "walk me through",
        "explain", "describe", "give me", "talk about", "share",
        // Contractions: "what's" is not "what " to a prefix check.
        "what's", "how's", "where's", "who's", "when's", "why's", "what're", "how're", "who're",
        "where're", "how'd", "what'd", "why'd", "where'd", "who'd", "how'll", "what'll",
        "isn't", "aren't", "don't", "doesn't", "didn't", "can't", "couldn't", "wouldn't",
        "shouldn't", "won't", "haven't", "hasn't", "wasn't", "weren't",
        // Requests: "Elaborate on…", "Write a regex…", "Remind me…".
        "elaborate", "pick one", "go deep", "give us", "write a", "write an", "define", "convert",
        "summarise", "summarize", "remind me", "remind us", "go through", "can you confirm", "please confirm",
    ]
    /// Asking without a question word: "I'd love to hear about…", "Let's talk about…".
    static let indirectCues = [
        "tell me", "tell us", "walk me through", "walk us through", "talk me through", "talk us through",
        "i'd love to hear", "i would love to hear", "i'd like to hear", "i would like to hear",
        "i'd like to know", "i would like to know", "i'd love to know", "i'm curious", "i am curious",
        "i wonder", "i was wondering", "let's talk about", "let's discuss", "let's go over",
        "help me understand", "what about", "how about", "run me through", "run us through",
        "take me through", "take us through", "i want to understand", "i'd like to understand",
        "i want to ask", "i'd like to ask", "my question is", "the question is", "any thoughts",
        "any questions", "any ideas", "any update", "any concerns", "your take on", "your thoughts on",
        "thoughts?", "can you confirm", "could you confirm", "what's the plan", "what is the plan",
        "let's hear", "what i really want to know", "i want to know", "your view on", "your opinion on",
    ]
    /// Words said before the real sentence starts; dropped before reading it.
    static let leadingFillers = [
        "thank you very much", "thank you so much", "thank you", "thanks a lot", "thanks",
        "all right", "alright", "okay", "ok", "so", "and", "but", "well", "right", "now", "also",
        "then", "um", "uh", "hmm", "yeah", "yes", "sure", "great", "nice", "cool", "perfect",
        "good", "awesome", "got it", "i see", "hi", "hello", "hey", "anyway", "next question", "wait", "like",
    ]
    /// Small talk that sounds like a question but needs no answer.
    static let pleasantries = [
        "nice to meet", "good morning", "good afternoon", "good evening", "how are you doing",
        "how are you today", "how's it going", "how is it going", "how's your day", "how is your day",
        "give me a second", "one moment", "let me share", "can you hear me", "can you see my screen",
        "can you see it", "is my screen", "am i audible", "thanks for joining", "thank you for joining",
        "thanks for having", "thank you for having", "thanks for your time", "thank you for your time",
        "have a great", "have a good", "have a nice", "have a lovely",
        // Call logistics.
        "how was your weekend", "how's everyone", "how is everyone", "can everyone hear", "can you all hear",
        "camera on", "are we recording", "is this being recorded", "can everyone see", "can you all see",
        "shall we get started", "shall we start", "should we get started", "say that again", "you broke up",
        "you're on mute", "you are on mute", "are you there", "where was i",
        "how was the drive", "how was the commute", "how was your trip", "how was your morning", "seeing my screen",
        "see my screen", "good to start", "ready to start", "okay to start", "more minutes", "a few minutes for", "a couple of minutes for",
        "repeat that", "cut out", "you're breaking up", "frozen", "hold on",
    ]
    /// Rhetorical questions: asked, but no one is meant to answer. Checked against the whole line,
    /// since the giveaway may follow ("So what does it all mean? Let's find out.").
    static let rhetorical = [
        "like and subscribe", "isn't that crazy", "isn't that funny", "isn't that wild", "could possibly go wrong",
        "who doesn't love", "let's find out", "ever wondered", "how hard can it be", "what else, what else",
        "you know what i mean", "did i mention", "am i right", "worst that could happen", "who would have thought",
        "who'd have thought", "in this video",
    ]

    /// Lowercased, with curly apostrophes made straight (speech recognition gives either).
    static func normalized(_ text: String) -> String {
        text.lowercased().replacingOccurrences(of: "’", with: "'").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Drops filler words at the start: "Okay, thanks. So tell me…" reads as "tell me…".
    static func trimmingLead(_ text: String) -> String {
        var s = text
        var changed = true
        while changed {
            changed = false
            for filler in leadingFillers where s.hasPrefix(filler) {
                let rest = s.dropFirst(filler.count)
                guard rest.isEmpty || rest.first.map({ " ,.!;:-".contains($0) }) == true else { continue }
                s = String(rest).trimmingCharacters(in: CharacterSet(charactersIn: " ,.!;:-"))
                changed = true
                break
            }
        }
        return s
    }

    static func sentences(_ text: String) -> [String] {
        var out: [String] = [], current = ""
        let chars = Array(text)
        for (i, ch) in chars.enumerated() {
            current.append(ch)
            // A full stop inside "Node.js" or "3.5" does not end a sentence.
            if ".?!".contains(ch), i + 1 == chars.count || chars[i + 1].isWhitespace {
                out.append(current); current = ""
            }
        }
        out.append(current)
        return out.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// The question as said, without leading sentences that are only filler:
    /// "Nice. Okay. Why are you leaving?" → "Why are you leaving?". A sentence
    /// with content ("The spec mentions a cache.") is kept as context.
    public static func withoutLeadingFiller(_ text: String) -> String {
        var parts = sentences(text.trimmingCharacters(in: .whitespacesAndNewlines))
        while parts.count > 1, trimmingLead(normalized(parts[0])).isEmpty { parts.removeFirst() }
        return parts.joined(separator: " ")
    }

    /// The part of a turn that holds the question: its last sentence that asks
    /// something, without the filler in front. "Okay, thanks for that. Why are you
    /// leaving?" is read as "why are you leaving?", so the thanks does not hide it.
    static func focus(_ text: String) -> String { focused(text).trimmed }

    /// The question sentence as said (for spotting small talk) and without its filler.
    private static func focused(_ text: String) -> (said: String, trimmed: String) {
        let parts = sentences(normalized(text)).map { ($0, trimmingLead($0)) }.filter { !$0.1.isEmpty }
        let pick = parts.last(where: { asks($0.1) }) ?? parts.last
        return (pick?.0 ?? "", pick?.1 ?? "")
    }

    private static func asks(_ s: String) -> Bool {
        if s.hasSuffix("?") { return true }
        return interrogativeLeads.contains { s == $0 || s.hasPrefix($0 + " ") }
            || indirectCues.contains { s.hasPrefix($0) || s.contains(" " + $0) }
    }

    /// Small talk ("Can you hear me okay?") needs no answer, whoever calls it a question.
    private static func isPleasantry(said: String, trimmed s: String, whole: String = "") -> Bool {
        if rhetorical.contains(where: { whole.contains($0) || said.contains($0) }) { return true }
        // A tag on a short remark: "Why not, right?", "What a week, huh?", "What a day!"
        let words = wordCount(s)
        if words <= 6, s.hasSuffix(", right?") || s.hasSuffix(", huh?") || s.hasSuffix(" right?") { return true }
        if s.hasPrefix("what a "), words <= 5 { return true }
        guard pleasantries.contains(where: { said.contains($0) }) || s == "how are you?" || s == "how are you" else { return false }
        // "Hi, nice to meet you, so tell me about your last role?": the greeting comes with a real question.
        let clauses = said.split(separator: ",").map { trimmingLead(String($0).trimmingCharacters(in: .whitespaces)) }
        return !clauses.contains { c in wordCount(c) >= 4 && !pleasantries.contains(where: { c.contains($0) }) && asks(c) }
    }

    /// The rules miss it, the model calls it a question, and it is not small talk.
    private static func onlyModelAsks(said: String, trimmed s: String) -> Bool {
        !asks(s) && !isPleasantry(said: said, trimmed: s) && QuestionModel.asks(s)
    }

    /// Small talk or rhetoric that reads like a question.
    static func isSmallTalk(_ text: String) -> Bool {
        let (said, s) = focused(text)
        return isPleasantry(said: said, trimmed: s, whole: normalized(text))
    }

    public static func hasQuestionSignal(_ text: String) -> Bool {
        let (said, s) = focused(text)
        return asks(s) || onlyModelAsks(said: said, trimmed: s)
    }

    public static func wordCount(_ text: String) -> Int {
        text.split(whereSeparator: { $0.isWhitespace }).count
    }

    /// How surely a turn is a question to answer. Only the topic-free shape of
    /// the sentence counts: any kind of question (technical, personal, about work
    /// or plans) scores the same way. A line only the model catches scores 0.7.
    public static func confidence(for text: String) -> Double {
        let (said, s) = focused(text)
        guard asks(s) else { return onlyModelAsks(said: said, trimmed: s) ? QuestionModel.confidence : 0.3 }
        var score = 0.4
        if s.hasSuffix("?") { score += 0.3 }
        if interrogativeLeads.contains(where: { s.hasPrefix($0 + " ") })
            || indirectCues.contains(where: { s.hasPrefix($0) || s.contains(" " + $0) }) { score += 0.25 }
        if wordCount(s) >= 7 { score += 0.05 }
        if isPleasantry(said: said, trimmed: s, whole: normalized(text)) {
            score = min(score, 0.5)
        }
        return min(score, 1.0)
    }

    /// The newest question from `askers` (the other side, or in Chat either side).
    /// Lines split by a pause are joined back only when the same person said them.
    /// - Parameter anyAge: take the newest line however long ago it was said (Chat).
    public static func extract(from turns: [Turn], now: Date, askers: Set<Speaker> = [.them], anyAge: Bool = false) -> ExtractedQuestion? {
        let finals = turns.filter {
            askers.contains($0.speaker) && $0.isFinal && (anyAge || now.timeIntervalSince($0.time) <= windowSeconds)
        }
        guard var latest = finals.last else { return nil }

        var text = latest.text
        var joined = 1
        var idx = finals.count - 1
        while idx > 0, joined < maxJoinedTurns {
            let previous = finals[idx - 1]
            guard previous.speaker == latest.speaker,
                  latest.time.timeIntervalSince(previous.time) <= joinSeconds,
                  let last = previous.text.last, !".?!".contains(last) else { break }
            text = previous.text + " " + text
            latest = previous
            idx -= 1
            joined += 1
        }
        let conf = confidence(for: text)
        return ExtractedQuestion(text: text, confidence: conf, time: finals.last!.time)
    }

    /// A mic line that lands sooner than `words x 200 ms` after their
    /// final of 3+ words is crosstalk or echo.
    public static func isCrosstalk(me: Turn, theirFinal: Turn) -> Bool {
        guard wordCount(theirFinal.text) >= 3 else { return false }
        let gap = me.time.timeIntervalSince(theirFinal.time)
        return gap >= 0 && gap < Double(wordCount(me.text)) * 0.2
    }
}
