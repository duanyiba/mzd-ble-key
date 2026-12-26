import Foundation
import Combine
import CoreBluetooth
import UIKit

/// Authorized TBox6 connection, authentication and explicit lock/unlock actions.
/// Protocol values and credentials are never included in diagnostics.
/// All public calls and Core Bluetooth callbacks run on the main queue.
final class BLEController: NSObject, ObservableObject {
    static let shared = BLEController()

    @Published private(set) var stateText = "等待蓝牙初始化"
    @Published private(set) var connectionPhase: BLEConnectionPhase = .idle
    @Published private(set) var devices: [DiscoveredDevice] = []
    @Published private(set) var services: [DiscoveredService] = []
    @Published private(set) var logs: [String] = []
    @Published private(set) var isScanning = false
    @Published private(set) var isConnected = false
    @Published private(set) var isReleasingConnection = false
    @Published private(set) var selectedID: UUID?
    @Published private(set) var bindingLoaded = false
    @Published private(set) var bluetoothPoweredOn = false
    @Published private(set) var isAuthenticated = false
    @Published private(set) var commandBusy = false
    @Published private(set) var backgroundActionInProgress = false
    @Published private(set) var commandResult = "尚未发送操作"
    @Published private(set) var engineStartAllowed = false
    @Published private(set) var engineStartReason = "等待车辆上锁状态确认"
    @Published private(set) var vehicleControlsAllowed = false
    @Published private(set) var vehicleControlRestriction = "等待车辆状态回包"
    @Published var autoConnectOnOpen: Bool {
        didSet {
            defaults.set(autoConnectOnOpen, forKey: Keys.autoConnectOnOpen)
            guard oldValue != autoConnectOnOpen else { return }
            if autoConnectOnOpen {
                foregroundAutoConnectPolicy.requestCurrentVisit()
                evaluateForegroundAutoConnect()
            } else {
                cancelForegroundAutoConnect()
            }
        }
    }
    @Published var autoReconnect: Bool {
        didSet {
            defaults.set(autoReconnect, forKey: Keys.autoReconnect)
            if !autoReconnect {
                // This preference cancels future retry scheduling. Preserve any
                // connection already in progress (including a manual connection);
                // the explicit Disconnect action cancels the active attempt.
                cancelRetry()
                if connectionPhase == .reconnecting {
                    setState("自动重连已关闭", phase: .disconnected)
                }
            } else if sessionWanted, activePeripheral == nil, !isScanning {
                retriesSuspended = false
                reconnectAttempt = 0
                scheduleReconnect()
            }
        }
    }

    private enum Keys {
        static let selected = "VehicleBLE.selectedPeripheral"
        static let autoReconnect = "VehicleBLE.autoReconnect"
        static let autoConnectOnOpen = "VehicleBLE.autoConnectOnOpen"
        static let sessionWanted = "VehicleBLE.sessionWanted"
        static let selectedVehicle = "VehicleBLE.selectedVehicle"
    }

    private let defaults = UserDefaults.standard
    private let rememberedVehicleStore = RememberedVehicleStore(defaults: .standard)
    private var central: CBCentralManager!
    // Retain peripherals, including ones awaiting cancellation. A new attempt for
    // the same object is not started until its previous cancellation completes.
    private var knownPeripherals: [UUID: CBPeripheral] = [:]
    private var activePeripheral: CBPeripheral?
    private weak var restoredPeripheral: CBPeripheral?
    private var retiringPeripherals: [UUID: CBPeripheral] = [:]
    private var retirementDeadlines: [UUID: DispatchWorkItem] = [:]
    private var retirementStartedAt: [UUID: TimeInterval] = [:]
    private var lastSessionProgress: TimeInterval?
    private var bindingReadDeferred = false
    private var managerGeneration = 0
    private var awaitingRecoveryProgress = false
    private var resetOnNextEntry = false
    private var manualScanAfterReset = false
    private var deferredManualConnection: UUID?
    private var pendingServices = Set<ObjectIdentifier>()
    private var scanDeadline: DispatchWorkItem?
    private var scanToken = UUID()
    private var connectionDeadline: DispatchWorkItem?
    private var stableConnectionWork: DispatchWorkItem?
    private var retryWork: DispatchWorkItem?
    private var attemptToken = UUID()
    private var reconnectAttempt = 0
    private var retriesSuspended = false
    private var sessionWanted = false
    private var isAppInBackground = false
    private var backgroundObserver: NSObjectProtocol?
    private var foregroundObserver: NSObjectProtocol?
    private var activeObserver: NSObjectProtocol?
    private var foregroundAutoConnectPolicy = ForegroundAutoConnectPolicy()
    private enum ScanPurpose: Equatable { case manual, foregroundAutomatic }
    private var scanPurpose: ScanPurpose?
    // Owns an initial foreground attempt until authentication succeeds. Its
    // one fallback is separate from the post-authentication reconnect budget.
    private var foregroundAutoConnectionID: UUID?
    private var foregroundAutoAttemptToken: UUID?
    private let reconnectDelays: [TimeInterval] = [2, 4, 8, 16, 30]
    private let dateFormatter = ISO8601DateFormatter()
    private let serviceUUID = CBUUID(string: "02F0")
    private let characteristicUUID = CBUUID(string: "03F0")
    private var businessCharacteristic: CBCharacteristic?
    private var cryptoContext: TBoxCodec.Context?
    private var nextSequence: UInt16 = 0
    private var protocolDeadline: DispatchWorkItem?
    private var pendingExchange: Exchange?
    private var matchedPeripheralIDs = Set<UUID>()
    private var latestVehicleStatus: UInt32?
    private var vehicleStatusReceivedAt: TimeInterval?
    private var vehicleStatusExpiryWork: DispatchWorkItem?
    private var reportedWashRepair: Bool?

    // One explicit widget request owns the transport until its bounded operation
    // finishes. Nothing in this request is persisted or replayed after relaunch.
    private final class BackgroundRequest {
        var policy: BackgroundVehicleActionPolicy
        let peripheralID: UUID
        var continuation: CheckedContinuation<BackgroundActionResult, Never>?
        var deadlineWork: DispatchWorkItem?
        var backgroundTask: UIBackgroundTaskIdentifier = .invalid

        init(policy: BackgroundVehicleActionPolicy, peripheralID: UUID) {
            self.policy = policy
            self.peripheralID = peripheralID
        }
    }
    private var backgroundRequest: BackgroundRequest?
    private var backgroundAdmission = BackgroundActionAdmissionGate()

    private enum ExchangeKind {
        case challenge, authentication, command(VehicleCommand)

        var diagnosticStage: String {
            switch self {
            case .challenge: return "鉴权挑战"
            case .authentication: return "最终鉴权"
            case .command(let command): return "\(command.title)指令"
            }
        }
    }

    private struct Exchange {
        let token = UUID()
        let kind: ExchangeKind
        let sequence: UInt16
        let backgroundRequestToken: UUID?
        let expiresAt = VehicleElapsedClock.now + 8
        var writeAcknowledged = false
        var response: [UInt8]?
    }

