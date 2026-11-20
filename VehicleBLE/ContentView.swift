import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @StateObject private var bluetooth = BLEController.shared
    @State private var exportURL: URL?
    @State private var exportError: String?
    @State private var isImporting = false
    @State private var isConfirmingClear = false
    @State private var isConfirmingCommand = false
    @State private var pendingCommand: VehicleCommand?
    @State private var bindingMessage: String?
    @State private var selectedEngineMinutes = 15

    private let engineMinuteChoices = [5, 10, 15, 20, 25, 30, 35, 40]

    private var isReady: Bool {
        bluetooth.connectionPhase == .ready && bluetooth.isAuthenticated
    }

    private var canSendCommand: Bool {
        isReady && bluetooth.vehicleControlsAllowed && !bluetooth.commandBusy
    }

    var body: some View {
        NavigationStack {
            List {
                statusSection
                controlsSection
                connectionSection
                bindingSection
                diagnosticsSection
            }
            .navigationTitle("蓝牙车钥匙")
            .fileImporter(isPresented: $isImporting,
                          allowedContentTypes: [.json, UTType(filenameExtension: "plist") ?? .data],
                          allowsMultipleSelection: false) { result in
                importBinding(result)
            }
            .confirmationDialog("移除本机车辆绑定？", isPresented: $isConfirmingClear, titleVisibility: .visible) {
                Button("移除绑定并断开连接", role: .destructive) {
                    do {
                        try bluetooth.clearBinding()
                        bindingMessage = "已移除本机绑定。"
                    } catch {
                        bindingMessage = safeBindingError(error)
                    }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("下次连接需要重新导入绑定文件。")
            }
            .confirmationDialog(pendingCommand?.title ?? "确认操作", isPresented: $isConfirmingCommand,
                                titleVisibility: .visible, presenting: pendingCommand) { command in
                Button("确认\(command.title)") {
                    guard isCommandEnabled(command) else { pendingCommand = nil; return }
                    if command == .startEngine {
                        bluetooth.sendCommand(command, engineDuration: UInt8(selectedEngineMinutes))
                    } else {
                        bluetooth.sendCommand(command)
                    }
                    pendingCommand = nil
                }
                Button("取消", role: .cancel) { pendingCommand = nil }
            } message: { command in
                if command == .startEngine {
                    Text("请求启动，设置时长 \(selectedEngineMinutes) 分钟。请确认车辆已上锁、处于停车挡且不在维修中，并确保所在位置通风。")
                } else {
                    Text("请确认车辆已安全停稳，再停止发动机。")
                }
            }
        }
    }

    private var statusSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .center, spacing: 12) {
                    Image(systemName: isReady ? "checkmark.circle.fill" : "antenna.radiowaves.left.and.right")
                        .font(.system(size: 32))
                        .foregroundStyle(connectionColor)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(connectionHeadline)
                            .font(.title3.bold())
                            .foregroundStyle(connectionColor)
                        Text(bluetooth.stateText)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        if isReady && !bluetooth.vehicleControlsAllowed {
                            Text(bluetooth.vehicleControlRestriction)
                                .font(.subheadline)
                                .foregroundStyle(.orange)
                        }
                    }
                }
                Divider()
                statusRow("手机蓝牙", value: bluetooth.bluetoothPoweredOn ? "已开启" : "未就绪",
                          color: bluetooth.bluetoothPoweredOn ? .blue : .gray)
                statusRow("车辆连接", value: vehicleConnectionText,
                          color: bluetooth.isConnected ? .blue : .gray)
                statusRow("车辆鉴权", value: authenticationText,
                          color: isReady ? .green : (bluetooth.isConnected ? .blue : .gray))
            }
            .padding(.vertical, 8)
        } header: {
            Text("蓝牙连接状态")
        } footer: {
            if !bluetooth.bindingLoaded {
                Text("请先导入车辆绑定文件，再查找并连接车辆。")
            } else if !isReady {
                Text("手机蓝牙开启、车辆已连接和鉴权通过是三个独立状态；鉴权通过后才能操作。")
            }
        }
    }

    private var connectionHeadline: String {
        if isReady {
            return bluetooth.vehicleControlsAllowed ? "蓝牙已连接 · 可以操作" : "已连接 · 操作暂不可用"
        }
        if !bluetooth.bluetoothPoweredOn { return "手机蓝牙未就绪" }
        if bluetooth.isConnected { return "车辆已连接 · 等待鉴权" }
        switch bluetooth.connectionPhase {
        case .scanning: return "正在查找车辆"
        case .connecting, .reconnecting: return "正在连接车辆"
        default: return "车辆蓝牙未连接"
        }
    }

    private var connectionColor: Color {
        if isReady { return bluetooth.vehicleControlsAllowed ? .green : .blue }
        if bluetooth.isConnected { return .blue }
        if bluetooth.connectionPhase == .unavailable { return .red }
        if [.scanning, .connecting, .reconnecting].contains(bluetooth.connectionPhase) { return .blue }
        return .gray
    }

    private var vehicleConnectionText: String {
        if bluetooth.isConnected { return "已连接" }
        if [.connecting, .reconnecting].contains(bluetooth.connectionPhase) { return "连接中" }
        return "未连接"
    }

    private var authenticationText: String {
        if isReady { return "已通过" }
        if bluetooth.connectionPhase == .authenticating { return "鉴权中" }
        return "未完成"
    }

    private func statusRow(_ title: String, value: String, color: Color) -> some View {
        HStack {
            Text(title)
            Spacer()
            Circle().fill(color).frame(width: 8, height: 8).accessibilityHidden(true)
            Text(value).foregroundStyle(color)
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }

    private var controlsSection: some View {
        Section {
            commandRow(.unlock, .lock)
            Picker("启动运行时长", selection: $selectedEngineMinutes) {
                ForEach(engineMinuteChoices, id: \.self) { minutes in
                    Text("\(minutes) 分钟").tag(minutes)
                }
            }
            .pickerStyle(.menu)
            .disabled(bluetooth.commandBusy)
            commandRow(.startEngine, .stopEngine)
            if !bluetooth.engineStartAllowed {
                Text(bluetooth.engineStartReason)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if !bluetooth.engineStartAllowed || !bluetooth.vehicleControlsAllowed {
                Button {
                    bluetooth.refreshVehicleStatus()
                } label: {
                    Label("刷新车辆状态", systemImage: "arrow.clockwise")
                }
                .disabled(!isReady || bluetooth.commandBusy)
                Text("重新连接并读取状态，不会执行车辆操作。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            commandRow(.openWindows, .closeWindows)
            commandButton(.openTrunk)

            VStack(alignment: .leading, spacing: 8) {
                Text("最近操作")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if bluetooth.commandBusy {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("正在等待车辆响应…")
                    }
                }
                if !bluetooth.commandResult.isEmpty {
                    Text(bluetooth.commandResult)
                        .font(.subheadline)
                }
            }
            .padding(.vertical, 4)
        } header: {
            Text("车辆操作")
        } footer: {
            Text("按原车模块支持的范围执行。每次只发送一项操作，连接恢复后不会自动重发。收到指令回包不等于车辆已完成动作，请核对实际状态。")
        }
    }

    private func commandRow(_ first: VehicleCommand, _ second: VehicleCommand) -> some View {
        HStack(spacing: 12) {
            commandButton(first)
            commandButton(second)
        }
    }

    private func commandButton(_ command: VehicleCommand) -> some View {
        Button {
            guard isCommandEnabled(command) else { return }
            if command.requiresConfirmation {
                pendingCommand = command
                isConfirmingCommand = true
            } else {
                bluetooth.sendCommand(command)
            }
        } label: {
            Label(command.title, systemImage: command.systemImage)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 38)
        }
        .buttonStyle(.bordered)
        .disabled(!isCommandEnabled(command))
    }

    private func isCommandEnabled(_ command: VehicleCommand) -> Bool {
        canSendCommand && (command != .startEngine || bluetooth.engineStartAllowed)
    }

    private var connectionSection: some View {
        Section {
            Button {
                if bluetooth.isScanning { bluetooth.stopScan() }
                else { bluetooth.startScan() }
            } label: {
                HStack {
                    Label(bluetooth.isScanning ? "停止扫描" : "查找绑定车辆",
                          systemImage: bluetooth.isScanning ? "stop.circle" : "magnifyingglass")
                    Spacer()
                    if bluetooth.isScanning { ProgressView() }
                }
            }
            .disabled(!bluetooth.bindingLoaded || !bluetooth.bluetoothPoweredOn || bluetooth.commandBusy)

            if bluetooth.devices.isEmpty {
                Text(bluetooth.isScanning ? "正在寻找绑定车辆的蓝牙广播…" : "靠近车辆后扫描，点按匹配车辆即可连接。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            ForEach(bluetooth.devices) { device in
                Button {
                    bluetooth.connect(to: device.id)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: device.id == bluetooth.selectedID ? "checkmark.circle.fill" : "car.fill")
                            .foregroundStyle(.blue)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(device.name).font(.headline).foregroundStyle(.primary)
                            Text("信号 \(device.rssi) dBm · 点按连接")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .disabled(bluetooth.commandBusy)
            }
            Toggle("断线后自动尝试重连", isOn: $bluetooth.autoReconnect)
            Button("断开连接", role: .destructive) { bluetooth.disconnect() }
        } header: {
            Text("连接车辆")
        } footer: {
            Text("仅查找绑定车辆。自动重连最多连续尝试 5 次；关闭开关停止后续重试，取消当前连接请点“断开连接”。后台等待由 iOS 管理。")
        }
    }

    private var bindingSection: some View {
        Section {
            Label(bluetooth.bindingLoaded ? "已保存本机绑定" : "尚未导入车辆绑定",
                  systemImage: bluetooth.bindingLoaded ? "checkmark.shield" : "key")
            Button {
                isImporting = true
            } label: {
                Label(bluetooth.bindingLoaded ? "更换绑定文件" : "导入绑定文件", systemImage: "square.and.arrow.down")
            }
            .disabled(bluetooth.commandBusy)
            if bluetooth.bindingLoaded {
                Button("移除本机绑定", role: .destructive) { isConfirmingClear = true }
                    .disabled(bluetooth.commandBusy)
            }
            if let bindingMessage {
                Text(bindingMessage).font(.caption).foregroundStyle(.secondary)
            }
        } header: {
            Text("车辆绑定")
        } footer: {
            Text("支持 binding.json 或原 App 的 plist。绑定资料存入此 iPhone 的钥匙串；界面和诊断日志不显示密钥。")
        }
    }

    private var diagnosticsSection: some View {
        Section {
            DisclosureGroup("高级诊断") {
                if let selectedID = bluetooth.selectedID {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("选定设备标识").font(.caption).foregroundStyle(.secondary)
                        Text(selectedID.uuidString).font(.caption.monospaced()).textSelection(.enabled)
                    }
                }
                if bluetooth.services.isEmpty {
                    Text("连接后显示服务 UUID 和特征属性。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(bluetooth.services) { service in
                    DisclosureGroup {
                        ForEach(service.characteristics) { characteristic in
                            VStack(alignment: .leading, spacing: 5) {
                                Text(characteristic.uuid).font(.caption.monospaced()).textSelection(.enabled)
                                Text(characteristic.properties).font(.caption).foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 3)
                        }
                    } label: {
                        Text(service.uuid).font(.caption.monospaced())
                    }
                }
                Button {
                    prepareDiagnostics()
                } label: {
                    Label("生成诊断文件", systemImage: "doc.text")
                }
                if let exportURL {
                    ShareLink(item: exportURL) {
                        Label("分享诊断文件", systemImage: "square.and.arrow.up")
                    }
                    Text("文件为生成时的快照；需要最新状态时请重新生成。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let exportError { Text(exportError).foregroundStyle(.red) }
                ForEach(Array(bluetooth.logs.suffix(40).enumerated()), id: \.offset) { _, line in
                    Text(line).font(.caption2.monospaced()).textSelection(.enabled)
                }
            }
        } footer: {
            Text("诊断文件包含连接过程、操作结果和服务 UUID，不包含设备标识、账号资料、控车密钥或原始业务报文。")
        }
    }

    private func importBinding(_ result: Result<[URL], Error>) {
        do {
            guard let url = try result.get().first else { return }
            let accessGranted = url.startAccessingSecurityScopedResource()
            defer { if accessGranted { url.stopAccessingSecurityScopedResource() } }
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize
            if let size, size > BindingStore.maximumImportBytes { throw BindingStoreError.tooLarge }
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            try bluetooth.importBinding(data: data)
            bindingMessage = "绑定已安全保存，可查找并连接车辆。"
            exportURL = nil
        } catch {
            let cocoaError = error as NSError
            if cocoaError.domain == NSCocoaErrorDomain && cocoaError.code == NSUserCancelledError { return }
            bindingMessage = safeBindingError(error)
        }
    }

    private func safeBindingError(_ error: Error) -> String {
        if let bindingError = error as? BindingStoreError { return bindingError.localizedDescription }
        return "无法读取或保存绑定文件，请确认文件格式并重试。"
    }

    private func prepareDiagnostics() {
        do {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("VehicleBLE-Diagnostics", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = directory.appendingPathComponent("蓝牙连接诊断.txt")
            try bluetooth.exportDiagnostics().write(to: url, atomically: true, encoding: .utf8)
            exportURL = url
            exportError = nil
        } catch {
            exportURL = nil
            exportError = "生成诊断文件失败：\(error.localizedDescription)"
        }
    }
}
