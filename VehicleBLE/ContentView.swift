import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @StateObject private var bluetooth = BLEController.shared
    @State private var exportURL: URL?
    @State private var exportError: String?
    @State private var isImporting = false
    @State private var isConfirmingClear = false
    @State private var isConfirmingCommand = false
    @State private var pendingCommand: VehicleCommand?
    @State private var bindingMessage: String?
    @State private var selectedEngineMinutes = 15
    @State private var isShowingSettings = false
    @State private var importAfterSettingsDismissal = false
    @State private var isShowingFeedback = false
    @State private var feedbackTitle = ""
    @State private var feedbackMessage = ""

    private let engineMinuteChoices = [5, 10, 15, 20, 25, 30, 35, 40]
    private let controlColumns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]

    private var isReady: Bool {
        bluetooth.connectionPhase == .ready && bluetooth.isAuthenticated
    }

    private var canSendCommand: Bool {
        isReady && bluetooth.vehicleControlsAllowed && !bluetooth.commandBusy
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 8) {
                    compactStatus
                    setupAction
                    controlGrid
                    durationMenu
                    if isReady && !bluetooth.engineStartAllowed {
                        Text(bluetooth.engineStartReason)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                    }
                    latestResult
                    Text("操作回包不等于动作完成，请核对车辆实际状态。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("蓝牙车钥匙")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { isShowingSettings = true } label: {
                        Label("设置", systemImage: "gearshape")
                    }
                }
            }
            .sheet(isPresented: $isShowingSettings, onDismiss: settingsDismissed) {
                settingsView
            }
            .fileImporter(isPresented: $isImporting,
                          allowedContentTypes: [.item],
                          allowsMultipleSelection: false) { result in
                importBinding(result)
            }
            .alert(feedbackTitle, isPresented: $isShowingFeedback) {
                Button("好", role: .cancel) {}
            } message: {
                Text(feedbackMessage)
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

    private var compactStatus: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(connectionHeadline, systemImage: isReady ? "checkmark.circle.fill" : "antenna.radiowaves.left.and.right")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(connectionColor)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
            HStack(spacing: 6) {
                statusIndicator("手机", value: bluetooth.bluetoothPoweredOn ? "蓝牙已开" : "蓝牙未就绪",
                                color: bluetooth.bluetoothPoweredOn ? .blue : .gray)
                statusIndicator("车辆", value: vehicleConnectionText,
                                color: bluetooth.isConnected ? .blue : .gray)
                statusIndicator("鉴权", value: authenticationText, color: isReady ? .green : .gray)
            }
            if isReady && !bluetooth.vehicleControlsAllowed {
                Text(bluetooth.vehicleControlRestriction)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
    }

    @ViewBuilder
    private var setupAction: some View {
        if !bluetooth.bindingLoaded {
            Button { beginImport() } label: {
                Label("导入车辆绑定文件", systemImage: "square.and.arrow.down")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(bluetooth.commandBusy)
        } else if !bluetooth.isConnected {
            Button { isShowingSettings = true } label: {
                Label("连接车辆", systemImage: "antenna.radiowaves.left.and.right")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(bluetooth.commandBusy)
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

    private func statusIndicator(_ title: String, value: String, color: Color) -> some View {
        Text("\(title) · \(value)")
        .font(.caption2)
        .foregroundStyle(color)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    private var controlGrid: some View {
        LazyVGrid(columns: controlColumns, spacing: 8) {
            commandButton(.unlock)
            commandButton(.lock)
            commandButton(.startEngine)
            commandButton(.stopEngine)
            commandButton(.openWindows)
            commandButton(.closeWindows)
            commandButton(.openTrunk)
            Button { bluetooth.refreshVehicleStatus() } label: {
                controlLabel("刷新状态", image: "arrow.clockwise", enabled: isReady && !bluetooth.commandBusy)
            }
            .buttonStyle(.plain)
            .disabled(!isReady || bluetooth.commandBusy)
            .accessibilityLabel("刷新车辆状态")
            .accessibilityHint("重新连接并读取状态，不执行车辆操作")
        }
    }

    private var durationMenu: some View {
        HStack {
            Text("启动时长").font(.subheadline)
            Spacer()
            Picker("启动运行时长", selection: $selectedEngineMinutes) {
                ForEach(engineMinuteChoices, id: \.self) { minutes in
                    Text("\(minutes) 分钟").tag(minutes)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .disabled(bluetooth.commandBusy)
        }
    }

    private var latestResult: some View {
        Button {
            showFeedback("最近操作", message: bluetooth.commandResult)
        } label: {
            HStack(spacing: 8) {
                if bluetooth.commandBusy { ProgressView().controlSize(.small) }
                else { Image(systemName: "clock").foregroundStyle(.secondary) }
                Text(bluetooth.commandBusy ? "正在等待车辆响应…" : bluetooth.commandResult)
                    .font(.caption)
                    .foregroundStyle(.primary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
            }
            .padding(10)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("最近操作：\(bluetooth.commandResult)")
        .accessibilityHint("点按查看完整结果")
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
            controlLabel(command.title, image: command.systemImage, enabled: isCommandEnabled(command))
        }
        .buttonStyle(.plain)
        .disabled(!isCommandEnabled(command))
    }

    private func controlLabel(_ title: String, image: String, enabled: Bool) -> some View {
        Label(title, systemImage: image)
            .font(.subheadline.weight(.semibold))
            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: 52)
            .foregroundStyle(enabled ? Color.blue : Color.secondary)
            .background(enabled ? Color.blue.opacity(0.12) : Color.gray.opacity(0.08),
                        in: RoundedRectangle(cornerRadius: 12))
            .contentShape(RoundedRectangle(cornerRadius: 12))
    }

    private func isCommandEnabled(_ command: VehicleCommand) -> Bool {
        canSendCommand && (command != .startEngine || bluetooth.engineStartAllowed)
    }

    private var settingsView: some View {
        NavigationStack {
            List {
                Section("当前状态") {
                    Label(connectionHeadline, systemImage: "antenna.radiowaves.left.and.right")
                        .foregroundStyle(connectionColor)
                    Text(bluetooth.stateText).font(.subheadline)
                    if !bluetooth.vehicleControlsAllowed {
                        Text(bluetooth.vehicleControlRestriction).font(.caption).foregroundStyle(.secondary)
                    }
                    if !bluetooth.engineStartAllowed {
                        Text(bluetooth.engineStartReason).font(.caption).foregroundStyle(.secondary)
                    }
                }
                connectionSection
                bindingSection
                diagnosticsSection
            }
            .navigationTitle("连接与设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { isShowingSettings = false }
                }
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
        }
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
                beginImport()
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
            let resource = try url.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey])
            if resource.isDirectory == true { throw BindingStoreError.invalidDocument }
            if let size = resource.fileSize, size > BindingStore.maximumImportBytes {
                throw BindingStoreError.tooLarge
            }
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            try bluetooth.importBinding(data: data)
            bindingMessage = "绑定已安全保存，可查找并连接车辆。"
            exportURL = nil
            showFeedback("导入成功", message: "绑定已保存到本机。请靠近车辆，点击“连接车辆”。")
        } catch {
            let cocoaError = error as NSError
            if cocoaError.domain == NSCocoaErrorDomain && cocoaError.code == NSUserCancelledError { return }
            bindingMessage = safeBindingError(error)
            showFeedback("导入失败", message: safeBindingError(error))
        }
    }

    private func beginImport() {
        if isShowingSettings {
            importAfterSettingsDismissal = true
            isShowingSettings = false
        } else {
            isImporting = true
        }
    }

    private func settingsDismissed() {
        if importAfterSettingsDismissal {
            importAfterSettingsDismissal = false
            isImporting = true
        }
    }

    private func showFeedback(_ title: String, message: String) {
        feedbackTitle = title
        feedbackMessage = message
        isShowingFeedback = true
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
