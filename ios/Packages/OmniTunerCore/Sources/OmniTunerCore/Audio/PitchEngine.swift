import Foundation

public final class PitchEngine {
    private let detector = PitchDetector()
    private let tracker = PitchTracker()

    public var frequency: Double? { tracker.frequency }
    public var trackingState: PitchTrackingState { tracker.trackingState }

    public init() {}

    /// Below this the input is digital silence (a muted or disconnected mic). Anything above is
    /// analysed: whether a quiet sound is a string is decided by its spectrum, not its loudness.
    static let digitalSilenceRms = 0.000001

    public func start() {
        tracker.reset()
        tracker.markListening()
    }

    public func stop() {
        tracker.reset()
        tracker.markIdle()
    }

    public func process(window: inout [Float], sampleRate: Double, minFrequency: Double) -> PitchEstimate {
        var estimate = detector.analyse(
            buffer: &window,
            sampleRate: sampleRate,
            silenceGate: Self.digitalSilenceRms,
            minFrequency: minFrequency,
            trackedFrequency: tracker.trackedFrequency
        )
        var shownIsPhantom = false
        if let raw = estimate.frequency, let track = tracker.trackedFrequency,
           Self.isPhantomSubharmonic(track: track, raw: raw, window: window, sampleRate: sampleRate) {
            estimate.trackedFrequency = nil
            estimate.trackedClarity = 0.0
            shownIsPhantom = true
        }
        let noteSnrDb = tracker.frequency.map { Self.partialsAboveNoiseDb(frequency: $0, window: window, sampleRate: sampleRate) }
        tracker.update(estimate: estimate, noteSnrDb: noteSnrDb, shownIsPhantom: shownIsPhantom)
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

    /// How far a note's first six partials stand above the noise right beside them, in dB.
    /// Noise spreads over every frequency while a string's energy sits on its partials, so this
    /// stays high long after the overall level has sunk to the room's.
    static func partialsAboveNoiseDb(frequency: Double, window: [Float], sampleRate: Double) -> Double {
        let binHz = sampleRate / Double(window.count)
        let limit = min(4000.0, sampleRate * 0.45)
        var signal = 0.0
        var noise = 0.0
        for h in 1...6 {
            let f = frequency * Double(h)
            if f + 8.0 * binHz >= limit { break }
            signal += pow(10.0, powerDb(at: f, window: window, sampleRate: sampleRate) / 10.0)
            var neighbours: [Double] = []
            for offset in [4.0, 6.0, 8.0] {
                for side in [-1.0, 1.0] {
                    neighbours.append(powerDb(at: f + side * offset * binHz, window: window, sampleRate: sampleRate))
                }
            }
            neighbours.sort()
            noise += pow(10.0, neighbours[neighbours.count / 2] / 10.0)
        }
        guard signal > 0, noise > 0 else { return -100.0 }
        return 10.0 * log10(signal / noise)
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
