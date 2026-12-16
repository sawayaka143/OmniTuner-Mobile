import Foundation

public struct ScheduledSound: Sendable, Hashable {
    public let time: Double
    public let role: String
    public let layer: String
    public let id: String
    public let vol: Double
}

public struct TransportSnapshot: Sendable, Hashable {
    public let progress: Double
    public let barIndex: Int
    public let patternPos: Int
    public let beatsPerBar: Int
    public let pulsesPerBar: Int
    public let pulsesPerBeat: Int
    public let barActive: Bool
    public let countIn: Bool
    public let bpm: Int
}

public final class MetronomeScheduler {
    public static let tickMs: Int64 = 25
    public static let lookaheadVisibleS = 0.12
    public static let lookaheadHiddenS = 1.1
    public static let startDelayS = 0.08

    private let clock: () -> Double

    public private(set) var config: MetronomeState = defaultMetronomeState
    public private(set) var isPlaying = false

    private var dirty = false
    private var barCount = 0
    private var patternPos = 0
    private var barBase = 0.0
    private var anchorT = 0.0
    private var anchorB = 0.0
    private var spb: Double = 60.0 / defaultMetronomeState.bpm
    private var rampStartBpm: Double = defaultMetronomeState.bpm
    /// The bar the ramp counts from: 0 at start, the next bar after a tempo or ramp edit.
    private var rampStartBar = 0
    /// The beat of the latest event handed out by `tick`. Already-scheduled clicks can't move,
    /// so a tempo change is anchored no earlier than this.
    private var lastScheduledBeat = -Double.infinity
    /// The bar before the current one, still sounding while `tick` has already moved on to the
    /// next bar inside the lookahead. The transport reports it until the new bar starts.
    private var previousBar: (start: Double, barCount: Int, patternPos: Int, barActive: Bool)?
    private var inCountIn = false
    private var barEvents: [BarEvent] = []
    private var nextIdx = 0
    private var model: MeterModel = meterModel(
        numerator: defaultMetronomeState.timeSignature.numerator,
        denominator: defaultMetronomeState.timeSignature.denominator
    )

    public init(clock: @escaping () -> Double) {
        self.clock = clock
    }

    public func configure(_ state: MetronomeState) {
        if state.bpm != config.bpm {
            config.bpm = state.bpm
            if isPlaying {
                // Heard at once (from the next click not yet scheduled), not at the end of the
                // bar, which at slow tempos is seconds away. A running ramp restarts from here.
                retempo(state.bpm)
                rampStartBpm = state.bpm
                rampStartBar = barCount + 1
            } else {
                spb = 60.0 / state.bpm
            }
        }
        if state.masterVol != config.masterVol {
            config.masterVol = state.masterVol
        }
        if state.sounds != config.sounds {
            config.sounds = state.sounds
        }
        if state.timeSignature != config.timeSignature ||
            state.divisionsPerBeat != config.divisionsPerBeat ||
            state.barPattern != config.barPattern ||
            state.poly != config.poly {
            config.timeSignature = state.timeSignature
            config.divisionsPerBeat = state.divisionsPerBeat
            config.barPattern = state.barPattern
            config.poly = state.poly
            dirty = true
        }
        if state.countIn != config.countIn {
            config.countIn = state.countIn
        }
        if state.ramp != config.ramp {
            let wasEnabled = config.ramp.enabled
            config.ramp = state.ramp
            // Only switching the ramp on or off restarts it; a new target or bar count applies to
            // the ramp already under way, from where it has got to.
            if isPlaying && state.ramp.enabled != wasEnabled {
                if state.ramp.enabled {
                    // Ramp from the tempo playing now, over the bars still to come.
                    rampStartBpm = 60.0 / spb
                    rampStartBar = barCount + 1
                } else {
                    // Back to the set tempo rather than staying wherever the ramp had got to.
                    retempo(config.bpm)
                    rampStartBpm = config.bpm
                }
            }
        }
    }

    public func start(now: Double? = nil) {
        let now = now ?? clock()
        if isPlaying { return }
        dirty = false
        model = meterModel(numerator: config.timeSignature.numerator, denominator: config.timeSignature.denominator)
        spb = 60.0 / config.bpm
        rampStartBpm = config.bpm
        rampStartBar = 0
        lastScheduledBeat = -Double.infinity
        previousBar = nil
        inCountIn = config.countIn
        barCount = inCountIn ? -1 : 0
        patternPos = 0
        barBase = inCountIn ? -Double(model.beatsPerBar) : 0.0
        anchorB = barBase
        anchorT = now + Self.startDelayS
        buildBar()
        nextIdx = 0
        isPlaying = true
    }

    public func stop() {
        if !isPlaying { return }
        isPlaying = false
        inCountIn = false
    }

