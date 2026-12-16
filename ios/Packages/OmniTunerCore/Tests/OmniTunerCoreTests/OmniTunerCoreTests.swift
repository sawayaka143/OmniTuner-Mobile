import Foundation
import Testing
@testable import OmniTunerCore

@Suite("OmniTunerCore Tests")
struct OmniTunerCoreTests {
    // MARK: - PitchEngine

    private static let rate = 48000.0
    private static let windowSize = 8192
    private static let hop = 2160

    private func pluck(fundamental: Double, seconds: Double, decayPerSecond: Double) -> [Float] {
        let n = Int(seconds * Self.rate)
        return (0..<n).map { i in
            let t = Double(i) / Self.rate
            let env = exp(-decayPerSecond * t)
            let v = 0.12 * sin(2.0 * .pi * fundamental * t)
                + 0.25 * sin(2.0 * .pi * 2.0 * fundamental * t)
                + 0.10 * sin(2.0 * .pi * 3.0 * fundamental * t)
            return Float(env * v)
        }
    }

    private func frames(for signal: [Float]) -> [[Float]] {
        var result: [[Float]] = []
        var end = Self.windowSize
        while end <= signal.count {
            result.append(Array(signal[(end - Self.windowSize)..<end]))
            end += Self.hop
        }
        return result
    }

    private func centsOff(_ f: Double, _ expected: Double) -> Double {
        abs(1200.0 * log2(f / expected))
    }

    @Test func decayingPluckStaysOnFundamental() {
        let engine = PitchEngine()
        engine.start()
        listenToSilence(engine)
        let fundamental = 82.4069
        var seen: [Double] = []
        for var frame in frames(for: pluck(fundamental: fundamental, seconds: 3.0, decayPerSecond: 1.4)) {
            _ = engine.process(window: &frame, sampleRate: Self.rate, minFrequency: PitchDetector.minFrequencyFor(lowestHz: fundamental))
            if let f = engine.frequency { seen.append(f) }
        }
        #expect(!seen.isEmpty)
        #expect(seen.allSatisfy { centsOff($0, fundamental) < 25.0 })
    }

    @Test func engineLocksOnSteadyNote() {
        let engine = PitchEngine()
        engine.start()
        listenToSilence(engine)
        let signal: [Float] = (0..<Int(Self.rate)).map {
            Float(0.2 * sin(2.0 * .pi * 196.0 * Double($0) / Self.rate))
        }
        for var frame in frames(for: signal) {
            _ = engine.process(window: &frame, sampleRate: Self.rate, minFrequency: 27.0)
        }
        #expect(engine.trackingState == .locked)
        #expect(abs((engine.frequency ?? 0) - 196.0) < 0.3)
    }

    @Test func silenceNeverLocks() {
        let engine = PitchEngine()
        engine.start()
        for _ in 0..<20 {
            var empty = [Float](repeating: 0.0, count: Self.windowSize)
            _ = engine.process(window: &empty, sampleRate: Self.rate, minFrequency: 27.0)
        }
        #expect(engine.frequency == nil)
        #expect(engine.trackingState == .listening)
    }

    @Test func stopReturnsToIdle() {
        let engine = PitchEngine()
        engine.start()
        engine.stop()
        #expect(engine.trackingState == .idle)
    }

    private func deterministicNoise(count: Int, amplitude: Double, seed: UInt64 = 0x5EED1234) -> [Float] {
        var state = seed
        return (0..<count).map { _ in
            state = state &* 6364136223846793005 &+ 1442695040888963407
            let u = Double((state >> 33) & 0x7FFFFFFF) / Double(0x7FFFFFFF)
            return Float((u * 2.0 - 1.0) * amplitude)
        }
    }

    /// The engine shows a note only after an attack, as a pluck makes out of a quiet room. Tests
    /// whose tone starts at the first sample listen to a moment of silence first.
    private func listenToSilence(_ engine: PitchEngine) {
        var frame = [Float](repeating: 0, count: 4096)
        _ = engine.process(window: &frame, sampleRate: Self.rate, minFrequency: 27.0)
    }

