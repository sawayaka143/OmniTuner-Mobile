import AVFoundation
import Foundation
import OmniTunerCore

@MainActor
public final class NoteAudio {
    private struct DecodedSample {
        let sampleRate: Double
        let samples: [Float]
    }

    private static let outputSampleRate: Double = 48000.0
    private static let sampleDurationSeconds: Double = 1.6
    private static let synthDurationSeconds: Double = 0.55
    private static let voiceCount = 8

    private var engine: AVAudioEngine?
    private var players: [AVAudioPlayerNode] = []
    private var nextVoice = 0
    private let outputFormat = AVAudioFormat(standardFormatWithSampleRate: outputSampleRate, channels: 1)!
    private var decodedCache: [String: DecodedSample] = [:]

    public init() {}

    @discardableResult
    public func playChime(referencePitch: Double = 440.0) -> TimeInterval {
        let samples = NoteSynth.renderChime(sampleRate: Self.outputSampleRate, ref: referencePitch)
        play(samples: samples)
        return Double(samples.count) / Self.outputSampleRate
    }

    @discardableResult
    public func playNote(midi: Int, durationSeconds: Double? = nil, referencePitch: Double = 440.0) -> TimeInterval {
        if let samples = renderGuitarSample(
            midi: midi,
            durationSeconds: durationSeconds ?? Self.sampleDurationSeconds,
            referencePitch: referencePitch
        ) {
            play(samples: samples)
            return Double(samples.count) / Self.outputSampleRate
        }
        let synth = NoteSynth.renderNote(
            midi: midi,
            sampleRate: Self.outputSampleRate,
            durationSeconds: durationSeconds ?? Self.synthDurationSeconds,
            ref: referencePitch
        )
        play(samples: synth)
        return Double(synth.count) / Self.outputSampleRate
    }

    private func renderGuitarSample(midi: Int, durationSeconds: Double, referencePitch: Double) -> [Float]? {
        guard let sample = nearestGuitarSample(midi: midi),
              let decoded = loadSample(file: sample.file),
              decoded.samples.count > 1 else {
            return nil
        }

        let rate = guitarSamplePlaybackRate(midi: midi, rootMidi: sample.rootMidi) * (referencePitch / 440.0)
        let sourceRate = decoded.sampleRate
        let step = (sourceRate * rate) / Self.outputSampleRate
        let maxOutFrames = Int(durationSeconds * Self.outputSampleRate)
        let availableOutFrames = Int(Double(decoded.samples.count - 1) / step)
        let outCount = max(1, min(maxOutFrames, availableOutFrames))

        var out = [Float](repeating: 0.0, count: outCount)
        let src = decoded.samples
        for i in 0..<outCount {
            let srcPos = Double(i) * step
            let idx = Int(srcPos)
            let frac = Float(srcPos - Double(idx))
            let a = src[idx]
            let b = idx + 1 < src.count ? src[idx + 1] : a
            out[i] = a + (b - a) * frac
        }

        // Gentle 12ms fade-out at end so truncated samples never click.
        let fadeFrames = min(outCount, Int(0.012 * Self.outputSampleRate))
        if fadeFrames > 1 {
            let start = outCount - fadeFrames
            for k in 0..<fadeFrames {
                let gain = Float(fadeFrames - 1 - k) / Float(fadeFrames)
                out[start + k] *= gain
            }
        }
        return out
    }

    private func loadSample(file: String) -> DecodedSample? {
        if let cached = decodedCache[file] { return cached }
        let stem = (file as NSString).deletingPathExtension
        let ext = (file as NSString).pathExtension
        guard let url = Bundle.main.url(forResource: stem, withExtension: "m4a")
            ?? Bundle.main.url(forResource: stem, withExtension: ext),
              let audioFile = try? AVAudioFile(forReading: url) else {
            return nil
        }
        let format = audioFile.processingFormat
        let frameCapacity = AVAudioFrameCount(audioFile.length)
        guard frameCapacity > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCapacity) else {
            return nil
        }
        do {
            try audioFile.read(into: buffer)
        } catch {
            return nil
        }
        let count = Int(buffer.frameLength)
        guard count > 0, let channel = buffer.floatChannelData?[0] else { return nil }
        let samples = Array(UnsafeBufferPointer(start: channel, count: count))
        let decoded = DecodedSample(sampleRate: format.sampleRate, samples: samples)
        decodedCache[file] = decoded
        return decoded
    }

    private func ensureEngine() -> Bool {
        if let engine, engine.isRunning { return true }
        let engine = self.engine ?? AVAudioEngine()
        if players.isEmpty {
            let mainMixer = engine.mainMixerNode
            for _ in 0..<Self.voiceCount {
                let player = AVAudioPlayerNode()
                engine.attach(player)
                engine.connect(player, to: mainMixer, format: outputFormat)
                players.append(player)
            }
        }
        do {
            try engine.start()
            self.engine = engine
            return true
        } catch {
            return false
        }
    }

    private func play(samples: [Float]) {
        guard !samples.isEmpty else { return }
        if AVAudioSession.sharedInstance().category != .playAndRecord {
            AudioSessionCoordinator.configureForPlayback()
        }
        guard ensureEngine(), !players.isEmpty else { return }
        let frameCount = AVAudioFrameCount(samples.count)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: frameCount) else { return }
        buffer.frameLength = frameCount
        if let channel = buffer.floatChannelData?[0] {
            samples.withUnsafeBufferPointer { ptr in
                if let base = ptr.baseAddress {
                    channel.update(from: base, count: samples.count)
                }
            }
        }
        let player = players[nextVoice]
        nextVoice = (nextVoice + 1) % players.count
        player.stop()
        player.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
        player.play()
    }
}
