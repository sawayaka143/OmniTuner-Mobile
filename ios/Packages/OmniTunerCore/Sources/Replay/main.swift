// Replays recorded clips through the tuner's real input stage and pitch engine, and scores
// what the tuner would have shown. See Replay/README.md for the clip naming rules.
import AVFoundation
import Foundation
import OmniTunerCore

// MARK: - Clip labels

enum Expectation {
    /// The tuner should show these notes, in this order (one entry for a single pluck).
    case notes([Int])
    /// Voice, talking, room noise: the tuner should show nothing.
    case silent
    case unlabeled
}

let silentLabels: Set<String> = ["voice", "talk", "room", "noise", "silence", "none"]

func expectation(forFileStem stem: String) -> Expectation {
    let label = String(stem.split(separator: "_", maxSplits: 1).first ?? "")
    if silentLabels.contains(label.lowercased()) { return .silent }
    let notes = label.split(separator: "-").map { parseNoteToken(String($0))?.midi }
    if notes.isEmpty || notes.contains(where: { $0 == nil }) { return .unlabeled }
    return .notes(notes.compactMap { $0 })
}

// MARK: - Scores

struct ClipScore: Codable {
    var expect: String
    var frames = 0
    /// Time to the first locked frame on an expected note.
    var firstLockMs: Double?
    var shownFrames = 0
    var correctFrames = 0
    /// Shown on an octave or another harmonic of an expected note (x2, x3, x4 or /2, /3, /4).
    var harmonicFrames = 0
    var wrongFrames = 0
    /// Longest unbroken run on the right note.
    var heldMs = 0.0
    /// How often the shown note changed. The ideal is the number of expected notes minus one.
    var noteChanges = 0
    /// For a silent clip: how long the tuner showed any note.
    var falseShownMs = 0.0
    var sequenceOK: Bool?

    var correctPct: Double { shownFrames == 0 ? 0 : 100.0 * Double(correctFrames) / Double(shownFrames) }
}

struct Frame {
    let ms: Double
    let state: PitchTrackingState
    let frequency: Double?
    /// What the detector reported for this window, before the tracker chose.
    let estimate: PitchEstimate
}

let noteNames = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]

func midiName(_ midi: Int) -> String { "\(noteNames[((midi % 12) + 12) % 12])\(midi / 12 - 1)" }

func centsBetween(_ f: Double, midi: Int) -> Double {
    1200.0 * log2(f / (440.0 * pow(2.0, Double(midi - 69) / 12.0)))
}

enum Verdict { case correct(Int), harmonic, wrong }

let correctCents = 150.0
let harmonicCents = [2.0, 3.0, 4.0].flatMap { [1200.0 * log2($0), -1200.0 * log2($0)] }

func verdict(_ f: Double, expected: [Int]) -> Verdict {
    let closest = expected.min { abs(centsBetween(f, midi: $0)) < abs(centsBetween(f, midi: $1)) }!
    if abs(centsBetween(f, midi: closest)) < correctCents { return .correct(closest) }
    for midi in expected {
        let d = centsBetween(f, midi: midi)
        if harmonicCents.contains(where: { abs(d - $0) < correctCents }) { return .harmonic }
    }
    return .wrong
}

func score(_ frames: [Frame], expectation: Expectation, hopMs: Double) -> ClipScore {
    var s = ClipScore(expect: "")
    s.frames = frames.count
    var lastShownMidi: Int?
    for f in frames {
        guard let freq = f.frequency else { continue }
        s.shownFrames += 1
        let midi = Int((69.0 + 12.0 * log2(freq / 440.0)).rounded())
        if let last = lastShownMidi, last != midi { s.noteChanges += 1 }
        lastShownMidi = midi
    }

    switch expectation {
    case .unlabeled:
        s.expect = "?"
    case .silent:
        s.expect = "silent"
        s.falseShownMs = Double(s.shownFrames) * hopMs
    case .notes(let expected):
        s.expect = expected.map(midiName).joined(separator: "-")
        var run = 0
        var heard: [(midi: Int, frames: Int)] = []
        for f in frames {
            guard let freq = f.frequency else { run = 0; continue }
            switch verdict(freq, expected: expected) {
            case .correct(let midi):
                s.correctFrames += 1
                run += 1
                s.heldMs = max(s.heldMs, Double(run) * hopMs)
                if s.firstLockMs == nil, f.state == .locked { s.firstLockMs = f.ms }
                if heard.last?.midi == midi { heard[heard.count - 1].frames += 1 } else { heard.append((midi, 1)) }
            case .harmonic:
                s.harmonicFrames += 1
                run = 0
            case .wrong:
                s.wrongFrames += 1
                run = 0
            }
        }
        if expected.count > 1 {
            // A note counts as heard once it was shown for 100 ms in a row.
            let minFrames = max(1, Int((100.0 / hopMs).rounded()))
            var order: [Int] = []
            for h in heard where h.frames >= minFrames && order.last != h.midi { order.append(h.midi) }
            s.sequenceOK = order == expected
        }
    }
    return s
}

