import AVFoundation
import Foundation

@MainActor
final class FliClipChimePlayer {
    static let shared = FliClipChimePlayer()

    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
    private var isPrepared = false

    private init() {}

    func play() {
        prepareIfNeeded()

        let sampleRate = format.sampleRate
        let duration = 0.54
        let frameCount = AVAudioFrameCount(sampleRate * duration)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount),
              let channel = buffer.floatChannelData?[0] else {
            return
        }

        buffer.frameLength = frameCount
        for frame in 0..<Int(frameCount) {
            let t = Double(frame) / sampleRate
            let envelope = min(1.0, t / 0.018) * exp(-5.4 * t)
            let sparkle = sin(2.0 * .pi * 1_760.0 * t) * 0.42
            let body = sin(2.0 * .pi * 1_174.66 * t) * 0.34
            let low = sin(2.0 * .pi * 880.0 * t) * 0.22
            channel[frame] = Float((sparkle + body + low) * envelope)
        }

        player.scheduleBuffer(buffer, completionHandler: nil)
        if !player.isPlaying {
            player.play()
        }
    }

    private func prepareIfNeeded() {
        guard !isPrepared else {
            return
        }

        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        engine.mainMixerNode.outputVolume = 0.65

        do {
            try AVAudioSession.sharedInstance().setCategory(.ambient, options: [.mixWithOthers])
            try AVAudioSession.sharedInstance().setActive(true)
            try engine.start()
            isPrepared = true
        } catch {
            isPrepared = false
        }
    }
}
