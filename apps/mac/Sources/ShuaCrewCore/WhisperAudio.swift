import Foundation

/// The parts of Whisper dictation that need no microphone or server: the WAV it's sent and the text it returns.
public enum WhisperAudio {
    /// 16 kHz mono 16-bit PCM WAV, the format whisper.cpp reads without converting.
    public static func wav(_ samples: [Float]) -> Data {
        var pcm = Data(capacity: samples.count * 2)
        for s in samples { var v = Int16(max(-1, min(1, s)) * 32767).littleEndian; pcm.append(Data(bytes: &v, count: 2)) }
        func le<T: FixedWidthInteger>(_ v: T) -> Data { var x = v.littleEndian; return Data(bytes: &x, count: MemoryLayout<T>.size) }
        var d = Data("RIFF".utf8); d += le(UInt32(36 + pcm.count)); d += Data("WAVEfmt ".utf8)
        d += le(UInt32(16)); d += le(UInt16(1)); d += le(UInt16(1)); d += le(UInt32(16_000)); d += le(UInt32(32_000))
        d += le(UInt16(2)); d += le(UInt16(16)); d += Data("data".utf8); d += le(UInt32(pcm.count)); d += pcm
        return d
    }

    /// Whisper marks non-speech as [BLANK_AUDIO], (music) and the like: drop those and tidy the spacing.
    public static func clean(_ raw: String) -> String {
        raw.replacingOccurrences(of: #"\[[^\]]*\]|\([^)]*\)"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
