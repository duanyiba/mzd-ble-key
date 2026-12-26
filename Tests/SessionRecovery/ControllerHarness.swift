
// Appended to the production controller in a temporary build copy so these
// extensions can arrange private state without adding test hooks to the app.
@MainActor
private func expect(_ condition: @autoclosure () -> Bool, _ message: String,
                    file: StaticString = #filePath, line: UInt = #line) {
    if !condition() { fatalError("Session recovery regression: \(message)", file: file, line: line) }
}

@MainActor
private func waitFor(_ message: String, _ condition: () -> Bool) async {
    let end = ProcessInfo.processInfo.systemUptime + 5
    while !condition(), ProcessInfo.processInfo.systemUptime < end {
        try? await Task.sleep(nanoseconds: 5_000_000)
    }
    expect(condition(), message)
}

@MainActor
private func flushMainQueue() async {
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
        DispatchQueue.main.async { continuation.resume() }
    }
}

extension BLEController {
    @MainActor
    fileprivate static func syntheticFixture(phase: BLEConnectionPhase) -> (BLEController, CBPeripheral) {
        // Initialize the real production clock's origin before advancing time.
        _ = VehicleElapsedClock.now
        ContinuousClock.advance(by: 1)
        UserDefaults.standard.reset()
        BindingStore.shared.credentials = BindingCredentials()
        BindingStore.shared.availableCredentials = BindingCredentials()
        BindingStore.shared.failNextLoad = false
        BindingStore.shared.loadCount = 0
        UIApplication.shared.applicationState = .background
        let id = UUID()
        for key in ["VehicleBLE.selectedPeripheral", "VehicleBLE.authenticatedPeripheral"] {
            UserDefaults.standard.set(id.uuidString, forKey: key)
        }
        for key in ["VehicleBLE.selectedVehicle", "VehicleBLE.authenticatedVehicle"] {
            UserDefaults.standard.set("42", forKey: key)
        }
        UserDefaults.standard.set(true, forKey: "VehicleBLE.sessionWanted")
        UserDefaults.standard.set(true, forKey: "VehicleBLE.autoConnectOnOpen")
        UserDefaults.standard.set(false, forKey: "VehicleBLE.autoReconnect")
        let controller = BLEController()
        controller.central.state = .poweredOn
        controller.bluetoothPoweredOn = true
        let peripheral = controller.central.retrievePeripherals(withIdentifiers: [id])[0]
        peripheral.state = phase == .ready ? .connected : .connecting
        peripheral.delegate = controller
        controller.activePeripheral = peripheral
        controller.knownPeripherals[id] = peripheral
        controller.matchedPeripheralIDs.insert(id)
        controller.connectionPhase = phase
        controller.isConnected = phase == .ready
        controller.isAuthenticated = phase == .ready
        let recordedAt = VehicleElapsedClock.now
        expect(recordedAt > 0, "fixture must record a valid positive progress timestamp")
        controller.lastSessionProgress = recordedAt
        if phase == .ready {
            controller.businessCharacteristic = CBCharacteristic()
            controller.cryptoContext = TBoxCodec.Context()
            controller.reportedWashRepair = false
            controller.latestVehicleStatus = 0
            controller.vehicleStatusReceivedAt = recordedAt
            controller.refreshControlAvailability()
        }
        ContinuousClock.advance(by: 8 * 60 * 60)
        expect(VehicleElapsedClock.now - recordedAt >= 8 * 60 * 60,
               "the production elapsed clock must observe eight hours of simulated sleep")
        return (controller, peripheral)
    }

    @MainActor
    fileprivate func expireSyntheticRetirements() {
        expect(!retiringPeripherals.isEmpty, "old transport must first be retired")
        for id in retiringPeripherals.keys {
            expect((retirementStartedAt[id] ?? -1) > 0,
                   "release timeout must begin from a valid timestamp, not the invalid-time branch")
        }
        ContinuousClock.advance(by: BLESessionRecoveryPolicy.releaseTimeout + 0.01)
        recoverExpiredRetirements()
        expect(retiringPeripherals.isEmpty, "expired missing cancellation callback must not block forever")
        expect(!isReleasingConnection, "UI must leave the releasing state")
    }

