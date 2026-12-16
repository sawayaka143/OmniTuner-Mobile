import Foundation

public final class PitchEngine {
    private let detector = PitchDetector()
    private let gate = AdaptiveNoiseGate()
    private let tracker = PitchTracker()

    public var frequency: Double? { tracker.frequency }
    public var trackingState: PitchTrackingState { tracker.trackingState }

    public init() {}

    public func start() {
        gate.reset()
        tracker.reset()
        tracker.markListening()
    }

    public func stop() {
        gate.reset()
        tracker.reset()
        tracker.markIdle()
    }

    public func process(window: inout [Float], sampleRate: Double, minFrequency: Double) -> PitchEstimate {
        let usedGate = gate.gate
        var estimate = detector.analyse(
            buffer: &window,
            sampleRate: sampleRate,
            silenceGate: usedGate,
            minFrequency: minFrequency,
            trackedFrequency: tracker.trackedFrequency
        )
        if let raw = estimate.frequency, let track = tracker.trackedFrequency,
           Self.isPhantomSubharmonic(track: track, raw: raw, window: window, sampleRate: sampleRate) {
            estimate.trackedFrequency = nil
            estimate.trackedClarity = 0.0
        }
        tracker.update(estimate: estimate, gate: usedGate)
        gate.update(rms: estimate.inputLevel, pitched: tracker.pitched)
        return estimate
    }

    static let phantomMarginDb = 25.0
    private static let harmonicToleranceCents = 40.0

    /// The tracker prefers its tracked note over a raw reading at 2, 3 or 4 times it, because a
    /// fading fundamental often makes the detector jump up an octave. But a note's waveform also
    /// repeats at 2, 3 and 4 periods, so a track that started too low can hold on forever while
    /// the raw reading is right. The spectrum settles it: a real lower note has energy at its own
    /// partials that the raw note doesn't share (for twice the track: 1, 3, 5, 7 times the track).
    /// When those are all far below the raw note's partials, the tracked note isn't there.
    static func isPhantomSubharmonic(track: Double, raw: Double, window: [Float], sampleRate: Double) -> Bool {
        guard track > 0, raw > track else { return false }
        let multiple = (raw / track).rounded()
        guard (2...4).contains(multiple),
              abs(1200.0 * log2(raw / (track * multiple))) <= harmonicToleranceCents else { return false }
        let k = Int(multiple)
        let limit = min(4000.0, sampleRate * 0.45)
        var ownDb = -Double.infinity
        for m in 1...7 where m % k != 0 {
            let f = Double(m) * track
            if f < limit { ownDb = max(ownDb, powerDb(at: f, window: window, sampleRate: sampleRate)) }
        }
        var sharedDb = -Double.infinity
        for j in 1...3 {
            let f = Double(j) * raw
            if f < limit { sharedDb = max(sharedDb, powerDb(at: f, window: window, sampleRate: sampleRate)) }
        }
        return ownDb < sharedDb - phantomMarginDb
    }

    /// Hann-windowed Goertzel power at one frequency.
    private static func powerDb(at frequency: Double, window: [Float], sampleRate: Double) -> Double {
        let n = window.count
        guard n > 1 else { return -200.0 }
        let coeff = 2.0 * cos(2.0 * Double.pi * frequency / sampleRate)
        var s1 = 0.0
        var s2 = 0.0
        let hannStep = 2.0 * Double.pi / Double(n - 1)
        for i in 0..<n {
            let x = Double(window[i]) * (0.5 - 0.5 * cos(hannStep * Double(i)))
            let s0 = x + coeff * s1 - s2
            s2 = s1
            s1 = s0
        }
        let power = max(1e-20, s1 * s1 + s2 * s2 - coeff * s1 * s2)
        return 10.0 * log10(power)
    }
}