    private func windowedFrames(for signal: [Float], windowSize: Int = 4096, hop: Int = 1200) -> [[Float]] {
        var result: [[Float]] = []
        var end = windowSize
        while end <= signal.count {
            result.append(Array(signal[(end - windowSize)..<end]))
            end += hop
        }
        return result
    }

    @Test func unpluggedElectricWeakFundamentalResolvesLowE2() {
        let engine = PitchEngine()
        engine.start()
        let fundamental = 82.4069
        let minFreq = PitchDetector.minFrequencyFor(lowestHz: fundamental)

        // Establish a quiet room floor (-68 dBFS) before plucking.
        let roomNoise = deterministicNoise(count: Int(Self.rate * 0.6), amplitude: 0.0006, seed: 1)
        for var frame in windowedFrames(for: roomNoise) {
            _ = engine.process(window: &frame, sampleRate: Self.rate, minFrequency: minFreq)
        }

        // Unplugged electric low E2 (~ -58 dBFS): almost no fundamental, strong 2f-5f harmonics.
        let pluckCount = Int(Self.rate * 1.2)
        let pluckNoise = deterministicNoise(count: pluckCount, amplitude: 0.0005, seed: 2)
        let signal: [Float] = (0..<pluckCount).map { i in
            let t = Double(i) / Self.rate
            let env = 0.0022 * exp(-1.6 * t)
            let tone = 0.04 * sin(2.0 * .pi * fundamental * t)
                + 0.22 * sin(2.0 * .pi * 2.0 * fundamental * t)
                + 0.45 * sin(2.0 * .pi * 3.0 * fundamental * t)
                + 0.30 * sin(2.0 * .pi * 4.0 * fundamental * t)
                + 0.16 * sin(2.0 * .pi * 5.0 * fundamental * t)
            return Float(env * tone) + pluckNoise[i]
        }

        var lockedFreqs: [Double] = []
        for var frame in windowedFrames(for: signal) {
            _ = engine.process(window: &frame, sampleRate: Self.rate, minFrequency: minFreq)
            if engine.trackingState == .locked, let f = engine.frequency {
                lockedFreqs.append(f)
            }
        }
        #expect(!lockedFreqs.isEmpty)
        #expect(lockedFreqs.allSatisfy { centsOff($0, fundamental) < 20.0 })
    }

    @Test func nylonGuitarWarmFundamentalAndHighE4StayAccurate() {
        let minFreq = PitchDetector.minFrequencyFor(lowestHz: 82.4069)
        for target in [82.4069, 329.6276] {
            let engine = PitchEngine()
            engine.start()
            listenToSilence(engine)
            let count = Int(Self.rate * 1.0)
            let signal: [Float] = (0..<count).map { i in
                let t = Double(i) / Self.rate
                let env = 0.14 * exp(-1.1 * t)
                let tone = 1.0 * sin(2.0 * .pi * target * t)
                    + 0.20 * sin(2.0 * .pi * 2.0 * target * t)
                    + 0.06 * sin(2.0 * .pi * 3.0 * target * t)
                return Float(env * tone)
            }
            var lockedFreqs: [Double] = []
            for var frame in windowedFrames(for: signal) {
                _ = engine.process(window: &frame, sampleRate: Self.rate, minFrequency: minFreq)
                if engine.trackingState == .locked, let f = engine.frequency {
                    lockedFreqs.append(f)
                }
            }
            #expect(!lockedFreqs.isEmpty)
            #expect(lockedFreqs.allSatisfy { centsOff($0, target) < 8.0 })
        }
    }

