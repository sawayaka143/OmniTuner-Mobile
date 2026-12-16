import OmniTunerCore
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

public struct TunerScreen: View {
    @Environment(\.omniPalette) private var palette
    @Environment(\.scenePhase) private var scenePhase

    @Bindable var model: TunerModel
    let isActiveTab: Bool
    let onOpenSettings: () -> Void

    @State private var pickerOpen = false
    @State private var tuningDraft: TuningDraft? = nil
    @State private var instrumentDraft: InstrumentDraft? = nil
    @State private var manageInstruments = false

    public init(
        model: TunerModel,
        isActiveTab: Bool,
        onOpenSettings: @escaping () -> Void
    ) {
        self.model = model
        self.isActiveTab = isActiveTab
        self.onOpenSettings = onOpenSettings
    }

    public var body: some View {
        let state = model.chrome
        NavigationStack {
            GeometryReader { geo in
                let isLandscape = geo.size.width > geo.size.height

                Group {
                    if isLandscape {
                        landscapeBody(state: state, availableHeight: geo.size.height - 24)
                    } else {
                        portraitBody(state: state)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(palette.paper.ignoresSafeArea())
                .navigationBarTitleDisplayMode(.inline)
                .toolbar(isLandscape ? .hidden : .visible, for: .navigationBar)
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    autoModeToolbarButton(state: state)
                }

                ToolbarItem(placement: .principal) {
                    instrumentTitleButton(state: state)
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Button("Settings", systemImage: "gearshape", action: onOpenSettings)
                }
            }
        }
        .tint(palette.accent)
        .sensoryFeedback(.success, trigger: model.lockPulseCount) { _, _ in
            model.hapticsEnabled
        }
        .task(id: "\(isActiveTab)|\(scenePhase == .active)") {
            if isActiveTab && scenePhase == .active {
                await Task.yield()
                await model.ensurePermissionAndStart()
            } else {
                model.stopCapture()
            }
        }
        .onDisappear {
            model.stopCapture()
        }
        .sheet(isPresented: $pickerOpen) {
            let s = model.chrome
            LibraryTuningSheet(
                library: LibraryState(
                    instruments: s.instruments,
                    instrument: s.instrument,
                    tunings: s.tunings,
                    tuning: s.tuning,
                    catalog: s.catalog,
                    recent: s.recent
                ),
                onSelect: model.selectTuning,
                onNewTuning: {
                    tuningDraft = TuningDraft(
                        editingId: nil,
                        name: "",
                        notes: s.tuning.midiNotes(),
                        baseId: s.tuning.id
                    )
                },
                onEditTuning: { tuning in
                    tuningDraft = TuningDraft(
                        editingId: tuning.id,
                        name: tuning.label,
                        notes: tuning.midiNotes(),
                        baseId: s.tunings.first?.id
                    )
                },
                onDeleteTuning: { tuning in
                    model.deleteCustomTuning(tuning.id)
                },
                onNewInstrument: {
                    instrumentDraft = makeNewInstrumentDraft(instruments: s.instruments)
                },
                onManageInstruments: {
                    manageInstruments = true
                }
            )
        }
        .sheet(item: $tuningDraft) { draft in
            let s = model.chrome
            TuningEditorSheet(
                draft: draft,
                instrument: s.instrument,
                presets: s.tunings.filter { !$0.isCustom }
            ) { name, notes in
                model.saveCustomTuning(editingId: draft.editingId, name: name, notes: notes)
            }
        }
        .sheet(item: $instrumentDraft) { draft in
            let s = model.chrome
            InstrumentEditorSheet(
                draft: draft,
                instruments: s.instruments
            ) { name, count, notes in
                model.saveCustomInstrument(editingId: draft.editingId, name: name, stringCount: count, notes: notes)
            }
        }
        .sheet(isPresented: $manageInstruments) {
            let s = model.chrome
            ManageInstrumentsSheet(
                instruments: s.instruments,
                onEdit: { inst in
                    instrumentDraft = InstrumentDraft(
                        editingId: inst.id,
                        name: inst.label,
                        stringCount: inst.stringCount,
                        notes: inst.defaultNotes(),
                        baseId: s.instruments.first?.id
                    )
                },
                onDelete: { inst in
                    model.deleteCustomInstrument(inst.id)
                }
            )
        }
    }

    // MARK: - Portrait

    private func portraitBody(state: TunerChromeState) -> some View {
        VStack(spacing: 0) {
            TunerLiveArea(
                model: model,
                isLandscape: false,
                hasPermission: model.hasPermission,
                permissionDenied: model.permissionDenied,
                errorMessage: state.error
            )

            StringChipsRow(strings: state.tuning.strings, model: model)
                .padding(.bottom, 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Landscape

    private static let wideSideBand: CGFloat = 0.28

    private func landscapeBody(state: TunerChromeState, availableHeight: CGFloat) -> some View {
        HStack(spacing: 0) {
            StringChipsColumn(strings: state.tuning.strings, model: model, height: availableHeight)

            GeometryReader { geo in
                let sideBand = geo.size.width * Self.wideSideBand
                ZStack(alignment: .top) {
                    TunerLiveArea(
                        model: model,
                        isLandscape: true,
                        hasPermission: model.hasPermission,
                        permissionDenied: model.permissionDenied,
                        errorMessage: state.error,
                        area: geo.size
                    )

                    HStack(spacing: 10) {
                        Button {
                            pickerOpen = true
                        } label: {
                            HStack(spacing: 6) {
                                Text(state.instrument.label)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(palette.mutedLabel)
                                Text("·")
                                    .font(.caption)
                                    .foregroundStyle(palette.mutedLabel)
                                Text(state.tuning.label)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(palette.ink)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                Image(systemName: "chevron.down")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(palette.mutedLabel)
                            }
                            .padding(.horizontal, 14)
                            .frame(minHeight: 40)
                        }
                        .buttonStyle(.glass)
                        .frame(maxWidth: sideBand + 40, alignment: .leading)

                        Spacer(minLength: 0)

                        landscapeAutoButton(state: state)
                        LandscapeSettingsButton(action: onOpenSettings)
                    }
                    .padding(.leading, 16)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    // MARK: - Navigation & Mode Controls

    private func instrumentTitleButton(state: TunerChromeState) -> some View {
        Button {
            pickerOpen = true
        } label: {
            VStack(spacing: 0) {
                Text(state.instrument.label)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(palette.mutedLabel)
                    .lineLimit(1)
                HStack(spacing: 3) {
                    Text(state.tuning.label)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.ink)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(palette.mutedLabel)
                }
            }
            .frame(minHeight: 44)
            .padding(.horizontal, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(state.instrument.label), \(state.tuning.label)")
        .accessibilityHint("Change instrument or tuning")
    }

    private func autoModeToolbarButton(state: TunerChromeState) -> some View {
        let isAuto = state.mode == .auto
        return Button {
            model.selectMode(isAuto ? .manual : .auto)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: isAuto ? "scope" : "hand.tap")
                    .font(.subheadline.weight(.medium))
                Text(isAuto ? "Auto" : "Manual")
                    .font(.subheadline.weight(.medium))
            }
            .foregroundStyle(isAuto ? palette.accent : palette.mutedLabel)
        }
        .accessibilityLabel("String detection mode")
        .accessibilityValue(isAuto ? "Auto" : "Manual")
    }

    private func landscapeAutoButton(state: TunerChromeState) -> some View {
        let isAuto = state.mode == .auto
        return Button {
            model.selectMode(isAuto ? .manual : .auto)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: isAuto ? "scope" : "hand.tap")
                    .font(.subheadline.weight(.medium))
                Text(isAuto ? "Auto" : "Manual")
                    .font(.subheadline.weight(.medium))
            }
            .foregroundStyle(isAuto ? palette.accent : palette.ink)
            .padding(.horizontal, 12)
            .frame(minHeight: 40)
        }
        .buttonStyle(.glass)
        .accessibilityLabel("String detection mode")
        .accessibilityValue(isAuto ? "Auto" : "Manual")
    }
}

// MARK: - Isolated Live Readout & Meter

private struct TunerLiveArea: View {
    @Environment(\.omniPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .largeTitle) private var scaledNoteBase: CGFloat = 92

    let model: TunerModel
    let isLandscape: Bool
    let hasPermission: Bool
    let permissionDenied: Bool
    let errorMessage: String?
    /// Landscape: the readout's whole area, which the header's corner controls overlay.
    var area: CGSize = .zero

    private static let wideHeaderClearance: CGFloat = 56
    private static let readoutLinesHeight: CGFloat = 24 + 20 + 12

    var body: some View {
        let live = model.live
        let proAccuracy = model.proAccuracyEnabled
        let inTuneFeedback = model.inTuneFeedbackEnabled

        Group {
            if isLandscape {
                if !hasPermission || errorMessage != nil {
                    permissionView
                        .frame(maxWidth: 380)
                        .padding(.top, Self.wideHeaderClearance)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    let meterHeight = min(98, max(70, area.height * 0.25))
                    let byHeight = (area.height - meterHeight - Self.readoutLinesHeight - 40) / 1.2
                    let byWidth = area.width * (1 - 2 * 0.28) / 1.45
                    let noteSize = min(176, max(54, min(byHeight, byWidth)))
                    VStack(spacing: 0) {
                        readoutBlock(
                            live: live,
                            proAccuracy: proAccuracy,
                            inTuneFeedback: inTuneFeedback,
                            noteSize: noteSize
                        )
                        .padding(.top, 24)
                        .frame(maxHeight: .infinity)

                        NeedleMeterView(
                            needlePercent: live.needlePercent,
                            needleColor: needleColor(live: live),
                            cents: live.cents,
                            isTuned: live.tuned,
                            dimmed: live.holding,
                            showTickLabels: proAccuracy,
                            height: meterHeight,
                            model: model
                        )
                        .padding(.horizontal, 16)
                    }
                }
            } else {
                VStack(spacing: 0) {
                    Spacer(minLength: 12)
                    readoutBlock(live: live, proAccuracy: proAccuracy, inTuneFeedback: inTuneFeedback)
                    Spacer(minLength: 16)
                    if !hasPermission || errorMessage != nil {
                        permissionView
                            .padding(.horizontal, 24)
                        Spacer(minLength: 12)
                    } else {
                        NeedleMeterView(
                            needlePercent: live.needlePercent,
                            needleColor: needleColor(live: live),
                            cents: live.cents,
                            isTuned: live.tuned,
                            dimmed: live.holding,
                            showTickLabels: proAccuracy,
                            model: model
                        )
                        .padding(.horizontal, 16)
                    }
                    Spacer(minLength: 20)
                }
            }
        }
        .onChange(of: model.settingsToken) { _, _ in
            model.refreshFromSettings()
        }
    }

    private func readoutBlock(
        live: TunerLiveState,
        proAccuracy: Bool,
        inTuneFeedback: Bool,
        noteSize: CGFloat? = nil
    ) -> some View {
        let displayMidi = live.noteMidi ?? live.targetMidi
        let label = displayMidi.map { midiNoteLabel($0) }
        let (noteName, octave) = splitNoteLabel(label)
        let faded = live.noteMidi == nil && live.targetMidi != nil
        let noteColor = live.tuned ? palette.goodGreen : palette.ink
        let idleDash = label == nil
        let noteOpacity = idleDash ? 0.24 : (live.holding || faded ? 0.45 : 1.0)
        let octaveOpacity = live.holding || faded ? 0.42 : 0.65

        let portraitSize = min(124, max(76, scaledNoteBase))
        let resolvedSize = noteSize ?? portraitSize
        let octaveSize = noteSize.map { $0 * 0.36 } ?? max(26, portraitSize * 0.34)
        let pulseScale: CGFloat = (!reduceMotion && live.pulse) ? 1.04 : 1.0

        let status = statusPresentation(live: live, inTuneFeedback: inTuneFeedback)

        return VStack(spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(noteName)
                    .font(.system(size: resolvedSize, weight: .semibold).monospacedDigit())
                    .foregroundStyle(noteColor)
                    .opacity(noteOpacity)
                if !octave.isEmpty {
                    Text(octave)
                        .font(.system(size: octaveSize, weight: .medium).monospacedDigit())
                        .foregroundStyle(noteColor)
                        .opacity(octaveOpacity)
                }
            }
            .contentTransition(.identity)
            .transaction { $0.animation = nil }
            .minimumScaleFactor(0.65)
            .lineLimit(1)
            .scaleEffect(pulseScale)
            .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.72), value: live.pulse)

            HStack(spacing: 5) {
                if let icon = status.symbol {
                    Image(systemName: icon)
                        .font(.subheadline.weight(.semibold))
                }
                Text(status.text)
                    .font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(status.color)
            .opacity(live.holding ? 0.5 : 1.0)
            .frame(minHeight: 24)
            .contentTransition(.identity)
            .transaction { $0.animation = nil }

            numericReadoutRow(live: live, proAccuracy: proAccuracy)
                .font(.footnote.monospacedDigit())
                .foregroundStyle(palette.mutedLabel)
                .opacity(live.holding ? 0.5 : 1.0)
                .frame(minHeight: 20)
                .contentTransition(.identity)
        }
    }

    @ViewBuilder
    private func numericReadoutRow(live: TunerLiveState, proAccuracy: Bool) -> some View {
        if live.status != .idle, live.status != .listening, let c = live.displayCents {
            let text = formatTunerReadout(
                cents: c,
                frequency: live.frequency,
                proAccuracy: proAccuracy,
                tolerance: live.tolerance
            )
            Text(text)
                .transaction { $0.animation = nil }
        } else {
            Text(" ")
                .transaction { $0.animation = nil }
        }
    }

    private var permissionView: some View {
        VStack(spacing: 12) {
            Image(systemName: "mic.slash.circle")
                .font(.largeTitle)
                .foregroundStyle(permissionDenied ? palette.offPitchRed : palette.mutedLabel)

            Text(errorMessage ?? "Microphone permission is needed to tune your instrument.")
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .foregroundStyle(palette.mutedLabel)

            if permissionDenied {
                Button("Open Settings") {
                    #if canImport(UIKit)
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                    #endif
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
            } else {
                Button("Allow Microphone") {
                    Task { await model.ensurePermissionAndStart() }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
            }
        }
        .padding(.vertical, 12)
        .frame(maxWidth: 320)
    }

    private func splitNoteLabel(_ label: String?) -> (String, String) {
        guard let label else { return ("—", "") }
        guard let splitIndex = label.firstIndex(where: { $0 == "-" || ($0.isASCII && $0.isNumber) }) else {
            return (label, "")
        }
        return (String(label[..<splitIndex]), String(label[splitIndex...]))
    }

    private func needleColor(live: TunerLiveState) -> Color {
        if live.tuned { return palette.goodGreen }
        guard let cents = live.cents else { return palette.mutedLabel }
        if abs(cents) <= Double(live.tolerance) {
            return palette.goodGreen
        }
        let progress = tuneColorProgress(cents, threshold: Double(live.tolerance))
        if progress < 0.5 {
            return palette.offPitchRed.interpolated(to: palette.warnAmber, fraction: progress * 2.0)
        } else {
            return palette.warnAmber.interpolated(to: palette.goodGreen, fraction: (progress - 0.5) * 2.0)
        }
    }

    private func statusPresentation(
        live: TunerLiveState,
        inTuneFeedback: Bool
    ) -> (text: String, symbol: String?, color: Color) {
        switch live.status {
        case .idle:
            return ("Paused", nil, palette.mutedLabel)
        case .listening:
            return ("Listening…", nil, palette.mutedLabel)
        case .inTune:
            return ("In Tune", "checkmark.circle.fill", palette.goodGreen)
        case .adjusting:
            guard let c = live.cents else {
                return ("Listening…", nil, palette.mutedLabel)
            }
            if abs(c) <= Double(live.tolerance) {
                return inTuneFeedback
                    ? ("Hold…", nil, palette.goodGreen)
                    : ("In Tune", "checkmark.circle.fill", palette.goodGreen)
            }
            let base = c < 0 ? "Tune Up" : "Tune Down"
            let icon = c < 0 ? "arrow.up" : "arrow.down"
            let text: String
            if let targetName = live.targetName,
               let noteMidi = live.noteMidi,
               let matchedMidi = live.matchedTargetMidi,
               noteMidi != matchedMidi {
                text = "\(base) · \(targetName)"
            } else {
                text = base
            }
            let color = abs(c) <= 15 ? palette.warnAmber : palette.offPitchRed
            return (text, icon, color)
        }
    }
}

// MARK: - Tactile String Selector

private struct StringChipsRow: View {
    let strings: [NamedFrequency]
    let model: TunerModel

    var body: some View {
        let activeIndex = model.activeIndex
        let tunedStrings = model.tunedStrings
        let isLocked = model.live.tuned
        let fitEvenly = strings.count <= 6

        if fitEvenly {
            HStack(spacing: 8) {
                ForEach(Array(strings.enumerated()), id: \.offset) { idx, string in
                    StringSelectorButton(
                        name: string.name,
                        isActive: activeIndex == idx,
                        isTuned: tunedStrings.contains(idx),
                        isLockedInTune: activeIndex == idx && isLocked,
                        expandWidth: true
                    ) {
                        model.selectString(index: idx)
                    }
                }
            }
            .padding(.horizontal, 20)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(strings.enumerated()), id: \.offset) { idx, string in
                        StringSelectorButton(
                            name: string.name,
                            isActive: activeIndex == idx,
                            isTuned: tunedStrings.contains(idx),
                            isLockedInTune: activeIndex == idx && isLocked,
                            expandWidth: false
                        ) {
                            model.selectString(index: idx)
                        }
                    }
                }
                .padding(.horizontal, 20)
            }
        }
    }
}

private struct StringChipsColumn: View {
    let strings: [NamedFrequency]
    let model: TunerModel
    let height: CGFloat

    private static let spacing: CGFloat = 8
    private static let minHeight: CGFloat = 44
    private static let width: CGFloat = 58

    private func share(_ perColumn: Int) -> CGFloat {
        (height - Self.spacing * CGFloat(perColumn - 1)) / CGFloat(perColumn)
    }

    var body: some View {
        let activeIndex = model.activeIndex
        let tunedStrings = model.tunedStrings
        let isLocked = model.live.tuned
        let count = max(1, strings.count)
        let columns = (1...count).first { n in share((count + n - 1) / n) >= Self.minHeight } ?? count
        let perColumn = (count + columns - 1) / columns
        let chipHeight = max(Self.minHeight, min(Self.width, share(perColumn)))
        let order = Array(strings.indices.reversed())
        let lines = stride(from: 0, to: order.count, by: perColumn).map {
            Array(order[$0..<min($0 + perColumn, order.count)])
        }

        HStack(alignment: .top, spacing: Self.spacing) {
            ForEach(lines.indices, id: \.self) { column in
                VStack(spacing: columns == 1 ? 0 : Self.spacing) {
                    ForEach(Array(lines[column].enumerated()), id: \.element) { position, idx in
                        if columns == 1 && position > 0 {
                            Spacer(minLength: Self.spacing)
                        }
                        StringSelectorButton(
                            name: strings[idx].name,
                            isActive: activeIndex == idx,
                            isTuned: tunedStrings.contains(idx),
                            isLockedInTune: activeIndex == idx && isLocked,
                            expandWidth: true,
                            height: chipHeight
                        ) {
                            model.selectString(index: idx)
                        }
                        .frame(width: Self.width)
                    }
                }
                .frame(height: height, alignment: .top)
            }
        }
    }
}

private struct StringSelectorButton: View {
    @Environment(\.omniPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let name: String
    let isActive: Bool
    let isTuned: Bool
    let isLockedInTune: Bool
    let expandWidth: Bool
    var height: CGFloat = 46
    let action: () -> Void

    private static let cornerRadius: CGFloat = 12

    var body: some View {
        let fillColor: Color = if isLockedInTune {
            palette.goodGreen
        } else if isActive {
            palette.accent
        } else if isTuned {
            palette.goodGreen.opacity(palette.isDark ? 0.22 : 0.12)
        } else {
            palette.boardGrey
        }

        let borderColor: Color = if isLockedInTune || isActive {
            .clear
        } else if isTuned {
            palette.goodGreen.opacity(0.55)
        } else {
            palette.subtleSeparator.opacity(palette.isDark ? 0.6 : 0.45)
        }

        let foreground: Color = if isLockedInTune {
            .white
        } else if isActive {
            palette.onAccent
        } else if isTuned {
            palette.goodGreen
        } else {
            palette.ink
        }

        Button(action: action) {
            HStack(spacing: 3) {
                if isTuned && (!isActive || isLockedInTune) {
                    Image(systemName: "checkmark")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(isLockedInTune ? .white : palette.goodGreen)
                }
                Text(name)
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(foreground)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: expandWidth ? .infinity : nil)
            .frame(minWidth: expandWidth ? height : 56, minHeight: height, maxHeight: height)
            .background(
                RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
                    .fill(fillColor)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: isTuned && !isActive ? 1.0 : 0.5)
            )
            .contentShape(RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .accessibilityValue(isTuned ? "Tuned" : "")
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: isActive)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: isTuned)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: isLockedInTune)
    }
}
