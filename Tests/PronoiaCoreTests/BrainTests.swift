import Foundation
import Testing
@testable import PronoiaCore

private let t0 = Date(timeIntervalSince1970: 1_000_000)
private func turn(_ s: Speaker, _ text: String, _ dt: TimeInterval, final: Bool = true) -> Turn {
    Turn(speaker: s, text: text, time: t0.addingTimeInterval(dt), isFinal: final)
}

@Suite struct TranscriptTests {
    @Test func interimReplacesInterimAndFinalIsKept() {
        let store = TranscriptStore()
        store.add(turn(.them, "tell me", 0, final: false))
        store.add(turn(.them, "tell me about yourself", 1, final: false))
        #expect(store.turns.count == 1)
        store.add(turn(.them, "Tell me about yourself.", 2))
        store.add(turn(.me, "Sure.", 3))
        #expect(store.turns.count == 2)
        #expect(store.formatted(seconds: 180, now: t0.addingTimeInterval(4)) == "[THEM] Tell me about yourself.\n[ME] Sure.")
    }
}

@Suite struct TranscriptOrderTests {
    @Test func liveLinesUpdateInPlaceWithoutReordering() {
        let store = TranscriptStore()
        store.add(turn(.them, "tell me", 0, final: false))
        store.add(turn(.me, "yes", 1, final: false))
        store.add(turn(.them, "tell me about", 2, final: false))
        store.add(turn(.me, "yes sure", 3, final: false))
        #expect(store.turns.map(\.speaker) == [.them, .me])
        #expect(store.turns.map(\.text) == ["tell me about", "yes sure"])
        store.removeInterim(of: .me)
        #expect(store.turns.map(\.speaker) == [.them])
    }
}

@Suite struct NoiseLineTests {
    @Test func punctuationOnlyLinesAreIgnored() {
        let store = TranscriptStore()
        store.add(turn(.me, ".", 0))
        store.add(turn(.me, "…", 1, final: false))
        store.add(turn(.me, "ok", 2))
        #expect(store.turns.map(\.text) == ["ok"])
    }
}

@Suite struct SpeculationTests {
    @Test func gateNeedsEnoughOfARealQuestion() {
        #expect(SpeculativeGate.shouldSpeculate(on: "Can you walk me through how you would design a cache?"))
        #expect(!SpeculativeGate.shouldSpeculate(on: "Can you walk me"))
        #expect(!SpeculativeGate.shouldSpeculate(on: "okay so that is really great to hear from you today"))
    }
    @Test func adoptsOnlyWhenFinalMatchesEarlyText() {
        let early = "Can you walk me through how you would design a rate limiter"
        #expect(SpeculativeGate.canAdopt(early: early, final: "Can you walk me through how you would design a rate limiter for an API?"))
        #expect(!SpeculativeGate.canAdopt(early: early, final: "What is your favorite programming language and why"))
        #expect(SpeculativeGate.similarity("", "x") == 0)
    }
}