    @Test func acousticSteelLoudPluckWithAttackTransientLocksCleanly() {
        let engine = PitchEngine()
        engine.start()
        listenToSilence(engine)
        let target = 110.0
        let minFreq = PitchDetector.minFrequencyFor(lowestHz: 82.4069)
        let count = Int(Self.rate * 1.0)
        let click = deterministicNoise(count: count, amplitude: 0.25, seed: 7)
        let signal: [Float] = (0..<count).map { i in
            let t = Double(i) / Self.rate
            let attackNoise = t < 0.015 ? Double(click[i]) * (1.0 - t / 0.015) : 0.0
            let env = 0.22 * exp(-1.2 * t)
            let tone = 0.70 * sin(2.0 * .pi * target * t)
                + 0.50 * sin(2.0 * .pi * 2.0 * target * t)
                + 0.35 * sin(2.0 * .pi * 3.0 * target * t)
                + 0.20 * sin(2.0 * .pi * 4.0 * target * t)
            return Float(env * tone + attackNoise)
        }
        var lockedFreqs: [Double] = []
        for var frame in windowedFrames(for: signal) {
            _ = engine.process(window: &frame, sampleRate: Self.rate, minFrequency: minFreq)
            if engine.trackingState == .locked, let f = engine.frequency {
                lockedFreqs.append(f)
            }
        }
        #expect(!lockedFreqs.isEmpty)
        #expect(centsOff(lockedFreqs.last!, target) < 8.0)
    }

    // MARK: - TuneLock & Meter Mapping

    @Test func tuneLockToleratesBriefHoldingDropoutWithoutResettingProgress() {
        let lock = TuneLock()
        let holdMs: Int64 = 300
        #expect(!lock.step(now: 0, targetId: 0, cents: 1.0, tracking: .locked, tolerance: 5.0, holdMs: holdMs))
        #expect(!lock.step(now: 200, targetId: 0, cents: 0.5, tracking: .locked, tolerance: 5.0, holdMs: holdMs))
        // Brief 50ms clarity dip (.holding) should not erase the 200ms of steady in-tune hold.
        #expect(!lock.step(now: 250, targetId: 0, cents: 0.5, tracking: .holding, tolerance: 5.0, holdMs: holdMs))
        #expect(lock.step(now: 320, targetId: 0, cents: 0.5, tracking: .locked, tolerance: 5.0, holdMs: holdMs))
        #expect(lock.confirmed)
    }

    @Test func tuneLockResetsAndReconfirmsWhenSwitchingBetweenInTuneStrings() {
        let lock = TuneLock()
        let holdMs: Int64 = 300
        #expect(!lock.step(now: 0, targetId: 0, cents: 0.0, tracking: .locked, tolerance: 5.0, holdMs: holdMs))
        #expect(lock.step(now: 300, targetId: 0, cents: 0.0, tracking: .locked, tolerance: 5.0, holdMs: holdMs))
        #expect(lock.confirmed)

        // Immediately pluck string 1 (already in tune) 50ms later -> must start fresh and confirm string 1.
        #expect(!lock.step(now: 350, targetId: 1, cents: 0.5, tracking: .locked, tolerance: 5.0, holdMs: holdMs))
        #expect(!lock.confirmed)
        #expect(lock.step(now: 660, targetId: 1, cents: 0.5, tracking: .locked, tolerance: 5.0, holdMs: holdMs))
        #expect(lock.confirmed)
    }

    @Test func needleMeterDistinguishesOutOfTuneBeyondHalfSemitone() {
        let at50 = needlePercentFromCents(-50.0)
        let at150 = needlePercentFromCents(-150.0)
        let at250 = needlePercentFromCents(-250.0)
        // Wide-range non-linear meter must continue moving between -50c and -250c instead of pegging at 0%.
        #expect(at50 > at150)
        #expect(at150 > at250)
        #expect(at250 >= 0.0)
        #expect(needlePercentFromCents(0.0) == 50.0)
    }

    @Test func nearestStringTargetTracksDuplicateStringNamesByIndex() {
        let unisonStrings = [
            NamedFrequency(name: "D3", freq: 146.83),
            NamedFrequency(name: "D3", freq: 146.83),
            NamedFrequency(name: "A3", freq: 220.0),
        ]
        let playedD3 = frequencyToMidiFloat(146.83)
        let target = nearestStringTarget(playedMidiFloat: playedD3, strings: unisonStrings, previousIndex: 1)
        #expect(target?.index == 1)
    }

