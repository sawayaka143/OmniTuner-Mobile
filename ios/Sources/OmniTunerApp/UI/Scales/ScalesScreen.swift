import OmniTunerCore
import SwiftUI

public struct ScalesScreen: View {
    @Environment(\.omniPalette) private var palette

    @Bindable var model: ScalesModelView
    let onOpenSettings: () -> Void

    @State private var scaleSheet = false
    @State private var optionsSheet = false
    @State private var tuningSheet = false
    @State private var instrumentSheet = false
    @State private var tuningOnlySheet = false

    public init(model: ScalesModelView, onOpenSettings: @escaping () -> Void) {
        self.model = model
        self.onOpenSettings = onOpenSettings
    }

    public var body: some View {
        let ui = model.ui
        let settings = ui.settings
        let flats = settings.accidental == .flat
        let scale = allScales.first { $0.id == settings.scaleId } ?? allScales[0]
        let scaleTitle = "\(noteName(pitchClass: settings.rootPitchClass, preferFlats: flats)) \(scale.label)"

        NavigationStack {
            GeometryReader { geo in
                let isLandscape = geo.size.width > geo.size.height
                // 12 pt above and below, as the other tabs' landscape panels.
                let screenCardHeight = max(240, geo.size.height - 24)

                ScrollView {
                    VStack(spacing: 16) {
                        scaleMapCard(ui: ui, fitHeight: isLandscape ? screenCardHeight : nil, includeSettings: isLandscape)

                        if isLandscape {
                            // The board keeps the full width; the cards under it pair up side by side.
                            HStack(alignment: .top, spacing: 16) {
                                scaleRootCard(ui: ui)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                                instrumentCard(ui: ui)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            }
                            .fixedSize(horizontal: false, vertical: true)
                        } else {
                            scaleControlsCard(ui: ui)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, isLandscape ? 12 : 8)
                    .padding(.bottom, 16)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(palette.groupedPage.ignoresSafeArea())
                .navigationBarTitleDisplayMode(.inline)
                .toolbar(isLandscape ? .hidden : .visible, for: .navigationBar)
            }
            .toolbar {
                ToolbarItem(placement: .principal) {
                    ToolbarTitlePicker(caption: "Scale", value: scaleTitle) {
                        scaleSheet = true
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Display options", systemImage: "slider.horizontal.3") {
                        optionsSheet = true
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Settings", systemImage: "gearshape", action: onOpenSettings)
                }
            }
        }
        .tint(palette.accent)
        .sheet(isPresented: $scaleSheet) {
            ScalePickerSheet(ui: model.ui, model: model)
        }
        .sheet(isPresented: $optionsSheet) {
            ScaleOptionsSheet(settings: model.ui.settings, model: model)
        }
        .sheet(isPresented: $tuningSheet) {
            LibraryTuningSheet(library: model.ui.library, onSelect: model.selectTuning)
        }
        .sheet(isPresented: $instrumentSheet) {
            InstrumentPickerSheet(ui: model.ui, model: model)
        }
        .sheet(isPresented: $tuningOnlySheet) {
            InstrumentTuningsSheet(ui: model.ui, model: model)
        }
    }

    // MARK: - Cards

    private func scaleMapCard(ui: ScalesUiState, fitHeight: CGFloat?, includeSettings: Bool) -> some View {
        let settings = ui.settings
        let flats = settings.accidental == .flat
        let scale = allScales.first { $0.id == settings.scaleId } ?? allScales[0]
        let title = "\(noteName(pitchClass: settings.rootPitchClass, preferFlats: flats)) \(scale.label)"
        let fitted = fitHeight != nil

        return PedalCard {
            VStack(spacing: fitted ? 10 : 14) {
                HStack(spacing: 12) {
                    if fitted {
                        HeaderPicker(caption: "Scale", value: title) {
                            scaleSheet = true
                        }
                        Spacer(minLength: 4)
                        TuningHeaderPicker(instrument: ui.instrument, tuning: ui.tuning) {
                            tuningSheet = true
                        }
                        playButton(isPlaying: ui.isPlaying, compact: true)
                        OptionsButton(label: "Display options") {
                            optionsSheet = true
                        }
                        if includeSettings {
                            LandscapeSettingsButton(action: onOpenSettings)
                        }
                    } else {
                        TuningHeaderPicker(instrument: ui.instrument, tuning: ui.tuning) {
                            tuningSheet = true
                        }
                        Spacer(minLength: 4)
                    }
                }

                FretboardView(
                    board: ui.board,
                    useNoteNames: settings.labelMode == .noteNames,
                    showOutside: settings.showOutsideScale,
                    sounding: ui.sounding,
                    fitHeight: fitted,
                    onCellTap: model.playCell
                )
                .frame(maxHeight: fitted ? .infinity : nil)

                if !fitted {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(ui.tones) { tone in
                                let isSounding = ui.sounding?.midi == tone.midi
                                Button {
                                    model.playTone(midi: tone.midi)
                                } label: {
                                    VStack(spacing: 1) {
                                        Text(tone.noteName)
                                            .font(.subheadline.weight(.bold))
                                        Text(tone.intervalLabel)
                                            .font(.caption2)
                                            .opacity(0.75)
                                    }
                                    .foregroundStyle(isSounding ? palette.onAccent : (tone.isRoot ? palette.accent : palette.ink))
                                    .frame(minWidth: 46, minHeight: 44)
                                    .padding(.horizontal, 6)
                                    .background(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .fill(isSounding ? palette.accent : palette.controlFill)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .strokeBorder(tone.isRoot && !isSounding ? palette.accent : Color.clear, lineWidth: 1.5)
                                    )
                                    // Lights up at once, fades back out gently.
                                    .animation(isSounding ? nil : .easeOut(duration: 0.25), value: isSounding)
                                }
                                .buttonStyle(PressScaleButtonStyle())
                            }
                        }
                    }

                    playButton(isPlaying: ui.isPlaying, compact: false)
                }
            }
            .padding(16)
        }
        .frame(height: fitHeight)
    }

    private func scaleControlsCard(ui: ScalesUiState) -> some View {
        let flats = ui.settings.accidental == .flat
        let labels = flats ? flatNames : sharpNames

        return PedalCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("Root")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.mutedLabel)

                Picker("Root", selection: Binding(
                    get: { ui.settings.rootPitchClass },
                    set: { model.setRootPitchClass($0) }
                )) {
                    ForEach(0..<labels.count, id: \.self) { idx in
                        Text(labels[idx])
                            .font(.title3.weight(.semibold))
                            .tag(idx)
                    }
                }
                .pickerStyle(.wheel)
                .frame(height: 112)
                .clipped()
            }
            .padding(16)
        }
    }

    // Landscape: the scale as a row, the root as one sideways run of note chips under it.
    private func scaleRootCard(ui: ScalesUiState) -> some View {
        let flats = ui.settings.accidental == .flat
        let labels = flats ? flatNames : sharpNames
        let scale = allScales.first { $0.id == ui.settings.scaleId } ?? allScales[0]

        return PedalCard {
            VStack(spacing: 0) {
                pickerRow(title: "Scale", value: scale.label) { scaleSheet = true }
                Divider().overlay(palette.hairline)
                HStack(spacing: 12) {
                    Text("Root")
                        .foregroundStyle(palette.ink)
                    ScrollViewReader { proxy in
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(0..<labels.count, id: \.self) { pc in
                                    let selected = pc == ui.settings.rootPitchClass
                                    Button {
                                        model.setRootPitchClass(pc)
                                    } label: {
                                        Text(labels[pc])
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(selected ? palette.onAccent : palette.ink)
                                            .frame(minWidth: 22)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 6)
                                            .background(Capsule(style: .continuous).fill(selected ? palette.accent : palette.controlFill))
                                    }
                                    .buttonStyle(.plain)
                                    .id(pc)
                                }
                            }
                        }
                        .onAppear { proxy.scrollTo(ui.settings.rootPitchClass, anchor: .center) }
                    }
                }
                .frame(minHeight: 52)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
        }
    }

    // Landscape: each row opens its own list. The map header's picker is the one that lists every
    // instrument's tunings together.
    private func instrumentCard(ui: ScalesUiState) -> some View {
        PedalCard {
            VStack(spacing: 0) {
                pickerRow(title: "Instrument", value: ui.instrument.label) { instrumentSheet = true }
                Divider().overlay(palette.hairline)
                pickerRow(title: "Tuning", value: ui.tuning.label) { tuningOnlySheet = true }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
        }
    }

    private func pickerRow(title: String, value: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(title)
                    .foregroundStyle(palette.ink)
                Spacer(minLength: 8)
                Text(value)
                    .foregroundStyle(palette.accent)
                    .lineLimit(1)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.mutedLabel)
            }
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func playButton(isPlaying: Bool, compact: Bool) -> some View {
        Button(action: model.togglePlayScale) {
            Label(isPlaying ? "Stop" : "Play scale", systemImage: isPlaying ? "stop.fill" : "play.fill")
                .font(compact ? .subheadline.weight(.semibold) : .headline)
                .frame(maxWidth: compact ? nil : .infinity)
        }
        .buttonStyle(.borderedProminent)
        .tint(palette.accent)
        .controlSize(compact ? .small : .large)
    }
}

