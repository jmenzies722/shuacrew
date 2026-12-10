import Foundation
import Testing
@testable import ShuaCrewCore

@Suite struct WhisperAudioTests {
    @Test func wavHasAValid16kMonoHeader() {
        let d = WhisperAudio.wav([0, 0.5, -0.5, 1, -1])
        #expect(d.count == 44 + 5 * 2)
        #expect(String(data: d[0..<4], encoding: .ascii) == "RIFF")
        #expect(String(data: d[8..<16], encoding: .ascii) == "WAVEfmt ")
        let rate = d[24..<28].withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
        #expect(UInt32(littleEndian: rate) == 16_000)
        let channels = d[22..<24].withUnsafeBytes { $0.loadUnaligned(as: UInt16.self) }
        #expect(UInt16(littleEndian: channels) == 1)
    }

    @Test func samplesAreClampedNotWrapped() {
        let d = WhisperAudio.wav([2, -2])
        let a = d[44..<46].withUnsafeBytes { $0.loadUnaligned(as: Int16.self) }
        let b = d[46..<48].withUnsafeBytes { $0.loadUnaligned(as: Int16.self) }
        #expect(Int16(littleEndian: a) == 32767)
        #expect(Int16(littleEndian: b) == -32767)
    }

    @Test func dropsNonSpeechMarkers() {
        #expect(WhisperAudio.clean(" [BLANK_AUDIO] ") == "")
        #expect(WhisperAudio.clean(" Turn it up (music) on the HomePod.\n") == "Turn it up on the HomePod.")
        #expect(WhisperAudio.clean(" Testing the Shua voice.\n") == "Testing the Shua voice.")
    }
}