    @Test func formatTunerReadoutNeverShowsZeroWhenOutOfTune() {
        #expect(formatTunerReadout(cents: -45.0, frequency: 80.3, proAccuracy: false, tolerance: 5) == "-45¢")
        #expect(formatTunerReadout(cents: 12.4, frequency: 83.0, proAccuracy: false, tolerance: 5) == "+12¢")
        #expect(formatTunerReadout(cents: -2.0, frequency: 82.3, proAccuracy: false, tolerance: 5) == "")
        #expect(formatTunerReadout(cents: -12.0, frequency: 81.84, proAccuracy: true, tolerance: 5) == "-12¢ · 81.8 Hz")
    }

    // MARK: - Spectral Hybrid Pitch Detection (Phase 3)

    @Test func unpluggedElectricZeroFundamentalResolvesLowE2() {
        let engine = PitchEngine()
        engine.start()
        listenToSilence(engine)
        let fundamental = 82.4069
        let minFreq = PitchDetector.minFrequencyFor(lowestHz: fundamental)

        let count = Int(Self.rate * 0.9)
        let noise = deterministicNoise(count: count, amplitude: 0.001, seed: 103)
        let signal: [Float] = (0..<count).map { i in
            let t = Double(i) / Self.rate
            let env = 0.02 * exp(-1.0 * t)
            // Literal zero 1f; 2f, 3f, 4f, 5f, 6f present.
            let tone = 0.35 * sin(2.0 * .pi * 2.0 * fundamental * t)
                + 0.50 * sin(2.0 * .pi * 3.0 * fundamental * t)
                + 0.40 * sin(2.0 * .pi * 4.0 * fundamental * t)
                + 0.30 * sin(2.0 * .pi * 5.0 * fundamental * t)
                + 0.20 * sin(2.0 * .pi * 6.0 * fundamental * t)
            return Float(env * tone) + noise[i]
        }

        var lockedFreqs: [Double] = []
        for var frame in windowedFrames(for: signal) {
            _ = engine.process(window: &frame, sampleRate: Self.rate, minFrequency: minFreq)
            if engine.trackingState == .locked, let f = engine.frequency {
                lockedFreqs.append(f)
            }
        }
        #expect(!lockedFreqs.isEmpty)
        #expect(lockedFreqs.allSatisfy { centsOff($0, fundamental) < 15.0 })
    }

    @Test func broadbandWhiteAndRoomNoiseNeverFalseTrigger() {
        let engine = PitchEngine()
        engine.start()
        let minFreq = PitchDetector.minFrequencyFor(lowestHz: 82.4069)

        // Loud white noise (-46 dBFS).
        let white = deterministicNoise(count: Int(Self.rate * 1.2), amplitude: 0.009, seed: 201)
        for var frame in windowedFrames(for: white) {
            _ = engine.process(window: &frame, sampleRate: Self.rate, minFrequency: minFreq)
            #expect(engine.frequency == nil)
        }

        // Low-passed pink-like room noise (-46 dBFS).
        let raw = deterministicNoise(count: Int(Self.rate * 1.2), amplitude: 0.02, seed: 202)
        let lp = BiquadFilter()
        lp.setLowpassLinear(sampleRate: Self.rate, frequency: 450.0, q: 0.7)
        var room = raw
        lp.processInPlace(&room)
        for var frame in windowedFrames(for: room) {
            _ = engine.process(window: &frame, sampleRate: Self.rate, minFrequency: minFreq)
            #expect(engine.frequency == nil)
        }
    }

    @Test func nylonPureHighE4NeverDropsAnOctaveInHybridMode() {
        let engine = PitchEngine()
        engine.start()
        listenToSilence(engine)
        let target = 329.6276
        let minFreq = PitchDetector.minFrequencyFor(lowestHz: 82.4069)
        let count = Int(Self.rate * 0.9)
        let noise = deterministicNoise(count: count, amplitude: 0.001, seed: 301)
        let signal: [Float] = (0..<count).map { i in
            let t = Double(i) / Self.rate
            let env = 0.008 * exp(-1.0 * t)
            // Quiet warm nylon E4: almost pure fundamental.
            let tone = 1.0 * sin(2.0 * .pi * target * t)
                + 0.08 * sin(2.0 * .pi * 2.0 * target * t)
            return Float(env * tone) + noise[i]
        }

        var lockedFreqs: [Double] = []
        for var frame in windowedFrames(for: signal) {
            _ = engine.process(window: &frame, sampleRate: Self.rate, minFrequency: minFreq)
            if engine.trackingState == .locked, let f = engine.frequency {
                lockedFreqs.append(f)
            }
        }
        #expect(!lockedFreqs.isEmpty)
        #expect(lockedFreqs.allSatisfy { centsOff($0, target) < 8.0 })
    }