// MARK: - Replay

func loadMono(_ url: URL) throws -> (samples: [Float], sampleRate: Double) {
    let file = try AVAudioFile(forReading: url)
    let format = file.processingFormat
    guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(file.length)) else {
        throw NSError(domain: "replay", code: 1, userInfo: [NSLocalizedDescriptionKey: "cannot allocate buffer"])
    }
    try file.read(into: buffer)
    let n = Int(buffer.frameLength)
    let channels = Int(format.channelCount)
    guard let data = buffer.floatChannelData else {
        throw NSError(domain: "replay", code: 2, userInfo: [NSLocalizedDescriptionKey: "not float PCM"])
    }
    var mono = [Float](repeating: 0, count: n)
    for c in 0..<channels {
        for i in 0..<n { mono[i] += data[c][i] / Float(channels) }
    }
    return (mono, format.sampleRate)
}

/// A stretch where the app stops listening, as it does while its in-tune chime or a reference
/// note plays: the input is dropped and the front end starts afresh.
struct Pause {
    let startMs: Double
    let lengthMs: Double
}

/// Feeds the clip in 10 ms chunks, the app's preferred I/O buffer, so windows land on the
/// same hop grid as on the phone.
func replay(
    samples: [Float],
    sampleRate: Double,
    lowestFrequency: Double,
    pauses: [Pause] = [],
    pauseRestartsEngine: Bool = false
) -> (frames: [Frame], hopMs: Double) {
    let frontEnd = PitchFrontEnd()
    frontEnd.configure(sampleRate: sampleRate, lowestFrequency: lowestFrequency)
    frontEnd.reset()
    let engine = PitchEngine()
    engine.start()
    let chunk = max(1, Int(sampleRate * 0.01))
    var frames: [Frame] = []
    var offset = 0
    var buffer = [Float](repeating: 0, count: chunk)
    var paused = false
    while offset < samples.count {
        let count = min(chunk, samples.count - offset)
        for i in 0..<count { buffer[i] = samples[offset + i] }
        offset += count
        let ms = Double(offset) / sampleRate * 1000.0
        if pauses.contains(where: { ms > $0.startMs && ms <= $0.startMs + $0.lengthMs }) {
            if !paused {
                paused = true
                frontEnd.reset()
                if pauseRestartsEngine { engine.start() }
            }
            continue
        }
        paused = false
        frontEnd.append(buffer, count: count)
        frontEnd.withNextWindow { window in
            let estimate = engine.process(window: &window, sampleRate: sampleRate, minFrequency: frontEnd.minFrequency)
            frames.append(Frame(
                ms: Double(offset) / sampleRate * 1000.0,
                state: engine.trackingState,
                frequency: engine.frequency,
                estimate: estimate
            ))
        }
    }
    return (frames, Double(frontEnd.hopSamples) / sampleRate * 1000.0)
}

func hzCell(_ f: Double?) -> String { f.map { String(format: "%7.1f", $0) } ?? "      -" }

/// Every frame, with the detector's raw reading and its tracked-pitch reading beside the shown pitch.
func printDebug(_ frames: [Frame]) {
    print("        ms  state    shown     raw  clarity  tracked  t.clar   level dB")
    for f in frames {
        let e = f.estimate
        let level = e.inputLevel > 0 ? 20 * log10(e.inputLevel) : -120
        print(String(format: "    %6.0f  %@  %@ %@   %5.2f  %@   %5.2f   %6.1f", f.ms, "\(f.state)".padding(toLength: 7, withPad: " ", startingAt: 0),
                     hzCell(f.frequency), hzCell(e.frequency), e.clarity, hzCell(e.trackedFrequency), e.trackedClarity, level))
    }
}

