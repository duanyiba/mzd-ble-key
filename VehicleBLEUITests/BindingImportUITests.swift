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
        try verifyWidgetShortcutRoutes(app)
        captureInstalledHomeScreenIcon()
    }

    @MainActor
    private func verifyWidgetShortcutRoutes(_ app: XCUIApplication) throws {
        guard #available(iOS 16.4, *) else {
            throw XCTSkip("URL-based UI checks require iOS 16.4 or later")
        }
        // Exercise real OS URL delivery, not a test-only application launch flag.
        // This simulator cannot authenticate a vehicle; every confirmation must
        // remain disabled and opening a shortcut must never send an operation.
        for action in ["unlock", "lock", "trunk"] {
            app.open(URL(string: "vehicleble://widget/\(action)")!)
            let panel = app.descendants(matching: .any)["widget-shortcut-panel"].firstMatch
            XCTAssertTrue(panel.waitForExistence(timeout: 10), "\(action) URL must reveal its confirmation panel")
            let confirm = app.buttons["widget-confirm-command"]
            XCTAssertTrue(confirm.waitForExistence(timeout: 5))
            XCTAssertFalse(confirm.isEnabled, "A shortcut must require completed vehicle authentication")
            XCTAssertTrue(app.buttons["最近操作：尚未发送操作"].exists, "Opening a shortcut must not send a vehicle command")
            let screenshot = XCTAttachment(screenshot: app.screenshot())
            screenshot.name = "Widget shortcut \(action) awaiting vehicle authentication"
            screenshot.lifetime = .keepAlways
            add(screenshot)
            app.buttons["widget-shortcut-cancel"].tap()
            XCTAssertFalse(panel.exists, "Cancel must remove the pending shortcut")
        }

        app.open(URL(string: "vehicleble://widget/panel")!)
        let panel = app.descendants(matching: .any)["widget-shortcut-panel"].firstMatch
        XCTAssertTrue(panel.waitForExistence(timeout: 10))
        for action in ["unlock", "lock", "trunk"] {
            XCTAssertTrue(app.buttons["widget-shortcut-\(action)"].exists)
        }
        app.buttons["widget-shortcut-cancel"].tap()

        app.open(URL(string: "vehicleble://widget/startEngine")!)
        XCTAssertFalse(panel.waitForExistence(timeout: 2), "Unsupported widget actions must be ignored")
        XCTAssertTrue(app.buttons["最近操作：尚未发送操作"].exists)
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
            XCTFail("SpringBoard unavailable for required background widget check")
            return
        }
        let icon = springboard.icons.matching(identifier: "蓝牙车钥匙").firstMatch
        _ = icon.waitForExistence(timeout: 10)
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
                verifyBackgroundWidget(icon: icon, springboard: springboard)
                return
            }
            if page < 3 { springboard.swipeLeft() }
        }
        let note = XCTAttachment(string: "The app icon was not located on the captured pages; inspect the screenshots before accepting the icon.")
        note.name = "Installed app icon visibility not confirmed"
        note.lifetime = .keepAlways
        add(note)
        XCTFail("Installed app icon must be found before verifying the background widget")
    }

    @MainActor
    private func verifyBackgroundWidget(icon: XCUIElement, springboard: XCUIApplication) {
        // Exercise the real SpringBoard widget and OS intent dispatch. This
        // isolated simulator has only synthetic binding data and no BLE radio.
        func fail(_ message: String) {
            recordWidgetUI(springboard, name: message)
            XCTFail(message)
        }
        func button(_ labels: [String]) -> XCUIElement {
            springboard.buttons.matching(NSPredicate(format: "label IN %@", labels as NSArray)).firstMatch
        }
        // The hosted Intel runners software-emulate the arm64 simulator. A
        // single SpringBoard snapshot there can take seconds and occasionally
        // answers kAXErrorServerNotFound before XCTest retries it, so every
        // OS-owned control below gets a deadline sized for that runner.
        func firstHittable(_ elements: [XCUIElement], timeout: TimeInterval) -> XCUIElement? {
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                elements.contains { $0.exists && $0.isHittable }
            }, object: nil)
            guard XCTWaiter.wait(for: [ready], timeout: timeout) == .completed else { return nil }
            return elements.first { $0.exists && $0.isHittable }
        }
        let editHome = button(["Edit Home Screen", "编辑主屏幕"])
        let edit = button(["Edit", "编辑"])
        let done = button(["Done", "完成"])

        // A long press normally opens the Home Screen context menu with
        // "Edit Home Screen". On the slow Intel simulator SpringBoard can drop
        // straight into jiggle mode instead, whose top bar shows "Edit" and
        // "Done". Both are real editable states; accept either and retry the
        // gesture once if neither appeared.
        func enteredHomeScreenEditing(timeout: TimeInterval) -> Bool {
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                (editHome.exists && editHome.isHittable)
                    || (edit.exists && edit.isHittable && done.exists && done.isHittable)
            }, object: nil)
            return XCTWaiter.wait(for: [ready], timeout: timeout) == .completed
        }
        icon.press(forDuration: 1.5)
        if !enteredHomeScreenEditing(timeout: 45) {
            recordWidgetUI(springboard, name: "Home-screen long press retry")
            icon.press(forDuration: 1.2)
            guard enteredHomeScreenEditing(timeout: 60) else {
                fail("Home-screen editing menu unavailable"); return
            }
        }
        if editHome.exists && editHome.isHittable { editHome.tap() }
        guard firstHittable([edit], timeout: 90) != nil else {
            fail("Home-screen Edit button unavailable"); return
        }
        edit.tap()
        let addWidget = button(["Add Widget", "Add Widgets", "添加小组件"])
        guard firstHittable([addWidget], timeout: 60) != nil else {
            fail("Add Widget menu unavailable"); return
        }
        addWidget.tap()
        let search = springboard.searchFields.firstMatch
        guard firstHittable([search], timeout: 60) != nil else {
            fail("Widget gallery search unavailable"); return
        }
        search.tap()
        search.typeText("蓝牙车钥匙")
        let name = NSPredicate(format: "label CONTAINS %@", "蓝牙车钥匙")
        let candidates = [springboard.buttons.matching(name).firstMatch,
                          springboard.cells.matching(name).firstMatch,
                          springboard.staticTexts.matching(name).firstMatch]
        guard let result = firstHittable(candidates, timeout: 45) else {
            fail("VehicleBLE widget not located in gallery search")
            return
        }
        result.tap()
        for name in ["Widget gallery small preview", "Widget gallery medium preview"] {
            let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            screenshot.name = name
            screenshot.lifetime = .keepAlways
            add(screenshot)
            if name.contains("small") { springboard.swipeLeft() }
        }
        // iOS 26's gallery prefix includes a leading space for the plus symbol.
        let add = button(["Add Widget", " Add Widget", "添加小组件", " 添加小组件"])
        guard firstHittable([add], timeout: 60) != nil else {
            fail("Widget preview Add button unavailable"); return
        }
        add.tap()
        if firstHittable([done], timeout: 30) != nil { done.tap() }
        recordWidgetUI(springboard, name: "Installed interactive vehicle widget")

        let app = XCUIApplication()
        for (index, action) in ["unlock", "lock", "trunk"].enumerated() {
            // First action exercises a fresh app process; later actions exercise
            // reuse of the same process. Neither may bring its UI to the front.
            if index == 0 { app.terminate() }
            let control = springboard.buttons["background-widget-" + action]
            guard firstHittable([control], timeout: 30) != nil else {
                fail("Interactive widget button missing: " + action); return
            }
            control.tap()
            let foreground = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                app.state == .runningForeground
            }, object: nil)
            foreground.isInverted = true
            XCTAssertEqual(XCTWaiter.wait(for: [foreground], timeout: 5), .completed,
                           "Widget intent must not show the containing app UI")
            XCTAssertNotEqual(app.state, .runningForeground)
            XCTAssertEqual(springboard.state, .runningForeground)
            recordWidgetUI(springboard, name: "Background widget tapped " + action)

            // Explicitly open only after checking the background execution. Read
            // the real persisted outcome, with no test-only launch flags/hooks.
            app.activate()
            let settings = app.buttons["设置"]
            XCTAssertTrue(settings.waitForExistence(timeout: 30), "Settings tab must appear after background action")
            settings.tap()
            let outcome = app.staticTexts["widget-background-last-result"]
            for _ in 0..<5 {
                if outcome.exists && outcome.isHittable { break }
                app.swipeUp()
            }
            XCTAssertTrue(outcome.waitForExistence(timeout: 30))
            let title = ["unlock": "开锁", "lock": "上锁", "trunk": "后备箱"][action]!
            XCTAssertTrue(outcome.label.contains(title), "Result must belong to tapped action")
            XCTAssertTrue(outcome.label.contains("未发送"), "No remembered vehicle/BLE on simulator must fail without sending")
            XCTAssertFalse(app.alerts["确认操作"].exists)
            let close = app.buttons["完成"]
            XCTAssertTrue(close.waitForExistence(timeout: 10))
            close.tap()
            XCUIDevice.shared.press(.home)
            XCTAssertTrue(springboard.wait(for: .runningForeground, timeout: 30))
        }
    }

    @MainActor
    private func recordWidgetUI(_ springboard: XCUIApplication, name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
        // Only this disposable simulator's SpringBoard is captured, never the
        // app's secure binding input or a user's phone accessibility tree.
        let tree = XCTAttachment(string: springboard.debugDescription)
        tree.name = name + " accessibility"
        tree.lifetime = .keepAlways
        add(tree)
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