    @Test func yinDifferenceMatchesNaiveReference() {
        let n = 1024
        let maxLag = 200
        let w = n - maxLag
        let signal: [Float] = (0..<n).map { i in
            let t = Double(i) / Self.rate
            return Float(
                0.35 * sin(2.0 * .pi * 110.0 * t + 0.2)
                    + 0.25 * sin(2.0 * .pi * 220.0 * t + 0.7)
                    + 0.12 * cos(2.0 * .pi * 330.0 * t)
            )
        }

        var actual = [Double](repeating: 0.0, count: maxLag + 1)
        let diff = YinDifference()
        diff.compute(buffer: signal, maxLag: maxLag, out: &actual)

        var maxError = 0.0
        for tau in 1...maxLag {
            var expected = 0.0
            for j in 0..<w {
                let delta = Double(signal[j]) - Double(signal[j + tau])
                expected += delta * delta
            }
            maxError = max(maxError, abs(actual[tau] - expected))
        }
        #expect(maxError < 1e-6)
    }

    // MARK: - ChordTheory

    private func parseOk(_ symbol: String) -> ParsedChord {
        switch parseChord(symbol) {
        case .ok(let chord): return chord
        case .error(_, let err): fatalError("parse failed: \(symbol): \(err)")
        }
    }

    @Test func parseNoteTokensAndTunings() {
        #expect(parseNoteToken("E2") == ParsedNote(midi: 40, pc: 4, flats: false))
        #expect(parseNoteToken("Bb3") == ParsedNote(midi: 58, pc: 10, flats: true))
        #expect(parseNoteToken("D♭3") == ParsedNote(midi: 49, pc: 1, flats: true))
        #expect(parseNoteToken("H2") == nil)

        if case .ok(let tuning) = parseTuning("E2 A2 D3 G3 B3 E4") {
            #expect(tuning.midi == [40, 45, 50, 55, 59, 64])
            #expect(tuning.flats == false)
        } else {
            Issue.record("Expected standard tuning to parse")
        }
    }

    @Test func parsesChordQualitiesAndAlterations() {
        let c = parseOk("C")
        #expect(c.rootPc == 0)
        #expect(c.quality == "maj")
        #expect(c.pcs == [0, 4, 7])

        #expect(parseOk("Cm").quality == "min")
        #expect(parseOk("Bø").quality == "m7b5")
        #expect(parseOk("CΔ7").quality == "maj7")
        #expect(parseOk("Cmaj7♯11").quality == "maj7#11")
        #expect(parseOk("C7♭9").quality == "7b9")
        #expect(parseOk("C7b5b9").intervals == [0, 4, 6, 10, 13])
    }

    // MARK: - ChordVoicing