    public func getTransport(now: Double? = nil) -> TransportSnapshot? {
        guard isPlaying else { return nil }
        let now = now ?? clock()
        let barStart = timeOf(barBase)
        if now < barStart, let prev = previousBar, barStart > prev.start {
            let progress = min(1.0, max(0.0, (now - prev.start) / (barStart - prev.start)))
            return TransportSnapshot(
                progress: progress,
                barIndex: prev.barCount,
                patternPos: prev.patternPos,
                beatsPerBar: model.beatsPerBar,
                pulsesPerBar: model.numerator,
                pulsesPerBeat: model.divisionsPerBeat,
                barActive: prev.barActive,
                countIn: prev.barCount < 0,
                bpm: Int(60.0 / spb)
            )
        }
        let dur = Double(model.beatsPerBar) * spb
        let progress = min(1.0, max(0.0, (now - barStart) / dur))
        return TransportSnapshot(
            progress: progress,
            barIndex: barCount,
            patternPos: patternPos,
            beatsPerBar: model.beatsPerBar,
            pulsesPerBar: model.numerator,
            pulsesPerBeat: model.divisionsPerBeat,
            barActive: currentBarActive,
            countIn: barCount < 0,
            bpm: Int(60.0 / spb)
        )
    }

    public func tick(lookaheadSeconds: Double, now: Double? = nil) -> [ScheduledSound] {
        guard isPlaying else { return [] }
        let now = now ?? clock()
        let horizon = now + lookaheadSeconds
        var due: [ScheduledSound] = []
        var guardCount = 0
        while guardCount < 512 {
            guardCount += 1
            if nextIdx >= barEvents.count {
                let endBeat = barBase + Double(model.beatsPerBar)
                if timeOf(endBeat) > horizon { break }
                advanceBar()
                continue
            }
            let event = barEvents[nextIdx]
            let t = timeOf(barBase + event.beats)
            if t > horizon { break }
            nextIdx += 1
            lastScheduledBeat = barBase + event.beats
            if t >= now - 0.01 {
                if let spec = soundFor(event), spec.vol > 0.002 {
                    due.append(
                        ScheduledSound(
                            time: max(t, now + 0.001),
                            role: event.role,
                            layer: event.layer,
                            id: spec.id,
                            vol: spec.vol
                        )
                    )
                }
            }
        }
        return due
    }

    private var currentBarActive: Bool {
        barCount < 0 || (patternPos < config.barPattern.count && config.barPattern[patternPos] == 1)
    }

    /// Switches to `bpm` from the current moment, or from the last click already scheduled if
    /// that lies ahead, so no scheduled click moves and none comes out of order.
    private func retempo(_ bpm: Double) {
        let beatNow = anchorB + (clock() - anchorT) / spb
        setSpbAt(bpm: bpm, atBeat: max(beatNow, lastScheduledBeat))
    }

    private func timeOf(_ beat: Double) -> Double {
        anchorT + (beat - anchorB) * spb
    }

    private func setSpbAt(bpm: Double, atBeat: Double) {
        guard bpm.isFinite, bpm > 0 else { return }
        let t = anchorT + (atBeat - anchorB) * spb
        anchorT = t
        anchorB = atBeat
        spb = 60.0 / bpm
    }

    private func applyRampStep() {
        guard config.ramp.enabled, !inCountIn, barCount >= 0 else { return }
        let bars = config.ramp.bars
        let targetBpm = config.ramp.targetBpm
        let progress = min(1.0, max(0.0, Double(barCount - rampStartBar) / Double(max(1, bars))))
        let effBpm = rampStartBpm + (targetBpm - rampStartBpm) * progress
        setSpbAt(bpm: effBpm, atBeat: barBase)
    }

    private func advanceBar() {
        let finishedBeats = model.beatsPerBar
        previousBar = (start: timeOf(barBase), barCount: barCount, patternPos: patternPos, barActive: currentBarActive)
        if dirty {
            dirty = false
            model = meterModel(numerator: config.timeSignature.numerator, denominator: config.timeSignature.denominator)
        }
        barBase += Double(finishedBeats)
        barCount += 1
        if inCountIn {
            inCountIn = false
            patternPos = 0
        } else {
            patternPos = (patternPos + 1) % max(1, config.barPattern.count)
        }
        applyRampStep()
        buildBar()
        nextIdx = 0
    }

    private func buildBar() {
        let countInBar = inCountIn
        let active = countInBar || (patternPos < config.barPattern.count && config.barPattern[patternPos] == 1)
        if active {
            if countInBar {
                barEvents = buildCountInEvents()
            } else {
                barEvents = buildBarEvents(
                    model: model,
                    subdivision: config.divisionsPerBeat,
                    poly: PolyEvents(
                        enabled: config.poly.enabled,
                        events: config.poly.events,
                        accentFirst: config.poly.accentFirst
                    )
                )
            }
        } else {
            barEvents = []
        }
    }

    private func buildCountInEvents() -> [BarEvent] {
        (0..<model.beatsPerBar).map { b in
            BarEvent(beats: Double(b), layer: "meter", role: b == 0 ? "downbeat" : "beat")
        }
    }

    private func soundFor(_ event: BarEvent) -> SoundRole? {
        let sounds = config.sounds
        if event.layer == "poly" {
            var poly = sounds.poly
            if event.role == "polyAccent" {
                poly.vol = min(1.0, poly.accentVol ?? 1.0)
            }
            return poly
        }
        switch event.role {
        case "downbeat": return sounds.downbeat
        case "subdivision": return sounds.subdivision
        default: return sounds.beat
        }
    }
}
