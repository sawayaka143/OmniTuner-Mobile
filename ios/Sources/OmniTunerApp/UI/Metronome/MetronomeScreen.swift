import OmniTunerCore
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

public struct MetronomeScreen: View {
    @Environment(\.omniPalette) private var palette
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @Bindable var model: MetronomeModelView
    let onOpenSettings: () -> Void

    @State private var meterSheet = false
    @State private var presetsSheet = false
    @State private var optionsSheet = false
    @State private var savePresetDialog = false
    @State private var bpmDialog = false
    @State private var bpmText = ""
    @State private var presetNameText = ""

    @State private var wheelOpen = false
    @State private var wheelBusy = false
    @State private var bpmScale: CGFloat = 1.0
    @State private var bpmIncreaseTick = 0
    @State private var bpmDecreaseTick = 0
    @State private var tapFlash = false
    @State private var tapFlashTask: Task<Void, Never>? = nil
    // Landscape: the width of the header's end controls, so the beat dots keep clear of them.
    @State private var headerSideWidth: CGFloat = 0

    public init(model: MetronomeModelView, onOpenSettings: @escaping () -> Void) {
        self.model = model
        self.onOpenSettings = onOpenSettings
    }

    public var body: some View {
        let ui = model.ui
        let bpmInt = Int(ui.state.bpm.rounded())
        let beat = currentBeat(for: ui)

        NavigationStack {
            GeometryReader { geo in
                let isLandscape = geo.size.width > geo.size.height
                Group {
                    if isLandscape {
                        landscapeBody(ui: ui)
                    } else {
                        portraitBody(ui: ui)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(palette.paper.ignoresSafeArea())
                .navigationBarTitleDisplayMode(.inline)
                .toolbar(isLandscape ? .hidden : .visible, for: .navigationBar)
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        meterSheet = true
                    } label: {
                        HStack(spacing: 3) {
                            Text("\(ui.state.timeSignature.numerator)/\(ui.state.timeSignature.denominator)")
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                            Image(systemName: "chevron.down")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(palette.mutedLabel)
                        }
                    }
                    .tint(palette.ink)
                    .accessibilityLabel("Time signature \(ui.state.timeSignature.numerator) over \(ui.state.timeSignature.denominator)")
                }

                ToolbarItem(placement: .principal) {
                    ToolbarTitlePicker(
                        caption: "Preset",
                        value: ui.presets.first(where: { $0.state == ui.state })?.name ?? "Custom"
                    ) {
                        presetsSheet = true
                    }
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Button("Metronome options", systemImage: "slider.horizontal.3") {
                        optionsSheet = true
                    }
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Button("Settings", systemImage: "gearshape", action: onOpenSettings)
                }
            }
        }
        .tint(palette.accent)
        .sensoryFeedback(.increase, trigger: bpmIncreaseTick)
        .sensoryFeedback(.decrease, trigger: bpmDecreaseTick)
        .onChange(of: scenePhase) { _, phase in
            model.setBackground(phase != .active)
        }
        .task(id: WheelFoldKey(open: wheelOpen, busy: wheelBusy, bpm: bpmInt)) {
            guard wheelOpen, !wheelBusy else { return }
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                wheelOpen = false
            }
        }
        .onChange(of: BeatPulseKey(isPlaying: ui.isPlaying, barIndex: ui.barIndex, beat: beat)) { _, key in
            guard key.isPlaying, key.beat >= 0, !reduceMotion else {
                bpmScale = 1.0
                return
            }
            bpmScale = key.beat == 0 ? 1.06 : 1.03
            withAnimation(.spring(response: 0.24, dampingFraction: 0.65)) {
                bpmScale = 1.0
            }
        }
        .onDisappear {
            tapFlashTask?.cancel()
            tapFlashTask = nil
        }
        .sheet(isPresented: $meterSheet) {
            MeterPickerSheet(state: model.ui.state, model: model)
        }
        .sheet(isPresented: $presetsSheet) {
            PresetsSheet(ui: model.ui, model: model) {
                presetNameText = ""
                savePresetDialog = true
            }
        }
        .sheet(isPresented: $optionsSheet) {
            MetronomeOptionsSheet(ui: model.ui, model: model)
        }
        .alert("Tempo (BPM)", isPresented: $bpmDialog) {
            TextField("1–800", text: $bpmText)
                .keyboardType(.numberPad)
            Button("Cancel", role: .cancel) {}
            Button("Set") {
                if let parsed = Int(bpmText.trimmingCharacters(in: .whitespacesAndNewlines)) {
                    model.setBpm(Double(parsed))
                }
            }
        } message: {
            Text("Enter a tempo between \(bpmMin) and \(bpmMax) BPM.")
        }
        .alert("Save Preset", isPresented: $savePresetDialog) {
            TextField("Preset name", text: $presetNameText)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                model.savePreset(name: presetNameText)
            }
        } message: {
            Text("Save current tempo, meter, subdivisions, and voices.")
        }
    }

    // MARK: - Portrait

    private func portraitBody(ui: MetronomeUiState) -> some View {
        VStack(spacing: 0) {
            Spacer(minLength: 16)

            beatDots(ui: ui)
                .padding(.bottom, 18)

            tempoCluster(
                ui: ui,
                wheelHeight: 184,
                centerSize: 34,
                compactScale: 2.05,
                pitch: 40,
                isLandscape: false
            )

            Spacer(minLength: 12)

            tapPad(compact: false)

            Spacer(minLength: 16)

            Button {
                togglePlayback(ui: ui)
            } label: {
                Label(ui.isPlaying ? "Stop" : "Start", systemImage: ui.isPlaying ? "stop.fill" : "play.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 38)
            }
            .buttonStyle(.glassProminent)
            .tint(palette.accent)
            .controlSize(.large)
            .padding(.horizontal, 20)
            .padding(.bottom, 16)
        }
    }

    // MARK: - Landscape

    // The landscape bottom row: Tap and Start share this height and corner.
    private static let wideActionHeight: CGFloat = 72
    // Concentric with the panel's 28 pt corner at the 12 pt inset.
    private static let wideActionRadius: CGFloat = 16
    private static let wideInset: CGFloat = 12
    private static let headerDotsGap: CGFloat = 16

    // Landscape: the header across the top, the tempo filling the middle, and Tap beside Start on
    // one bottom row, both blocks of the same height and inner corner.
    private func landscapeBody(ui: MetronomeUiState) -> some View {
        VStack(spacing: 8) {
            headerRow(ui: ui, includeDots: true, includeSettings: true)

            // The folded value is the page's hero: the wheel takes all the height left over its
            // caption, its digits and drum spacing scaled with it (the upright proportions).
            GeometryReader { geo in
                let wheel = max(96, min(240, geo.size.height - 26))
                tempoCluster(
                    ui: ui,
                    wheelHeight: wheel,
                    centerSize: wheel * 34 / 180,
                    compactScale: 2.05,
                    pitch: wheel * 40 / 180,
                    isLandscape: true
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            GeometryReader { geo in
                let third = (geo.size.width - 8) / 3
                HStack(spacing: 8) {
                    tapPad(compact: true)
                        .frame(width: third)

                    Button {
                        togglePlayback(ui: ui)
                    } label: {
                        Label(ui.isPlaying ? "Stop" : "Start", systemImage: ui.isPlaying ? "stop.fill" : "play.fill")
                            .font(.title3.weight(.semibold))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .buttonStyle(.glassProminent)
                    .tint(palette.accent)
                    .buttonBorderShape(.roundedRectangle(radius: Self.wideActionRadius))
                }
            }
            .frame(height: Self.wideActionHeight)
        }
        .padding(Self.wideInset)
    }

    // MARK: - Subviews

    private func headerRow(ui: MetronomeUiState, includeDots: Bool, includeSettings: Bool) -> some View {
        let meterPicker = HeaderPicker(
            caption: "Meter",
            value: "\(ui.state.timeSignature.numerator)/\(ui.state.timeSignature.denominator)"
        ) {
            meterSheet = true
        }
        let endControls = HStack(spacing: 12) {
            HeaderPicker(
                caption: "Preset",
                value: ui.presets.first(where: { $0.state == ui.state })?.name ?? "Custom"
            ) {
                presetsSheet = true
            }
            // Long names ellipsize here so the dots keep their room.
            .frame(maxWidth: 180, alignment: .trailing)

            OptionsButton(label: "Metronome options") {
                optionsSheet = true
            }

            if includeSettings {
                LandscapeSettingsButton(action: onOpenSettings)
            }
        }

        return Group {
            if includeDots {
                // The dots sit centred on the panel (over the tempo), in the room the wider of the
                // header's two ends leaves either side of the centre.
                GeometryReader { geo in
                    let band = max(0, geo.size.width - 2 * (headerSideWidth + Self.headerDotsGap))
                    ZStack {
                        HStack(spacing: 12) {
                            // Its text on the same 16 pt edge as upright; the buttons stay at the
                            // 12 pt inset so their glass follows the panel's corner.
                            meterPicker
                                .padding(.leading, 4)
                            Spacer(minLength: 0)
                            endControls
                                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { headerSideWidth = $0 }
                        }
                        beatDots(ui: ui, maxWidth: band)
                    }
                    .frame(maxHeight: .infinity)
                }
                .frame(height: 52)
            } else {
                HStack(spacing: 12) {
                    meterPicker
                    Spacer()
                    endControls
                }
            }
        }
    }

    private func beatDots(ui: MetronomeUiState, maxWidth: CGFloat = .infinity) -> some View {
        let modelInfo = meterModel(
            numerator: ui.state.timeSignature.numerator,
            denominator: ui.state.timeSignature.denominator
        )
        let beats = max(1, modelInfo.beatsPerBar)
        let currentBeat = currentBeat(for: ui)
        let spacing: CGFloat = beats > 6 ? 6 : 10
        // A long bar shrinks to the room it is given rather than running under the header's ends.
        let naturalWidth = 14 + CGFloat(beats - 1) * (10 + spacing)
        let fit = min(1, maxWidth / naturalWidth)

        return HStack(spacing: spacing) {
            ForEach(0..<beats, id: \.self) { beat in
                let isCurrent = ui.isPlaying && beat == currentBeat
                let isDownbeat = beat == 0
                let size: CGFloat = isDownbeat ? 14 : 10
                Circle()
                    .fill(
                        isCurrent
                            ? (ui.barActive ? palette.accent : palette.mutedLabel)
                            : palette.hairline
                    )
                    .frame(width: size, height: size)
                    .scaleEffect(isCurrent && !reduceMotion ? 1.25 : 1.0)
                    .animation(reduceMotion ? nil : .spring(response: 0.18, dampingFraction: 0.7), value: currentBeat)
            }
        }
        .fixedSize()
        .scaleEffect(fit)
        .frame(width: maxWidth.isFinite ? min(maxWidth, naturalWidth) : nil, height: 22)
    }

    private func tempoCluster(
        ui: MetronomeUiState,
        wheelHeight: CGFloat,
        centerSize: CGFloat,
        compactScale: CGFloat,
        pitch: CGFloat,
        isLandscape: Bool
    ) -> some View {
        let bpmInt = Int(ui.state.bpm.rounded())
        let collapse: CGFloat = wheelOpen ? 0.0 : 1.0
        let statusText = ui.inCountIn ? "Count-in" : (!ui.barActive && ui.isPlaying ? "Muted bar" : "")
        let spacing: CGFloat = isLandscape ? 12 : 16

        return VStack(spacing: isLandscape ? 6 : 10) {
            GlassEffectContainer(spacing: spacing) {
                HStack(spacing: spacing) {
                    Button {
                        stepBpm(-1)
                    } label: {
                        Image(systemName: "minus")
                            .font(.title3.weight(.semibold))
                            .frame(width: 32, height: 32)
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .controlSize(.large)
                    .buttonRepeatBehavior(.enabled)
                    .disabled(bpmInt <= bpmMin)
                    .accessibilityLabel("Decrease BPM")

                    BpmWheel(
                        value: bpmInt,
                        range: bpmMin...bpmMax,
                        centerSize: centerSize,
                        pitch: pitch,
                        compactScale: compactScale,
                        collapse: collapse,
                        centerScale: bpmScale,
                        centerColor: palette.accent,
                        onValueChange: { next in
                            model.setBpm(Double(next))
                        },
                        onCenterTap: {
                            bpmText = "\(bpmInt)"
                            bpmDialog = true
                        },
                        onInteractionChange: { active in
                            if active {
                                withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                                    wheelOpen = true
                                }
                            }
                            wheelBusy = active
                        }
                    )
                    .frame(width: wheelHeight, height: wheelHeight)
                    .clipShape(Circle())
                    .contentShape(Circle())
                    .glassEffect(.regular, in: .circle)

                    Button {
                        stepBpm(1)
                    } label: {
                        Image(systemName: "plus")
                            .font(.title3.weight(.semibold))
                            .frame(width: 32, height: 32)
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .controlSize(.large)
                    .buttonRepeatBehavior(.enabled)
                    .disabled(bpmInt >= bpmMax)
                    .accessibilityLabel("Increase BPM")
                }
            }
            .padding(.horizontal, isLandscape ? 4 : 16)

            Button {
                bpmText = "\(bpmInt)"
                bpmDialog = true
            } label: {
                if isLandscape {
                    HStack(spacing: 6) {
                        Text("BPM · \(getTempoMarking(bpm: ui.state.bpm))")
                            .foregroundStyle(palette.mutedLabel)
                        if !statusText.isEmpty {
                            Text(statusText)
                                .fontWeight(.semibold)
                                .foregroundStyle(ui.inCountIn ? palette.accent : palette.mutedLabel)
                        }
                    }
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                    .contentShape(Rectangle())
                } else {
                    VStack(spacing: 3) {
                        Text("BPM · \(getTempoMarking(bpm: ui.state.bpm))")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.mutedLabel)
                        Text(statusText.isEmpty ? " " : statusText)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(ui.inCountIn ? palette.accent : palette.mutedLabel)
                            .opacity(statusText.isEmpty ? 0 : 1)
                    }
                    .contentShape(Rectangle())
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Tempo marking \(getTempoMarking(bpm: ui.state.bpm)), tap to enter BPM")
        }
    }

    @ViewBuilder
    private func tapPad(compact: Bool) -> some View {
        if compact {
            // Landscape: a block filling the bottom row beside Start, with the same corner.
            Button(action: handleTap) {
                Text("Tap")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(tapFlash ? palette.accent : palette.ink)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.roundedRectangle(radius: Self.wideActionRadius))
        } else {
            Button(action: handleTap) {
                Text("Tap")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(tapFlash ? palette.accent : palette.ink)
                    .frame(width: 96, height: 96)
                    .background(
                        Circle()
                            .fill(palette.accent.opacity(tapFlash ? 0.14 : 0.0))
                    )
                    .overlay(
                        Circle()
                            .strokeBorder(palette.accent.opacity(tapFlash ? 0.55 : 0.0), lineWidth: 2)
                    )
                    .contentShape(Circle())
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
        }
    }

    // MARK: - Actions & Helpers

    private func stepBpm(_ delta: Int) {
        let before = Int(model.ui.state.bpm.rounded())
        model.changeBpm(delta)
        let after = Int(model.ui.state.bpm.rounded())
        guard after != before else { return }
        if delta > 0 {
            bpmIncreaseTick += 1
        } else if delta < 0 {
            bpmDecreaseTick += 1
        }
    }

    private func togglePlayback(ui: MetronomeUiState) {
        if !ui.isPlaying {
            withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                wheelOpen = false
            }
        }
        model.toggle()
    }

    private func handleTap() {
        model.registerTap()
        #if canImport(UIKit)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        #endif
        tapFlashTask?.cancel()
        tapFlash = true
        tapFlashTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(160))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.22)) {
                tapFlash = false
            }
        }
    }

    private func currentBeat(for ui: MetronomeUiState) -> Int {
        guard ui.isPlaying else { return -1 }
        let modelInfo = meterModel(
            numerator: ui.state.timeSignature.numerator,
            denominator: ui.state.timeSignature.denominator
        )
        let beats = max(1, modelInfo.beatsPerBar)
        return min(beats - 1, Int(ui.progress * Double(beats)))
    }
}

private struct WheelFoldKey: Equatable {
    let open: Bool
    let busy: Bool
    let bpm: Int
}

private struct BeatPulseKey: Equatable {
    let isPlaying: Bool
    let barIndex: Int
    let beat: Int
}

// MARK: - Sheets

private struct MeterPickerSheet: View {
    let state: MetronomeState
    let model: MetronomeModelView

    var body: some View {
        let info = meterModel(numerator: state.timeSignature.numerator, denominator: state.timeSignature.denominator)
        NativeOptionSheet(title: "Time Signature", detents: [.height(280), .medium]) {
            Section {
                Stepper(
                    value: Binding(
                        get: { state.timeSignature.numerator },
                        set: { model.setTimeSignature(numerator: $0, denominator: state.timeSignature.denominator) }
                    ),
                    in: 1...32
                ) {
                    LabeledContent("Beats", value: "\(state.timeSignature.numerator)")
                }
                .stepperHaptics(trigger: state.timeSignature.numerator)

                HStack {
                    Text("Note value")
                    Spacer()
                    Picker("Note value", selection: Binding(
                        get: { state.timeSignature.denominator },
                        set: { model.setTimeSignature(numerator: state.timeSignature.numerator, denominator: $0) }
                    )) {
                        ForEach(denominators, id: \.self) { d in
                            Text("/\(d)").tag(d)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 190)
                }
            } footer: {
                Text(describeMeter(info))
            }
        }
    }
}

private struct PresetsSheet: View {
    @Environment(\.dismiss) private var dismiss
    let ui: MetronomeUiState
    let model: MetronomeModelView
    let onRequestSave: () -> Void

    var body: some View {
        NativeOptionSheet(title: "Presets") {
            Section {
                Button {
                    dismiss()
                    onRequestSave()
                } label: {
                    Label("Save current setup", systemImage: "plus.circle.fill")
                }
            }

            Section("Saved presets") {
                if ui.presets.isEmpty {
                    Text("No saved presets yet.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(ui.presets) { preset in
                        NativeOptionRow(
                            title: preset.name,
                            subtitle: "\(Int(preset.state.bpm.rounded())) BPM · \(preset.state.timeSignature.numerator)/\(preset.state.timeSignature.denominator)",
                            selected: preset.state == ui.state
                        ) {
                            model.applyPreset(id: preset.id)
                            dismiss()
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                model.deletePreset(id: preset.id)
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                        .contextMenu {
                            Button(role: .destructive) {
                                model.deletePreset(id: preset.id)
                            } label: {
                                Label("Delete preset", systemImage: "trash")
                            }
                        }
                    }
                }
            }
        }
    }
}

private struct MetronomeOptionsSheet: View {
    @Environment(\.omniPalette) private var palette
    let ui: MetronomeUiState
    let model: MetronomeModelView

    var body: some View {
        let state = ui.state
        NativeFormSheet(title: "Metronome Options") {
            Section("Subdivision") {
                Stepper(
                    value: Binding(
                        get: { state.divisionsPerBeat },
                        set: { model.setDivisionsPerBeat($0) }
                    ),
                    in: divisionsMin...divisionsMax
                ) {
                    LabeledContent("Pulses per beat", value: "\(state.divisionsPerBeat)")
                }
                .stepperHaptics(trigger: state.divisionsPerBeat)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(subdivisions) { opt in
                            let active = state.divisionsPerBeat == opt.n
                            Button {
                                model.setDivisionsPerBeat(opt.n)
                            } label: {
                                Text(opt.shortLabel)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(active ? palette.onAccent : palette.ink)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(
                                        Capsule(style: .continuous)
                                            .fill(active ? palette.accent : palette.controlFill)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }

            Section("Bar mute pattern") {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(patternPresets, id: \.label) { preset in
                            let active = state.barPattern == preset.bars
                            Button {
                                model.setBarPattern(preset.bars)
                            } label: {
                                Text(preset.label)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(active ? palette.onAccent : palette.ink)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(
                                        Capsule(style: .continuous)
                                            .fill(active ? palette.accent : palette.controlFill)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 2)
                }

                Stepper(
                    value: Binding(
                        get: { state.barPattern.count },
                        set: { next in
                            var pat = state.barPattern
                            if pat.count < next {
                                pat.append(contentsOf: repeatElement(1, count: next - pat.count))
                            } else if pat.count > next {
                                pat = Array(pat.prefix(next))
                            }
                            model.setBarPattern(pat)
                        }
                    ),
                    in: patternMinBars...patternMaxBars
                ) {
                    LabeledContent("Bars in cycle", value: "\(state.barPattern.count)")
                }
                .stepperHaptics(trigger: state.barPattern.count)

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 42), spacing: 8)], spacing: 8) {
                    ForEach(state.barPattern.indices, id: \.self) { idx in
                        let on = state.barPattern[idx] == 1
                        let isPlayingBar = ui.isPlaying && !ui.inCountIn && ui.patternPos == idx
                        Button {
                            var pat = state.barPattern
                            pat[idx] = on ? 0 : 1
                            model.setBarPattern(pat)
                        } label: {
                            Text("\(idx + 1)")
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                                .foregroundStyle(on ? palette.onAccent : .secondary)
                                .frame(maxWidth: .infinity)
                                .frame(minHeight: 40)
                                .background(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(on ? palette.accent : palette.controlFill)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(isPlayingBar ? Color.primary : Color.clear, lineWidth: 2)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 4)
            }

            Section("Polyrhythm") {
                Toggle("Enable polyrhythm", isOn: Binding(
                    get: { state.poly.enabled },
                    set: { model.setPolyEnabled($0) }
                ))

                if state.poly.enabled {
                    Stepper(
                        value: Binding(
                            get: { state.poly.events },
                            set: { model.changePolyEvents($0 - state.poly.events) }
                        ),
                        in: polyMin...polyMax
                    ) {
                        LabeledContent("Cross-beats per bar", value: "\(state.poly.events)")
                    }
                    .stepperHaptics(trigger: state.poly.events)

                    Toggle("Accent first pulse", isOn: Binding(
                        get: { state.poly.accentFirst },
                        set: { model.setPolyAccentFirst($0) }
                    ))
                }
            }

            Section("Timing & ramp") {
                Toggle("Count-in bar", isOn: Binding(
                    get: { state.countIn },
                    set: { model.setCountIn($0) }
                ))

                Toggle("Tempo ramp", isOn: Binding(
                    get: { state.ramp.enabled },
                    set: { model.setRampEnabled($0) }
                ))

                if state.ramp.enabled {
                    Stepper(
                        value: Binding(
                            get: { Int(state.ramp.targetBpm.rounded()) },
                            set: { model.setRampTargetBpm($0) }
                        ),
                        in: bpmMin...bpmMax
                    ) {
                        LabeledContent("Target BPM", value: "\(Int(state.ramp.targetBpm.rounded()))")
                    }
                    .stepperHaptics(trigger: Int(state.ramp.targetBpm.rounded()))

                    Stepper(
                        value: Binding(
                            get: { state.ramp.bars },
                            set: { model.setRampBars($0) }
                        ),
                        in: rampBarsMin...rampBarsMax
                    ) {
                        LabeledContent("Over bars", value: "\(state.ramp.bars)")
                    }
                    .stepperHaptics(trigger: state.ramp.bars)
                }
            }

            Section("Sounds & volume") {
                VStack(alignment: .leading, spacing: 4) {
                    LabeledContent("Master volume", value: "\(Int((state.masterVol * 100).rounded()))%")
                    Slider(
                        value: Binding(
                            get: { state.masterVol },
                            set: { model.setMasterVolume($0) }
                        ),
                        in: 0...1,
                        step: 0.05
                    ) {
                        Text("Master volume")
                    } tick: { value in
                        SliderTick(value)
                    }
                }

                ForEach(SoundSlot.allCases) { slot in
                    let role = state.sounds.role(for: slot)
                    VStack(spacing: 6) {
                        Picker(slot.rawValue, selection: Binding(
                            get: { role.id },
                            set: { next in
                                model.setVoice(slot: slot, voiceId: next)
                                model.previewVoice(id: next, vol: role.vol * state.masterVol)
                            }
                        )) {
                            ForEach(MetronomeVoices.options) { opt in
                                Text(opt.label).tag(opt.id)
                            }
                        }
                        .pickerStyle(.menu)
                        Slider(
                            value: Binding(
                                get: { role.vol },
                                set: { model.setSlotVolume(slot: slot, volume: $0) }
                            ),
                            in: 0...1,
                            step: 0.05
                        ) {
                            Text("\(slot.rawValue) volume")
                        } tick: { value in
                            SliderTick(value)
                        }
                    }
                }
            }
        }
    }
}
