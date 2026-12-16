---
name: ios-simulator
description: Build, install, launch, screenshot, and drive OmniTuner on the macOS iOS Simulator via xcrun simctl and XCUITest. Use whenever testing iOS UI changes on the simulator, capturing simulator screenshots, or tapping/swiping through screens.
---

# OmniTuner on the macOS iOS Simulator

Run `xcrun simctl` and `xcodebuild` commands targeting simulators with `BypassSandbox: true` (the sandbox blocks `CoreSimulatorService` XPC and `~/Library/Developer/`). Keep screenshots, `DerivedData`, and the temporary UI-test driver in `<artifact-dir>/scratch/`, never inside the repository.

## Project details

- Xcode project: `ios/OmniTuner.xcodeproj` (generated from `ios/project.yml` via `xcodegen`)
- Scheme / target: `OmniTuner`
- Bundle ID: `com.omnituner.ios`
- Top-level tabs: `Tuner`, `Chords`, `Scales`, `Metronome` (plus `Settings` modal sheet)

## 1. Pick the booted simulator

```bash
xcrun simctl list devices booted
```

If multiple simulators are booted, find the one with OmniTuner installed:

```bash
xcrun simctl listapps <UDID> | grep -i com.omnituner.ios
```

If none is booted, boot an available iPhone simulator with `xcrun simctl boot <UDID>`.

## 2. Build, install, and launch (after Swift changes)

Regenerate the project first only if files were added/removed or `ios/project.yml` changed:

```bash
xcodegen generate --spec ios/project.yml
```

Build for the simulator (`-derivedDataPath` in scratch avoids touching user `DerivedData`), install, and relaunch:

```bash
xcodebuild build \
  -project ios/OmniTuner.xcodeproj \
  -scheme OmniTuner \
  -destination id=<UDID> \
  -derivedDataPath <scratch>/ios-dd

xcrun simctl install <UDID> <scratch>/ios-dd/Build/Products/Debug-iphonesimulator/OmniTuner.app
xcrun simctl launch --terminate-running-process <UDID> com.omnituner.ios
```

## 3. Screenshot the current screen

```bash
xcrun simctl io <UDID> screenshot <scratch>/screen.png
```

Always inspect captured PNGs via `read_file`.

## 4. Tap, swipe, inspect hierarchy, and tour screens (XCUITest)

`simctl` cannot inject touches, and `CGEvent`/AppleScript requires host Accessibility permission. Use Apple's `XCUITest` via the bundled template in `driver/` instead:

1. Copy `.agents/skills/ios-simulator/driver` to `<scratch>/SimDriver` so the repo stays clean.
2. Edit `<scratch>/SimDriver/UITests/DriverTests.swift`: set `outDir` to `<scratch>/shots` and add the interactions you need (`XCUIApplication(bundleIdentifier: "com.omnituner.ios")` attaches to the already-installed app via `.activate()`):
   - Switch tabs: `app.tabBars.buttons["Chords"].tap()`
   - Swipe / scroll: `app.swipeLeft()`, `app.swipeRight()`, `app.swipeUp()`, `app.swipeDown()`
   - Rotate: `XCUIDevice.shared.orientation = .landscapeLeft`
   - Inspect live UI tree: print `app.debugDescription`
   - Save screenshot: `try XCUIScreen.main.screenshot().pngRepresentation.write(to: ...)`
3. Generate and run (`BypassSandbox: true`):

```bash
xcodegen generate --spec <scratch>/SimDriver/project.yml
xcodebuild test \
  -project <scratch>/SimDriver/SimDriver.xcodeproj \
  -scheme SimDriverUITests \
  -destination id=<UDID> \
  -derivedDataPath <scratch>/SimDriver/dd
```

4. Read the saved PNGs from `<scratch>/shots/` with `read_file`.

## Gotchas

- `ios-device` is for the legacy Windows/WSL USB iPhone workflow (`xtool`); use this skill on macOS.
- Keep `SimDriver` in `<scratch>/SimDriver` and reuse `-derivedDataPath <scratch>/SimDriver/dd` across runs in the same session for fast incremental builds.