    override init() {
        autoConnectOnOpen = UserDefaults.standard.object(forKey: Keys.autoConnectOnOpen) == nil
            ? true : UserDefaults.standard.bool(forKey: Keys.autoConnectOnOpen)
        autoReconnect = UserDefaults.standard.bool(forKey: Keys.autoReconnect)
        selectedID = UserDefaults.standard.string(forKey: Keys.selected).flatMap { UUID(uuidString: $0) }
        sessionWanted = UserDefaults.standard.bool(forKey: Keys.sessionWanted)
        isAppInBackground = UIApplication.shared.applicationState == .background
        foregroundAutoConnectPolicy = ForegroundAutoConnectPolicy(initiallyInBackground: isAppInBackground)
        super.init()
        do {
            let credentials = try BindingStore.shared.load()
            bindingLoaded = credentials != nil
            if credentials == nil { rememberedVehicleStore.clear() }
            if let credentials = credentials,
               defaults.string(forKey: Keys.selectedVehicle) == String(credentials.deviceNumber),
               let id = selectedID {
                matchedPeripheralIDs.insert(id)
            } else {
                selectedID = nil
                sessionWanted = false
                defaults.removeObject(forKey: Keys.selected)
                defaults.set(false, forKey: Keys.sessionWanted)
            }
        } catch {
            sessionWanted = false
            selectedID = nil
            bindingReadDeferred = true
            stateText = "绑定资料暂不可用，解锁手机后将重新读取"
        }
        backgroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.enteredBackground()
        }
        foregroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.enteredForeground()
        }
        activeObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.becameActive()
        }
        installCentral()
    }

    private func installCentral() {
        managerGeneration += 1
        central = CBCentralManager(delegate: self, queue: .main, options: [
            CBCentralManagerOptionRestoreIdentifierKey: "VehicleBLE.central.v1",
            CBCentralManagerOptionShowPowerAlertKey: true
        ])
    }

    deinit {
        if let observer = backgroundObserver { NotificationCenter.default.removeObserver(observer) }
        if let observer = foregroundObserver { NotificationCenter.default.removeObserver(observer) }
        if let observer = activeObserver { NotificationCenter.default.removeObserver(observer) }
        scanDeadline?.cancel()
        connectionDeadline?.cancel()
        stableConnectionWork?.cancel()
        retryWork?.cancel()
        protocolDeadline?.cancel()
        vehicleStatusExpiryWork?.cancel()
        retirementDeadlines.values.forEach { $0.cancel() }
    }

    func startScan() {
        precondition(Thread.isMainThread)
        checkpointBackgroundRequest()
        recoverExpiredRetirements()
        guard backgroundRequest == nil else {
            record("小组件操作处理中，请等待结束或主动断开")
            return
        }
        foregroundAutoConnectPolicy.cancelCurrentVisit()
        if resetOnNextEntry {
            restartAfterExhaustedRecovery()
            manualScanAfterReset = true
            return
        }
        beginScan(purpose: .manual)
    }

    private func beginScan(purpose: ScanPurpose) {
        guard backgroundRequest == nil else { return }
        guard bindingLoaded else {
            record("请先导入车辆绑定文件")
            return
        }
        guard central.state == .poweredOn else {
            record("无法扫描：\(stateText)")
            return
        }
        guard UIApplication.shared.applicationState == .active else {
            record("请在前台打开 App 后扫描")
            return
        }
        guard activePeripheral == nil, retiringPeripherals.isEmpty else {
            record("请先断开当前设备并等待连接释放，再扫描其他设备")
            return
        }
        stopScanInternally()
        cancelRetry()
        deferredManualConnection = nil
        foregroundAutoConnectionID = nil
        foregroundAutoAttemptToken = nil
        setSessionWanted(false)
        devices.removeAll()
        // Keep only an explicitly selected device across scan sessions.
        knownPeripherals = knownPeripherals.filter { $0.key == selectedID }
        isScanning = true
        scanPurpose = purpose
        setState(purpose == .foregroundAutomatic ? "打开 App，正在自动查找绑定车辆（12 秒）" : "正在查找已绑定车辆（12 秒）",
                 phase: .scanning)
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        let token = scanToken
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, self.scanToken == token else { return }
            self.stopScanInternally()
        }
        scanDeadline = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 12, execute: work)
    }

    func stopScan() {
        precondition(Thread.isMainThread)
        // Only a public user action suppresses the rest of this foreground visit.
        foregroundAutoConnectPolicy.cancelCurrentVisit()
        stopScanInternally()
    }

    private func stopScanInternally() {
        manualScanAfterReset = false
        scanDeadline?.cancel()
        scanDeadline = nil
        scanToken = UUID()
        scanPurpose = nil
        if central?.isScanning == true { central.stopScan() }
        if isScanning {
            isScanning = false
            if connectionPhase == .scanning {
                setState("扫描结束，发现 \(devices.count) 个设备", phase: .idle)
            }
        }
    }

    func connect(to id: UUID) {
        precondition(Thread.isMainThread)
        guard backgroundRequest == nil else {
            record("小组件操作处理中，请等待结束或主动断开")
            return
        }
        foregroundAutoConnectPolicy.cancelCurrentVisit()
        renewStaleSessionIfNeeded()
        if central.state != .poweredOn, bindingLoaded, selectedID == id,
           matchedPeripheralIDs.contains(id), central.state == .unknown {
            setSessionWanted(true)
            deferredManualConnection = id
            return
        }
        connectMatchedDevice(to: id, automatically: false)
    }

    private func connectMatchedDevice(to id: UUID, automatically: Bool) {
        guard backgroundRequest == nil else { return }
        guard bindingLoaded, matchedPeripheralIDs.contains(id),
              let credentials = BindingStore.shared.credentials else {
            record("请选择与绑定资料匹配的车辆")
            return
        }
        guard central.state == .poweredOn else {
            record("蓝牙未就绪，无法连接")
            return
        }
        if let current = activePeripheral, current.identifier == id,
           [.connecting, .discovering, .subscribing, .authenticating, .ready].contains(connectionPhase) {
            return
        }
        stopScanInternally()
        cancelRetry()
        if !automatically {
            reconnectAttempt = 0
            retriesSuspended = false
        }
        deferredManualConnection = nil
        foregroundAutoConnectionID = automatically ? id : nil
        foregroundAutoAttemptToken = automatically ? foregroundAutoConnectPolicy.attemptToken : nil
        selectedID = id
        defaults.set(id.uuidString, forKey: Keys.selected)
        defaults.set(String(credentials.deviceNumber), forKey: Keys.selectedVehicle)
        setSessionWanted(true)
        if let previous = activePeripheral { releaseActive(previous, cancel: true) }
        if !retiringPeripherals.isEmpty {
            deferredManualConnection = id
            setState("等待上一次连接释放", phase: .connecting)
            return
        }
        beginConnection(to: id)
    }

    func disconnect() {
        precondition(Thread.isMainThread)
        if let request = backgroundRequest { cancelBackgroundRequest(token: request.policy.token) }
        foregroundAutoConnectPolicy.cancelCurrentVisit()
        foregroundAutoConnectionID = nil
        foregroundAutoAttemptToken = nil
        restoredPeripheral = nil
        stopScanInternally()
        cancelRetry()
        deferredManualConnection = nil
        setSessionWanted(false)
        retriesSuspended = false
        reconnectAttempt = 0
        if let peripheral = activePeripheral { releaseActive(peripheral, cancel: true) }
        isConnected = false
        services.removeAll()
        setState("已主动断开，不会自动重连", phase: .disconnected)
    }

    func importBinding(data: Data) throws {
        precondition(Thread.isMainThread)
        _ = try BindingStore.shared.save(data: data)
        disconnect()
        forgetSelectedVehicle()
        bindingReadDeferred = false
        bindingLoaded = true
        commandResult = "绑定资料已导入，请扫描车辆"
        setState("已导入车辆绑定资料", phase: .idle)
    }

    func clearBinding() throws {
        precondition(Thread.isMainThread)
        try BindingStore.shared.clear()
        disconnect()
        forgetSelectedVehicle()
        bindingReadDeferred = false
        bindingLoaded = false
        commandResult = "尚未发送操作"
        setState("已移除本机绑定资料", phase: .idle)
    }

    private func forgetSelectedVehicle() {
        restoredPeripheral = nil
        rememberedVehicleStore.clear()
        selectedID = nil
        defaults.removeObject(forKey: Keys.selected)
        defaults.removeObject(forKey: Keys.selectedVehicle)
        matchedPeripheralIDs.removeAll()
        knownPeripherals.removeAll()
        devices.removeAll()
    }

    /// Check the transport before the independent UI feedback token can reject
    /// a new invocation. A request still within its budget keeps sole ownership.
    func prepareForBackgroundIntent() {
        precondition(Thread.isMainThread)
        checkpointBackgroundRequest()
        guard backgroundRequest == nil else { return }
        restartAfterExhaustedRecovery()
        recoverExpiredRetirements()
        renewStaleSessionIfNeeded()
    }

    /// Invoked in the main app by an explicit widget action. It never queues an
    /// action for a later launch and never scans or retries a vehicle command.
    @MainActor
    func performBackgroundAction(action: VehicleWidgetAction, requestID: UUID,
                                 timeout: TimeInterval = 25) async -> BackgroundActionResult {
        if Task.isCancelled { return .cancelled }
        prepareForBackgroundIntent()
        guard backgroundRequest == nil, !commandBusy else { return .busy }
        func reject(_ result: BackgroundActionResult) -> BackgroundActionResult {
            commandResult = "\(action.title)：\(result.message)"
            record("后台请求未执行，\(commandResult)")
            return result
        }
        guard backgroundAdmission.canAdmit(now: VehicleElapsedClock.now) else { return reject(.busy) }

        let credentials: BindingCredentials
        do {
            if let loaded = BindingStore.shared.credentials {
                credentials = loaded
            } else if let loaded = try BindingStore.shared.load() {
                credentials = loaded
                bindingLoaded = true
            } else {
                return reject(.notSent("请先打开 App 导入车辆绑定资料"))
            }
        } catch {
            bindingReadDeferred = true
            return reject(.notSent("绑定资料暂不可用，请解锁 iPhone 后打开 App 检查"))
        }
        bindingLoaded = true
        bindingReadDeferred = false

        let peripheralID: UUID
        if let peripheral = activePeripheral {
            guard isCurrent(peripheral), matchedPeripheralIDs.contains(peripheral.identifier),
                  defaults.string(forKey: Keys.selectedVehicle) == String(credentials.deviceNumber) else {
                return reject(.notSent("当前连接与绑定车辆不匹配，请打开 App 检查"))
            }
            peripheralID = peripheral.identifier
        } else if let remembered = rememberedVehicleStore.candidate(for: credentials.deviceNumber) {
            peripheralID = remembered
        } else {
            return reject(.notSent("尚未记住车辆，请先在 App 中完成一次连接"))
        }

        let policy = BackgroundVehicleActionPolicy(requestID: requestID, action: action,
            bindingID: credentials.deviceNumber, now: VehicleElapsedClock.now, timeout: timeout)
        let request = BackgroundRequest(policy: policy, peripheralID: peripheralID)
        let token = policy.token
        return await withTaskCancellationHandler(operation: {
            await withCheckedContinuation { (continuation: CheckedContinuation<BackgroundActionResult, Never>) in
                // Recheck after entering the continuation: no concurrent caller
                // can replace an already admitted request, even with the same ID.
                guard self.backgroundRequest == nil, !self.commandBusy,
                      self.backgroundAdmission.canAdmit(now: VehicleElapsedClock.now) else {
                    continuation.resume(returning: .busy)
                    return
                }
                request.continuation = continuation
                self.backgroundRequest = request
                self.backgroundActionInProgress = true
                self.foregroundAutoConnectPolicy.cancelCurrentVisit()
                self.foregroundAutoConnectionID = nil
                self.foregroundAutoAttemptToken = nil
                self.deferredManualConnection = nil
                self.cancelRetry()
                self.stopScanInternally()
                if Task.isCancelled {
                    self.cancelBackgroundRequest(token: token)
                    return
                }
                let backgroundTask = UIApplication.shared.beginBackgroundTask(
                    withName: "VehicleBLE.widget-action"
                ) { [weak self] in
                    if Thread.isMainThread {
                        self?.failBackgroundRequest(token: token, message: "系统已结束本次后台运行时间")
                    } else {
                        DispatchQueue.main.async {
                            self?.failBackgroundRequest(token: token, message: "系统已结束本次后台运行时间")
                        }
                    }
                }
                guard self.backgroundRequest === request else {
                    if backgroundTask != .invalid { UIApplication.shared.endBackgroundTask(backgroundTask) }
                    return
                }
                request.backgroundTask = backgroundTask
                let deadline = DispatchWorkItem { [weak self] in
                    self?.failBackgroundRequest(token: token, message: "本次后台操作等待超时")
                }
                request.deadlineWork = deadline
                DispatchQueue.main.asyncAfter(
                    deadline: .now() + max(0, policy.deadline - VehicleElapsedClock.now),
                    execute: deadline)
                self.record("收到一次小组件\(action.title)请求；限时处理，不自动重发")
                self.advanceBackgroundRequest()
            }
        }, onCancel: { [weak self] in
            Task { @MainActor in self?.cancelBackgroundRequest(token: token) }
        })
    }

    @MainActor
    func cancelBackgroundAction(requestID: UUID) {
        guard let request = backgroundRequest, request.policy.requestID == requestID else { return }
        cancelBackgroundRequest(token: request.policy.token)
    }

    private func cancelBackgroundRequest(token: UUID) {
        precondition(Thread.isMainThread)
        guard let request = backgroundRequest,
              let result = request.policy.cancel(token: token) else { return }
        completeBackgroundRequest(request, result: result, terminateConnection: true,
                                  recoverConnection: false)
    }

    private func failBackgroundRequest(token: UUID, message: String, recoverConnection: Bool = true) {
        precondition(Thread.isMainThread)
        guard let request = backgroundRequest,
              let result = request.policy.finishFailure(token: token, message: message) else { return }
        completeBackgroundRequest(request, result: result, terminateConnection: true,
                                  recoverConnection: recoverConnection)
    }

    /// Every asynchronous entry point checks the absolute, monotonic deadline;
    /// Dispatch timers alone cannot enforce a deadline while iOS suspends an app.
    private func checkpointBackgroundRequest() {
        guard let request = backgroundRequest,
              let result = request.policy.checkpoint(token: request.policy.token,
                  currentBindingID: BindingStore.shared.credentials?.deviceNumber,
                  now: VehicleElapsedClock.now) else { return }
        completeBackgroundRequest(request, result: result, terminateConnection: true)
    }

    private func completeBackgroundRequest(_ request: BackgroundRequest,
                                           result: BackgroundActionResult,
                                           terminateConnection: Bool,
                                           recoverConnection: Bool = true) {
        guard backgroundRequest === request else { return }
        // Clear ownership before canceling Core Bluetooth. Late callbacks can no
        // longer advance this request or resume its continuation a second time.
        backgroundRequest = nil
        backgroundActionInProgress = false
        request.deadlineWork?.cancel()
        request.deadlineWork = nil
        foregroundAutoConnectPolicy.cancelCurrentVisit()
        foregroundAutoConnectionID = nil
        foregroundAutoAttemptToken = nil
        cancelRetry()
        deferredManualConnection = nil
        if terminateConnection {
            setSessionWanted(false)
            if let peripheral = activePeripheral {
                releaseActive(peripheral, cancel: central.state == .poweredOn)
            }
            setState(result.message, phase: .disconnected)
        }
        commandResult = "\(request.policy.action.title)：\(result.message)"
        record("后台请求结束，\(commandResult)")
        if request.backgroundTask != .invalid {
            UIApplication.shared.endBackgroundTask(request.backgroundTask)
            request.backgroundTask = .invalid
        }
        let continuation = request.continuation
        request.continuation = nil
        continuation?.resume(returning: result)
        // A failed widget attempt may have crossed willEnterForeground. Give
        // that visit a connection opportunity, never the failed action itself.
        let shouldRecover = terminateConnection && recoverConnection && autoConnectOnOpen
            && !isAppInBackground && bindingLoaded
            && BindingStore.shared.credentials?.deviceNumber == request.policy.bindingID
        foregroundAutoConnectPolicy.backgroundRequestEnded(recoverConnection: shouldRecover)
        if shouldRecover {
            let visit = foregroundAutoConnectPolicy.attemptToken
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.foregroundAutoConnectPolicy.attemptToken == visit,
                      self.backgroundRequest == nil else { return }
                self.evaluateForegroundAutoConnect()
            }
        }
    }

    private func advanceBackgroundRequest() {
        checkpointBackgroundRequest()
        guard let request = backgroundRequest, !request.policy.commandSubmitted else { return }
        switch central.state {
        case .unknown, .resetting: return
        case .poweredOff:
            failBackgroundRequest(token: request.policy.token, message: "系统蓝牙已关闭")
            return
        case .unauthorized:
            failBackgroundRequest(token: request.policy.token, message: "蓝牙权限未授权，请打开 App 检查")
            return
        case .unsupported:
            failBackgroundRequest(token: request.policy.token, message: "此设备不支持蓝牙低功耗连接")
            return
        case .poweredOn: break
        @unknown default:
            failBackgroundRequest(token: request.policy.token, message: "系统蓝牙状态不可用")
            return
        }
        if let peripheral = activePeripheral {
            guard isCurrent(peripheral), peripheral.identifier == request.peripheralID else {
                failBackgroundRequest(token: request.policy.token, message: "车辆连接已改变")
                return
            }
            if !request.policy.connectionAttemptStarted {
                guard markBackgroundConnectionAttempt(request) else { return }
            }
            guard peripheral.state == .connecting || peripheral.state == .connected else {
                failBackgroundRequest(token: request.policy.token, message: "车辆连接已断开")
                return
            }
            guard peripheral.state == .connected, isAuthenticated, connectionPhase == .ready else {
                // Adopt an existing connection/authentication without starting a
                // second handshake. Delegate callbacks advance the same request.
                return
            }
            guard pendingExchange == nil, !commandBusy else {
                failBackgroundRequest(token: request.policy.token, message: "车辆正在处理其他操作")
                return
            }
            guard reportedWashRepair != nil else {
                stateText = "小组件操作等待当前会话的车辆状态回包"
                return
            }
            refreshControlAvailability()
            guard vehicleControlsAllowed else {
                failBackgroundRequest(token: request.policy.token, message: vehicleControlRestriction)
                return
            }
            sendBackgroundCommand(request, peripheral: peripheral)
            return
        }
        guard retiringPeripherals.isEmpty else {
            stateText = "小组件操作等待上一次连接释放"
            return
        }
        guard !request.policy.connectionAttemptStarted else {
            failBackgroundRequest(token: request.policy.token, message: "本次车辆连接已结束，不自动重试")
            return
        }
        guard let peripheral = central.retrievePeripherals(withIdentifiers: [request.peripheralID]).first else {
            failBackgroundRequest(token: request.policy.token, message: "系统无法恢复已记住的车辆，请在 App 中重新查找")
            return
        }
        knownPeripherals[peripheral.identifier] = peripheral
        matchedPeripheralIDs.insert(peripheral.identifier)
        selectedID = peripheral.identifier
        defaults.set(peripheral.identifier.uuidString, forKey: Keys.selected)
        defaults.set(String(request.policy.bindingID), forKey: Keys.selectedVehicle)
        setSessionWanted(true)
        if peripheral.state == .disconnecting {
            // Do not submit a connect until an older cancellation has completed.
            activePeripheral = peripheral
            peripheral.delegate = self
            releaseActive(peripheral, cancel: true)
            stateText = "小组件操作等待上一次连接释放"
            return
        }
        guard markBackgroundConnectionAttempt(request) else { return }
        record("小组件请求直连已记住的车辆；本次不扫描、不重试连接")
        beginConnection(to: peripheral.identifier)
    }

    private func markBackgroundConnectionAttempt(_ request: BackgroundRequest) -> Bool {
        let allowed = request.policy.markConnectionAttemptStarted(token: request.policy.token,
            currentBindingID: BindingStore.shared.credentials?.deviceNumber,
            now: VehicleElapsedClock.now)
        if !allowed, let result = request.policy.result {
            completeBackgroundRequest(request, result: result, terminateConnection: true)
        }
        return allowed
    }

    private func sendBackgroundCommand(_ request: BackgroundRequest, peripheral: CBPeripheral) {
        let command: VehicleCommand
        switch request.policy.action {
        case .unlock: command = .unlock
        case .lock: command = .lock
        case .trunk: command = .openTrunk
        }
        guard backgroundRequest === request, isCurrent(peripheral),
              peripheral.state == .connected, isAuthenticated, connectionPhase == .ready,
              vehicleControlsAllowed, !commandBusy, pendingExchange == nil,
              var context = cryptoContext else {
            failBackgroundRequest(token: request.policy.token, message: "车辆业务通道尚未就绪")
            return
        }
        do {
            let body = try TBoxCodec.pack(TBoxCodec.commandPayload(command), context: &context)
            cryptoContext = context
            commandBusy = true
            commandResult = "正在发送\(command.title)指令"
            invalidateVehicleStatus()
            sendExchange(.command(command), type: 0x02, subtype: 0x00, body: body,
                         peripheral: peripheral, backgroundRequestToken: request.policy.token)
        } catch {
            failBackgroundRequest(token: request.policy.token, message: "指令编码失败，未发送")
        }
    }

    func sendLock(locked: Bool) {
        sendCommand(locked ? .lock : .unlock)
    }

    func sendCommand(_ command: VehicleCommand, engineDuration: UInt8? = nil) {
        precondition(Thread.isMainThread)
        guard backgroundRequest == nil, UIApplication.shared.applicationState == .active,
              isAuthenticated, connectionPhase == .ready, !commandBusy,
              pendingExchange == nil, let peripheral = activePeripheral,
              peripheral.state == .connected, var context = cryptoContext else {
            record("操作未发送：请等待车辆鉴权完成且无其他指令正在处理")
            return
        }
        guard vehicleControlsAllowed else {
            commandResult = vehicleControlRestriction
            record("操作未发送：\(vehicleControlRestriction)")
            return
        }
        if command == .startEngine {
            refreshEngineStartGate()
            guard engineStartAllowed else {
                commandResult = engineStartReason
                record("启动未发送：未通过车辆状态检查")
                return
            }
        }
        do {
            let payload = try TBoxCodec.commandPayload(command, engineDuration: engineDuration)
            let body = try TBoxCodec.pack(payload, context: &context)
            cryptoContext = context
            commandBusy = true
            commandResult = "正在发送\(command.title)指令"
            // A control can change the vehicle state; do not carry its previous
            // start eligibility across a user action or derive it from an ACK.
            invalidateVehicleStatus()
            sendExchange(.command(command), type: 0x02, subtype: 0x00,
                         body: body, peripheral: peripheral)
        } catch {
            commandResult = "指令编码失败，未发送"
            commandBusy = false
            record(commandResult)
        }
    }

    func refreshVehicleStatus() {
        precondition(Thread.isMainThread)
        guard backgroundRequest == nil, !commandBusy, let id = selectedID, bindingLoaded else { return }
        disconnect()
        connect(to: id)
        record("重新连接并鉴权以获取车辆状态；未发送控车指令")
    }

    func exportDiagnostics() -> String {
        precondition(Thread.isMainThread)
        let lines = services.flatMap { service in
            ["Service: \(service.uuid)"] + service.characteristics.map {
                "  Characteristic: \($0.uuid); \($0.properties)"
            }
        }
        return ([
            "VehicleBLE 蓝牙控车诊断",
            "生成时间: \(dateFormatter.string(from: Date()))",
            "模式: TBox6 鉴权及用户手动车辆操作；不自动重发操作",
            "状态: \(stateText)",
            "车辆鉴权: \(isAuthenticated ? "已完成" : "未完成")",
            "最近操作: \(commandResult)",
            "自动重连: \(autoReconnect)",
            "打开 App 自动连接: \(autoConnectOnOpen)",
            "连接阶段: \(connectionPhase.rawValue)，蓝牙管理器代次: \(managerGeneration)",
            "等待释放: \(retiringPeripherals.count)，后台请求: \(backgroundRequest != nil)，正在处理指令: \(commandBusy)",
            "最近连接进展距今: \(lastSessionProgress.map { String(Int(max(0, VehicleElapsedClock.now - $0))) + " 秒" } ?? "无")",
            "本报告不包含设备标识、账号资料、鉴权密钥或原始控车报文。",
            "", "服务与特征:"
        ] + lines + ["", "事件:"] + logs).joined(separator: "\n")
    }

    private func setSessionWanted(_ wanted: Bool) {
        sessionWanted = wanted
        defaults.set(wanted, forKey: Keys.sessionWanted)
    }

    private func evaluateForegroundAutoConnect() {
        guard central != nil, backgroundRequest == nil else { return }
        if let peripheral = activePeripheral {
            let inheritedAutomatic = foregroundAutoConnectionID == peripheral.identifier
                && foregroundAutoAttemptToken != foregroundAutoConnectPolicy.attemptToken
            let isRestored = (restoredPeripheral === peripheral || inheritedAutomatic) && isCurrent(peripheral)
                && [.connecting, .connected].contains(peripheral.state)
                && [.connecting, .discovering, .subscribing, .authenticating].contains(connectionPhase)
            if foregroundAutoConnectPolicy.adoptRestoredConnection(
                enabled: autoConnectOnOpen,
                hasBinding: bindingLoaded && BindingStore.shared.credentials != nil,
                isActive: UIApplication.shared.applicationState == .active,
                isAuthenticated: isAuthenticated,
                isCurrentRestoredPeripheral: isRestored
            ) {
                foregroundAutoConnectionID = peripheral.identifier
                foregroundAutoAttemptToken = foregroundAutoConnectPolicy.attemptToken
                record("前台接管未完成的自动连接，失败后限时查找，不重复连接或鉴权")
            }
        }
        // A matching advertisement can arrive while a permission prompt or
        // Control Center makes the app inactive. Keep the scan bounded, and only
        // use its already-validated result if the same scan is still running.
        if scanPurpose == .foregroundAutomatic, let id = devices.first?.id {
            connectAutomaticallyIfEligible(to: id)
        }
        let rememberedID = BindingStore.shared.credentials.flatMap {
            rememberedVehicleStore.candidate(for: $0.deviceNumber)
        }
        let decision = foregroundAutoConnectPolicy.evaluate(
            enabled: autoConnectOnOpen,
            hasBinding: bindingLoaded && BindingStore.shared.credentials != nil,
            isActive: UIApplication.shared.applicationState == .active,
            bluetoothReady: central.state == .poweredOn,
            hasConnectionOrScan: activePeripheral != nil || isScanning || retryWork != nil || deferredManualConnection != nil,
            isRetiring: !retiringPeripherals.isEmpty,
            hasRememberedPeripheral: rememberedID != nil
        )
        switch decision {
        case .none: break
        case .connectRemembered:
            guard let id = rememberedID else { return }
            connectRememberedVehicle(to: id)
        case .startScan:
            beginScan(purpose: .foregroundAutomatic)
        }
    }

    private func connectRememberedVehicle(to id: UUID) {
        let token = foregroundAutoConnectPolicy.attemptToken
        // Retrieve afresh, rather than reusing a CBPeripheral retained before a
        // Bluetooth reset. The store already checked the current binding's ID.
        guard let peripheral = central.retrievePeripherals(withIdentifiers: [id]).first else {
            record("系统暂未保存上次车辆连接，改为限时查找")
            if foregroundAutoConnectPolicy.rememberedConnectionFailed(for: token) {
                evaluateForegroundAutoConnect()
            }
            return
        }
        knownPeripherals[id] = peripheral
        matchedPeripheralIDs.insert(id)
        record("正在直连已记住的车辆，连接后重新鉴权")
        connectMatchedDevice(to: id, automatically: true)
    }

    private func connectAutomaticallyIfEligible(to id: UUID) {
        guard autoConnectOnOpen, scanPurpose == .foregroundAutomatic, isScanning,
              !isAppInBackground, UIApplication.shared.applicationState == .active,
              central.state == .poweredOn, activePeripheral == nil,
              retiringPeripherals.isEmpty else { return }
        // The scan/fallback selection path requires a fresh manufacturer match.
        // Discovery/authentication follow; vehicle actions never do.
        connectMatchedDevice(to: id, automatically: true)
    }

    private func cancelForegroundAutoConnect() {
        foregroundAutoConnectPolicy.cancelCurrentVisit()
        if scanPurpose == .foregroundAutomatic { stopScanInternally() }
        guard let id = foregroundAutoConnectionID, !isAuthenticated else { return }
        foregroundAutoConnectionID = nil
        foregroundAutoAttemptToken = nil
        guard activePeripheral == nil || activePeripheral?.identifier == id else { return }
        cancelRetry()
        deferredManualConnection = nil
        setSessionWanted(false)
        if let peripheral = activePeripheral { releaseActive(peripheral, cancel: true) }
        setState("已停止本次打开的自动连接", phase: .disconnected)
    }

    @discardableResult
    private func finishForegroundConnectionAttempt(allowScanFallback: Bool) -> Bool {
        guard foregroundAutoConnectionID != nil, let token = foregroundAutoAttemptToken else { return false }
        let willScan = allowScanFallback && foregroundAutoConnectPolicy.rememberedConnectionFailed(for: token)
        if !willScan, token == foregroundAutoConnectPolicy.attemptToken {
            foregroundAutoConnectPolicy.cancelCurrentVisit()
        }
        foregroundAutoConnectionID = nil
        foregroundAutoAttemptToken = nil
        deferredManualConnection = nil
        cancelRetry()
        // An initial direct/fallback connection is one bounded foreground job.
        // Only a successfully authenticated session enters the old retry policy.
        setSessionWanted(false)
        return willScan
    }

    private func record(_ message: String) {
        logs.append("\(dateFormatter.string(from: Date()))  \(message)")
        if logs.count > 250 { logs.removeFirst(logs.count - 250) }
    }

    private func setState(_ text: String, phase: BLEConnectionPhase) {
        stateText = text
        connectionPhase = phase
        record(text)
    }

    private func cancelRetry() {
        retryWork?.cancel()
        retryWork = nil
    }

    private func cancelConnectionDeadline() {
        connectionDeadline?.cancel()
        connectionDeadline = nil
        attemptToken = UUID()
    }

    private func armDeadline(_ seconds: TimeInterval, for peripheral: CBPeripheral, message: String) {
        cancelConnectionDeadline()
        // Ordinary timers do not reliably run after iOS suspends the app. In the
        // background let Core Bluetooth hold the pending connection; re-arm a
        // bounded deadline when the app returns to the foreground.
        guard !isAppInBackground else { return }
        let token = attemptToken
        let work = DispatchWorkItem { [weak self, weak peripheral] in
            guard let self = self, let peripheral = peripheral,
                  self.attemptToken == token, self.isCurrent(peripheral) else { return }
            self.failCurrent(peripheral, message: message)
        }
        connectionDeadline = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private func enteredBackground() {
        isAppInBackground = true
        manualScanAfterReset = false
        foregroundAutoConnectPolicy.enteredBackground()
        checkpointBackgroundRequest()
        if isScanning {
            stopScanInternally()
            record("进入后台，停止未过滤的设备扫描")
        }
        if backgroundRequest == nil, retryWork != nil {
            // scheduleReconnect already charged this attempt to the budget.
            // Transfer it to the system without incrementing the count again.
            cancelRetry()
            if autoReconnect, sessionWanted, !retriesSuspended, let id = selectedID {
                record("进入后台，将已排队的重连提交给系统等待")
                beginConnection(to: id)
            }
        }
        if let peripheral = activePeripheral, isCurrent(peripheral),
           [.connecting, .discovering, .subscribing].contains(connectionPhase) {
            cancelConnectionDeadline()
            record("后台连接由系统处理；回到前台后恢复超时检查")
        }
    }

    private func enteredForeground() {
        isAppInBackground = false
        foregroundAutoConnectPolicy.enteredForeground()
        checkpointBackgroundRequest()
        if backgroundRequest == nil { restartAfterExhaustedRecovery() }
        recoverExpiredRetirements()
        if backgroundRequest != nil {
            advanceBackgroundRequest()
            return
        }
        renewStaleSessionIfNeeded()
        refreshEngineStartGate()
        guard central.state == .poweredOn else { return }
        if let peripheral = activePeripheral, isCurrent(peripheral) {
            switch peripheral.state {
            case .connecting:
                setState("正在连接设备（前台限时 15 秒）", phase: .connecting)
                armDeadline(15, for: peripheral, message: "连接超时")
            case .connected:
                if connectionPhase == .discovering {
                    armDeadline(15, for: peripheral, message: "服务发现超时")
                } else if connectionPhase == .subscribing {
                    armDeadline(15, for: peripheral, message: "通知订阅超时")
                } else if let exchange = pendingExchange {
                    if VehicleElapsedClock.now >= exchange.expiresAt {
                        exchangeTimedOut(exchange.token, peripheral: peripheral)
                    } else {
                        armProtocolDeadline(exchange, peripheral: peripheral)
                    }
                } else if connectionPhase != .ready {
                    beginDiscovery(peripheral)
                }
            case .disconnected, .disconnecting:
                failCurrent(peripheral, message: "回到前台时设备连接已断开")
            @unknown default:
                failCurrent(peripheral, message: "设备连接状态未知，请重试")
            }
        } else {
            evaluateForegroundAutoConnect()
            if !foregroundAutoConnectPolicy.isPending { scheduleReconnect() }
        }
    }

    private func becameActive() {
        // Cold launch often initializes this controller while inactive. A later
        // didBecomeActive may also only be a permission/Control Center dismissal;
        // evaluating it must never create another foreground visit.
        if isAppInBackground { enteredForeground() }
        checkpointBackgroundRequest()
        recoverExpiredRetirements()
        if backgroundRequest != nil {
            advanceBackgroundRequest()
            return
        }
        retryDeferredBindingRead()
        if renewStaleSessionIfNeeded() { foregroundAutoConnectPolicy.requestCurrentVisit() }
        evaluateForegroundAutoConnect()
        if !foregroundAutoConnectPolicy.isPending { scheduleReconnect() }
    }

    private func isCurrent(_ peripheral: CBPeripheral) -> Bool {
        sessionWanted && selectedID == peripheral.identifier && activePeripheral === peripheral
    }

    private func retryDeferredBindingRead() {
        guard bindingReadDeferred, backgroundRequest == nil else { return }
        do {
            let credentials = try BindingStore.shared.load()
            bindingReadDeferred = false
            bindingLoaded = credentials != nil
            guard credentials != nil else {
                forgetSelectedVehicle()
                setSessionWanted(false)
                setState("尚未导入车辆绑定资料", phase: .idle)
                return
            }
            record("手机恢复可用后已重新读取本机绑定")
            foregroundAutoConnectPolicy.requestCurrentVisit()
        } catch {
            record("本机绑定仍暂时不可读取，未更改已保存的车辆资料")
        }
    }

    /// Only reconcile on a new user entry, never in the middle of a live
    /// background operation. Expired foreground exchanges end as unconfirmed.
    @discardableResult
    private func renewStaleSessionIfNeeded() -> Bool {
        guard backgroundRequest == nil, central.state == .poweredOn,
              let peripheral = activePeripheral else { return false }
        let link: BLESessionRecoveryPolicy.Link
        switch peripheral.state {
        case .connecting: link = .connecting
        case .connected: link = .connected
        case .disconnecting: link = .disconnecting
        case .disconnected: link = .disconnected
        @unknown default: link = .disconnected
        }
        let phase: BLESessionRecoveryPolicy.Phase
        switch connectionPhase {
        case .connecting: phase = .connecting
        case .discovering: phase = .discovering
        case .subscribing: phase = .subscribing
        case .authenticating: phase = .authenticating
        case .ready: phase = .ready
        default: phase = .other
        }
        let decision = BLESessionRecoveryPolicy.evaluate(
            link: link, phase: phase, lastProgress: lastSessionProgress,
            exchangeDeadline: pendingExchange?.expiresAt, now: VehicleElapsedClock.now)
        guard decision == .renew || !isCurrent(peripheral) else { return false }
        record("旧连接需要更新：阶段 \(connectionPhase.rawValue)，系统状态 \(link)，清除本次会话")
        foregroundAutoConnectionID = nil
        foregroundAutoAttemptToken = nil
        deferredManualConnection = nil
        cancelRetry()
        setSessionWanted(false)
        let alreadyDisconnected = peripheral.state == .disconnected
        releaseActive(peripheral, cancel: true)
        setState("旧连接已失效，正在清理连接", phase: .disconnected)
        if alreadyDisconnected {
            // A queued disconnect for the same UUID must not end a new attempt.
            replaceCentralAfterCancellation()
        }
        return true
    }

    private func beginConnection(to id: UUID) {
        checkpointBackgroundRequest()
        guard central.state == .poweredOn, sessionWanted, selectedID == id,
              bindingLoaded, matchedPeripheralIDs.contains(id),
              activePeripheral == nil, retiringPeripherals.isEmpty else { return }
        let peripheral = knownPeripherals[id] ?? central.retrievePeripherals(withIdentifiers: [id]).first
        guard let peripheral = peripheral else {
            retriesSuspended = true
            setState("无法找到已选设备，请重新扫描并选择", phase: .disconnected)
            return
        }
        knownPeripherals[id] = peripheral
        activePeripheral = peripheral
        lastSessionProgress = VehicleElapsedClock.now
        peripheral.delegate = self
        services.removeAll()
        pendingServices.removeAll()
        isConnected = peripheral.state == .connected
        if peripheral.state == .disconnecting {
            deferredManualConnection = id
            releaseActive(peripheral, cancel: true)
            setState("等待设备断开完成", phase: .connecting)
            return
        }
        let connectionText = isAppInBackground
            ? "已向系统提交连接，等待绑定车辆进入范围"
            : "正在连接绑定车辆"
        setState(connectionText, phase: .connecting)
        if peripheral.state == .connected {
            beginDiscovery(peripheral)
        } else {
            armDeadline(15, for: peripheral, message: "连接超时")
            if peripheral.state == .disconnected { central.connect(peripheral, options: nil) }
        }
    }

    private func beginDiscovery(_ peripheral: CBPeripheral) {
        checkpointBackgroundRequest()
        guard isCurrent(peripheral), peripheral.state == .connected else { return }
        guard connectionPhase != .discovering else { return }
        resetProtocol()
        lastSessionProgress = VehicleElapsedClock.now
        isConnected = true
        services.removeAll()
        pendingServices.removeAll()
        setState("蓝牙已连接，正在发现服务", phase: .discovering)
        armDeadline(15, for: peripheral, message: "服务发现超时")
        peripheral.discoverServices([serviceUUID])
    }

    private func releaseActive(_ peripheral: CBPeripheral, cancel: Bool) {
        guard activePeripheral === peripheral else { return }
        if restoredPeripheral === peripheral { restoredPeripheral = nil }
        cancelConnectionDeadline()
        resetProtocol()
        stableConnectionWork?.cancel()
        stableConnectionWork = nil
        activePeripheral = nil
        lastSessionProgress = nil
        peripheral.delegate = nil
        pendingServices.removeAll()
        services.removeAll()
        isConnected = false
        guard cancel, peripheral.state != .disconnected else { return }
        let id = peripheral.identifier
        retiringPeripherals[id] = peripheral
        isReleasingConnection = true
        let startedAt = VehicleElapsedClock.now
        retirementStartedAt[id] = startedAt
        retirementDeadlines[id]?.cancel()
        let work = DispatchWorkItem { [weak self, weak peripheral] in
            guard let self = self, let peripheral = peripheral,
                  self.retiringPeripherals[id] === peripheral,
                  self.retirementStartedAt[id] == startedAt else { return }
            self.checkpointBackgroundRequest()
            self.recoverExpiredRetirements()
        }
        retirementDeadlines[id] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + BLESessionRecoveryPolicy.releaseTimeout, execute: work)
        central.cancelPeripheralConnection(peripheral)
    }

    private func recoverExpiredRetirements() {
        guard !retiringPeripherals.isEmpty, activePeripheral == nil else { return }
        let now = VehicleElapsedClock.now
        guard retiringPeripherals.keys.contains(where: { id in
            guard let startedAt = retirementStartedAt[id] else { return true }
            return BLESessionRecoveryPolicy.retirementExpired(startedAt: startedAt, now: now)
        }) else { return }
        if awaitingRecoveryProgress {
            // Even the replacement manager returned a cancelling peripheral.
            // Stop this chain. No old object may be reused on the next visit.
            let reason = "蓝牙连接仍未释放，本次已停止，请稍后重新查找车辆"
            resetOnNextEntry = true
            foregroundAutoConnectPolicy.cancelCurrentVisit()
            foregroundAutoConnectionID = nil
            foregroundAutoAttemptToken = nil
            deferredManualConnection = nil
            cancelRetry()
            setSessionWanted(false)
            clearRetirements()
            knownPeripherals.removeAll()
            devices.removeAll()
            if let request = backgroundRequest {
                failBackgroundRequest(token: request.policy.token, message: reason, recoverConnection: false)
            }
            setState(reason, phase: .disconnected)
            return
        }
        record("等待释放连接超时，隔离旧回调并重新初始化本机蓝牙连接")
        replaceCentralAfterCancellation()
    }

    private func restartAfterExhaustedRecovery() {
        guard resetOnNextEntry, backgroundRequest == nil else { return }
        resetOnNextEntry = false
        replaceCentralAfterCancellation()
    }

    private func clearRetirements() {
        retirementDeadlines.values.forEach { $0.cancel() }
        retirementDeadlines.removeAll()
        retirementStartedAt.removeAll()
        retiringPeripherals.removeAll()
        isReleasingConnection = false
    }

    /// A missing cancellation callback is not proof the peripheral is reusable.
    /// Detach the old manager and discard its entire object graph. A fresh
    /// poweredOn callback must arrive before a new connection can be attempted.
    private func replaceCentralAfterCancellation() {
        guard activePeripheral == nil, pendingExchange == nil, !commandBusy else { return }
        stopScanInternally()
        cancelConnectionDeadline()
        cancelRetry()
        central.delegate = nil
        for old in retiringPeripherals.values {
            old.delegate = nil
            if central.state == .poweredOn, old.state == .connecting || old.state == .connected {
                central.cancelPeripheralConnection(old)
            }
        }
        clearRetirements()
        restoredPeripheral = nil
        pendingServices.removeAll()
        knownPeripherals.removeAll()
        devices.removeAll()
        services.removeAll()
        isConnected = false
        bluetoothPoweredOn = false
        central = nil
        awaitingRecoveryProgress = true
        setState("正在重新初始化蓝牙连接", phase: .unavailable)
        installCentral()
    }

    private func finishRetirement(_ peripheral: CBPeripheral) -> Bool {
        let id = peripheral.identifier
        guard retiringPeripherals[id] === peripheral else { return false }
        awaitingRecoveryProgress = false
        retirementDeadlines.removeValue(forKey: id)?.cancel()
        retirementStartedAt.removeValue(forKey: id)
        retiringPeripherals.removeValue(forKey: id)
        isReleasingConnection = !retiringPeripherals.isEmpty
        guard retiringPeripherals.isEmpty else { return true }
        if backgroundRequest != nil {
            advanceBackgroundRequest()
            return true
        }
        if let target = deferredManualConnection, sessionWanted, selectedID == target {
            deferredManualConnection = nil
            beginConnection(to: target)
        } else if activePeripheral == nil {
            evaluateForegroundAutoConnect()
            if sessionWanted, selectedID == id { scheduleReconnect() }
        }
        return true
    }

    private func failCurrent(_ peripheral: CBPeripheral, message: String, allowScanFallback: Bool = true) {
        guard isCurrent(peripheral) else { return }
        if let request = backgroundRequest {
            failBackgroundRequest(token: request.policy.token, message: message,
                                  recoverConnection: allowScanFallback)
            return
        }
        let willScan = foregroundAutoConnectionID == peripheral.identifier
            ? finishForegroundConnectionAttempt(allowScanFallback: allowScanFallback) : false
        setState(willScan ? "\(message)，连接释放后查找绑定车辆" : message, phase: .disconnected)
        releaseActive(peripheral, cancel: true)
        if retiringPeripherals[peripheral.identifier] == nil {
            evaluateForegroundAutoConnect()
            scheduleReconnect()
        }
    }

    private func scheduleReconnect() {
        guard backgroundRequest == nil, autoReconnect, sessionWanted, !retriesSuspended, !isScanning,
              !foregroundAutoConnectPolicy.isPending, foregroundAutoConnectionID == nil,
              bindingLoaded,
              central.state == .poweredOn, activePeripheral == nil,
              let id = selectedID, retiringPeripherals.isEmpty, retryWork == nil else { return }
        guard reconnectAttempt < reconnectDelays.count else {
            retriesSuspended = true
            setState("重连已暂停（连续 5 次未恢复），请检查设备后手动连接", phase: .disconnected)
            return
        }
        let delay = reconnectDelays[reconnectAttempt]
        reconnectAttempt += 1
        if isAppInBackground {
            record("后台重连（\(reconnectAttempt)/5），交由系统等待设备；不扫描")
            beginConnection(to: id)
            return
        }
        setState("\(Int(delay)) 秒后重连（\(reconnectAttempt)/5）", phase: .reconnecting)
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.retryWork = nil
            guard self.backgroundRequest == nil, self.autoReconnect, self.sessionWanted, self.selectedID == id,
                  !self.retriesSuspended else { return }
            self.beginConnection(to: id)
        }
        retryWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func discoveryFinished(_ peripheral: CBPeripheral) {
        guard isCurrent(peripheral), connectionPhase == .discovering else { return }
        cancelConnectionDeadline()
        services = (peripheral.services ?? []).enumerated().map { serviceIndex, service in
            let characteristics = (service.characteristics ?? []).enumerated().map { index, characteristic in
                DiscoveredCharacteristic(
                    id: "\(serviceIndex)/\(characteristic.uuid.uuidString)/\(index)",
                    uuid: characteristic.uuid.uuidString,
                    properties: propertyNames(characteristic.properties)
                )
            }
            return DiscoveredService(id: "\(service.uuid.uuidString)/\(serviceIndex)",
                                     uuid: service.uuid.uuidString, characteristics: characteristics)
        }
        guard let service = peripheral.services?.first(where: { $0.uuid == serviceUUID }),
              let characteristic = service.characteristics?.first(where: { $0.uuid == characteristicUUID }),
              characteristic.properties.contains(.write),
              !characteristic.properties.intersection([.notify, .indicate]).isEmpty,
              peripheral.maximumWriteValueLength(for: .withResponse) >= 20 else {
            retriesSuspended = true
            failCurrent(peripheral, message: "车辆服务不符合已验证协议，请核对绑定资料", allowScanFallback: false)
            return
        }
        businessCharacteristic = characteristic
        setState("正在订阅车辆通知", phase: .subscribing)
        peripheral.setNotifyValue(true, for: characteristic)
        // This module exposes the custom 04F0 descriptor, not a captured 2902
        // CCCD. The original requests subscription and immediately starts auth;
        // it receives indications without gating on isNotifying. Preserve that
        // device-specific behavior and require actual matching auth responses.
        beginAuthentication(peripheral)
    }

    private func authenticationFinished(_ peripheral: CBPeripheral) {
        checkpointBackgroundRequest()
        guard isCurrent(peripheral) else { return }
        cancelConnectionDeadline()
        retriesSuspended = false
        isAuthenticated = true
        awaitingRecoveryProgress = false
        lastSessionProgress = VehicleElapsedClock.now
        restoredPeripheral = nil
        if let credentials = BindingStore.shared.credentials {
            rememberedVehicleStore.rememberAuthenticated(peripheralID: peripheral.identifier,
                                                         vehicleNumber: credentials.deviceNumber)
        }
        if let token = foregroundAutoAttemptToken {
            foregroundAutoConnectPolicy.connectionSucceeded(for: token)
        }
        foregroundAutoConnectionID = nil
        foregroundAutoAttemptToken = nil
        setState("车辆鉴权通过，等待车辆状态", phase: .ready)
        refreshControlAvailability()
        refreshEngineStartGate()
        // A briefly successful discovery must not reset the retry budget: otherwise
        // a peripheral that repeatedly drops its link can reconnect indefinitely.
        stableConnectionWork?.cancel()
        let token = attemptToken
        let work = DispatchWorkItem { [weak self, weak peripheral] in
            guard let self = self, let peripheral = peripheral,
                  self.attemptToken == token, self.isCurrent(peripheral),
                  self.connectionPhase == .ready, peripheral.state == .connected else { return }
            self.reconnectAttempt = 0
            self.stableConnectionWork = nil
            self.record("已鉴权连接保持 30 秒，重置重试计数")
        }
        stableConnectionWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 30, execute: work)
        advanceBackgroundRequest()
    }

    private func resetProtocol() {
        if commandBusy {
            commandResult = "连接中断，操作结果未确认；请检查车辆后再操作"
        }
        protocolDeadline?.cancel()
        protocolDeadline = nil
        pendingExchange = nil
        businessCharacteristic = nil
        cryptoContext = nil
        nextSequence = 0
        isAuthenticated = false
        commandBusy = false
        reportedWashRepair = nil
        refreshControlAvailability()
        invalidateVehicleStatus()
    }

    private func beginAuthentication(_ peripheral: CBPeripheral) {
        checkpointBackgroundRequest()
        guard connectionPhase == .subscribing, pendingExchange == nil else { return }
        guard isCurrent(peripheral), BindingStore.shared.credentials != nil else {
            failCurrent(peripheral, message: "绑定资料不可用", allowScanFallback: false)
            return
        }
        cancelConnectionDeadline()
        // The supplied vehicle capture uses the four-byte owner handshake.
        sendExchange(.challenge, type: 0x01, subtype: 0x01, body: [], peripheral: peripheral)
    }

    private func sendExchange(_ kind: ExchangeKind, type: UInt8, subtype: UInt8,
                              body: [UInt8], peripheral: CBPeripheral,
                              backgroundRequestToken: UUID? = nil) {
        checkpointBackgroundRequest()
        guard isCurrent(peripheral), peripheral.state == .connected,
              pendingExchange == nil, let characteristic = businessCharacteristic else {
            failCurrent(peripheral, message: "业务通道未就绪，停止本次操作")
            return
        }
        if case .command = kind {
            if let token = backgroundRequestToken {
                guard backgroundRequest?.policy.token == token else { return }
            } else if backgroundRequest != nil {
                record("小组件操作占用业务通道，未提交其他指令")
                return
            }
        }
        let exchange = Exchange(kind: kind, sequence: nextSequence,
                                backgroundRequestToken: backgroundRequestToken)
        nextSequence &+= 1
        let frame = TBoxCodec.header(type: type, subtype: subtype, sequence: exchange.sequence) + body
        pendingExchange = exchange
        lastSessionProgress = VehicleElapsedClock.now
        switch kind {
        case .challenge:
            setState("蓝牙已连接，正在获取车辆鉴权挑战", phase: .authenticating)
        case .authentication:
            setState("蓝牙已连接，正在提交最终鉴权", phase: .authenticating)
        case .command: break
        }
        record("\(kind.diagnosticStage)：已提交，等待写入确认和匹配回包")
        armProtocolDeadline(exchange, peripheral: peripheral)
        if let token = backgroundRequestToken {
            guard let request = backgroundRequest, request.policy.token == token,
                  isCurrent(peripheral), pendingExchange?.token == exchange.token else { return }
            // Commit on the main queue immediately before the only command write.
            // Cancellation after this point cannot prove the radio did not send it.
            guard request.policy.markCommandSubmitted(token: token,
                currentBindingID: BindingStore.shared.credentials?.deviceNumber,
                now: VehicleElapsedClock.now) else {
                if let result = request.policy.result {
                    completeBackgroundRequest(request, result: result, terminateConnection: true)
                }
                return
            }
            backgroundAdmission.didSubmit(now: VehicleElapsedClock.now)
        }
        peripheral.writeValue(Data(frame), for: characteristic, type: .withResponse)
    }

    private func armProtocolDeadline(_ exchange: Exchange, peripheral: CBPeripheral) {
        protocolDeadline?.cancel()
        let work = DispatchWorkItem { [weak self, weak peripheral] in
            guard let self = self, let peripheral = peripheral else { return }
            self.exchangeTimedOut(exchange.token, peripheral: peripheral)
        }
        protocolDeadline = work
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, exchange.expiresAt - VehicleElapsedClock.now),
                                      execute: work)
    }

    private func exchangeTimedOut(_ token: UUID, peripheral: CBPeripheral) {
        guard isCurrent(peripheral), let exchange = pendingExchange, exchange.token == token else { return }
        record("\(exchange.kind.diagnosticStage)超时：写入确认\(exchange.writeAcknowledged ? "已收到" : "未收到")，匹配回包\(exchange.response != nil ? "已收到" : "未收到")")
        if case .command = exchange.kind {
            commandResult = "操作回包超时，结果未确认；请检查车辆，不会自动重发"
            commandBusy = false
        }
        failCurrent(peripheral, message: "\(exchange.kind.diagnosticStage)超时，已结束当前会话")
    }

    private func handleValue(_ bytes: [UInt8], peripheral: CBPeripheral) {
        checkpointBackgroundRequest()
        guard isCurrent(peripheral) else { return }
        guard bytes.count >= 4 else {
            record("忽略长度不足的车辆报文")
            return
        }
        if bytes[0] == 0x0a {
            if isAuthenticated, bytes.count == 20 {
                // Captured lock bits do not reliably match the commanded physical
                // action. Do not promote this raw status into a lock-success claim.
                let statusWord = bytes[4..<8].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
                latestVehicleStatus = statusWord
                vehicleStatusReceivedAt = VehicleElapsedClock.now
                lastSessionProgress = vehicleStatusReceivedAt
                reportedWashRepair = TBoxCodec.isWashRepairEnabled(statusWord: statusWord)
                refreshControlAvailability()
                stateText = vehicleControlsAllowed ? "蓝牙连接与车辆鉴权正常" : vehicleControlRestriction
                refreshEngineStartGate()
                vehicleStatusExpiryWork?.cancel()
                let expiry = DispatchWorkItem { [weak self] in self?.refreshEngineStartGate() }
                vehicleStatusExpiryWork = expiry
                DispatchQueue.main.asyncAfter(deadline: .now() + 15, execute: expiry)
                record("收到车辆状态更新；实际门锁与停车挡仍需实车确认")
                advanceBackgroundRequest()
            } else if !isAuthenticated {
                record("忽略状态推送：鉴权尚未完成，不能把状态推送当作鉴权回包")
            } else {
                record("忽略状态推送：长度不符合协议")
            }
            return
        }
        guard var exchange = pendingExchange else {
            record("忽略车辆回包：当前没有待处理的协议步骤")
            return
        }
        let sequence = (UInt16(bytes[2]) << 8) | UInt16(bytes[3])
        let expectedType: UInt8
        let expectedSubtype: UInt8
        switch exchange.kind {
        case .challenge: expectedType = 0x81; expectedSubtype = 0x01
        case .authentication: expectedType = 0x81; expectedSubtype = 0x02
        case .command: expectedType = 0x82; expectedSubtype = 0x00
        }
        guard bytes.count == 20 else {
            record("\(exchange.kind.diagnosticStage)：忽略长度不符合协议的回包")
            return
        }
        guard bytes[0] == expectedType, bytes[1] == expectedSubtype else {
            record("\(exchange.kind.diagnosticStage)：忽略不属于当前步骤的回包")
            return
        }
        guard sequence == exchange.sequence else {
            record("\(exchange.kind.diagnosticStage)：忽略序号不匹配的回包")
            return
        }
        guard exchange.response == nil else {
            record("\(exchange.kind.diagnosticStage)：忽略重复回包")
            return
        }
        if case .command(let command) = exchange.kind {
            guard bytes[4] == TBoxCodec.acknowledgementOpcode(for: command) else {
                record("收到其他操作的应答，继续等待本次指令回包")
                return
            }
        }
        // Notifications may arrive before didWriteValueFor. Wait for both; never
        // issue a second write while the first write acknowledgement is pending.
        exchange.response = bytes
        pendingExchange = exchange
        record("\(exchange.kind.diagnosticStage)：收到匹配回包，写入确认\(exchange.writeAcknowledged ? "已到达" : "仍待到达")")
        finishExchangeIfComplete(peripheral)
    }

    private func finishExchangeIfComplete(_ peripheral: CBPeripheral) {
        checkpointBackgroundRequest()
        guard isCurrent(peripheral), let exchange = pendingExchange,
              exchange.writeAcknowledged, let response = exchange.response else { return }
        guard VehicleElapsedClock.now < exchange.expiresAt else {
            exchangeTimedOut(exchange.token, peripheral: peripheral)
            return
        }
        protocolDeadline?.cancel()
        protocolDeadline = nil
        pendingExchange = nil
        lastSessionProgress = VehicleElapsedClock.now
        switch exchange.kind {
        case .challenge:
            guard let credentials = BindingStore.shared.credentials else {
                failCurrent(peripheral, message: "绑定资料不可用", allowScanFallback: false)
                return
            }
            do {
                let challenge = Array(response[4..<20])
                var context = try TBoxCodec.makeContext(key: credentials.keyBytes, challenge: challenge)
                let auth = try TBoxCodec.pack(Array(challenge.prefix(8)), context: &context)
                cryptoContext = context
                sendExchange(.authentication, type: 0x01, subtype: 0x02,
                             body: auth, peripheral: peripheral)
            } catch {
                retriesSuspended = true
                failCurrent(peripheral, message: "无法生成车辆鉴权数据", allowScanFallback: false)
            }
        case .authentication:
            guard response[4] == 0 else {
                record("最终鉴权：车辆明确返回拒绝，本次不自动重试")
                retriesSuspended = true
                failCurrent(peripheral, message: "车辆拒绝鉴权，请核对当前绑定资料", allowScanFallback: false)
                return
            }
            authenticationFinished(peripheral)
        case .command(let command):
            // An indication received while this action was pending may describe
            // its earlier state. Start eligibility needs a post-response update.
            invalidateVehicleStatus()
            commandBusy = false
            // These two fields are parsed by the original app; their status
            // meanings are not established, so even zero is not called success.
            let codes = String(format: "%02X/%02X", Int(response[4]), Int(response[5]))
            commandResult = "收到\(command.title)指令回包，请核对车辆实际动作"
            record("\(commandResult)（返回码 \(codes)）")
            if let token = exchange.backgroundRequestToken, let request = backgroundRequest,
               let result = request.policy.finishAcknowledged(token: token,
                   currentBindingID: BindingStore.shared.credentials?.deviceNumber,
                   now: VehicleElapsedClock.now) {
                completeBackgroundRequest(request, result: result, terminateConnection: result != .acknowledged)
            }
        }
    }

    private func invalidateVehicleStatus() {
        latestVehicleStatus = nil
        vehicleStatusReceivedAt = nil
        vehicleStatusExpiryWork?.cancel()
        vehicleStatusExpiryWork = nil
        refreshEngineStartGate()
    }

    private func refreshEngineStartGate() {
        engineStartAllowed = false
        guard isAuthenticated, connectionPhase == .ready else {
            engineStartReason = "启动前需完成车辆鉴权"
            return
        }
        guard vehicleControlsAllowed else {
            engineStartReason = vehicleControlRestriction
            return
        }
        guard let status = latestVehicleStatus, let receivedAt = vehicleStatusReceivedAt else {
            engineStartReason = "等待车辆状态更新后才能请求启动"
            return
        }
        let age = VehicleElapsedClock.now - receivedAt
        guard age >= 0, age < 15 else {
            engineStartReason = "车辆状态已过期，等待更新后才能请求启动"
            return
        }
        guard TBoxCodec.originalAllowsEngineStart(statusWord: status) else {
            engineStartReason = "车辆回报未满足启动条件，请核对上锁状态后刷新"
            return
        }
        // This reproduces the original app's check. Captured bits are not proven
        // indicators of physical locks or gear; the UI separately requires the
        // operator to confirm the actual locked/Park/not-under-repair conditions.
        engineStartAllowed = true
        engineStartReason = "启动前请确认车辆已上锁、处于停车挡且不在维修中"
    }

    private func refreshControlAvailability() {
        vehicleControlsAllowed = false
        guard isAuthenticated else {
            vehicleControlRestriction = "请先完成车辆鉴权"
            return
        }
        guard let washRepair = reportedWashRepair else {
            vehicleControlRestriction = "等待车辆状态回包"
            return
        }
        guard !washRepair else {
            vehicleControlRestriction = "车辆报告洗修模式已开启，已暂停控车操作"
            return
        }
        vehicleControlsAllowed = true
        vehicleControlRestriction = ""
    }

    private func propertyNames(_ properties: CBCharacteristicProperties) -> String {
        let names: [(CBCharacteristicProperties, String)] = [
            (.read, "Read"), (.write, "Write"), (.writeWithoutResponse, "Write without response"),
            (.notify, "Notify"), (.indicate, "Indicate"), (.broadcast, "Broadcast"),
            (.authenticatedSignedWrites, "Authenticated signed writes"), (.extendedProperties, "Extended"),
            (.notifyEncryptionRequired, "Notify encryption required"),
            (.indicateEncryptionRequired, "Indicate encryption required")
        ]
        let found = names.filter { properties.contains($0.0) }.map { $0.1 }
        return found.isEmpty ? "无已识别属性" : found.joined(separator: ", ")
    }
}

