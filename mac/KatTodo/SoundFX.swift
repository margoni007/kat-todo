import Foundation
import AVFoundation

/// Zero-asset synthesized WAV PCM sound effects (muted by default).
@MainActor
final class SoundFX {
    static let shared = SoundFX()

    private let chimeData: Data
    private let celebrateData: Data
    private let purrData: Data
    private var activePlayer: AVAudioPlayer?

    private init() {
        chimeData = Self.makeChimeWAV(frequencies: [587.33, 880.0], noteDuration: 0.085, gain: 0.16)
        celebrateData = Self.makeChimeWAV(frequencies: [523.25, 659.25, 783.99, 1046.5], noteDuration: 0.075, gain: 0.15)
        purrData = Self.makePurrWAV(duration: 0.42, gain: 0.12)
    }

    func playChime() {
        guard Store.shared.soundEnabled else { return }
        play(chimeData)
    }

    func playCelebrate() {
        guard Store.shared.soundEnabled else { return }
        play(celebrateData)
    }

    func playPurr() {
        guard Store.shared.soundEnabled else { return }
        play(purrData)
    }

    private func play(_ data: Data) {
        guard let player = try? AVAudioPlayer(data: data) else { return }
        player.volume = 0.7
        player.prepareToPlay()
        player.play()
        activePlayer = player
    }

    private static func makeChimeWAV(frequencies: [Double], noteDuration: Double, gain: Double) -> Data {
        let sampleRate = 22050
        let noteSamples = max(1, Int(Double(sampleRate) * noteDuration))
        let totalSamples = noteSamples * frequencies.count
        var samples = [Int16](repeating: 0, count: totalSamples)
        for (idx, freq) in frequencies.enumerated() {
            let start = idx * noteSamples
            for i in 0..<noteSamples {
                let t = Double(i) / Double(sampleRate)
                let env = sin(min(1.0, t / 0.008) * .pi / 2.0) * exp(-t * 14.0)
                let tone = sin(2.0 * .pi * freq * t) + 0.25 * sin(4.0 * .pi * freq * t)
                let v = max(-1.0, min(1.0, tone * env * gain))
                samples[start + i] = Int16(v * Double(Int16.max))
            }
        }
        return encodeWAV(samples: samples, sampleRate: sampleRate)
    }

    private static func makePurrWAV(duration: Double, gain: Double) -> Data {
        let sampleRate = 22050
        let totalSamples = max(1, Int(Double(sampleRate) * duration))
        var samples = [Int16](repeating: 0, count: totalSamples)
        for i in 0..<totalSamples {
            let t = Double(i) / Double(sampleRate)
            let fadeIn = min(1.0, t / 0.06)
            let fadeOut = min(1.0, (duration - t) / 0.12)
            let env = max(0.0, fadeIn * fadeOut)
            let modulation = 0.55 + 0.45 * sin(2.0 * .pi * 24.0 * t)
            let carrier = sin(2.0 * .pi * 58.0 * t) + 0.45 * sin(2.0 * .pi * 116.0 * t)
            let v = max(-1.0, min(1.0, carrier * modulation * env * gain))
            samples[i] = Int16(v * Double(Int16.max))
        }
        return encodeWAV(samples: samples, sampleRate: sampleRate)
    }

    private static func encodeWAV(samples: [Int16], sampleRate: Int) -> Data {
        let byteCount = samples.count * 2
        var data = Data()
        data.reserveCapacity(44 + byteCount)

        func appendASCII(_ s: String) { data.append(contentsOf: s.utf8) }
        func appendUInt32(_ v: UInt32) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        func appendUInt16(_ v: UInt16) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }

        appendASCII("RIFF")
        appendUInt32(UInt32(36 + byteCount))
        appendASCII("WAVE")
        appendASCII("fmt ")
        appendUInt32(16)
        appendUInt16(1) // PCM
        appendUInt16(1) // mono
        appendUInt32(UInt32(sampleRate))
        appendUInt32(UInt32(sampleRate * 2))
        appendUInt16(2) // block align
        appendUInt16(16) // bits per sample
        appendASCII("data")
        appendUInt32(UInt32(byteCount))
        for sample in samples {
            var le = sample.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        return data
    }
}
