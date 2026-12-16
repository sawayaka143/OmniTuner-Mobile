import SwiftUI

public struct ReferencePitchView: View {
    @Environment(\.omniPalette) private var palette
    @Bindable var container: AppContainer

    @State private var wheelOpen = false
    @State private var wheelBusy = false
    @State private var hzDialog = false
    @State private var hzText = ""
    @State private var increaseTick = 0
    @State private var decreaseTick = 0

    public init(container: AppContainer) {
        self.container = container
    }

    public var body: some View {
        let hz = container.tuner.value.referencePitch
        let collapse: CGFloat = wheelOpen ? 0.0 : 1.0

        VStack(spacing: 24) {
            Spacer(minLength: 16)

            VStack(spacing: 12) {
                GlassEffectContainer(spacing: 16) {
                    HStack(spacing: 16) {
                        Button {
                            stepHz(-1)
                        } label: {
                            Image(systemName: "minus")
                                .font(.title3.weight(.semibold))
                                .frame(width: 32, height: 32)
                        }
                        .buttonStyle(.glass)
                        .buttonBorderShape(.circle)
                        .controlSize(.large)
                        .buttonRepeatBehavior(.enabled)
                        .disabled(hz <= referencePitchRange.lowerBound)
                        .accessibilityLabel("Decrease reference pitch")

                        BpmWheel(
                            value: hz,
                            range: referencePitchRange,
                            centerSize: 34,
                            pitch: 40,
                            compactScale: 2.05,
                            collapse: collapse,
                            centerScale: 1.0,
                            centerColor: palette.accent,
                            accessibilityLabel: "Reference pitch",
                            accessibilityUnit: "Hz",
                            onValueChange: { next in
                                setHz(next)
                            },
                            onCenterTap: {
                                hzText = "\(hz)"
                                hzDialog = true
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
                        .frame(width: 184, height: 184)
                        .clipShape(Circle())
                        .contentShape(Circle())
                        .glassEffect(.regular, in: .circle)

                        Button {
                            stepHz(1)
                        } label: {
                            Image(systemName: "plus")
                                .font(.title3.weight(.semibold))
                                .frame(width: 32, height: 32)
                        }
                        .buttonStyle(.glass)
                        .buttonBorderShape(.circle)
                        .controlSize(.large)
                        .buttonRepeatBehavior(.enabled)
                        .disabled(hz >= referencePitchRange.upperBound)
                        .accessibilityLabel("Increase reference pitch")
                    }
                }

                Button {
                    hzText = "\(hz)"
                    hzDialog = true
                } label: {
                    Text(hz == defaultReferencePitch ? "Hz · Concert pitch" : "Hz · A4")
                        .font(.subheadline)
                        .foregroundStyle(palette.mutedLabel)
                }
                .buttonStyle(.plain)
            }

            Text("Standard concert pitch is 440 Hz.")
                .font(.footnote)
                .foregroundStyle(.secondary)

            Button {
                setHz(defaultReferencePitch)
            } label: {
                Text("Reset to 440 Hz")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 16)
            }
            .buttonStyle(.glass)
            .controlSize(.regular)
            .opacity(hz == defaultReferencePitch ? 0 : 1)
            .disabled(hz == defaultReferencePitch)
            .animation(.easeInOut(duration: 0.18), value: hz == defaultReferencePitch)

            Spacer(minLength: 16)
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.groupedPage.ignoresSafeArea())
        .navigationTitle(Text("Reference pitch"))
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.increase, trigger: increaseTick)
        .sensoryFeedback(.decrease, trigger: decreaseTick)
        .task(id: PitchWheelFoldKey(open: wheelOpen, busy: wheelBusy, hz: hz)) {
            guard wheelOpen, !wheelBusy else { return }
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                wheelOpen = false
            }
        }
        .alert("Set reference pitch", isPresented: $hzDialog) {
            TextField("\(referencePitchRange.lowerBound)–\(referencePitchRange.upperBound)", text: $hzText)
                .keyboardType(.numberPad)
            Button("Cancel", role: .cancel) {}
            Button("Set") {
                if let parsed = Int(hzText.trimmingCharacters(in: .whitespacesAndNewlines)) {
                    setHz(parsed)
                }
            }
        } message: {
            Text("Enter a frequency between \(referencePitchRange.lowerBound) and \(referencePitchRange.upperBound) Hz.")
        }
    }

    private func setHz(_ value: Int) {
        let clamped = min(referencePitchRange.upperBound, max(referencePitchRange.lowerBound, value))
        if clamped != container.tuner.value.referencePitch {
            container.tuner.update { $0.referencePitch = clamped }
        }
    }

    private func stepHz(_ delta: Int) {
        let current = container.tuner.value.referencePitch
        let next = min(referencePitchRange.upperBound, max(referencePitchRange.lowerBound, current + delta))
        guard next != current else { return }
        container.tuner.update { $0.referencePitch = next }
        if delta > 0 {
            increaseTick += 1
        } else {
            decreaseTick += 1
        }
    }
}

private struct PitchWheelFoldKey: Equatable {
    let open: Bool
    let busy: Bool
    let hz: Int
}
