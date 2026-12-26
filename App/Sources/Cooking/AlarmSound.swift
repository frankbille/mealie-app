import AVFoundation
import UIKit

/// Plays a synthesised bell loop until stopped; `.playback` makes it audible with the silent switch on.
final class AlarmSound {
    private var player: AVAudioPlayer?
    private var haptics: Task<Void, Never>?

    func start() {
        guard haptics == nil else { return }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        try? AVAudioSession.sharedInstance().setActive(true)
        player = try? AVAudioPlayer(data: Self.waveform)
        player?.numberOfLoops = -1
        player?.play()
        haptics = Task { @MainActor in
            let generator = UINotificationFeedbackGenerator()
            while !Task.isCancelled {
                generator.notificationOccurred(.warning)
                try? await Task.sleep(for: .seconds(1.6))
            }
        }
    }

    func stop() {
        guard haptics != nil else { return } // the audio system is slow to answer, and this is asked at every launch
        haptics?.cancel(); haptics = nil
        player?.stop(); player = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// Three soft bell strikes and a pause, 16-bit mono WAV.
    private static let waveform: Data = {
        let rate = 44_100.0
        var samples: [Int16] = []
        for strike in 0..<3 {
            let frequency = 880.0 * (strike == 2 ? 1.25 : 1)
            for i in 0..<Int(rate * 0.45) {
                let t = Double(i) / rate
                let envelope = min(1, t * 200) * exp(-t * 7)
                let tone = sin(2 * .pi * frequency * t) + 0.35 * sin(2 * .pi * frequency * 2.01 * t)
                samples.append(Int16(max(-1, min(1, tone * envelope * 0.55)) * Double(Int16.max)))
            }
            samples.append(contentsOf: [Int16](repeating: 0, count: Int(rate * 0.05)))
        }
        samples.append(contentsOf: [Int16](repeating: 0, count: Int(rate * 0.7)))
        var data = Data()
        func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        let byteCount = UInt32(samples.count * 2)
        data.append(contentsOf: Array("RIFF".utf8)); put(36 + byteCount); data.append(contentsOf: Array("WAVEfmt ".utf8))
        put(UInt32(16)); put(UInt16(1)); put(UInt16(1)); put(UInt32(rate)); put(UInt32(rate) * 2); put(UInt16(2)); put(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); put(byteCount)
        samples.forEach { put($0) }
        return data
    }()
}