extension BLEController: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central === self.central else { return }
        checkpointBackgroundRequest()
        bluetoothPoweredOn = central.state == .poweredOn
        if central.state == .poweredOn {
            record("系统蓝牙已开启")
            if !awaitingRecoveryProgress {
                retriesSuspended = false
                reconnectAttempt = 0
            }
            if manualScanAfterReset {
                manualScanAfterReset = false
                beginScan(purpose: .manual)
                return
            }
            if let peripheral = activePeripheral {
                if peripheral.state == .connected {
                    if connectionPhase == .connecting { beginDiscovery(peripheral) }
                } else if peripheral.state == .connecting {
                    setState("正在恢复蓝牙连接", phase: .connecting)
                    armDeadline(15, for: peripheral, message: "恢复连接超时")
                } else { failCurrent(peripheral, message: "恢复的设备已断开") }
            } else if let target = deferredManualConnection, backgroundRequest == nil,
                      retiringPeripherals.isEmpty, sessionWanted, selectedID == target {
                deferredManualConnection = nil
                beginConnection(to: target)
            } else if !isScanning, retryWork == nil {
                setState("蓝牙已就绪，请扫描并选择设备", phase: .idle)
            }
            advanceBackgroundRequest()
            evaluateForegroundAutoConnect()
            if !foregroundAutoConnectPolicy.isPending { scheduleReconnect() }
            return
        }
        if let request = backgroundRequest,
           central.state != .unknown || request.policy.connectionAttemptStarted {
            failBackgroundRequest(token: request.policy.token, message: "系统蓝牙状态已改变，本次操作已结束")
        }
        // Initial unknown/off/authorization states must not consume the pending
        // cold-launch intent; it can run once Bluetooth is ready and UI is active.
        finishForegroundConnectionAttempt(allowScanFallback: true)
        stopScanInternally()
        cancelRetry()
        cancelConnectionDeadline()
        stableConnectionWork?.cancel()
        stableConnectionWork = nil
        deferredManualConnection = nil
        resetProtocol()
        activePeripheral?.delegate = nil
        activePeripheral = nil
        lastSessionProgress = nil
        restoredPeripheral = nil
        // Peripheral objects from before a Bluetooth reset can be stale. Keep the
        // selected identifier, then retrieve a fresh object after poweredOn.
        knownPeripherals.removeAll()
        devices.removeAll()
        clearRetirements()
        pendingServices.removeAll()
        services.removeAll()
        isConnected = false
        let text: String
        switch central.state {
        case .poweredOff: text = "系统蓝牙已关闭"
        case .unauthorized: text = "蓝牙权限未授权，请在系统设置中允许"
        case .unsupported: text = "此设备不支持蓝牙低功耗连接"
        case .resetting: text = "系统蓝牙正在重置"
        case .unknown: text = "等待系统蓝牙状态"
        case .poweredOn: text = "系统蓝牙已开启"
        @unknown default: text = "未知蓝牙状态"
        }
        setState(text, phase: .unavailable)
    }

    func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        guard central === self.central else { return }
        checkpointBackgroundRequest()
        let peripherals = dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral] ?? []
        for peripheral in peripherals {
            guard bindingLoaded, sessionWanted, matchedPeripheralIDs.contains(peripheral.identifier),
                  peripheral.identifier == selectedID, activePeripheral == nil,
                  backgroundRequest == nil || backgroundRequest?.peripheralID == peripheral.identifier else {
                central.cancelPeripheralConnection(peripheral)
                continue
            }
            knownPeripherals[peripheral.identifier] = peripheral
            activePeripheral = peripheral
            restoredPeripheral = peripheral
            lastSessionProgress = VehicleElapsedClock.now
            peripheral.delegate = self
            setState("正在恢复上次选定的设备", phase: .connecting)
        }
        // Discovery waits for centralManagerDidUpdateState(.poweredOn).
        // Advertising identity must be matched on a foreground scan before a new
        // peripheral can be selected; a restored connection is authenticated anew.
        if central.isScanning { central.stopScan() }
        record("收到系统蓝牙状态恢复回调")
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard central === self.central else { return }
        guard backgroundRequest == nil, isScanning else { return }
        guard let credentials = BindingStore.shared.credentials,
              let data = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data else { return }
        let manufacturer = [UInt8](data)
        guard manufacturer.count == 10,
              manufacturer.reduce(UInt8(0), ^) == 0 else { return }
        let identifier = manufacturer[2..<10].reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        guard identifier == credentials.deviceNumber else { return }
        matchedPeripheralIDs.insert(peripheral.identifier)
        knownPeripherals[peripheral.identifier] = peripheral
        let advertisedName = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        let item = DiscoveredDevice(id: peripheral.identifier,
                                    name: String((advertisedName ?? peripheral.name ?? "未命名设备").prefix(80)),
                                    rssi: RSSI.intValue)
        if let index = devices.firstIndex(where: { $0.id == item.id }) { devices[index] = item }
        else { devices.append(item) }
        devices.sort { $0.rssi > $1.rssi }
        if scanPurpose == .foregroundAutomatic {
            connectAutomaticallyIfEligible(to: peripheral.identifier)
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard central === self.central else { return }
        checkpointBackgroundRequest()
        if retiringPeripherals[peripheral.identifier] === peripheral {
            central.cancelPeripheralConnection(peripheral)
            return
        }
        guard isCurrent(peripheral), connectionPhase == .connecting else { return }
        awaitingRecoveryProgress = false
        beginDiscovery(peripheral)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard central === self.central else { return }
        checkpointBackgroundRequest()
        if finishRetirement(peripheral) { return }
        guard isCurrent(peripheral), connectionPhase == .connecting else { return }
        if let error = error { record("连接回调失败，系统错误码 \((error as NSError).code)") }
        failCurrent(peripheral, message: "蓝牙连接失败")
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard central === self.central else { return }
        checkpointBackgroundRequest()
        if finishRetirement(peripheral) { return }
        guard isCurrent(peripheral) else { return }
        if let error = error { record("连接断开，系统错误码 \((error as NSError).code)") }
        failCurrent(peripheral, message: "蓝牙连接已断开")
    }
}