func printTimeline(_ frames: [Frame]) {
    var previous = ""
    for f in frames {
        let state = switch f.state {
        case .locked: "locked "
        case .holding: "holding"
        case .listening: "  ...  "
        case .idle: " idle  "
        }
        var note = "-"
        var cents = ""
        if let freq = f.frequency {
            let midi = Int((69.0 + 12.0 * log2(freq / 440.0)).rounded())
            note = midiName(midi)
            cents = String(format: " %+4.0f¢  %7.2f Hz", centsBetween(freq, midi: midi), freq)
        }
        let key = state + note
        if key != previous {
            print(String(format: "    %6.0f ms  %@  %@", f.ms, state, note) + cents)
            previous = key
        }
    }
}

// MARK: - Baseline

/// Changes smaller than these are noise between runs of similar takes, not a regression.
func regressions(now: ClipScore, before: ClipScore) -> [String] {
    var out: [String] = []
    if now.correctPct < before.correctPct - 5 { out.append(String(format: "correct %.0f%% -> %.0f%%", before.correctPct, now.correctPct)) }
    if now.harmonicFrames > before.harmonicFrames + 2 { out.append("octave/harmonic \(before.harmonicFrames) -> \(now.harmonicFrames)") }
    if now.wrongFrames > before.wrongFrames + 2 { out.append("wrong \(before.wrongFrames) -> \(now.wrongFrames)") }
    switch (before.firstLockMs, now.firstLockMs) {
    case (.some(let b), .some(let n)) where n > b + 60: out.append(String(format: "lock %.0f -> %.0f ms", b, n))
    case (.some, .none): out.append("no longer locks")
    default: break
    }
    if now.heldMs < before.heldMs - 250 { out.append(String(format: "held %.0f -> %.0f ms", before.heldMs, now.heldMs)) }
    if now.noteChanges > before.noteChanges + 2 { out.append("note changes \(before.noteChanges) -> \(now.noteChanges)") }
    if now.falseShownMs > before.falseShownMs + 100 { out.append(String(format: "false %.0f -> %.0f ms", before.falseShownMs, now.falseShownMs)) }
    if before.sequenceOK == true && now.sequenceOK == false { out.append("sequence broken") }
    return out
}

// MARK: - Main

let usage = """
usage: omnituner-replay <clip or folder>... [options]
  --lowest HZ        lowest string of the tuning (default 82.41, guitar low E)
  --timeline         print what the tuner showed over time for each clip
  --debug            print every frame: shown pitch, raw detector reading, tracked reading, level
  --json FILE        write the scores as JSON
  --baseline FILE    compare with earlier scores; exit 1 on any regression
  --pause MS:LEN     stop listening for LEN ms from MS, as the app does during its chime
                     (repeatable)
  --pause-restart    restart the engine at each pause, as the app used to
"""

var paths: [String] = []
var lowest = 82.41
var showTimeline = false
var showDebug = false
var jsonOut: String?
var baselinePath: String?
var pauses: [Pause] = []
var pauseRestart = false
var args = CommandLine.arguments.dropFirst().makeIterator()
while let arg = args.next() {
    switch arg {
    case "--lowest": lowest = Double(args.next() ?? "") ?? lowest
    case "--timeline": showTimeline = true
    case "--debug": showDebug = true
    case "--json": jsonOut = args.next()
    case "--baseline": baselinePath = args.next()
    case "--pause":
        let parts = (args.next() ?? "").split(separator: ":").compactMap { Double($0) }
        guard parts.count == 2 else { print(usage); exit(2) }
        pauses.append(Pause(startMs: parts[0], lengthMs: parts[1]))
    case "--pause-restart": pauseRestart = true
    case "-h", "--help": print(usage); exit(0)
    default: paths.append(arg)
    }
}
if paths.isEmpty { print(usage); exit(2) }

