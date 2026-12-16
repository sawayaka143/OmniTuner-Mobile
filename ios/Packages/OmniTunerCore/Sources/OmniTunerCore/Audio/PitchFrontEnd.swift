import Foundation

/// The tuner's input stage: band-limits raw mic samples and cuts them into overlapping
/// analysis windows for `PitchEngine`. The app's capture and the offline replay tool both
/// feed audio through this, so a replayed clip is analysed exactly as the phone would.
public final class PitchFrontEnd {
    public static let windowSize = 4096
    public static let analysisIntervalS: TimeInterval = 0.025
    public static let minHopSamples = 512
    // Two stacked biquads with these Qs make a 4th-order Butterworth high-pass.
    private static let highpassQA = 0.5412
    private static let highpassQB = 1.3066
    private static let lowpassHz = 3800.0
    private static let lowpassQ = 0.7

    public private(set) var sampleRate = 0.0
    public private(set) var lowestFrequency: Double?
    public private(set) var hopSamples = minHopSamples

    public var minFrequency: Double { PitchDetector.minFrequencyFor(lowestHz: lowestFrequency) }

    private let highpassA = BiquadFilter()
    private let highpassB = BiquadFilter()
    private let lowpass = BiquadFilter()
    private var scratchA: [Float] = []
    private var scratchB: [Float] = []
    private var ring = [Float](repeating: 0.0, count: windowSize)
    private var window = [Float](repeating: 0.0, count: windowSize)
    private var ringWrite = 0
    private var ringFilled = 0
    private var samplesSinceAnalysis = 0

    public init() {}

    /// Applies new filter settings without clearing their state, so changing the target
    /// string mid-capture doesn't click. Call `reset()` as well when the stream restarts.
    public func configure(sampleRate: Double, lowestFrequency: Double?) {
        self.sampleRate = sampleRate
        self.lowestFrequency = lowestFrequency
        hopSamples = max(Self.minHopSamples, Int((sampleRate * Self.analysisIntervalS).rounded()))
        let cutoff = PitchDetector.highpassHzFor(lowestHz: lowestFrequency)
        highpassA.setHighpassLinear(sampleRate: sampleRate, frequency: cutoff, q: Self.highpassQA)
        highpassB.setHighpassLinear(sampleRate: sampleRate, frequency: cutoff, q: Self.highpassQB)
        lowpass.setLowpassLinear(sampleRate: sampleRate, frequency: Self.lowpassHz, q: Self.lowpassQ)
    }

    public func reset() {
        highpassA.reset()
        highpassB.reset()
        lowpass.reset()
        ring.withUnsafeMutableBufferPointer { $0.initialize(repeating: 0.0) }
        ringWrite = 0
        ringFilled = 0
        samplesSinceAnalysis = 0
    }

    public func append(_ samples: [Float], count: Int) {
        guard count > 0 else { return }
        if scratchA.count < count {
            scratchA = [Float](repeating: 0.0, count: count)
            scratchB = [Float](repeating: 0.0, count: count)
        }
        highpassA.process(samples, output: &scratchA, count: count)
        highpassB.process(scratchA, output: &scratchB, count: count)
        lowpass.process(scratchB, output: &scratchA, count: count)

        var offset = 0
        while offset < count {
            let part = min(count - offset, Self.windowSize - ringWrite)
            ring.withUnsafeMutableBufferPointer { dst in
                scratchA.withUnsafeBufferPointer { src in
                    (dst.baseAddress! + ringWrite).update(from: src.baseAddress! + offset, count: part)
                }
            }
            ringWrite = (ringWrite + part) % Self.windowSize
            offset += part
        }
        ringFilled = min(Self.windowSize, ringFilled + count)
        samplesSinceAnalysis += count
    }

    /// Hands the newest full window to `body` once a hop's worth of new audio has arrived.
    /// At most one window per call: if analysis falls behind, the backlog is dropped rather
    /// than replayed, so the readout stays live.
    @discardableResult
    public func withNextWindow(_ body: (inout [Float]) -> Void) -> Bool {
        guard ringFilled == Self.windowSize, samplesSinceAnalysis >= hopSamples else { return false }
        let tailCount = Self.windowSize - ringWrite
        window.withUnsafeMutableBufferPointer { dst in
            ring.withUnsafeBufferPointer { src in
                dst.baseAddress!.update(from: src.baseAddress! + ringWrite, count: tailCount)
                if ringWrite > 0 {
                    (dst.baseAddress! + tailCount).update(from: src.baseAddress!, count: ringWrite)
                }
            }
        }
        samplesSinceAnalysis = min(max(0, samplesSinceAnalysis - hopSamples), hopSamples - 1)
        body(&window)
        return true
    }
}
