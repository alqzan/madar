import AVFoundation

/// «صوت قلب الورق»: a very soft synthesized paper rustle on a page turn. No audio file ships;
/// each turn renders ~120 ms of filtered noise with a fast attack and exponential decay.
/// `.ambient` + `.mixWithOthers` never interrupts the user's audio and follows the silent switch.
@MainActor final class PaperSound {
    static let shared = PaperSound()

    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
    private var configured = false
    private var lastTurn = Date.distantPast

    private init() {}

    /// Call only when `core.paperSound` is on and the user really changed page.
    func turn() {
        let now = Date()
        guard now.timeIntervalSince(lastTurn) >= 0.15 else { return }
        lastTurn = now
        guard prepare() else { return }
        player.scheduleBuffer(rustle(), at: nil, options: .interrupts)
        if !player.isPlaying { player.play() }
    }

    private func prepare() -> Bool {
        if !configured {
            #if os(iOS)
            let session = AVAudioSession.sharedInstance()
            do { try session.setCategory(.ambient, mode: .default, options: [.mixWithOthers]) } catch { return false }
            #endif
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: format)
            engine.mainMixerNode.outputVolume = 1
            configured = true
        }
        if !engine.isRunning {
            do {
                #if os(iOS)
                try AVAudioSession.sharedInstance().setActive(true)
                #endif
                try engine.start()
            } catch { return false }
        }
        return true
    }

    private func rustle() -> AVAudioPCMBuffer {
        let rate = format.sampleRate
        let duration = Double.random(in: 0.11...0.13)
        let count = AVAudioFrameCount(rate * duration)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count)!
        buffer.frameLength = count
        let samples = buffer.floatChannelData![0]
        let attack = rate * 0.006
        let decay = Double.random(in: 22...30) / duration   // exp(-decay * t): about -26 dB at the end
        // One-pole low-pass (softens the hiss) minus a slower one (removes the rumble) = a gentle band.
        let high = Float.random(in: 0.30...0.42), low = Float(0.04)
        var a: Float = 0, b: Float = 0
        for i in 0..<Int(count) {
            let t = Double(i) / rate
            let envelope = Float(min(1, Double(i) / attack) * exp(-decay * t))
            // Slow random crinkle so it reads as paper, not as a flat noise burst.
            let crinkle = Float(0.7 + 0.3 * sin(t * Double.random(in: 180...260) + 1))
            let noise = Float.random(in: -1...1)
            a += high * (noise - a)
            b += low * (noise - b)
            samples[i] = (a - b) * envelope * crinkle * 0.15
        }
        return buffer
    }
}