let audioExtensions: Set<String> = ["wav", "m4a", "caf", "aif", "aiff", "mp3"]
var clips: [URL] = []
for path in paths {
    let url = URL(fileURLWithPath: path)
    var isDir: ObjCBool = false
    guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir) else {
        print("missing: \(path)"); exit(2)
    }
    if isDir.boolValue {
        let items = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
        clips += items.filter { audioExtensions.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    } else {
        clips.append(url)
    }
}

var scores: [String: ClipScore] = [:]
var order: [String] = []
for url in clips {
    let name = url.deletingPathExtension().lastPathComponent
    let exp = expectation(forFileStem: name)
    do {
        let audio = try loadMono(url)
        let run = replay(samples: audio.samples, sampleRate: audio.sampleRate, lowestFrequency: lowest, pauses: pauses, pauseRestartsEngine: pauseRestart)
        if showTimeline {
            print("\n  \(name)  (\(Int(audio.sampleRate)) Hz)")
            printTimeline(run.frames)
        }
        if showDebug {
            print("\n  \(name)  (\(Int(audio.sampleRate)) Hz)")
            printDebug(run.frames)
        }
        scores[name] = score(run.frames, expectation: exp, hopMs: run.hopMs)
        order.append(name)
    } catch {
        print("skip \(name): \(error.localizedDescription)")
    }
}

func cell(_ v: Double?) -> String { v.map { String(format: "%.0f", $0) } ?? "never" }

print("")
print("clip".padding(toLength: 28, withPad: " ", startingAt: 0)
    + " expect     lock ms  correct  octave  wrong  held ms  changes  false ms  order")
for name in order {
    let s = scores[name]!
    var row = String(name.prefix(27)).padding(toLength: 28, withPad: " ", startingAt: 0)
    row += s.expect.padding(toLength: 10, withPad: " ", startingAt: 0)
    if s.expect == "silent" {
        row += String(repeating: " ", count: 51) + String(format: "%9.0f", s.falseShownMs)
    } else {
        row += String(repeating: " ", count: max(0, 8 - cell(s.firstLockMs).count)) + cell(s.firstLockMs)
        row += String(format: " %7.0f%% %7d %6d %8.0f %8d", s.correctPct,
                      s.harmonicFrames, s.wrongFrames, s.heldMs, s.noteChanges)
        row += String(repeating: " ", count: 10)
        if let ok = s.sequenceOK { row += ok ? "  ok" : "  WRONG" }
    }
    print(row)
}

let noteScores = order.compactMap { scores[$0] }.filter { $0.expect != "silent" && $0.expect != "?" }
let totalShown = noteScores.map(\.shownFrames).reduce(0, +)
let totalCorrect = noteScores.map(\.correctFrames).reduce(0, +)
let sequences = noteScores.compactMap(\.sequenceOK)
print(String(
    format: "\ntotal: correct %.1f%%  octave %d  wrong %d  held %.0f ms  changes %d  false %.0f ms  order %d/%d",
    totalShown == 0 ? 0 : 100.0 * Double(totalCorrect) / Double(totalShown),
    noteScores.map(\.harmonicFrames).reduce(0, +),
    noteScores.map(\.wrongFrames).reduce(0, +),
    noteScores.map(\.heldMs).reduce(0, +),
    noteScores.map(\.noteChanges).reduce(0, +),
    order.compactMap { scores[$0] }.map(\.falseShownMs).reduce(0, +),
    sequences.filter { $0 }.count, sequences.count
))

if let jsonOut {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(scores).write(to: URL(fileURLWithPath: jsonOut))
    print("\nwrote \(jsonOut)")
}

if let baselinePath {
    let data = try Data(contentsOf: URL(fileURLWithPath: baselinePath))
    let baseline = try JSONDecoder().decode([String: ClipScore].self, from: data)
    var regressed = false
    print("\nagainst \(baselinePath):")
    for name in order {
        guard let before = baseline[name] else { print("  \(name): new clip"); continue }
        let found = regressions(now: scores[name]!, before: before)
        if !found.isEmpty {
            regressed = true
            print("  REGRESSED \(name): " + found.joined(separator: ", "))
        }
    }
    if !regressed { print("  no regressions") }
    exit(regressed ? 1 : 0)
}
