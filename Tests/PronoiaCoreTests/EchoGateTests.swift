import Foundation
import Testing
@testable import PronoiaCore

@Suite struct EchoGateTests {
    private let t0 = Date(timeIntervalSince1970: 2_000_000)

    @Test func micPassesUntilSpeakersPlayThenIsSilencedWithHangover() {
        let gate = EchoGate()
        let mic: [Int16] = [100, 200, 300]
        #expect(gate.filter(mic, at: t0) == mic)                       // nothing playing yet
        gate.noteSystem(rms: 0.2, at: t0.addingTimeInterval(1))
        #expect(gate.filter(mic, at: t0.addingTimeInterval(1.1)) == [0, 0, 0])
        #expect(gate.filter(mic, at: t0.addingTimeInterval(1.39)) == [0, 0, 0])   // inside the hangover
        #expect(gate.filter(mic, at: t0.addingTimeInterval(1.5)) == mic)           // speakers stopped
    }

    @Test func quietSystemAudioDoesNotGate() {
        let gate = EchoGate()
        gate.noteSystem(rms: 0.002, at: t0)   // room hiss / silence
        #expect(gate.shouldPassMic(at: t0.addingTimeInterval(0.1)))
    }
}