private struct ScalePickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    let ui: ScalesUiState
    let model: ScalesModelView

    private var groups: [(String, [Scale])] {
        var order: [String] = []
        var dict: [String: [Scale]] = [:]
        for scale in allScales {
            if dict[scale.group] == nil { order.append(scale.group) }
            dict[scale.group, default: []].append(scale)
        }
        return order.map { ($0, dict[$0] ?? []) }
    }

    var body: some View {
        NativeOptionSheet(title: "Scale") {
            ForEach(groups, id: \.0) { groupName, items in
                Section(groupName) {
                    ForEach(items) { scale in
                        NativeOptionRow(
                            title: scale.label,
                            selected: scale.id == ui.settings.scaleId
                        ) {
                            model.setScaleId(scale.id)
                            dismiss()
                        }
                    }
                }
            }
        }
    }
}

private struct InstrumentPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    let ui: ScalesUiState
    let model: ScalesModelView

    var body: some View {
        NativeOptionSheet(title: "Instrument") {
            ForEach(ui.catalog) { entry in
                NativeOptionRow(
                    title: entry.instrument.label,
                    subtitle: "\(entry.instrument.stringCount)-string",
                    selected: entry.instrument.id == ui.instrument.id
                ) {
                    // A new instrument starts on its first (standard) tuning.
                    if entry.instrument.id != ui.instrument.id, let first = entry.tunings.first {
                        model.selectTuning(instrumentId: entry.instrument.id, tuningId: first.id)
                    }
                    dismiss()
                }
            }
        }
    }
}