    @Test func ranksStandardGripsNearTop() {
        guard case .ok(let standard) = parseTuning("E2 A2 D3 G3 B3 E4") else {
            Issue.record("Failed to parse standard tuning")
            return
        }
        let grips: [(String, String, Int)] = [
            ("C", "x,3,2,0,1,0", 1), ("C", "x,3,5,5,5,3", 3),
            ("D", "x,x,0,2,3,2", 1), ("D", "x,5,7,7,7,5", 2),
            ("E", "0,2,2,1,0,0", 1), ("F", "1,3,3,2,1,1", 1),
            ("G", "3,2,0,0,0,3", 1), ("A", "x,0,2,2,2,0", 1),
            ("Am", "x,0,2,2,1,0", 1), ("Em", "0,2,2,0,0,0", 1),
            ("Dm", "x,x,0,2,3,1", 1), ("C7", "x,3,2,3,1,0", 1),
            ("G7", "3,2,0,0,0,1", 1), ("Am7", "x,0,2,0,1,0", 1),
            ("Em7", "0,2,0,0,0,0", 1), ("Cmaj7", "x,3,2,0,0,0", 1),
            ("Cm9", "x,3,1,3,3,x", 1), ("B7b13", "7,x,7,8,8,x", 2),
        ]
        for (symbol, expectedFrets, maxRank) in grips {
            let shapes = searchChord(tuning: standard, chord: parseOk(symbol), count: defaultVoicingCount)
            let keys = shapes.map { $0.frets.map { $0.map(String.init) ?? "x" }.joined(separator: ",") }
            let idx = keys.firstIndex(of: expectedFrets)
            #expect(idx != nil && (idx! + 1) <= maxRank, "\(symbol) \(expectedFrets) got \(keys)")
        }
    }

    // MARK: - KeyDetector & DegreeToChord & ScaleTheory

    @Test func detectsKeysAndProgressions() {
        let chords = ["C", "G", "Am", "F"].map(parseOk)
        let key = detectKey(chords)
        #expect(key?.tonicName == "C")
        #expect(key?.mode == .ionian)
        #expect(key?.confidence == "strong")

        let degs = degreesToProgression(["I", "V", "vi", "IV"], tonicPc: 0, useFlats: false)
        #expect(degs == ["C", "G", "Am", "F"])
    }

    @Test func computesScaleFretboard() {
        let major = allScales.first { $0.id == "major" }!
        let board = computeFretboard(
            openPitchClasses: [4, 11, 7, 2, 9, 4],
            fretCount: 12,
            intervals: major.intervals,
            preferFlats: false,
            openMidiNotes: [64, 59, 55, 50, 45, 40],
            rootPitchClass: 4
        )
        #expect(board.count == 6)
        #expect(board[0].count == 13)
        #expect(board[0][0].isRoot)
    }

    // MARK: - MetronomeScheduler & Voices

    @Test func schedulerCountInAndRamp() {
        var now = 0.0
        let scheduler = MetronomeScheduler { now }
        var state = defaultMetronomeState
        state.countIn = true
        state.bpm = 60.0
        scheduler.configure(state)

        scheduler.start(now: now)
        _ = scheduler.tick(lookaheadSeconds: MetronomeScheduler.lookaheadVisibleS, now: now)
        let t0 = scheduler.getTransport(now: now)
        #expect(t0?.countIn == true)
        #expect(t0?.barIndex == -1)

        now += 4.5
        _ = scheduler.tick(lookaheadSeconds: MetronomeScheduler.lookaheadVisibleS, now: now)
        let t1 = scheduler.getTransport(now: now)
        #expect(t1?.countIn == false)
        #expect(t1?.barIndex == 0)
        scheduler.stop()
    }

    @Test func progressionDashesAreNotChords() {
        #expect(tokenizeProgression("C - G - Am - F") == ["C", "G", "Am", "F"])
        #expect(tokenizeProgression("C -> G -> Am") == ["C", "G", "Am"])
    }

    @Test func minorDegreeWithMajorSeventhKeepsMinorThird() {
        #expect(degreeToChordSymbol("imaj7", tonicPc: 9) == "AmMaj7")
        #expect(degreeToChordSymbol("Imaj7", tonicPc: 0) == "Cmaj7")
    }

    @Test func everyProgressionPresetDegreeResolves() {
        for preset in progressionPresets {
            for degree in preset.degrees {
                #expect(degreeToChordSymbol(degree, tonicPc: 0) != nil, "\(preset.id): \(degree)")
            }
        }
    }

    /// Runs the scheduler in 10 ms steps and returns the click times it hands out.
    private func runScheduler(
        _ scheduler: MetronomeScheduler,
        now: inout Double,
        until end: Double,
        onStep: (Double) -> Void = { _ in }
    ) -> [Double] {
        var times: [Double] = []
        while now < end {
            onStep(now)
            times += scheduler.tick(lookaheadSeconds: MetronomeScheduler.lookaheadVisibleS, now: now)
                .filter { $0.layer == "meter" }
                .map(\.time)
            now += 0.01
        }
        return times
    }

