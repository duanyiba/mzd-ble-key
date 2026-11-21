import XCTest

final class BindingImportUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testPasteBindingImportsAndPersists() throws {
        let app = XCUIApplication()
        addUIInterruptionMonitor(withDescription: "Bluetooth permission") { alert in
            self.allowBluetoothPermission(alert)
        }
        app.launch()
        let systemAlert = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        if systemAlert.waitForExistence(timeout: 2) {
            _ = allowBluetoothPermission(systemAlert)
        }

        let importButton = app.buttons["导入车辆绑定文件"]
        XCTAssertTrue(importButton.waitForExistence(timeout: 10), "Fresh simulator must start without a binding")
        importButton.tap()
        let pasteOption = app.buttons["binding-import-paste"]
        XCTAssertTrue(pasteOption.waitForExistence(timeout: 10), "Import menu must open")
        pasteOption.tap()

        let input = app.secureTextFields["binding-paste-input"]
        XCTAssertTrue(input.waitForExistence(timeout: 10), "Paste sheet must replace the import menu")
        input.tap()
        // Public synthetic fixture, not vehicle credentials. One line avoids submitting
        // the SecureField early through its Return-key onSubmit callback.
        input.typeText(#"{"format_version":1,"bt_code":"00112233445566778899aabbccddeeff","dev_name":"9007199254740993","car_role":"0"}"#)

        let submit = app.buttons["binding-paste-submit"]
        XCTAssertTrue(submit.waitForExistence(timeout: 5))
        XCTAssertTrue(submit.isEnabled, "Typed content must enable import")
        submit.tap()

        let success = app.alerts["导入成功"]
        let successAppeared = success.waitForExistence(timeout: 10)
        if !successAppeared {
            recordImportFailure(app)
        }
        XCTAssertTrue(successAppeared, "Dismissal callback must parse and save the binding")
        let successScreenshot = XCTAttachment(screenshot: app.screenshot())
        successScreenshot.name = "Paste import success"
        successScreenshot.lifetime = .keepAlways
        add(successScreenshot)
        success.buttons["好"].tap()
        try assertSavedBindingInSettings(app)

        // Verify the real Keychain-backed UI path survives a fresh app process.
        // The script deletes this isolated simulator, including its synthetic binding.
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["连接车辆"].waitForExistence(timeout: 10))
        try assertSavedBindingInSettings(app)
        try verifyAutomaticConnectionPreference(app)
        captureInstalledHomeScreenIcon()
    }

    @MainActor
    private func verifyAutomaticConnectionPreference(_ app: XCUIApplication) throws {
        let initial = try automaticConnectionSwitch(in: app)
        XCTAssertEqual(initial.value as? String, "1", "Open-app automatic connection defaults to enabled")
        setAutomaticConnectionSwitch(initial, to: false)
        app.buttons["完成"].tap()
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["连接车辆"].waitForExistence(timeout: 10))

        let restored = try automaticConnectionSwitch(in: app)
        XCTAssertEqual(restored.value as? String, "0", "Automatic connection preference persists after relaunch")
        setAutomaticConnectionSwitch(restored, to: true)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Automatic connection setting enabled"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        app.buttons["完成"].tap()
    }

    @MainActor
    private func setAutomaticConnectionSwitch(_ toggle: XCUIElement, to enabled: Bool) {
        XCTAssertTrue(toggle.isEnabled)
        // SwiftUI exposes the label and slider as one wide Switch element.
        // The recorded default tap hit the row center, outside the actual slider.
        let inset = min(CGFloat(30), toggle.frame.width / 2)
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5))
            .withOffset(CGVector(dx: -inset, dy: 0)).tap()
        let changed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", enabled ? "1" : "0"), object: toggle)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 5), .completed,
                       "Tapping the switch slider must update the preference")
    }

    @MainActor
    private func automaticConnectionSwitch(in app: XCUIApplication) throws -> XCUIElement {
        let settings = app.buttons["设置"]
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        settings.tap()
        XCTAssertTrue(app.navigationBars["连接与设置"].waitForExistence(timeout: 10))
        let toggle = app.switches["auto-connect-on-open"]
        for _ in 0..<5 {
            if toggle.exists && toggle.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(toggle.exists && toggle.isHittable, "Automatic connection setting must be accessible")
        return toggle
    }

    @MainActor
    private func captureInstalledHomeScreenIcon() {
        // Reuse this isolated iPhone Air run for visual review; do not create a
        // separate icon test or change the binding assertions above.
        XCUIDevice.shared.press(.home)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        guard springboard.wait(for: .runningForeground, timeout: 10) else {
            let note = XCTAttachment(string: "SpringBoard did not become foreground; desktop icon needs manual review.")
            note.name = "Installed app icon capture unavailable"
            note.lifetime = .keepAlways
            add(note)
            return
        }
        let icon = springboard.icons.matching(identifier: "蓝牙车钥匙").firstMatch
        _ = icon.waitForExistence(timeout: 3)
        for page in 1...3 {
            let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            screenshot.name = "Installed app Home screen page \(page)"
            screenshot.lifetime = .keepAlways
            add(screenshot)
            if icon.exists && icon.isHittable {
                let crop = XCTAttachment(screenshot: icon.screenshot())
                crop.name = "Installed VehicleBLE app icon"
                crop.lifetime = .keepAlways
                add(crop)
                return
            }
            if page < 3 { springboard.swipeLeft() }
        }
        let note = XCTAttachment(string: "The app icon was not located on the captured pages; inspect the screenshots before accepting the icon.")
        note.name = "Installed app icon visibility not confirmed"
        note.lifetime = .keepAlways
        add(note)
    }

    @MainActor
    private func recordImportFailure(_ app: XCUIApplication) {
        // Read alert text only: do not dump the UI tree or the secure input value.
        let sources = [("App", app), ("System", XCUIApplication(bundleIdentifier: "com.apple.springboard"))]
        let messages = sources.flatMap { source, application in
            application.alerts.allElementsBoundByIndex.map { alert in
                let text = alert.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " | ")
                return "\(source) alert: \(text.isEmpty ? "(no static text)" : text)"
            }
        }
        let diagnostic = messages.isEmpty ? "Import timeout: no app or system alert is visible." : messages.joined(separator: "\n")
        print(diagnostic)
        let text = XCTAttachment(string: diagnostic)
        text.name = "Paste import failure alert text"
        text.lifetime = .keepAlways
        add(text)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Paste import failure"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    @MainActor
    private func assertSavedBindingInSettings(_ app: XCUIApplication) throws {
        let settings = app.buttons["设置"]
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        settings.tap()
        XCTAssertTrue(app.navigationBars["连接与设置"].waitForExistence(timeout: 10))
        let saved = app.staticTexts["已保存本机绑定"]
        for _ in 0..<4 {
            if saved.exists && saved.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(saved.exists && saved.isHittable, "Settings must visibly confirm the saved binding")
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Saved binding in settings"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        app.buttons["完成"].tap()
    }

    @MainActor
    private func allowBluetoothPermission(_ alert: XCUIElement) -> Bool {
        let message = alert.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " ")
        guard message.localizedCaseInsensitiveContains("Bluetooth") || message.contains("蓝牙") else {
            return false
        }
        for title in ["Allow", "OK", "允许", "好"] {
            let button = alert.buttons[title]
            if button.exists {
                button.tap()
                return true
            }
        }
        return false
    }
}
