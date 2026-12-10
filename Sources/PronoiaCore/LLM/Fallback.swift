import Foundation

/// One place an answer can come from, ready to stream.
public struct FallbackSource: Sendable {
    public var id: String
    public var name: String
    /// How long to wait for the first text before trying the next source.
    public var firstTokenTimeout: TimeInterval
    public var streamer: AnswerSession.Streamer

    public init(id: String, name: String, firstTokenTimeout: TimeInterval, streamer: @escaping AnswerSession.Streamer) {
        self.id = id
        self.name = name
        self.firstTokenTimeout = firstTokenTimeout
        self.streamer = streamer
    }
}

/// Sources that failed recently, kept out of rotation for `ProviderErrorKind.cooldown`.
public final class CooldownBook: @unchecked Sendable {
    private let lock = NSLock()
    private var until: [String: Date] = [:]

    public init() {}

    public func isCooling(_ id: String, now: Date = Date()) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return (until[id] ?? .distantPast) > now
    }

    public func mark(_ id: String, kind: ProviderErrorKind, now: Date = Date()) {
        lock.lock(); defer { lock.unlock() }
        until[id] = now.addingTimeInterval(kind.cooldown)
    }

    public func clear(_ id: String) {
        lock.lock(); defer { lock.unlock() }
        until[id] = nil
    }
}

/// Runs sources in order until one answers. A source is abandoned when it fails,
/// returns nothing, or shows no text within its `firstTokenTimeout` (only while a
/// next source exists). Once text has been shown it is never replaced: a failure
/// or a silence longer than `stallTimeout` ends the answer with what arrived.
public enum FallbackStreamer {
    public static let stallTimeout: TimeInterval = 20

    public static func make(
        sources: [FallbackSource],
        book: CooldownBook,
        stallTimeout: TimeInterval = stallTimeout,
        onSwitch: (@Sendable (_ from: String, _ to: String, _ reason: ProviderErrorKind) -> Void)? = nil
    ) -> AnswerSession.Streamer {
        { messages in
            AsyncThrowingStream { continuation in
                let task = Task {
                    // Cooling sources go last, as a last resort, instead of being skipped.
                    let ordered = sources.filter { !book.isCooling($0.id) } + sources.filter { book.isCooling($0.id) }
                    var lastError: Error = ProviderError(kind: .unknown, message: "No answer source is set.")
                    for (i, source) in ordered.enumerated() {
                        if Task.isCancelled { continuation.finish(); return }
                        let isLast = i == ordered.count - 1
                        let outcome = await attempt(
                            source, messages: messages, into: continuation,
                            firstTokenTimeout: isLast ? nil : source.firstTokenTimeout,
                            stallTimeout: stallTimeout
                        )
                        switch outcome {
                        case .finished:
                            book.clear(source.id)
                            continuation.finish()
                            return
                        case .cancelled:
                            continuation.finish()
                            return
                        case .failedAfterText(let error):
                            continuation.finish(throwing: error)
                            return
                        case .failedBeforeText(let error):
                            book.mark(source.id, kind: error.kind)
                            lastError = error
                            if !isLast { onSwitch?(source.name, ordered[i + 1].name, error.kind) }
                        }
                    }
                    continuation.finish(throwing: lastError)
                }
                continuation.onTermination = { _ in task.cancel() }
            }
        }
    }

    enum Outcome {
        case finished, cancelled
        case failedBeforeText(ProviderError)
        case failedAfterText(ProviderError)
    }

    /// Shared between the reader and the watchdog so text is never yielded after
    /// the watchdog gave up on a source.
    private final class Progress: @unchecked Sendable {
        private let lock = NSLock()
        private(set) var started = false
        private var abandoned = false
        private var last = Date()

        /// Marks a chunk; false when the source was already abandoned.
        func chunk() -> Bool {
            lock.lock(); defer { lock.unlock() }
            if abandoned { return false }
            started = true
            last = Date()
            return true
        }

        enum Verdict { case fine, noFirstToken, stalled }

        func check(firstTokenTimeout: TimeInterval?, stallTimeout: TimeInterval, startedAt: Date) -> Verdict {
            lock.lock(); defer { lock.unlock() }
            let now = Date()
            if !started {
                if let firstTokenTimeout, now.timeIntervalSince(startedAt) >= firstTokenTimeout { abandoned = true; return .noFirstToken }
                if now.timeIntervalSince(startedAt) >= max(stallTimeout, firstTokenTimeout ?? 0) * 3 { abandoned = true; return .noFirstToken }
                return .fine
            }
            if now.timeIntervalSince(last) >= stallTimeout { abandoned = true; return .stalled }
            return .fine
        }

        var hasStarted: Bool { lock.lock(); defer { lock.unlock() }; return started }
    }

    private static func attempt(
        _ source: FallbackSource,
        messages: [ChatMessage],
        into continuation: AsyncThrowingStream<String, Error>.Continuation,
        firstTokenTimeout: TimeInterval?,
        stallTimeout: TimeInterval
    ) async -> Outcome {
        let progress = Progress()
        let startedAt = Date()
        return await withTaskGroup(of: Outcome?.self) { group in
            group.addTask {
                do {
                    for try await chunk in source.streamer(messages) {
                        guard progress.chunk() else { return nil }
                        continuation.yield(chunk)
                    }
                    if Task.isCancelled { return .cancelled }
                    return progress.hasStarted
                        ? .finished
                        : .failedBeforeText(ProviderError(kind: .zeroToken, message: "\(source.name) returned no answer."))
                } catch {
                    if Task.isCancelled || error is CancellationError { return .cancelled }
                    let pe = (error as? ProviderError)
                        ?? ProviderError(kind: ErrorClassifier.classify(status: nil, message: error.localizedDescription), message: error.localizedDescription)
                    return progress.hasStarted ? .failedAfterText(pe) : .failedBeforeText(pe)
                }
            }
            group.addTask {
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 100_000_000)
                    switch progress.check(firstTokenTimeout: firstTokenTimeout, stallTimeout: stallTimeout, startedAt: startedAt) {
                    case .fine: continue
                    case .noFirstToken:
                        return .failedBeforeText(ProviderError(kind: .timeout, message: "\(source.name) did not start answering in time."))
                    case .stalled:
                        return .failedAfterText(ProviderError(kind: .stall, message: "\(source.name) stopped in the middle of the answer."))
                    }
                }
                return nil
            }
            var result: Outcome = .cancelled
            for await outcome in group {
                if let outcome { result = outcome; break }
            }
            group.cancelAll()
            return result
        }
    }
}
