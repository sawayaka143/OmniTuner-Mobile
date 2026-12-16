---
name: OmniTuner iOS
description: First-party Apple iOS utility design system for OmniTuner (SwiftUI, iOS 26+).
colors:
  system-background-light: "#ffffff"
  system-background-dark: "#000000"
  secondary-background-light: "#f2f2f7"
  secondary-background-dark: "#1c1c1e"
  accent-blue: "#007aff"
  in-tune-green: "#34c759"
  near-pitch-orange: "#ff9500"
  off-pitch-red: "#ff3b30"
typography:
  tuner-note:
    fontFamily: "SF Pro (.system, semibold, monospacedDigit)"
    fontSize: "92pt (scaled 76pt-124pt portrait, 54pt-176pt landscape)"
    fontWeight: 600
  navigation-value:
    fontFamily: "SF Pro (.subheadline, semibold)"
    fontWeight: 600
  telemetry:
    fontFamily: "SF Pro (.footnote, monospacedDigit)"
    fontWeight: 400
rounded:
  string-tile: "12pt"
  card: "16pt"
spacing:
  screen-margin: "16pt"
  string-strip-margin: "20pt"
  control-gap: "8pt"
components:
  string-selector-button:
    rounded: "{rounded.string-tile}"
    height: "46pt"
  grouped-card:
    rounded: "{rounded.card}"
---

# Design System: OmniTuner (iOS)

> Scope: Native iOS / iPadOS SwiftUI app under `ios/` only. Android Material 3 tokens remain separate in the root `DESIGN.md`.

## Overview
**Creative North Star: "Built-In Precision Instrument"**
OmniTuner for iOS adopts Apple's utility-app language (comparable to Compass, Measure, and Voice Memos): full-bleed adaptive `systemBackground`, native `TabView` and `NavigationStack` chrome, SF Pro typography with Dynamic Type and `.monospacedDigit()`, and restrained functional color where acoustic state—not decorative chrome—carries visual weight.

Confirmed anti-references discarded from earlier cross-platform ports: outer card-in-a-box panels (`PedalPanel`) wrapping the Tuner, floating corner Settings circles outside a navigation bar, morphing tinted glass string bubbles, and `#FC48B3` hot-pink default chrome.

**Key Characteristics:**
- Full-bleed `systemBackground` (`#FFFFFF` light / `#000000` OLED dark) on live instrument surfaces.
- Navigation controls placed directly in iOS `.toolbar` (`topBarLeading`, `principal`, `topBarTrailing`).
- Strict color separation: interactive tint uses `systemBlue` (user-customizable in Settings), while in-tune lock always resolves to `systemGreen`.
- Calibrated horizontal caliper meter (`NeedleMeterView`) with quiet resting input-level response.

## Colors
Semantic Apple UIKit colors resolved at `.base` interface level in `OmniTheme.swift` (`OmniPalette`).

### Primary & Semantic Roles
- **Interactive Tint (`palette.accent`)**: Defaults to Apple `systemBlue` (`AccentColorPreset.blue` in `AppSettings.swift`); drives active tab selection, `Auto` mode indicator, non-locked active string selection, and Settings controls. Users can override presets in Settings (`blue`, `cyan`, `green`, `lime`, `yellow`, `orange`, `pink` via `.systemPink`, `black` via `.label`).
- **In-Tune Lock (`palette.goodGreen`)**: `systemGreen` — reserved exclusively for locked in-tune pitch readouts, center tolerance zone illumination, and tuned string confirmation states.
- **Pitch Deviation (`palette.warnAmber`, `palette.offPitchRed`)**: `systemOrange` within `15` cents and `systemRed` beyond, smoothly interpolated along `tuneColorProgress`.
- **Neutral Surfaces (`palette.paper`, `palette.boardGrey`, `palette.groupedPage`, `palette.groupedCard`, `palette.controlFill`)**: `.systemBackground`, `.secondarySystemBackground`, `.systemGroupedBackground`, `.secondarySystemGroupedBackground`, and `.tertiarySystemFill`.
- **Foreground & Rules (`palette.ink`, `palette.mutedLabel`, `palette.hairline`, `palette.subtleSeparator`)**: `.label`, `.secondaryLabel`, `.opaqueSeparator`, and `.separator`.

**The Separated Lock Rule.** Never paint `IN TUNE` lock feedback with the user's cosmetic Settings accent preset; lock confirmation always belongs to `systemGreen`.

## Typography
**System UI & Precision Numerals:** San Francisco (`SF Pro`) across every surface via SwiftUI semantic styles with `.monospacedDigit()` on all dynamic pitch, frequency, and string metrics.

### Hierarchy
- **Live Note Readout**: `.system(size: resolvedSize, weight: .semibold).monospacedDigit()` (`76-124pt` clamped via `@ScaledMetric` in portrait; `54-176pt` in landscape) paired with baseline octave (`weight: .medium`).
- **Direction Status**: `.subheadline.weight(.semibold)` paired with directional SF Symbols (`arrow.up`, `arrow.down`, `checkmark.circle.fill`).
- **Numeric Telemetry**: `.footnote.monospacedDigit()` (`secondaryLabel`) in a fixed `minHeight: 20` slot with `.contentTransition(.identity)` to prevent crossfade ghosting.
- **Navigation Instrument & Tuning Trigger**: `.caption2.weight(.medium)` instrument caption over `.subheadline.weight(.semibold)` tuning label + `chevron.down`.

