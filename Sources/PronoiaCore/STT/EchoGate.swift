import Foundation

/// Stops the microphone from re-transcribing the speakers. The app already has
/// the speaker signal (the system-audio channel), so while it is audibly playing
/// the mic feed is replaced by silence. A short hangover covers the room's delay.
/// Trade-off: you are not transcribed while the other side is loud, which is fine
/// for a prompter (their question matters, your interruptions rarely do).
///
/// Thread-safe: the two capture callbacks run on different threads.
public final class EchoGate: @unchecked Sendable {
    /// System-audio RMS (0...1) above which the speakers count as playing.
    public let activeLevel: Double
    /// How long after the last loud system batch the mic stays muted.
    public let hangover: TimeInterval

    private let lock = NSLock()
    private var lastActive: Date?

    public init(activeLevel: Double = 0.01, hangover: TimeInterval = 0.4) {
        self.activeLevel = activeLevel
        self.hangover = hangover
    }

    /// Call for every system-audio batch.
    public func noteSystem(rms: Double, at time: Date = Date()) {
        guard rms >= activeLevel else { return }
        lock.lock(); lastActive = time; lock.unlock()
    }

    /// Should this moment's microphone audio reach the recognizer?
    public func shouldPassMic(at time: Date = Date()) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let last = lastActive else { return true }
        return time.timeIntervalSince(last) > hangover
    }

    /// The mic batch to forward: itself, or silence of the same length while gated.
    public func filter(_ samples: [Int16], at time: Date = Date()) -> [Int16] {
        shouldPassMic(at: time) ? samples : [Int16](repeating: 0, count: samples.count)
    }
}