private struct InstrumentTuningsSheet: View {
    @Environment(\.dismiss) private var dismiss
    let ui: ScalesUiState
    let model: ScalesModelView

    var body: some View {
        let tunings = ui.catalog.first { $0.instrument.id == ui.instrument.id }?.tunings ?? ui.instrument.tunings
        NativeOptionSheet(title: "Tuning") {
            ForEach(tunings) { tuning in
                NativeOptionRow(
                    title: tuning.label,
                    subtitle: tuning.strings.map(\.name).joined(separator: " "),
                    selected: tuning.id == ui.tuning.id
                ) {
                    model.selectTuning(instrumentId: ui.instrument.id, tuningId: tuning.id)
                    dismiss()
                }
            }
        }
    }
}

private struct ScaleOptionsSheet: View {
    let settings: ScaleSettings
    let model: ScalesModelView

    var body: some View {
        NativeFormSheet(title: "Scale Options") {
            Section("Fretboard") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Accidentals")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Picker("Accidentals", selection: Binding(
                        get: { settings.accidental },
                        set: { model.setAccidental($0) }
                    )) {
                        ForEach(Accidental.allCases) { opt in
                            Text(opt.label).tag(opt)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("Frets")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Picker("Frets", selection: Binding(
                        get: { settings.fretCount },
                        set: { model.setFretCount($0) }
                    )) {
                        ForEach(fretCountOptions, id: \.self) { count in
                            Text("\(count)").tag(count)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("Labels")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Picker("Labels", selection: Binding(
                        get: { settings.labelMode },
                        set: { model.setLabelMode($0) }
                    )) {
                        ForEach(LabelMode.allCases) { opt in
                            Text(opt.label).tag(opt)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Toggle("Show notes outside scale", isOn: Binding(
                    get: { settings.showOutsideScale },
                    set: { model.setShowOutsideScale($0) }
                ))
            }
        }
    }
}
