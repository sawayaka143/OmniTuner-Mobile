import XCTest

final class DriverTests: XCTestCase {
    @MainActor
    func testTourTabs() throws {
        // Update this path to <scratch>/shots before running.
        let outDir = URL(fileURLWithPath: "/tmp/omnituner-shots")
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let app = XCUIApplication(bundleIdentifier: "com.omnituner.ios")
        app.activate()
        sleep(1)

        func save(_ name: String) throws {
            let data = XCUIScreen.main.screenshot().pngRepresentation
            try data.write(to: outDir.appendingPathComponent("\(name).png"))
        }

        try save("01_tuner")

        for (index, label) in ["Chords", "Scales", "Metronome"].enumerated() {
            let tab = app.tabBars.buttons[label]
            if tab.waitForExistence(timeout: 3) {
                tab.tap()
                sleep(1)
                try save("0\(index + 2)_\(label.lowercased())")
            } else {
                XCTFail("Tab not found: \(label). Hierarchy:\n\(app.debugDescription)")
            }
        }

        let tunerTab = app.tabBars.buttons["Tuner"]
        if tunerTab.exists { tunerTab.tap() }
    }
}
