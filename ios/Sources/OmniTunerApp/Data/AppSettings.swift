import Foundation
import OmniTunerCore

public struct AppearanceSettings: Codable, Equatable, Sendable {
    public var themeMode: ThemeMode = .system
    public var accent: AccentColorPreset = .blue
}

public enum TunerMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case auto, manual
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .auto: "Auto"
        case .manual: "Manual"
        }
    }
}

public let referencePitchRange = 415...466
public let defaultReferencePitch = 440
public let inTuneToleranceCents = 5
public let inTuneHoldMs: Int64 = 300

public struct TunerSettings: Codable, Equatable, Sendable {
    public var referencePitch: Int = defaultReferencePitch
    public var inTuneFeedback: Bool = true
    public var chime: Bool = true
    public var haptics: Bool = true
    public var proAccuracy: Bool = false
}

public enum Accidental: String, CaseIterable, Codable, Sendable, Identifiable {
    case sharp, flat
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .sharp: "Sharps (♯)"
        case .flat: "Flats (♭)"
        }
    }
}

public enum LabelMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case noteNames, scaleDegrees
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .noteNames: "Notes"
        case .scaleDegrees: "Degrees"
        }
    }
}

public let fretCountOptions: [Int] = [12, 15, 21]

public struct ScaleSettings: Codable, Equatable, Sendable {
    public var rootPitchClass: Int = 4
    public var scaleId: String = "major"
    public var accidental: Accidental = .sharp
    public var fretCount: Int = 12
    public var labelMode: LabelMode = .noteNames
    public var showOutsideScale: Bool = false
}

public enum VoicingViewMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case fretboard, tab
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .fretboard: "Fretboard"
        case .tab: "Tab"
        }
    }
}

public enum DiagramLabels: String, CaseIterable, Codable, Sendable, Identifiable {
    case notes, degrees
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .notes: "Notes"
        case .degrees: "Degrees"
        }
    }
}

public struct ChordSettings: Codable, Equatable, Sendable {
    public var voicingCount: Int = defaultVoicingCount
    public var view: VoicingViewMode = .fretboard
    public var labels: DiagramLabels = .notes
}

@MainActor
@Observable
public final class PersistedStore<Value: Codable> {
    private let key: String
    private let defaults: UserDefaults
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public var value: Value {
        didSet { save() }
    }

    public init(key: String, defaultValue: Value, defaults: UserDefaults = .standard) {
        self.key = key
        self.defaults = defaults
        if let data = defaults.data(forKey: key),
           let decoded = try? decoder.decode(Value.self, from: data) {
            self.value = decoded
        } else {
            self.value = defaultValue
        }
    }

    public func update(_ transform: (inout Value) -> Void) {
        var next = value
        transform(&next)
        value = next
    }

    private func save() {
        if let data = try? encoder.encode(value) {
            defaults.set(data, forKey: key)
        }
    }
}

// MARK: - Tolerant decoding
//
// Synthesized `Decodable` throws on a missing key or an unknown enum case, and `PersistedStore`
// then falls back to the defaults for the whole struct. These initialisers read each field on its
// own, so a setting added (or a case removed) in a later version only resets that one field.

extension KeyedDecodingContainer {
    func value<T: Decodable>(_ key: Key, or fallback: T) -> T {
        ((try? decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback
    }
}

extension AppearanceSettings {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppearanceSettings()
        self.init(
            themeMode: c.value(.themeMode, or: d.themeMode),
            accent: c.value(.accent, or: d.accent)
        )
    }
}

extension TunerSettings {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = TunerSettings()
        self.init(
            referencePitch: min(max(c.value(.referencePitch, or: d.referencePitch), referencePitchRange.lowerBound), referencePitchRange.upperBound),
            inTuneFeedback: c.value(.inTuneFeedback, or: d.inTuneFeedback),
            chime: c.value(.chime, or: d.chime),
            haptics: c.value(.haptics, or: d.haptics),
            proAccuracy: c.value(.proAccuracy, or: d.proAccuracy)
        )
    }
}

extension ScaleSettings {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ScaleSettings()
        let fretCount = c.value(.fretCount, or: d.fretCount)
        self.init(
            rootPitchClass: ((c.value(.rootPitchClass, or: d.rootPitchClass) % 12) + 12) % 12,
            scaleId: c.value(.scaleId, or: d.scaleId),
            accidental: c.value(.accidental, or: d.accidental),
            fretCount: fretCountOptions.contains(fretCount) ? fretCount : d.fretCount,
            labelMode: c.value(.labelMode, or: d.labelMode),
            showOutsideScale: c.value(.showOutsideScale, or: d.showOutsideScale)
        )
    }
}

extension ChordSettings {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ChordSettings()
        self.init(
            voicingCount: min(max(c.value(.voicingCount, or: d.voicingCount), minVoicingCount), maxVoicingCount),
            view: c.value(.view, or: d.view),
            labels: c.value(.labels, or: d.labels)
        )
    }
}