    @Test func schedulerTempoChangeIsHeardBeforeTheBarEnds() {
        var now = 0.0
        let scheduler = MetronomeScheduler { now }
        var state = defaultMetronomeState
        state.bpm = 20.0 // 3 s a beat, 12 s a bar
        scheduler.configure(state)
        scheduler.start(now: now)
        _ = runScheduler(scheduler, now: &now, until: 0.5)
        state.bpm = 120.0
        scheduler.configure(state)
        let times = runScheduler(scheduler, now: &now, until: 3.0)
        // The next clicks come half a second apart now, long before the 12 s bar is over.
        #expect(times.count >= 4)
        if times.count >= 2 {
            #expect(abs((times[1] - times[0]) - 0.5) < 0.01)
        }
        #expect(times == times.sorted())
    }

    @Test func schedulerRampOffReturnsToSetTempo() {
        var now = 0.0
        let scheduler = MetronomeScheduler { now }
        var state = defaultMetronomeState
        state.bpm = 60.0
        state.ramp = TempoRamp(enabled: true, targetBpm: 240.0, bars: 1)
        scheduler.configure(state)
        scheduler.start(now: now)
        _ = runScheduler(scheduler, now: &now, until: 8.0)
        state.ramp.enabled = false
        scheduler.configure(state)
        let times = runScheduler(scheduler, now: &now, until: 14.0)
        let gaps = zip(times.dropFirst(), times).map { $0 - $1 }
        #expect(gaps.last.map { abs($0 - 1.0) < 0.01 } == true)
    }

    @Test func schedulerRampEditKeepsItsProgress() {
        var now = 0.0
        let scheduler = MetronomeScheduler { now }
        var state = defaultMetronomeState
        state.bpm = 60.0
        state.ramp = TempoRamp(enabled: true, targetBpm: 120.0, bars: 4)
        scheduler.configure(state)
        scheduler.start(now: now)
        // Bars 0-1 at 60 and 75 BPM: 4 s + 3.2 s. Edit the target inside bar 1.
        _ = runScheduler(scheduler, now: &now, until: 5.0)
        state.ramp.targetBpm = 140.0
        scheduler.configure(state)
        _ = runScheduler(scheduler, now: &now, until: 7.5)
        // Bar 2 continues the ramp at 2/4 of the way to the new target, not from scratch.
        #expect(scheduler.getTransport(now: now)?.bpm == 100)
    }

    @Test func schedulerTransportFollowsTheSoundingBar() {
        var now = 0.0
        let scheduler = MetronomeScheduler { now }
        var state = defaultMetronomeState
        state.bpm = 800.0 // bar of 0.3 s, shorter than three lookaheads
        scheduler.configure(state)
        scheduler.start(now: now)
        var beatsSeen = Set<Int>()
        _ = runScheduler(scheduler, now: &now, until: 0.37) { t in
            _ = scheduler.tick(lookaheadSeconds: MetronomeScheduler.lookaheadVisibleS, now: t)
            if let snap = scheduler.getTransport(now: t), snap.barIndex == 0, t >= MetronomeScheduler.startDelayS {
                beatsSeen.insert(min(3, Int(snap.progress * 4)))
            }
        }
        // Every beat of the first bar shows, the last one included.
        #expect(beatsSeen == [0, 1, 2, 3])
    }

    @Test func metronomeVoicesAndNoteSynthRender() {
        for option in MetronomeVoices.options {
            let pcm = MetronomeVoices.render(id: option.id, sampleRate: 48000.0, velocity: 0.8)
            #expect(!pcm.isEmpty)
        }
        let note = NoteSynth.renderNote(midi: 69, sampleRate: 48000.0)
        #expect(!note.isEmpty)
        let chime = NoteSynth.renderChime(sampleRate: 48000.0)
        #expect(!chime.isEmpty)
    }
}
