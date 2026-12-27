import AVFoundation

/// All effects are synthesized at launch, so the app ships no audio files.
final class Sound {
    enum Effect: CaseIterable { case pulse, nova, lance, enemy, hit, hurt, reload, empty, boom, pickup }

    private let engine = AVAudioEngine()
    private var players: [AVAudioPlayerNode] = []
    private var buffers: [Effect: AVAudioPCMBuffer] = [:]
    private var next = 0
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!

    init() {
        for _ in 0..<10 {
            let node = AVAudioPlayerNode()
            engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, format: format)
            players.append(node)
        }
        buffers[.pulse] = tone(0.13, from: 1500, to: 260, noise: 0.25, volume: 0.45)
        buffers[.nova] = tone(0.32, from: 420, to: 60, noise: 0.7, volume: 0.7)
        buffers[.lance] = tone(0.5, from: 2600, to: 90, noise: 0.2, volume: 0.65)
        buffers[.enemy] = tone(0.2, from: 700, to: 320, noise: 0.1, volume: 0.35)
        buffers[.hit] = tone(0.06, from: 2100, to: 2100, noise: 0, volume: 0.4)
        buffers[.hurt] = tone(0.22, from: 190, to: 90, noise: 0.4, volume: 0.8)
        buffers[.reload] = tone(0.09, from: 480, to: 820, noise: 0.5, volume: 0.35)
        buffers[.empty] = tone(0.04, from: 300, to: 250, noise: 0.5, volume: 0.3)
        buffers[.boom] = tone(0.55, from: 160, to: 35, noise: 0.85, volume: 0.8)
        buffers[.pickup] = tone(0.25, from: 600, to: 1500, noise: 0, volume: 0.4)
    }

    func activate() {
        let audio = AVAudioSession.sharedInstance()
        try? audio.setCategory(.playback, options: .mixWithOthers)
        try? audio.setActive(true)
        startIfNeeded()
    }

    private func startIfNeeded() {
        if !engine.isRunning { try? engine.start() }
    }

    func play(_ effect: Effect) {
        startIfNeeded()   // phone calls and route changes stop the engine
        guard engine.isRunning, let buffer = buffers[effect] else { return }
        let node = players[next]
        next = (next + 1) % players.count
        node.scheduleBuffer(buffer, at: nil, options: .interrupts)
        node.play()
    }

    private func tone(_ seconds: Double, from: Double, to: Double, noise: Float, volume: Float) -> AVAudioPCMBuffer? {
        let count = Int(seconds * format.sampleRate)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)),
              let samples = buffer.floatChannelData?[0] else { return nil }
        buffer.frameLength = AVAudioFrameCount(count)
        var phase = 0.0
        for i in 0..<count {
            let t = Double(i) / Double(count)
            let frequency = from * pow(to / from, t)
            phase += 2 * Double.pi * frequency / format.sampleRate
            let envelope = Float(pow(1 - t, 2)) * min(1, Float(i) / 60)
            let wave = Float(sin(phase)) * (1 - noise) + Float.random(in: -1...1) * noise
            samples[i] = wave * envelope * volume
        }
        return buffer
    }
}
