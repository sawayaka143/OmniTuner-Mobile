import Foundation

public enum PitchTrackingState: Sendable, Hashable {
    case idle
    case listening
    case locked
    case holding
}

public final class PitchTracker {
    public static let smoothingWindow = 3
    public static let emaAlpha = 0.25
    public static let adaptiveAlphaCents = 20.0
    public static let maxSmoothingJumpCents = 40.0
    public static let harmonicCoherenceCents = 380.0
    public static let harmonicJumpFrames = 3
    public static let harmonicToleranceCents = 40.0
    public static let sustainSnrDb = 8.0
    /// An attack is the level rising this much within `attackWindowFrames` (about 100 ms).
    public static let attackRiseDb = 6.0
    public static let attackWindowFrames = 4
    public static let strayCents = 60.0
    /// How long after an attack a new note may still appear (frames of about 25 ms).
    public static let pluckWindowFrames = 12
    public static let settleFrames = 5
    public static let lockSpreadCents = 15.0
    public static let trackContinueClarity = 0.45
    public static let onsetRiseDb = 3.0
    public static let onsetFrames = 3
    public static let maxDropoutHoldFrames = 6

    private static let harmonicRatios = [2.0, 3.0, 4.0]

    public private(set) var frequency: Double?
    public private(set) var trackingState: PitchTrackingState = .idle


    public var trackedFrequency: Double? {
        recentLogFreqs.count >= Self.smoothingWindow ? smoothedFrequency : nil
    }

    private var recentLogFreqs: [Double] = []
    private var smoothedFrequency: Double?
    private var emaLogFreq: Double?
    private var missedFrames = 0
    private var previousLevelDb: Double?
    private var onsetFramesLeft = 0
    private var recentLevelsDb: [Double] = []
    /// Raw readings, for the steadiness check before a new note is shown.
    private var settleLogFreqs: [Double] = []
    /// Readings of a candidate new note while the shown one is still on screen.
    private var pendingLogs: [Double] = []
    private var framesSinceAttack = Int.max
    private var noteRinging = false
    private var shownIsPhantom = false

    public init() {}

    /// `noteSnrDb`: how far the shown note's own partials stand above the noise in this window
    /// (nil when no note is shown). `shownIsPhantom`: the raw reading is 2-4x the tracked note and
    /// the tracked note's own partials are missing, so the shown note was a sub-octave mistake.
    public func update(estimate: PitchEstimate, noteSnrDb: Double?, shownIsPhantom: Bool = false) {
        self.shownIsPhantom = shownIsPhantom
        let levelDb = estimate.inputLevel > 0 ? 20.0 * log10(estimate.inputLevel) : -120.0
        if let previous = previousLevelDb, levelDb - previous >= Self.onsetRiseDb {
            onsetFramesLeft = Self.onsetFrames
        }
        previousLevelDb = levelDb
        recentLevelsDb.append(levelDb)
        if recentLevelsDb.count > Self.attackWindowFrames { recentLevelsDb.removeFirst() }
        if levelDb - recentLevelsDb.min()! >= Self.attackRiseDb {
            framesSinceAttack = 0
        } else if framesSinceAttack < Int.max {
            framesSinceAttack += 1
        }
        noteRinging = (noteSnrDb ?? -100.0) >= Self.sustainSnrDb
        let inOnset = onsetFramesLeft > 0
        if inOnset { onsetFramesLeft -= 1 }

        if let chosen = choosePitch(estimate: estimate, inOnset: inOnset), !isStrayReading(chosen) {
            handleDetection(chosen)
        } else if noteRinging, frequency != nil {
            // No usable reading, but the note's partials still stand out: the string is ringing.
            missedFrames = 0
            trackingState = .locked
        } else {
            handleDropout()
        }
    }

    public func markListening() {
        trackingState = .listening
    }

    public func markIdle() {
        trackingState = .idle
    }

    public func resetTracking() {
        recentLogFreqs = []
        smoothedFrequency = nil
        emaLogFreq = nil
        missedFrames = 0
        previousLevelDb = nil
        onsetFramesLeft = 0
        settleLogFreqs = []
        pendingLogs = []
        noteRinging = false
    }

    public func reset() {
        resetTracking()
        // The level history describes the input, not the note, so only a full reset clears it.
        recentLevelsDb = []
        framesSinceAttack = Int.max
        frequency = nil
        trackingState = .idle
    }

    private func choosePitch(estimate: PitchEstimate, inOnset: Bool) -> Double? {
        let raw: Double? = if let f = estimate.frequency, f.isFinite, f > 0, estimate.confidence > 0 { f } else { nil }
        let track = smoothedFrequency
        let tracked: Double? = if let f = estimate.trackedFrequency,
            recentLogFreqs.count >= Self.smoothingWindow,
            !inOnset,
            f.isFinite,
            f > 0,
            estimate.trackedClarity >= Self.trackContinueClarity {
            f
        } else {
            nil
        }
        // While a note is shown, its own continued dip is the measurement; the free reading only
        // matters when it points at a different note (or is missing).
        if let tracked, raw == nil || (track != nil && (isHarmonicOf(raw!, reference: track!)
            || abs(1200.0 * log2(raw! / track!)) <= Self.maxSmoothingJumpCents)) {
            return tracked
        }
        return raw
    }