@Suite struct QuestionTests {
    @Test func picksTheirLatestQuestion() {
        let turns = [turn(.them, "Thanks for joining.", 0), turn(.them, "What is blocking the release?", 10)]
        let q = QuestionExtractor.extract(from: turns, now: t0.addingTimeInterval(12))
        #expect(q?.text == "What is blocking the release?")
        #expect((q?.confidence ?? 0) >= 0.75)
    }
    @Test func joinsSplitQuestionWithin8Seconds() {
        let turns = [turn(.them, "Can you walk me through", 0), turn(.them, "how you would design a cache?", 4)]
        let q = QuestionExtractor.extract(from: turns, now: t0.addingTimeInterval(6))
        #expect(q?.text == "Can you walk me through how you would design a cache?")
        let far = [turn(.them, "Can you walk me through", 0), turn(.them, "how you would design a cache?", 20)]
        #expect(QuestionExtractor.extract(from: far, now: t0.addingTimeInterval(22))?.text == "how you would design a cache?")
    }
    @Test func pleasantriesAreCappedAndOldTurnsIgnored() {
        #expect(QuestionExtractor.confidence(for: "How are you today?") <= 0.5)
        #expect(QuestionExtractor.confidence(for: "okay great") <= 0.3)
        let old = [turn(.them, "What is a mutex?", 0)]
        #expect(QuestionExtractor.extract(from: old, now: t0.addingTimeInterval(400)) == nil)
    }
    /// Any kind of question is answered on its own, however it is phrased;
    /// small talk and remarks are not.
    @Test func autoAnswerTakesEveryKindOfQuestion() {
        let answered = [
            "Tell me about the outage.",
            "Why do we need another sprint?",
            "Walk me through the rollout plan.",
            "What's the biggest risk here?",
            "Describe what happened during the incident.",
            "Okay, thanks for that. Why are we switching vendors?",
            "Great, thank you. So what's the budget for this?",
            "Nice, so how are you handling the workload right now?",
            "I'd love to hear how the migration went.",
            "Let's talk about the launch checklist.",
            "I’m curious why you chose Postgres over DynamoDB.",
            "So, tell me about the part you're most worried about.",
            "And the rollback plan?",
            "Hi, so what changed since last week?",
            "What's the timeline for the Q3 launch?",
            "Can we move the deadline to Friday?",
            "Explain how a reverse shell works.",
            "Why did you pick Node.js over Go for this?",
            "What's blocking you right now",
            "How's the migration going",
            "Any thoughts on that",
            "Run me through the architecture",
            "So the last thing I want to ask is how we split the on-call load",
            "I want to understand how you prioritize your work",
            "Have you talked to the payments team yet",
        ]
        for line in answered {
            let q = ExtractedQuestion(text: line, confidence: QuestionExtractor.confidence(for: line), time: t0)
            #expect(AutoAnswerGate.shouldAnswer(q, lastAnswered: nil), "\(line)")
        }
        let quiet = [
            "Thanks for joining today.",
            "Thanks, nice to meet you.",
            "Nice to meet you, how are you?",
            "Hi, how are you?",
            "Can you hear me okay?",
            "Can you see my screen?",
            "Okay, great, that makes sense.",
            "I like that you started with the data model.",
            "Give me a second.",
            "Have a great weekend.",
        ]
        for line in quiet {
            let q = ExtractedQuestion(text: line, confidence: QuestionExtractor.confidence(for: line), time: t0)
            #expect(!AutoAnswerGate.shouldAnswer(q, lastAnswered: nil), "\(line)")
        }
    }
    @Test func crosstalkWindow() {
        let them = turn(.them, "Tell me about a hard project", 0)
        #expect(QuestionExtractor.isCrosstalk(me: turn(.me, "tell me about a hard project", 0.5), theirFinal: them))
        #expect(!QuestionExtractor.isCrosstalk(me: turn(.me, "Sure", 5), theirFinal: them))
    }
}

@Suite struct GistAndErrorTests {
    @Test func gistIsSplitOnlyAtLineStart() {
        let r = splitGist("Use a hash map.\n[[GIST]] hash map for lookups")
        #expect(r.body == "Use a hash map.")
        #expect(r.gist == "hash map for lookups")
        #expect(splitGist("inline [[GIST]] not a marker").gist == nil)
        #expect(splitGist("Use a map.\n[[GI").body == "Use a map.")
    }
    @Test func reasoningIsStripped() {
        #expect(stripReasoning("<think>hmm</think>Answer") == "Answer")
        #expect(stripReasoning("Answer<think>unfinished") == "Answer")
    }
}

