import OmniTunerCore
import SwiftUI

// MARK: - Grouped Tool Cards

private let cardCornerRadius: CGFloat = 16

/// Inset-grouped card container for multi-section screens (Chords, Scales) sitting on `palette.groupedPage`.
public struct PedalCard<Content: View>: View {
    @Environment(\.omniPalette) private var palette
    private let content: Content

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous)
                    .fill(palette.groupedCard)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous)
                    .strokeBorder(palette.subtleSeparator.opacity(palette.isDark ? 0.35 : 0.0), lineWidth: 0.5)
            )
            .clipShape(RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous))
    }
}

// MARK: - Headers & Actions

/// Compact two-line picker button for `.toolbar` `.principal` placement across all tabs.
public struct ToolbarTitlePicker: View {
    @Environment(\.omniPalette) private var palette
    public let caption: String
    public let value: String
    public let action: () -> Void

    public init(caption: String, value: String, action: @escaping () -> Void) {
        self.caption = caption
        self.value = value
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            VStack(spacing: 0) {
                Text(caption)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(palette.mutedLabel)
                    .lineLimit(1)
                HStack(spacing: 3) {
                    Text(value)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.ink)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(palette.mutedLabel)
                }
            }
            .frame(minHeight: 44)
            .padding(.horizontal, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(caption), \(value)")
        .accessibilityHint("Opens picker")
    }
}

public struct HeaderPicker: View {
    @Environment(\.omniPalette) private var palette
    public let caption: String
    public let value: String
    public let action: () -> Void

    public init(caption: String, value: String, action: @escaping () -> Void) {
        self.caption = caption
        self.value = value
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 1) {
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(palette.mutedLabel)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    Text(value)
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(palette.ink)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(palette.mutedLabel)
                }
            }
            .frame(minHeight: 44, alignment: .leading)
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

public struct TuningHeaderPicker: View {
    public let instrument: Instrument
    public let tuning: Tuning
    public let action: () -> Void

    public init(instrument: Instrument, tuning: Tuning, action: @escaping () -> Void) {
        self.instrument = instrument
        self.tuning = tuning
        self.action = action
    }

    public var body: some View {
        HeaderPicker(
            caption: instrument.label,
            value: tuning.label,
            action: action
        )
    }
}

public struct OptionsButton: View {
    public let action: () -> Void
    public let label: String

    public init(label: String = "Options", action: @escaping () -> Void) {
        self.label = label
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Image(systemName: "slider.horizontal.3")
                .font(.system(size: 19, weight: .medium))
                .frame(width: 29, height: 29)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .controlSize(.regular)
        .accessibilityLabel(label)
    }
}

public struct LandscapeSettingsButton: View {
    public let action: () -> Void

    public init(action: @escaping () -> Void) {
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Image(systemName: "gearshape")
                .font(.system(size: 18, weight: .medium))
                .frame(width: 29, height: 29)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .controlSize(.regular)
        .accessibilityLabel("Settings")
    }
}

// MARK: - Haptic Controls

public extension View {
    /// Directional increase/decrease sensory feedback for numeric steppers.
    func stepperHaptics<T: Comparable & Equatable>(trigger: T) -> some View {
        sensoryFeedback(trigger: trigger) { oldValue, newValue in
            newValue > oldValue ? .increase : .decrease
        }
    }
}

// MARK: - Press Feedback

/// A plain button that squeezes while held and springs back on release, like a key being played.
/// With Reduce Motion it dims instead of moving.
public struct PressScaleButtonStyle: ButtonStyle {
    public var pressedScale: CGFloat = 0.9

    public init(pressedScale: CGFloat = 0.9) {
        self.pressedScale = pressedScale
    }

    public func makeBody(configuration: Configuration) -> some View {
        PressScaleBody(configuration: configuration, pressedScale: pressedScale)
    }
}

private struct PressScaleBody: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let configuration: ButtonStyleConfiguration
    let pressedScale: CGFloat

    var body: some View {
        let pressed = configuration.isPressed
        configuration.label
            .scaleEffect(pressed && !reduceMotion ? pressedScale : 1)
            .opacity(pressed && reduceMotion ? 0.6 : 1)
            .animation(
                reduceMotion
                    ? .easeOut(duration: 0.15)
                    : pressed ? .spring(duration: 0.18, bounce: 0) : .spring(duration: 0.4, bounce: 0.5),
                value: pressed
            )
    }
}
