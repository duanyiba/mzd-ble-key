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
        assertHomeControlsFitWithoutScrolling(app, context: "Home without a binding")
        verifyUnboundVehicleDoorMenu(app)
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
        assertHomeControlsFitWithoutScrolling(app, context: "Home after saved binding relaunch")
        try assertSavedBindingInSettings(app)
        try verifyAutomaticConnectionPreference(app)
        try verifyWidgetShortcutRoutes(app)
        captureInstalledHomeScreenIcon()
    }

    @MainActor
    private func assertHomeControlsFitWithoutScrolling(_ app: XCUIApplication, context: String) {
        let scrollView = app.scrollViews.firstMatch
        XCTAssertTrue(scrollView.waitForExistence(timeout: 10), "Home must expose its visible scroll area")
        let viewport = app.windows.firstMatch.frame.intersection(scrollView.frame)
        XCTAssertFalse(viewport.isNull || viewport.isEmpty, "Home viewport must be on screen")
        // Disabled controls need a geometry assertion: isHittable alone is not
        // evidence that their whole frame fits. Never scroll to find these rows.
        let screen = XCTAttachment(screenshot: app.screenshot())
        screen.name = context + " without scrolling"
        screen.lifetime = .keepAlways
        add(screen)

        for action in ["unlock", "lock", "startEngine", "stopEngine",
                       "openWindows", "closeWindows", "openTrunk", "refresh"] {
            let control = app.buttons["home-command-" + action].firstMatch
            XCTAssertTrue(control.waitForExistence(timeout: 5), "\(context): missing \(action)")
            XCTAssertTrue(control.frame.width > 0 && control.frame.height > 0,
                          "\(context): \(action) must have a visible frame")
            XCTAssertTrue(viewport.insetBy(dx: -0.5, dy: -0.5).contains(control.frame),
                          "\(context): \(action) must fit entirely on the first screen; viewport=\(viewport), control=\(control.frame)")
            XCTAssertFalse(control.isEnabled, "\(context): no vehicle command is available without Bluetooth authentication")
        }

        let result = app.buttons["home-latest-operation"].firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 5), "\(context): latest operation must be present")
        XCTAssertTrue(result.frame.width > 0 && result.frame.height > 0)
        XCTAssertTrue(viewport.insetBy(dx: -0.5, dy: -0.5).contains(result.frame),
                      "\(context): latest operation must fit entirely on the first screen")
    }

    @MainActor
    private func verifyUnboundVehicleDoorMenu(_ app: XCUIApplication) {
        let result = app.buttons["home-latest-operation"].firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 5))
        let resultBeforeMenu = result.label
        XCTAssertTrue(resultBeforeMenu.contains("尚未发送操作"))

        let entry = app.descendants(matching: .any)["vehicle-door-menu"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 10), "The vehicle artwork must expose its door menu")
        let button = app.buttons["vehicle-door-menu"].firstMatch
        let doorMenu = button.exists ? button : entry
        XCTAssertTrue(doorMenu.isEnabled && doorMenu.isHittable, "An unbound vehicle can open the menu without sending a command")
        doorMenu.tap()

        // SwiftUI may expose a confirmationDialog as a sheet, alert, or another
        // container. Match its visible title and actions rather than its type.
        let title = app.staticTexts["车门操作"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        let message = app.staticTexts["请先连接车辆并完成鉴权"].firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 5))
        XCTAssertTrue(app.windows.firstMatch.frame.contains(message.frame))
        // iOS 26.2 displays the reason in an anchored popover and omits
        // disabled actions. Other versions can render them dimmed. Check every
        // matching control, including the dashboard behind the presentation.
        for label in ["开锁", "上锁"] {
            let matches = app.buttons.matching(NSPredicate(format: "label == %@", label))
            for button in matches.allElementsBoundByIndex {
                XCTAssertFalse(button.isEnabled, "An unauthenticated \(label) action was enabled")
            }
        }
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Unbound vehicle door menu disabled"
        screenshot.lifetime = .keepAlways
        add(screenshot)

        let cancel = app.buttons["取消"].firstMatch
        if cancel.exists && cancel.isHittable {
            cancel.tap()
        } else {
            // A popover has no explicit Cancel. Dismiss it in the unused margin
            // to the left of the illustration, away from all vehicle controls.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.20)).tap()
        }
        let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: title)
        XCTAssertEqual(XCTWaiter.wait(for: [dismissed], timeout: 5), .completed)
        XCTAssertEqual(result.label, resultBeforeMenu, "Opening and cancelling the door menu must not send a vehicle command")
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
            XCTAssertEqual(app.buttons["home-latest-operation"].label, "最近操作：尚未发送操作",
                           "Opening a shortcut must not send a vehicle command")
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
        XCTAssertEqual(app.buttons["home-latest-operation"].label, "最近操作：尚未发送操作")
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
        icon.press(forDuration: 1.5)
        let editHome = button(["Edit Home Screen", "编辑主屏幕"])
        guard editHome.waitForExistence(timeout: 5) else { fail("Home-screen editing menu unavailable"); return }
        editHome.tap()
        let edit = button(["Edit", "编辑"])
        guard edit.waitForExistence(timeout: 5) else { fail("Home-screen Edit button unavailable"); return }
        edit.tap()
        let addWidget = button(["Add Widget", "Add Widgets", "添加小组件"])
        guard addWidget.waitForExistence(timeout: 5) else { fail("Add Widget menu unavailable"); return }
        addWidget.tap()
        let search = springboard.searchFields.firstMatch
        guard search.waitForExistence(timeout: 10) else { fail("Widget gallery search unavailable"); return }
        search.tap()
        search.typeText("蓝牙车钥匙")
        let name = NSPredicate(format: "label CONTAINS %@", "蓝牙车钥匙")
        let candidates = [springboard.buttons.matching(name).firstMatch,
                          springboard.cells.matching(name).firstMatch,
                          springboard.staticTexts.matching(name).firstMatch]
        let available = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            candidates.contains { $0.exists && $0.isHittable }
        }, object: nil)
        guard XCTWaiter.wait(for: [available], timeout: 15) == .completed,
              let result = candidates.first(where: { $0.exists && $0.isHittable }) else {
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
        guard add.waitForExistence(timeout: 5), add.isHittable else {
            fail("Widget preview Add button unavailable"); return
        }
        add.tap()
        let done = button(["Done", "完成"])
        if done.waitForExistence(timeout: 5) { done.tap() }
        recordWidgetUI(springboard, name: "Installed interactive vehicle widget")

        let app = XCUIApplication()
        for (index, action) in ["unlock", "lock", "trunk"].enumerated() {
            // First action exercises a fresh app process; later actions exercise
            // reuse of the same process. Neither may bring its UI to the front.
            if index == 0 { app.terminate() }
            let control = springboard.buttons["background-widget-" + action]
            guard control.waitForExistence(timeout: 10), control.isHittable else {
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
            let title = ["unlock": "开锁", "lock": "上锁", "trunk": "后备箱"][action]!
            let homeOperation = app.buttons["home-latest-operation"]
            XCTAssertTrue(homeOperation.waitForExistence(timeout: 10))
            let homeResult = homeOperation.label
            XCTAssertTrue(homeResult.contains(title) && homeResult.contains("未发送"),
                          "Home must report this action's unsent result instead of an older success")
            app.buttons["设置"].tap()
            let outcome = app.staticTexts["widget-background-last-result"]
            for _ in 0..<5 {
                if outcome.exists && outcome.isHittable { break }
                app.swipeUp()
            }
            XCTAssertTrue(outcome.waitForExistence(timeout: 10))
            XCTAssertTrue(outcome.label.contains(title), "Result must belong to tapped action")
            XCTAssertTrue(homeResult.contains(outcome.label), "Home and the saved result must agree")
            XCTAssertTrue(outcome.label.contains("未发送"), "No remembered vehicle/BLE on simulator must fail without sending")
            XCTAssertFalse(app.alerts["确认操作"].exists)
            app.buttons["完成"].tap()
            XCUIDevice.shared.press(.home)
            XCTAssertTrue(springboard.wait(for: .runningForeground, timeout: 10))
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