    @MainActor
    fileprivate func powerOnSyntheticManager() {
        central.state = .poweredOn
        centralManagerDidUpdateState(central)
    }

    @MainActor
    fileprivate func syntheticReply(type: UInt8, subtype: UInt8, firstBody: UInt8 = 0,
                                    peripheral: CBPeripheral, characteristic: CBCharacteristic) {
        guard let exchange = pendingExchange else { fatalError("expected a pending production exchange") }
        var body = Array(repeating: UInt8(0), count: 16)
        body[0] = firstBody
        characteristic.value = Data(TBoxCodec.header(type: type, subtype: subtype, sequence: exchange.sequence) + body)
        self.peripheral(peripheral, didWriteValueFor: characteristic, error: nil)
        self.peripheral(peripheral, didUpdateValueFor: characteristic, error: nil)
    }

    @MainActor
    fileprivate func finishSyntheticAuthentication() -> (CBPeripheral, CBCharacteristic) {
        guard let peripheral = activePeripheral else { fatalError("fresh manager did not request a connection") }
        let characteristic = CBCharacteristic()
        let service = CBService("02F0", characteristics: [characteristic])
        peripheral.state = .connected
        peripheral.services = [service]
        centralManager(central, didConnect: peripheral)
        self.peripheral(peripheral, didDiscoverServices: nil)
        self.peripheral(peripheral, didDiscoverCharacteristicsFor: service, error: nil)
        expect(peripheral.commandWrites == 0, "discovery must not submit a control")
        syntheticReply(type: 0x81, subtype: 0x01, peripheral: peripheral, characteristic: characteristic)
        expect(peripheral.commandWrites == 0, "challenge alone must not authorize a control")
        syntheticReply(type: 0x81, subtype: 0x02, peripheral: peripheral, characteristic: characteristic)
        expect(isAuthenticated, "real controller must finish its two-step authentication")
        expect(peripheral.commandWrites == 0, "authentication must still wait for current-session status")
        characteristic.value = Data([0x0a, 0, 0, 0] + Array(repeating: UInt8(0), count: 16))
        self.peripheral(peripheral, didUpdateValueFor: characteristic, error: nil)
        return (peripheral, characteristic)
    }

    @MainActor
    fileprivate func rejectSyntheticOldCallbacks(from oldManager: CBCentralManager, peripheral oldPeripheral: CBPeripheral) {
        let newManager = central!
        let current = activePeripheral
        let phase = connectionPhase
        let oldCancellations = oldManager.cancellationRequests
        oldManager.state = .poweredOff
        centralManagerDidUpdateState(oldManager)
        centralManager(oldManager, willRestoreState: [CBCentralManagerRestoredStatePeripheralsKey: [oldPeripheral]])
        centralManager(oldManager, didConnect: oldPeripheral)
        centralManager(oldManager, didFailToConnect: oldPeripheral, error: nil)
        centralManager(oldManager, didDisconnectPeripheral: oldPeripheral, error: nil)
        centralManager(oldManager, didDiscover: oldPeripheral, advertisementData: [:], rssi: NSNumber(value: -40))
        expect(central === newManager && activePeripheral === current, "old manager callbacks must not replace the current transport")
        expect(bluetoothPoweredOn && connectionPhase == phase, "old manager poweredOff must not clear new-session state")
        expect(oldManager.cancellationRequests == oldCancellations, "old restoration/connect callbacks must be ignored at entry")
    }

