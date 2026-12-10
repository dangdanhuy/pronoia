import Foundation
import Testing
@testable import PronoiaCore

private func tempDir() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("pronoia-docs-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// A long spec: 40 sections, one of them about the billing ledger.
private func longSpec() -> ReferenceDocument {
    var text = ""
    for i in 0..<40 {
        let topic = i == 23
            ? "The billing ledger is double-entry and stored in Postgres; reconciliation runs nightly against Stripe payouts."
            : "Section \(i) describes the onboarding screens, colours and copy for flow number \(i)."
        text += "## Part \(i)\n" + String(repeating: topic + " ", count: 6) + "\n\n"
    }
    return ReferenceDocument(name: "Spec.pdf", text: text)
}

@Suite struct ReferenceSearchTests {
    @Test func termsKeepTechNamesAndDropFillers() {
        #expect(ReferenceIndex.terms("Tell me about your C++ and Node.js work in 2023, um.") == ["c++", "node.js", "work", "2023"])
    }

    @Test func chunksStayNearTheTargetSize() {
        let chunks = ReferenceIndex.chunks(of: longSpec())
        #expect(chunks.count > 10)
        #expect(chunks.allSatisfy { $0.text.count <= ReferenceIndex.chunkChars + 200 })
    }

    @Test func findsThePartAboutTheQuestion() {
        let index = ReferenceIndex(documents: [longSpec()])
        let found = index.search("How does reconciliation of the ledger work?", tokens: 400)
        #expect(!found.isEmpty)
        #expect(found[0].text.contains("billing ledger"))
        #expect(index.search("um okay", tokens: 400).isEmpty)
    }

    /// Words from the small talk around a question must not pull in a piece
    /// about something else: a piece needs the question's own words.
    @Test func excerptsNeedTheQuestionsOwnWords() {
        let index = ReferenceIndex(documents: [longSpec()])
        let query = "Thanks for joining today.\nWhy is the billing ledger reconciled nightly?"
        let found = index.search(query, focus: "Why is the billing ledger reconciled nightly?", tokens: 400)
        #expect(!found.isEmpty && found.allSatisfy { $0.text.contains("ledger") })
        #expect(index.search(query, focus: "When is the team offsite?", tokens: 400).isEmpty)
        // No question to match (a recap, a follow-up): no excerpts at all.
        #expect(ReferencePacker().pack(documents: [longSpec()], query: query, focus: nil, budget: 24_000).excerpts == nil)
    }

    @Test func packSendsShortDocumentsWholeAndLongOnesAsExcerpts() {
        let notes = ReferenceDocument(name: "Team notes.md", text: "Ledger owner: Dana Le (backend). Built in 2023.")
        let packer = ReferencePacker()
        let pack = packer.pack(documents: [notes, longSpec()], query: "Tell me about the ledger reconciliation", focus: "Tell me about the ledger reconciliation", budget: 24_000)
        #expect(pack.whole == "<document name=\"Team notes.md\" kind=\"Notes\">\n\(notes.text)\n</document>")
        #expect(pack.excerpts?.contains("<excerpt from=\"Spec.pdf\">") == true)
        #expect(pack.excerpts?.contains("reconciliation runs nightly") == true)
        #expect(!pack.truncated)
        #expect(pack.tokens < 24_000 / 2)
    }

    @Test func smallSourcesCutWholeDocumentsAndSkipExcerpts() {
        let big = ReferenceDocument(name: "Notes.md", text: String(repeating: "Prepared answer about teamwork. ", count: 400))
        #expect(!big.isLong)
        let pack = ReferencePacker().pack(documents: [big, longSpec()], query: "ledger", budget: 3_000)
        #expect(pack.truncated)
        #expect(ContextBuilder.tokens(pack.whole ?? "") <= Int(3_000 * ReferencePacker.wholeShare) + 20)
        #expect(pack.excerpts == nil)   // no room left besides the call itself
        #expect(ReferencePacker().pack(documents: [], query: "x", budget: 3_000) == .empty)
    }
}

@Suite struct ReferencePromptTests {

}

/// Records whole requests (system and user).
private final class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [[ChatMessage]] = []
    var all: [[ChatMessage]] { lock.lock(); defer { lock.unlock() }; return list }
    func add(_ m: [ChatMessage]) { lock.lock(); list.append(m); lock.unlock() }
}

@MainActor
@Suite struct ReferenceCoordinatorTests {
}