extension BLEController: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        checkpointBackgroundRequest()
        guard isCurrent(peripheral), connectionPhase == .discovering else { return }
        if error != nil {
            failCurrent(peripheral, message: "车辆服务发现失败")
            return
        }
        lastSessionProgress = VehicleElapsedClock.now
        let found = peripheral.services ?? []
        pendingServices = Set(found.map { ObjectIdentifier($0) })
        if found.isEmpty { discoveryFinished(peripheral); return }
        for service in found { peripheral.discoverCharacteristics([characteristicUUID], for: service) }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        checkpointBackgroundRequest()
        guard isCurrent(peripheral), connectionPhase == .discovering,
              pendingServices.contains(ObjectIdentifier(service)) else { return }
        if error != nil {
            failCurrent(peripheral, message: "车辆特征发现失败")
            return
        }
        pendingServices.remove(ObjectIdentifier(service))
        lastSessionProgress = VehicleElapsedClock.now
        if pendingServices.isEmpty { discoveryFinished(peripheral) }
    }

    func peripheral(_ peripheral: CBPeripheral, didModifyServices invalidatedServices: [CBService]) {
        checkpointBackgroundRequest()
        guard isCurrent(peripheral), peripheral.state == .connected, !invalidatedServices.isEmpty else { return }
        // End the session so an outstanding write cannot acknowledge a new write
        // after the service table changes. Commands are never carried across it.
        failCurrent(peripheral, message: "车辆服务发生变化，结束会话后重新连接")
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic,
                    error: Error?) {
        checkpointBackgroundRequest()
        guard isCurrent(peripheral), businessCharacteristic === characteristic else { return }
        if error == nil, characteristic.isNotifying {
            record("系统已确认车辆通知订阅")
        } else {
            if let error = error {
                record("通知订阅回调报告系统错误码 \((error as NSError).code)")
            }
            record("系统未确认通知订阅；此模块以实际鉴权与指令应答判断业务连接")
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        checkpointBackgroundRequest()
        guard isCurrent(peripheral), businessCharacteristic === characteristic,
              var exchange = pendingExchange, !exchange.writeAcknowledged else { return }
        guard error == nil else {
            if let error = error {
                record("\(exchange.kind.diagnosticStage)：写入失败，系统错误码 \((error as NSError).code)")
            }
            if case .command = exchange.kind {
                commandResult = "蓝牙写入失败，操作结果未确认；请检查车辆后再操作"
                commandBusy = false
            }
            failCurrent(peripheral, message: "蓝牙写入失败，已结束会话")
            return
        }
        exchange.writeAcknowledged = true
        pendingExchange = exchange
        record("\(exchange.kind.diagnosticStage)：收到写入确认，匹配回包\(exchange.response != nil ? "已到达" : "仍待到达")")
        finishExchangeIfComplete(peripheral)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        checkpointBackgroundRequest()
        guard isCurrent(peripheral), businessCharacteristic === characteristic else { return }
        guard error == nil, let value = characteristic.value else {
            if let error = error { record("车辆通知读取失败，系统错误码 \((error as NSError).code)") }
            failCurrent(peripheral, message: "读取车辆通知失败")
            return
        }
        handleValue([UInt8](value), peripheral: peripheral)
    }
}