    @MainActor
    fileprivate static func testStaleSession(_ phase: BLEConnectionPhase) async {
        let (controller, oldPeripheral) = syntheticFixture(phase: phase)
        let oldManager = controller.central!
        controller.prepareForBackgroundIntent()
        expect(oldPeripheral.commandWrites == 0, "stale session must not receive the requested command")
        expect(!controller.isAuthenticated, "stale authentication must be invalidated")
        let request = Task { @MainActor in
            await controller.performBackgroundAction(action: .unlock, requestID: UUID(), timeout: 25)
        }
        await waitFor("background request must start") { controller.backgroundRequest != nil }
        controller.expireSyntheticRetirements()
        expect(controller.central !== oldManager, "missing cancellation must create a fresh manager")
        controller.powerOnSyntheticManager()
        await waitFor("fresh direct connection must start") { controller.central.connectionRequests == 1 }
        expect(controller.central.connectionRequests == 1, "fresh request must direct-connect once")
        expect(controller.central.scanRequests == 0, "background recovery must not scan")
        controller.rejectSyntheticOldCallbacks(from: oldManager, peripheral: oldPeripheral)
        let (fresh, characteristic) = controller.finishSyntheticAuthentication()
        expect(fresh !== oldPeripheral, "fresh connection must not reuse the old peripheral object")
        expect(fresh.commandWrites == 1, "exactly one control is submitted after fresh auth and status")
        controller.syntheticReply(type: 0x82, subtype: 0, firstBody: 0x81,
                                  peripheral: fresh, characteristic: characteristic)
        let result = await request.value
        expect(result == .acknowledged, "matching ACK and reply must complete the request")
        expect(oldPeripheral.commandWrites == 0 && fresh.commandWrites == 1, "late callbacks must not duplicate a write")
        controller.disconnect()
        print("PASS stale \(phase.rawValue): fresh manager, full auth, one command, old callbacks ignored")
    }

    @MainActor
    fileprivate static func testForegroundFailureDoesNotReplay() async {
        let (controller, original) = syntheticFixture(phase: .ready)
        controller.lastSessionProgress = VehicleElapsedClock.now
        let request = Task { @MainActor in
            await controller.performBackgroundAction(action: .lock, requestID: UUID(), timeout: 25)
        }
        await waitFor("ready-session action must be submitted") { original.commandWrites == 1 }
        expect(original.commandWrites == 1, "valid ready session should submit the explicit action once")
        UIApplication.shared.applicationState = .active
        controller.enteredForeground()
        controller.becameActive()
        guard let token = controller.backgroundRequest?.policy.token else { fatalError("request ended before injected failure") }
        controller.failBackgroundRequest(token: token, message: "Synthetic missing response")
        let result = await request.value
        if case .outcomeUnknown = result {} else { fatalError("submitted action failure must remain an unknown outcome") }
        await flushMainQueue()
        expect(controller.backgroundRequest == nil, "failed command must be discarded")
        let oldManager = controller.central!
        controller.expireSyntheticRetirements()
        expect(controller.central !== oldManager, "foreground recovery must also replace a stuck manager")
        controller.powerOnSyntheticManager()
        await waitFor("foreground recovery must start a connection") { controller.central.connectionRequests == 1 }
        expect(controller.central.connectionRequests == 1, "the current foreground visit must regain a connection attempt")
        let (fresh, _) = controller.finishSyntheticAuthentication()
        expect(fresh.commandWrites == 0 && original.commandWrites == 1, "recovery must authenticate without replaying the failed command")
        expect(controller.isAuthenticated && controller.backgroundRequest == nil, "foreground connection must become usable again")
        controller.disconnect()
        print("PASS foreground failure: reconnects without replaying the submitted action")
    }

    @MainActor
    fileprivate static func testNormalRetirementDoesNotResetFreshSession() async {
        let (controller, original) = syntheticFixture(phase: .connecting)
        let manager = controller.central!
        controller.prepareForBackgroundIntent()
        guard let watchdog = controller.retirementDeadlines[original.identifier] else {
            fatalError("normal cancellation must install a watchdog")
        }
        original.state = .disconnected
        controller.centralManager(manager, didDisconnectPeripheral: original, error: nil)
        expect(controller.retiringPeripherals.isEmpty && !controller.isReleasingConnection,
               "normal cancellation callback must release the old entry immediately")
        controller.connect(to: original.identifier)
        expect(controller.central === manager && manager.connectionRequests == 1,
               "normal callback must reconnect on the existing manager")
        _ = controller.finishSyntheticAuthentication()
        ContinuousClock.advance(by: BLESessionRecoveryPolicy.releaseTimeout + 0.01)
        watchdog.perform()
        await flushMainQueue()
        expect(controller.central === manager && controller.isAuthenticated,
               "a canceled old watchdog must not reset the fresh session")
        expect(original.commandWrites == 0, "transport recovery must not send a control")
        controller.disconnect()
        print("PASS normal retirement: fast reconnect, stale watchdog cannot reset fresh session")
    }