## Layout
OmniTuner splits its four tabs into two iOS layout roles:

- **Full-bleed live instruments (Tuner, Metronome)**: Sit directly on `systemBackground` (`#FFFFFF` light / `#000000` dark) with zero outer card box (`PedalPanel` removed). Portrait controls live in the native `.toolbar` (`topBarLeading`, `ToolbarTitlePicker` in `.principal`, `slider.horizontal.3` and `gearshape` in `.topBarTrailing`). Landscape hides the navigation bar and uses top-corner `.glass` pills.
- **Inset-grouped multi-card tools (Chords, Scales) and Settings**: Sit on `systemGroupedBackground` (`#F2F2F7` light / `#000000` dark) with `16pt` continuous-corner `PedalCard` containers filled with `secondarySystemGroupedBackground` (`#FFFFFF` light / `#1C1C1E` dark). Inner inputs, chips, and pager controls use `tertiarySystemFill` (`palette.controlFill`). Portrait pickers and actions live in the native `.toolbar` using the same `ToolbarTitlePicker` and `gearshape` grammar.

## Elevation & Depth
- Live instruments (Tuner, Metronome) use flat `systemBackground`, hairline rules, and native Liquid Glass toolbar/action controls.
- Multi-card tools (Chords, Scales) use iOS inset-grouped contrast (`secondarySystemGroupedBackground` on `systemGroupedBackground`) with a `0.5pt` hairline only in Dark Mode, matching `SettingsScreen` and all modal sheets (`NativeOptionSheet`, `NativeFormSheet`, `LibraryTuningSheet`).

## Shapes
- **String Selector Tiles (`StringSelectorButton`)**: `RoundedRectangle(cornerRadius: 12, style: .continuous)` at `46pt` portrait height / `>= 44pt` landscape targets (`44x44pt` minimum touch target everywhere).
- **Inset-Grouped Tool Cards (`PedalCard`)**: `16pt` continuous squircle.
- **System Bars & Landscape Pills**: Native iOS 26 `.glass` pill / circular toolbar styling.

## Components
- **Optical Dial Scale (`NeedleMeterView` / `OpticalScaleCanvas`)**: Evenly spaced `-50c...+50c` precision hairlines with symmetric quarter majors (`0`, `±25`, `±50`), tapered continuation ticks fading smoothly toward the outer edges, a unified center `0` mark that responds quietly to `model.inputLevel` when listening and turns `goodGreen` within tolerance, and a crisp `3.2pt` rounded vertical indicator bar honoring `accessibilityReduceMotion`.
- **String Selector (`StringChipsRow` / `StringChipsColumn`)**: Supports even 1-row fit for `<= 6` strings and horizontal scroll for extended-range instruments; state hierarchy across Untuned (`boardGrey` + hairline), Active Tuning (`palette.accent`), Active In-Tune (`goodGreen` solid + checkmark), and Previously Tuned (`goodGreen` tint/border + checkmark).
- **Fretboard (`FretboardView`) and Scales tone chips**: The board is drawn at rest in a `Canvas`; the sounding note is a SwiftUI `SoundingDot` laid over it (pops from `1.3x` with a spring while an accent ring ripples out, both done within the model's `240ms` tap pulse, then fades out to the resting dot; Reduce Motion just lights it). Tone chips use `PressScaleButtonStyle` (squeeze while held, spring back; dims instead under Reduce Motion), light up instantly when sounding and fade back over `0.25s`; the root chip is outlined in `palette.accent`.
- **Inset-Grouped Sheets (`LibraryTuningSheet`, `SettingsScreen`)**: Standard `List`/`Form` `.insetGrouped` containers with native `.close` button and `presentationDragIndicator(.visible)`.

## Do's and Don'ts
### Do:
- **Do** keep `44x44pt` minimum hit targets on toolbar buttons, pickers, and every string tile.
- **Do** guard animated pitch indicators with `@Environment(\.accessibilityReduceMotion)` and disable SwiftUI text layout animations (`.transaction { $0.animation = nil }`) on rapidly changing note/cents strings.
- **Do** outline shapes with `.strokeBorder`, not `.stroke`: a centred stroke loses its outer half on straight edges inside a `ScrollView` or `clipShape` while the corners keep it, so the border looks thicker on the corners.
- **Do** put the keyboard away the iOS way on screens with text fields: `@FocusState` on the fields, a tap on empty space (`.contentShape` + `.onTapGesture` on the screen) or a scroll (`.scrollDismissesKeyboard(.immediately)`) clears it, and so do actions that consume the text (Generate, Shuffle).
- **Do** verify Light Mode, Dark Mode, Dynamic Type (`extra-extra-extra-large`), and landscape on `xcrun simctl` before considering iOS UI work done.

### Don't:
- **Don't** animate state drawn inside a `Canvas` (it redraws only the final value); lay a SwiftUI view over it for anything that moves, as `FretboardView` does for the sounding note.
- **Don't** wrap the Tuner canvas inside a rounded card box (`PedalPanel`) or place Settings in a detached corner button when a `NavigationStack` bar is visible.
- **Don't** merge `ios/DESIGN.md` with Android's Material 3 `DESIGN.md`; Android tokens remain owned by `DESIGN.md` at repo root.