@Suite struct EchoAndReconnectTests {
    @Test func micEchoOfTheirSpeechIsDropped() {
        let them = [turn(.them, "tell me about your last project", 0)]
        #expect(EchoGuard.isEcho(micText: "tell me about your last project", theirTurns: them, now: t0.addingTimeInterval(2)))
        #expect(!EchoGuard.isEcho(micText: "I built a payments service", theirTurns: them, now: t0.addingTimeInterval(2)))
        #expect(!EchoGuard.isEcho(micText: "tell me about your last project", theirTurns: them, now: t0.addingTimeInterval(20)))
        #expect(!EchoGuard.isEcho(micText: "yes sure", theirTurns: them, now: t0.addingTimeInterval(2)))
    }
    @Test func shortEchoIsDroppedButRealShortRepliesStay() {
        let them = [turn(.them, "works including managed hosting", 0)]
        #expect(EchoGuard.isEcho(micText: "including managed", theirTurns: them, now: t0.addingTimeInterval(1)))
        #expect(!EchoGuard.isEcho(micText: "including managed", theirTurns: them, now: t0.addingTimeInterval(6)))
        #expect(!EchoGuard.isEcho(micText: "sounds good", theirTurns: them, now: t0.addingTimeInterval(1)))
        #expect(!EchoGuard.isEcho(micText: "managed", theirTurns: them, now: t0.addingTimeInterval(1)))
    }
    @Test func backoffDoublesCapsAndExhausts() {
        var p = ReconnectPolicy()
        var delays: [TimeInterval] = []
        while let d = p.nextDelay(now: t0) { delays.append(d) }
        #expect(delays == [1, 2, 4, 8, 16, 30, 30, 30, 30, 30])
        let early = p.shouldRevive(now: t0.addingTimeInterval(5))
        let late = p.shouldRevive(now: t0.addingTimeInterval(16))
        let next = p.nextDelay(now: t0.addingTimeInterval(16))
        #expect(!early)
        #expect(late)
        #expect(next == 1)
    }
}

@Suite struct ErrorAndPromptTests {
    @Test func classifies() {
        #expect(ErrorClassifier.classify(status: 401) == .auth)
        #expect(!ErrorClassifier.classify(status: 401).retryable)
        #expect(ErrorClassifier.classify(status: 429) == .rateLimit)
        #expect(ErrorClassifier.classify(status: 503) == .overloaded)
        #expect(ErrorClassifier.classify(status: nil, timedOut: true) == .timeout)
        #expect(ErrorClassifier.isStall("Could you repeat the question?"))
        #expect(!ErrorClassifier.isStall("I would use a hash map because lookups are constant time."))
    }
}

/// Each trigger gets its own task after the conversation; the system prompt is the same for all.
@Suite struct PromptModeTests {




    @Test func fillerIsDroppedButContextKept() {
        #expect(QuestionExtractor.withoutLeadingFiller("Nice. Okay. Why are we rolling back?") == "Why are we rolling back?")
        #expect(QuestionExtractor.withoutLeadingFiller("The spec mentions a cache. Tell me more.") == "The spec mentions a cache. Tell me more.")
        #expect(QuestionExtractor.withoutLeadingFiller("Okay.") == "Okay.")
    }
}

/// The question model backs up the rules. These tests share its global hook,
/// so they run one at a time; the fake scores only its own lines, so other
/// tests running meanwhile read the same as with no model.
@Suite(.serialized) struct QuestionModelTests {
    static let fakeQuestions: Set<String> = ["the deadline i forget what it was", "thanks for joining everyone today"]

    func withFakeModel(_ body: () -> Void) {
        QuestionModel.score = { Self.fakeQuestions.contains($0) ? 0.95 : 0.1 }
        defer { QuestionModel.score = nil }
        body()
    }

    func answersOnItsOwn(_ line: String) -> Bool {
        AutoAnswerGate.shouldAnswer(ExtractedQuestion(text: line, confidence: QuestionExtractor.confidence(for: line), time: Date()), lastAnswered: nil)
    }

    @Test func linesAreReadInTheShapeTheModelLearned() {
        #expect(QuestionModel.normalize("Okay, so… what’s the plan?") == "okay so what's the plan")
        #expect(QuestionModel.normalize("I do n't know , really .") == "i don't know really")
    }

    @Test func theModelAddsAQuestionTheRulesMiss() {
        let line = "Okay. The deadline, I forget what it was."
        #expect(!answersOnItsOwn(line))
        withFakeModel {
            #expect(answersOnItsOwn(line))
            #expect(QuestionExtractor.confidence(for: line) == 0.7)
            #expect(!SpeculativeGate.shouldSpeculate(on: "The deadline, I forget what it was"))   // early answers: rules only
        }
    }

    @Test func smallTalkStaysUnansweredWhateverTheModelSays() {
        withFakeModel { #expect(!answersOnItsOwn("Thanks for joining everyone today.")) }
    }

    @Test func theModelDoesNotSilenceTheRules() {
        withFakeModel {
            #expect(answersOnItsOwn("Why are you interested in this role?"))
            #expect(!answersOnItsOwn("We're planning to migrate billing next quarter."))
        }
    }
}