    @MainActor
    fileprivate static func testManualDisconnectRemainsStopped() async {
        let (controller, _) = syntheticFixture(phase: .ready)
        UIApplication.shared.applicationState = .active
        controller.isAppInBackground = false
        controller.foregroundAutoConnectPolicy = ForegroundAutoConnectPolicy()
        controller.disconnect()
        controller.expireSyntheticRetirements()
        controller.powerOnSyntheticManager()
        controller.becameActive()
        await flushMainQueue()
        expect(controller.central.connectionRequests == 0 && controller.activePeripheral == nil,
               "manual disconnect must stay stopped after recovery and an inactive/active cycle")
        expect(!controller.sessionWanted && !controller.foregroundAutoConnectPolicy.isPending,
               "recovery must not resurrect canceled user intent")
        print("PASS manual disconnect: expired cleanup does not reconnect")
    }

    @MainActor
    fileprivate static func testDeferredBindingRead() async {
        UserDefaults.standard.reset()
        let id = UUID()
        UserDefaults.standard.set(id.uuidString, forKey: "VehicleBLE.selectedPeripheral")
        UserDefaults.standard.set("42", forKey: "VehicleBLE.selectedVehicle")
        BindingStore.shared.credentials = nil
        BindingStore.shared.availableCredentials = BindingCredentials()
        BindingStore.shared.failNextLoad = true
        BindingStore.shared.loadCount = 0
        UIApplication.shared.applicationState = .inactive
        let controller = BLEController()
        expect(controller.bindingReadDeferred && !controller.bindingLoaded,
               "temporary launch read failure must be marked retryable")
        controller.central.state = .poweredOn
        controller.centralManagerDidUpdateState(controller.central)
        UIApplication.shared.applicationState = .active
        controller.becameActive()
        await flushMainQueue()
        expect(BindingStore.shared.loadCount == 2 && controller.bindingLoaded && !controller.bindingReadDeferred,
               "foreground must retry exactly one previously unavailable synthetic binding read")
        expect(controller.selectedID == id && controller.central.connectionRequests == 1,
               "successful deferred read must restore the remembered vehicle and connect")
        controller.disconnect()
        print("PASS deferred binding: temporary read failure recovers on foreground activation")
    }

    @MainActor
    fileprivate static func testShortBackgroundVisitPreservesFallback() async {
        let (controller, peripheral) = syntheticFixture(phase: .connecting)
        let manager = controller.central!
        // Start the real foreground automatic path, rather than synthesizing its
        // ownership flags. This must issue precisely one cached direct connect.
        controller.activePeripheral = nil
        peripheral.state = .disconnected
        controller.isAppInBackground = false
        UIApplication.shared.applicationState = .active
        controller.foregroundAutoConnectPolicy = ForegroundAutoConnectPolicy()
        controller.evaluateForegroundAutoConnect()
        expect(manager.connectionRequests == 1 && controller.foregroundAutoConnectionID == peripheral.identifier,
               "initial foreground visit must own one real direct connection attempt")
        let firstToken = controller.foregroundAutoAttemptToken
        expect(firstToken == controller.foregroundAutoConnectPolicy.attemptToken,
               "initial automatic attempt must carry the current visit token")
        UIApplication.shared.applicationState = .background
        controller.enteredBackground()
        UIApplication.shared.applicationState = .inactive
        controller.enteredForeground()
        UIApplication.shared.applicationState = .active
        controller.becameActive()
        expect(controller.activePeripheral === peripheral && peripheral.state == .connecting,
               "short background transition must preserve the unexpired pending connection")
        expect(controller.foregroundAutoAttemptToken == controller.foregroundAutoConnectPolicy.attemptToken
               && controller.foregroundAutoAttemptToken != firstToken,
               "new foreground visit must adopt the inherited automatic connection token")
        expect(manager.connectionRequests == 1, "adoption must not submit a second connect")
        controller.failCurrent(peripheral, message: "Synthetic direct connection failure")
        expect(controller.isReleasingConnection && manager.scanRequests == 0,
               "fallback must wait until normal connection release completes")
        peripheral.state = .disconnected
        controller.centralManager(manager, didDisconnectPeripheral: peripheral, error: nil)
        await waitFor("inherited attempt must gain one fallback scan") { manager.scanRequests == 1 }
        controller.centralManager(manager, didFailToConnect: peripheral, error: nil)
        controller.becameActive()
        await flushMainQueue()
        expect(manager.scanRequests == 1 && manager.connectionRequests == 1,
               "late failure/active callbacks must not add another scan or direct connection")
        expect(peripheral.commandWrites == 0 && controller.backgroundRequest == nil,
               "foreground fallback must never carry a vehicle action")
        controller.stopScan()
        controller.disconnect()
        print("PASS short background visit: inherited automatic connection falls back to exactly one scan")
    }

