import OmniTunerCore
import SwiftUI

/// Quiet precision optical ruler modeled on Apple Photos' straighten dial and Logic Pro's tuner.
public struct NeedleMeterView: View {
    @Environment(\.omniPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public let needlePercent: Double
    public let needleColor: Color
    public let cents: Double?
    public let isTuned: Bool
    public let dimmed: Bool
    public let showTickLabels: Bool
    public let height: CGFloat
    public let model: TunerModel

    nonisolated private static let rangeCents = 50
    nonisolated private static let tickStepCents = 5
    nonisolated private static let majorTicks: Set<Int> = [0, 25, 50]
    nonisolated private static let labelledTicks = [-50, -25, 0, 25, 50]
    nonisolated private static let spanInset: CGFloat = 16

    public init(
        needlePercent: Double,
        needleColor: Color,
        cents: Double?,
        isTuned: Bool = false,
        dimmed: Bool = false,
        showTickLabels: Bool = true,
        height: CGFloat = 96,
        model: TunerModel
    ) {
        self.needlePercent = needlePercent
        self.needleColor = needleColor
        self.cents = cents
        self.isTuned = isTuned
        self.dimmed = dimmed
        self.showTickLabels = showTickLabels
        self.height = height
        self.model = model
    }

    private var needleOpacity: Double {
        if cents == nil { return 0 }
        return dimmed ? 0.45 : 1.0
    }

    private var withinTolerance: Bool {
        guard let cents else { return false }
        return abs(cents) <= Double(inTuneToleranceCents)
    }

    public var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let centerX = size.width * 0.5
            let centerY = showTickLabels ? size.height * 0.38 : size.height * 0.5
            let spanWidth = max(1, size.width - 2 * Self.spanInset)
            let clampedFraction = min(1.0, max(0.0, needlePercent / 100.0))
            let needleOffsetX = (clampedFraction - 0.5) * spanWidth
            let indicatorHeight: CGFloat = min(40, size.height * 0.46)

            ZStack {
                OpticalScaleCanvas(
                    rangeCents: Self.rangeCents,
                    tickStepCents: Self.tickStepCents,
                    majorTicks: Self.majorTicks,
                    labelledTicks: Self.labelledTicks,
                    showTickLabels: showTickLabels,
                    spanInset: Self.spanInset,
                    centerY: centerY,
                    withinTolerance: withinTolerance,
                    isTuned: isTuned,
                    hasLivePitch: cents != nil,
                    inputLevel: CGFloat(min(1.0, max(0.0, model.inputLevel)))
                )

                // Clean vertical indicator bar (Apple Photos / Camera level bar style)
                Capsule()
                    .fill(needleColor)
                    .frame(width: 3.2, height: indicatorHeight)
                    .position(x: centerX, y: centerY)
                    .offset(x: needleOffsetX)
                    .opacity(needleOpacity)
                    .animation(
                        reduceMotion ? .linear(duration: 0.08) : .spring(response: 0.10, dampingFraction: 0.86),
                        value: needleOffsetX
                    )
                    .animation(.easeOut(duration: 0.16), value: needleOpacity)
                    .animation(.easeOut(duration: 0.12), value: needleColor)
            }
        }
        .frame(height: height)
        .accessibilityLabel(cents == nil ? "Tuning meter, no pitch detected" : "Tuning meter, \(Int((cents ?? 0).rounded())) cents")
    }
}

private struct OpticalScaleCanvas: View {
    @Environment(\.omniPalette) private var palette

    let rangeCents: Int
    let tickStepCents: Int
    let majorTicks: Set<Int>
    let labelledTicks: [Int]
    let showTickLabels: Bool
    let spanInset: CGFloat
    let centerY: CGFloat
    let withinTolerance: Bool
    let isTuned: Bool
    let hasLivePitch: Bool
    let inputLevel: CGFloat

    var body: some View {
        ZStack {
            Canvas { ctx, size in
                let spanWidth = max(1, size.width - 2 * spanInset)

                func xAt(_ c: Double) -> CGFloat {
                    spanInset + spanWidth * CGFloat(needlePercentFromCents(c) / 100.0)
                }

                let minorH: CGFloat = 11
                let majorH: CGFloat = 19
                let zeroH: CGFloat = hasLivePitch ? 26 : (22 + 8 * inputLevel)
                let stepWidth = (xAt(Double(tickStepCents)) - xAt(0))

                // Subtle continuation ticks in the outer +/-50c wings so the dial fades naturally
                for side in [-1.0, 1.0] {
                    let edgeX = xAt(side * Double(rangeCents))
                    for step in 1...4 {
                        let x = edgeX + side * stepWidth * CGFloat(step)
                        if x < spanInset || x > size.width - spanInset { continue }
                        let fade = max(0.0, 1.0 - Double(step) * 0.24)
                        var p = Path()
                        p.move(to: CGPoint(x: x, y: centerY - minorH / 2))
                        p.addLine(to: CGPoint(x: x, y: centerY + minorH / 2))
                        ctx.stroke(
                            p,
                            with: .color(palette.mutedLabel.opacity(0.28 * fade)),
                            style: StrokeStyle(lineWidth: 1.0, lineCap: .round)
                        )
                    }
                }

                // Uniform symmetric precision ticks across [-50, +50]
                for c in stride(from: -rangeCents, through: rangeCents, by: tickStepCents) {
                    let isZero = c == 0
                    let isMajor = majorTicks.contains(abs(c))
                    let tickH = isZero ? zeroH : (isMajor ? majorH : minorH)
                    let x = xAt(Double(c))

                    var p = Path()
                    p.move(to: CGPoint(x: x, y: centerY - tickH / 2))
                    p.addLine(to: CGPoint(x: x, y: centerY + tickH / 2))

                    let tickColor: Color = if isZero {
                        if isTuned || withinTolerance {
                            palette.goodGreen
                        } else if !hasLivePitch {
                            palette.ink.opacity(0.35 + 0.35 * Double(inputLevel))
                        } else {
                            palette.ink.opacity(0.55)
                        }
                    } else if isMajor {
                        palette.ink.opacity(0.42)
                    } else {
                        palette.mutedLabel.opacity(0.30)
                    }

                    ctx.stroke(
                        p,
                        with: .color(tickColor),
                        style: StrokeStyle(lineWidth: isZero ? 1.8 : (isMajor ? 1.25 : 1.0), lineCap: .round)
                    )
                }

                if showTickLabels {
                    let labelY = centerY + zeroH / 2 + 16
                    for c in labelledTicks {
                        let text = c > 0 ? "+\(c)" : "\(c)"
                        let isCenter = c == 0
                        let labelColor: Color = isCenter
                            ? (isTuned || withinTolerance ? palette.goodGreen : palette.ink)
                            : palette.mutedLabel.opacity(0.85)
                        let resolved = ctx.resolve(
                            Text(text)
                                .font(.system(size: 11, weight: isCenter ? .semibold : .regular).monospacedDigit())
                                .foregroundStyle(labelColor)
                        )
                        ctx.draw(resolved, at: CGPoint(x: xAt(Double(c)), y: labelY), anchor: .center)
                    }
                }
            }
        }
    }
}