    private func isHarmonicOf(_ candidate: Double, reference: Double) -> Bool {
        let cents = abs(1200.0 * log2(candidate / reference))
        return Self.harmonicRatios.contains { abs(cents - 1200.0 * log2($0)) <= Self.harmonicToleranceCents }
    }

    private func handleDetection(_ rawFrequency: Double) {
        missedFrames = 0
        guard let smoothed = smoothFrequency(rawFrequency) else { return }

        smoothedFrequency = smoothed
        // A string holds its pitch within a few cents; rumble, hum and talking glide. Show a new
        // note only once the recent readings agree. A note already on screen stays until it fades.
        let wasLocked = trackingState == .locked || trackingState == .holding
        settleLogFreqs.append(log2(rawFrequency))
        if settleLogFreqs.count > Self.settleFrames { settleLogFreqs.removeFirst() }
        let settled = settleLogFreqs.count >= Self.settleFrames
            && (settleLogFreqs.max()! - settleLogFreqs.min()!) * 1200.0 <= Self.lockSpreadCents
        // A string only starts a note when plucked, so a first note must follow an attack.
        if wasLocked || (settled && recentlyPlucked) {
            frequency = smoothed
            trackingState = .locked
        } else {
            frequency = nil
            trackingState = .listening
        }
    }

    private var recentlyPlucked: Bool { framesSinceAttack <= Self.pluckWindowFrames }

    /// A string doesn't change note without being plucked. While the shown note is still ringing
    /// and nothing was attacked recently, a reading far from it is room tone or voice, not a new note.
    private func isStrayReading(_ candidate: Double) -> Bool {
        guard noteRinging, let shown = frequency, framesSinceAttack > Self.attackWindowFrames else { return false }
        // The one exception: the shown note is a phantom sub-octave of this reading.
        if shownIsPhantom && isHarmonicOf(candidate, reference: shown) { return false }
        return abs(1200.0 * log2(candidate / shown)) > Self.strayCents
    }

    private func handleDropout() {
        missedFrames += 1
        let budget = Self.maxDropoutHoldFrames

        if missedFrames <= budget && smoothedFrequency != nil {
            if trackingState == .locked { trackingState = .holding }
            return
        }

        resetTracking()
        frequency = nil
        trackingState = .listening
    }

    private func smoothFrequency(_ frequency: Double) -> Double? {
        let candidateLog = log2(frequency)

        if !recentLogFreqs.isEmpty {
            let medianLog = median(recentLogFreqs)
            let jumpCents = abs((candidateLog - medianLog) * 1200.0)

            if jumpCents > Self.maxSmoothingJumpCents {
                // A move to 2-4x the note (a fading fundamental, or leaving a phantom sub-octave)
                // switches quickly. Any other move is a new note and must be as steady as a first
                // note: a string's pitch never wanders this far on its own, but a voice does.
                let harmonic = isHarmonicOf(frequency, reference: pow(2.0, medianLog))
                let coherenceCents = harmonic ? Self.harmonicCoherenceCents : Self.lockSpreadCents
                // The run of readings must stay within the spread as a whole, not just from one
                // frame to the next, so a slow glide can't creep through a frame at a time.
                pendingLogs.append(candidateLog)
                while pendingLogs.count > 1,
                      (pendingLogs.max()! - pendingLogs.min()!) * 1200.0 > coherenceCents {
                    pendingLogs.removeFirst()
                }

                let needed = harmonic ? Self.harmonicJumpFrames : Self.settleFrames
                if pendingLogs.count < needed || (!harmonic && !recentlyPlucked) {
                    if let emaLogFreq { return pow(2.0, emaLogFreq) }
                    return pow(2.0, medianLog)
                }

                pendingLogs = []
                recentLogFreqs = [Double](repeating: candidateLog, count: Self.smoothingWindow)
                emaLogFreq = candidateLog
                return frequency
            }
            pendingLogs = []
        }

        recentLogFreqs.append(candidateLog)
        if recentLogFreqs.count > Self.smoothingWindow {
            recentLogFreqs.removeFirst()
        }

        let currentMedianLog = median(recentLogFreqs)

        if emaLogFreq == nil || recentLogFreqs.count < Self.smoothingWindow {
            emaLogFreq = currentMedianLog
        } else {
            let innovationCents = abs((currentMedianLog - emaLogFreq!) * 1200.0)
            let alpha = min(1.0, Self.emaAlpha + innovationCents / Self.adaptiveAlphaCents)
            emaLogFreq = alpha * currentMedianLog + (1.0 - alpha) * emaLogFreq!
        }

        return pow(2.0, emaLogFreq!)
    }

    private func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        let mid = sorted.count / 2
        if sorted.count % 2 == 0 {
            return (sorted[mid - 1] + sorted[mid]) / 2.0
        } else {
            return sorted[mid]
        }
    }
}