    @MainActor
    fileprivate static func testRepeatedMissingCancellationIsBounded() async {
        let (controller, original) = syntheticFixture(phase: .connecting)
        let firstManager = controller.central!
        controller.activePeripheral = nil
        controller.knownPeripherals.removeAll()
        controller.connectionPhase = .idle
        controller.setSessionWanted(false)
        controller.isAppInBackground = false
        UIApplication.shared.applicationState = .active
        controller.foregroundAutoConnectPolicy = ForegroundAutoConnectPolicy()
        original.state = .disconnecting
        expect(controller.managerGeneration == 1, "fixture must begin with manager generation one")
        controller.connect(to: original.identifier)
        expect(controller.isReleasingConnection && controller.deferredManualConnection == original.identifier,
               "explicit request must wait for a cancelling retrieved peripheral")
        controller.expireSyntheticRetirements()
        let replacement = controller.central!
        expect(replacement !== firstManager && controller.managerGeneration == 2,
               "first missing cancellation may replace the manager once")
        let second = replacement.retrievePeripherals(withIdentifiers: [original.identifier])[0]
        second.state = .disconnecting
        controller.powerOnSyntheticManager()
        expect(controller.isReleasingConnection && controller.deferredManualConnection == original.identifier,
               "replacement returning another cancelling object must remain bounded by retirement")
        controller.expireSyntheticRetirements()
        expect(controller.central === replacement && controller.managerGeneration == 2,
               "second missing cancellation must stop without creating a third manager")
        expect(!controller.isReleasingConnection && controller.retiringPeripherals.isEmpty
               && controller.deferredManualConnection == nil && !controller.sessionWanted,
               "exhausted recovery must release all blockers and discard pending connection intent")
        controller.powerOnSyntheticManager()
        await flushMainQueue()
        expect(controller.managerGeneration == 2 && controller.central === replacement
               && controller.activePeripheral == nil && !controller.isReleasingConnection,
               "a later poweredOn callback must not restart the exhausted recovery chain")
        expect(firstManager.connectionRequests == 0 && replacement.connectionRequests == 0
               && firstManager.scanRequests == 0 && replacement.scanRequests == 0,
               "disconnecting objects must not cause connect/scan loops")
        expect(original.commandWrites == 0 && second.commandWrites == 0,
               "bounded transport recovery must never submit a vehicle command")
        print("PASS repeated missing cancellation: one manager replacement, then stops without auto-loop")
    }

    @MainActor
    fileprivate static func testOvernightUnsubmittedRequestExpiresUnsent() async {
        let (controller, peripheral) = syntheticFixture(phase: .connecting)
        controller.lastSessionProgress = VehicleElapsedClock.now
        let request = Task { @MainActor in
            await controller.performBackgroundAction(action: .unlock, requestID: UUID(), timeout: 25)
        }
        await waitFor("unsubmitted request must adopt the current connecting session") {
            controller.backgroundRequest?.policy.connectionAttemptStarted == true
        }
        expect(controller.backgroundRequest?.policy.commandSubmitted == false && peripheral.commandWrites == 0,
               "request must still be waiting, with no vehicle command committed")
        let requestDeadline = controller.backgroundRequest!.policy.deadline
        expect(requestDeadline > VehicleElapsedClock.now, "request must initially have a valid future deadline")
        ContinuousClock.advance(by: 8 * 60 * 60)
        expect(VehicleElapsedClock.now > requestDeadline, "simulated sleep must pass the real request deadline")
        // This is the actual intent-entry recovery hook, not a direct injected
        // fail/cancel. It must classify the elapsed request through production code.
        controller.prepareForBackgroundIntent()
        let result = await request.value
        if case .notSent(let reason) = result {
            expect(reason.contains("超时") && !reason.contains("时限无效"),
                   "valid elapsed time must take the timeout branch, not invalid timing")
        } else { fatalError("unsubmitted overnight request must be reported as not sent") }
        expect(controller.backgroundRequest == nil && !controller.backgroundActionInProgress,
               "expired unsubmitted request must release its ownership")
        // Simulate a connect event already queued before the app resumed.
        peripheral.state = .connected
        controller.centralManager(controller.central, didConnect: peripheral)
        controller.prepareForBackgroundIntent()
        expect(peripheral.commandWrites == 0 && controller.pendingExchange == nil,
               "late connection completion must not execute an expired request")
        controller.disconnect()
        print("PASS overnight unsubmitted request: elapsed timeout is not sent, late connection cannot execute it")
    }

