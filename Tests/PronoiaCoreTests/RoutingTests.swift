import Foundation
import Testing
@testable import PronoiaCore

/// A source that waits `delay`, then yields `chunks` (spaced by `gap`), then fails or finishes.
private func source(_ name: String, delay: Double = 0, chunks: [String] = [], gap: Double = 0, fail: ProviderErrorKind? = nil, timeout: Double = 1) -> FallbackSource {
    FallbackSource(id: name, name: name, firstTokenTimeout: timeout) { _ in
        AsyncThrowingStream { c in
            let t = Task {
                try? await Task.sleep(nanoseconds: UInt64(delay * 1e9))
                for chunk in chunks {
                    if Task.isCancelled { c.finish(); return }
                    c.yield(chunk)
                    if gap > 0 { try? await Task.sleep(nanoseconds: UInt64(gap * 1e9)) }
                }
                if Task.isCancelled { c.finish(); return }
                if let fail { c.finish(throwing: ProviderError(kind: fail, message: "\(name) \(fail)")) } else { c.finish() }
            }
            c.onTermination = { _ in t.cancel() }
        }
    }
}

private func run(_ streamer: AnswerSession.Streamer) async -> (text: String, error: ProviderError?) {
    var text = ""
    do {
        for try await chunk in streamer([ChatMessage(.user, "q")]) { text += chunk }
        return (text, nil)
    } catch {
        return (text, error as? ProviderError)
    }
}

private final class Switches: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [String] = []
    func add(_ s: String) { lock.lock(); list.append(s); lock.unlock() }
    var all: [String] { lock.lock(); defer { lock.unlock() }; return list }
}

@Suite struct FallbackTests {
    @Test func errorBeforeTextMovesToNextSource() async {
        let switches = Switches()
        let book = CooldownBook()
        let s = FallbackStreamer.make(
            sources: [source("A", fail: .rateLimit), source("B", chunks: ["hi"])],
            book: book, onSwitch: { from, to, _ in switches.add("\(from)>\(to)") }
        )
        let r = await run(s)
        #expect(r.text == "hi")
        #expect(r.error == nil)
        #expect(switches.all == ["A>B"])
        #expect(book.isCooling("A"))
    }

    @Test func slowFirstTokenMovesToNextSource() async {
        let s = FallbackStreamer.make(sources: [source("A", delay: 2, chunks: ["late"], timeout: 0.3), source("B", chunks: ["fast"])], book: CooldownBook())
        let r = await run(s)
        #expect(r.text == "fast")
    }

    @Test func emptyAnswerMovesToNextSource() async {
        let s = FallbackStreamer.make(sources: [source("A"), source("B", chunks: ["ok"])], book: CooldownBook())
        #expect(await run(s).text == "ok")
    }

    @Test func startedAnswerIsNeverReplaced() async {
        let s = FallbackStreamer.make(sources: [source("A", chunks: ["part"], fail: .network), source("B", chunks: ["other"])], book: CooldownBook())
        let r = await run(s)
        #expect(r.text == "part")
        #expect(r.error?.kind == .network)
    }

    @Test func stallAfterTextEndsWithWhatArrived() async {
        let s = FallbackStreamer.make(sources: [source("A", chunks: ["one", "two"], gap: 2), source("B", chunks: ["x"])], book: CooldownBook(), stallTimeout: 0.3)
        let r = await run(s)
        #expect(r.text == "one")
        #expect(r.error?.kind == .stall)
    }

    @Test func lastSourceGetsNoFirstTokenDeadline() async {
        let s = FallbackStreamer.make(sources: [source("A", fail: .overloaded), source("B", delay: 0.5, chunks: ["slow but only"], timeout: 0.1)], book: CooldownBook())
        #expect(await run(s).text == "slow but only")
    }

    @Test func allFailReportsLastError() async {
        let s = FallbackStreamer.make(sources: [source("A", fail: .rateLimit), source("B", fail: .auth)], book: CooldownBook())
        let r = await run(s)
        #expect(r.text.isEmpty)
        #expect(r.error?.kind == .auth)
    }

    @Test func coolingSourceGoesLast() async {
        let book = CooldownBook()
        book.mark("A", kind: .rateLimit)
        let switches = Switches()
        let s = FallbackStreamer.make(sources: [source("A", chunks: ["a"]), source("B", chunks: ["b"])], book: book, onSwitch: { f, t, _ in switches.add("\(f)>\(t)") })
        #expect(await run(s).text == "b")
        #expect(switches.all.isEmpty)
    }
}
