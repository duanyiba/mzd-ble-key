import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @StateObject private var bluetooth = BLEController.shared
    @State private var exportURL: URL?
    @State private var exportError: String?
    @State private var isImporting = false
    @State private var isConfirmingClear = false
    @State private var bindingMessage: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label("本地蓝牙连接与门锁操作", systemImage: "key.fill")
                        .font(.headline)
                    Text("导入已绑定车辆的资料后，完成蓝牙鉴权才能开锁或上锁。首次使用请在车旁观察实际门锁状态。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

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
                        Button("移除本机绑定", role: .destructive) {
                            isConfirmingClear = true
                        }
                        .disabled(bluetooth.commandBusy)
                    }
                    if let bindingMessage {
                        Text(bindingMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("车辆绑定")
                } footer: {
                    Text("支持 binding.json 或原 App 的 plist。仅保留蓝牙密钥、设备标识及车辆角色，存入此 iPhone 的钥匙串；界面和诊断日志不显示密钥。")
                }

                Section {
                    Label(bluetooth.stateText, systemImage: "antenna.radiowaves.left.and.right")
                        .accessibilityLabel("连接状态：\(bluetooth.stateText)")
                    if let selectedID = bluetooth.selectedID {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("选定设备")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(selectedID.uuidString)
                                .font(.caption.monospaced())
                                .textSelection(.enabled)
                        }
                    }
                    Toggle("断线后自动尝试重连", isOn: $bluetooth.autoReconnect)
                    Button("断开连接", role: .destructive) {
                        bluetooth.disconnect()
                    }
                } header: {
                    Text("连接状态")
                } footer: {
                    Text("仅重连选定设备，最多连续尝试 5 次。关闭开关停止后续重试；取消当前连接请点“断开连接”。后台等待由 iOS 管理。")
                }

                Section {
                    Label(bluetooth.isAuthenticated ? "车辆鉴权已通过" : "等待车辆鉴权",
                          systemImage: bluetooth.isAuthenticated ? "checkmark.shield.fill" : "shield")
                    HStack(spacing: 16) {
                        Button {
                            bluetooth.sendLock(locked: false)
                        } label: {
                            Label("开锁", systemImage: "lock.open.fill")
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                        }
                        .buttonStyle(.borderedProminent)
                        Button {
                            bluetooth.sendLock(locked: true)
                        } label: {
                            Label("上锁", systemImage: "lock.fill")
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                        }
                        .buttonStyle(.bordered)
                    }
                    .disabled(!bluetooth.isAuthenticated || bluetooth.commandBusy)
                    if bluetooth.commandBusy {
                        HStack {
                            ProgressView()
                            Text("正在等待车辆响应…")
                                .font(.subheadline)
                        }
                    }
                    if !bluetooth.commandResult.isEmpty {
                        Text(bluetooth.commandResult)
                            .font(.subheadline)
                    }
                } header: {
                    Text("门锁")
                } footer: {
                    Text("指令被接收不等于门锁已完成动作，请以车辆实际状态为准。一次操作完成后才能再次发送。")
                }

                Section {
                    Button {
                        if bluetooth.isScanning {
                            bluetooth.stopScan()
                        } else {
                            bluetooth.startScan()
                        }
                    } label: {
                        HStack {
                            Label(bluetooth.isScanning ? "停止扫描" : "查找绑定车辆",
                                  systemImage: bluetooth.isScanning ? "stop.circle" : "magnifyingglass")
                            Spacer()
                            if bluetooth.isScanning {
                                ProgressView()
                            }
                        }
                    }
                    .disabled(!bluetooth.bindingLoaded || bluetooth.commandBusy)

                    if bluetooth.devices.isEmpty {
                        Text(bluetooth.isScanning ? "正在寻找绑定车辆的蓝牙广播…" : "尚未发现绑定车辆。请先导入绑定，再靠近车辆扫描。")
                            .foregroundStyle(.secondary)
                            .font(.subheadline)
                    }

                    ForEach(bluetooth.devices) { device in
                        Button {
                            bluetooth.connect(to: device.id)
                        } label: {
                            HStack(alignment: .top, spacing: 12) {
                                Image(systemName: device.id == bluetooth.selectedID ? "checkmark.circle.fill" : "wave.3.right")
                                    .foregroundStyle(.teal)
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(device.name)
                                        .font(.headline)
                                        .foregroundStyle(.primary)
                                    Text(device.id.uuidString)
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.7)
                                    Text("信号 \(device.rssi) dBm · 点按连接")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                        .disabled(bluetooth.commandBusy)
                    }
                } header: {
                    Text("匹配车辆 · \(bluetooth.devices.count)")
                } footer: {
                    Text("根据绑定设备标识筛选广播，连接后仍需完成车辆鉴权。扫描匹配和设备名称都不代表鉴权成功。")
                }

                Section("服务与特征") {
                    if bluetooth.services.isEmpty {
                        Text("连接后显示服务 UUID 和特征属性。")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(bluetooth.services, id: \.id) { service in
                        DisclosureGroup {
                            ForEach(service.characteristics, id: \.id) { characteristic in
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(characteristic.uuid)
                                        .font(.caption.monospaced())
                                        .textSelection(.enabled)
                                    Text(characteristic.properties)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.vertical, 3)
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(service.uuid)
                                    .font(.caption.monospaced())
                                    .textSelection(.enabled)
                                Text("\(service.characteristics.count) 个特征")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                Section {
                    Button {
                        prepareDiagnostics()
                    } label: {
                        Label("生成诊断文件", systemImage: "doc.text")
                    }
                    if let exportURL {
                        ShareLink(item: exportURL) {
                            Label("分享诊断文件", systemImage: "square.and.arrow.up")
                        }
                        Text("文件是点击生成时的快照；需要最新状态时请重新生成。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if let exportError {
                        Text(exportError)
                            .foregroundStyle(.red)
                    }
                    ForEach(Array(bluetooth.logs.suffix(40).enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.caption2.monospaced())
                            .textSelection(.enabled)
                    }
                } header: {
                    Text("诊断日志")
                } footer: {
                    Text("导出连接过程、操作结果和服务 UUID；不包含设备标识、账号资料、控车密钥或原始业务报文。")
                }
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
        }
    }

    private func importBinding(_ result: Result<[URL], Error>) {
        do {
            guard let url = try result.get().first else { return }
            let accessGranted = url.startAccessingSecurityScopedResource()
            defer {
                if accessGranted { url.stopAccessingSecurityScopedResource() }
            }
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize
            if let size, size > BindingStore.maximumImportBytes {
                throw BindingStoreError.tooLarge
            }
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
        if let bindingError = error as? BindingStoreError {
            return bindingError.localizedDescription
        }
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