    @MainActor
    fileprivate static func testOvernightSubmittedRequestRemainsUnknown() async {
        let (controller, peripheral) = syntheticFixture(phase: .ready)
        controller.lastSessionProgress = VehicleElapsedClock.now
        controller.vehicleStatusReceivedAt = VehicleElapsedClock.now
        let request = Task { @MainActor in
            await controller.performBackgroundAction(action: .lock, requestID: UUID(), timeout: 25)
        }
        await waitFor("submitted request must reach the one actual command write") { peripheral.commandWrites == 1 }
        guard let exchange = controller.pendingExchange, let characteristic = controller.businessCharacteristic,
              let inFlight = controller.backgroundRequest else { fatalError("expected in-flight synthetic command") }
        expect(inFlight.policy.commandSubmitted && inFlight.policy.deadline > VehicleElapsedClock.now,
               "committed request must initially have a valid deadline")
        ContinuousClock.advance(by: 8 * 60 * 60)
        controller.prepareForBackgroundIntent()
        let result = await request.value
        if case .outcomeUnknown(let reason) = result {
            expect(reason.contains("超时") && !reason.contains("时限无效"),
                   "committed request must expire by elapsed time and remain unknown")
        } else { fatalError("submitted overnight request must never be reported as unsent or successful") }
        // A matching old ACK/reply arriving after resume must not convert an
        // expired outcome to success, nor recreate or retransmit the old command.
        characteristic.value = Data(TBoxCodec.header(type: 0x82, subtype: 0, sequence: exchange.sequence)
            + [0x81] + Array(repeating: UInt8(0), count: 15))
        controller.peripheral(peripheral, didWriteValueFor: characteristic, error: nil)
        controller.peripheral(peripheral, didUpdateValueFor: characteristic, error: nil)
        controller.prepareForBackgroundIntent()
        expect(controller.backgroundRequest == nil && controller.pendingExchange == nil && !controller.commandBusy,
               "expired submitted request must stay terminal after late responses")
        expect(peripheral.commandWrites == 1 && controller.commandResult.contains("未确认"),
               "overnight response uncertainty must not trigger a second write or a success claim")
        controller.disconnect()
        print("PASS overnight submitted request: unknown outcome, matching late reply cannot replay or succeed")
    }
}

@main
private struct SessionRecoveryTests {
    @MainActor
    static func main() {
        precondition(Thread.isMainThread)
        var finished = false
        Task { @MainActor in
            await BLEController.testStaleSession(.connecting)
            await BLEController.testStaleSession(.ready)
            await BLEController.testForegroundFailureDoesNotReplay()
            await BLEController.testNormalRetirementDoesNotResetFreshSession()
            await BLEController.testManualDisconnectRemainsStopped()
            await BLEController.testDeferredBindingRead()
            await BLEController.testShortBackgroundVisitPreservesFallback()
            await BLEController.testRepeatedMissingCancellationIsBounded()
            await BLEController.testOvernightUnsubmittedRequestExpiresUnsent()
            await BLEController.testOvernightSubmittedRequestRemainsUnknown()
            print("Session recovery controller integration: 10 scenarios passed (synthetic transport only).")
            finished = true
        }
        // Keep the real Darwin main thread alive so production preconditions,
        // DispatchQueue.main and @MainActor callbacks execute like the app.
        let deadline = Date().addingTimeInterval(60)
        while !finished && Date() < deadline {
            _ = RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        expect(finished, "controller integration suite exceeded its overall deadline")
    }
}
