import SwiftUI
import UniformTypeIdentifiers
import UIKit
import AppIntents

struct ContentView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var scheme
    @ScaledMetric(relativeTo: .subheadline) private var controlIconSize: CGFloat = 21
    @ScaledMetric(relativeTo: .subheadline) private var controlIconSlot: CGFloat = 28
    @ScaledMetric(relativeTo: .subheadline) private var statusIconSize: CGFloat = 16
    @ScaledMetric(relativeTo: .subheadline) private var statusIconSlot: CGFloat = 20
    @ScaledMetric(relativeTo: .body) private var actionIconSize: CGFloat = 18
    @ScaledMetric(relativeTo: .body) private var actionIconSlot: CGFloat = 24
    @ScaledMetric(relativeTo: .caption) private var resultIconSize: CGFloat = 16
    @ScaledMetric(relativeTo: .caption) private var resultIconSlot: CGFloat = 20
    @StateObject private var bluetooth = BLEController.shared
    @StateObject private var backgroundFeedback = BackgroundActionFeedbackStore.shared
    @State private var exportURL: URL?
    @State private var exportError: String?
    @State private var isConfirmingClear = false
    @State private var isConfirmingCommand = false
    @State private var pendingCommand: VehicleCommand?
    @State private var pendingWidgetRoute: VehicleWidgetRoute?
    @State private var bindingMessage: String?
    @State private var selectedEngineMinutes = 15
    @State private var activeSheet: BindingPresentation?
    @State private var queuedSheet: BindingPresentation?
    @State private var pendingImport: PendingBindingImport?
    @State private var pastedBinding = ""
    @State private var pasteError: String?
    @State private var isShowingFeedback = false
    @State private var feedbackTitle = ""
    @State private var feedbackMessage = ""
    @State private var doorFeedback: DoorFeedback?
    @State private var choosingDoorCommand = false
    private let engineMinuteChoices = [5, 10, 15, 20, 25, 30, 35, 40]
    private var accentInk: Color {
        scheme == .dark ? Color(red: 0.49, green: 0.90, blue: 1)
                        : Color(red: 0.01, green: 0.32, blue: 0.52)
    }

    private var isReady: Bool {
        bluetooth.connectionPhase == .ready && bluetooth.isAuthenticated
    }

    private var canSendCommand: Bool {
        isReady && bluetooth.vehicleControlsAllowed && !vehicleOperationBusy
    }

    private var vehicleOperationBusy: Bool {
        bluetooth.commandBusy || bluetooth.backgroundActionInProgress
    }

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                let layout = KeyLayout(height: geometry.size.height,
                                       setup: !bluetooth.bindingLoaded || !bluetooth.isConnected,
                                       warning: showStartHint, shortcut: pendingWidgetRoute != nil,
                                       enlarged: dynamicTypeSize > .large)
                ScrollView {
                    VStack(spacing: 10) {
                        if layout.carHeight > 0 {
                            vehiclePreview(height: layout.carHeight)
                        }
                        compactStatus
                        widgetShortcutPanel
                        setupAction
                        controlGrid(rowHeight: layout.rowHeight)
                        VStack(spacing: 0) {
                            durationMenu
                            if showStartHint {
                                Text(bluetooth.engineStartReason)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.bottom, 7)
                            }
                            Divider()
                            latestResult
                        }
                        .padding(.horizontal, 16)
                        .modifier(DashboardSurface())
                        Text("动画和回包仅供参考，请核对车辆实际状态。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                    .padding(.bottom, 10)
                }
            }
            .background { KeyBackdrop() }
            .navigationTitle("Mazda CX-5")
            .navigationBarTitleDisplayMode(.inline)
            // The system can infer the wrong bar style over a custom gradient
            // after an appearance switch. Keep a faint, visible background so
            // the navigation and status bars both apply the requested scheme.
            .toolbarBackground((scheme == .dark ? Color.black : Color.white).opacity(0.06), for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(scheme, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 1) {
                        Text("Mazda CX-5").font(.headline.weight(.bold))
                            .foregroundStyle(scheme == .dark ? Color.white : Color.black)
                        Text("2018  ·  蓝牙车钥匙").font(.caption2.weight(.medium))
                            .foregroundStyle((scheme == .dark ? Color.white : Color.black).opacity(0.74))
                    }
                    .dynamicTypeSize(...DynamicTypeSize.xLarge)
                    .accessibilityElement(children: .combine)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { activeSheet = .settings } label: {
                        Image(systemName: "gearshape")
                            .font(.system(size: actionIconSize, weight: .semibold))
                            .foregroundStyle(accentInk)
                    }
                    .tint(accentInk)
                    .accessibilityLabel("设置")
                }
            }
            .onChange(of: scenePhase) { phase in
                if phase != .active {
                    doorFeedback = nil
                    choosingDoorCommand = false
                }
            }
            .onChange(of: isReady) { ready in
                if !ready { doorFeedback = nil }
            }
            .onOpenURL(perform: handleWidgetURL)
            .task {
                if #available(iOS 17.0, *) {
                    VehicleAppShortcuts.updateAppShortcutParameters()
                }
            }
            .sheet(item: $activeSheet, onDismiss: sheetDismissed) { presentation in
                sheetContent(presentation)
            }
            .alert(feedbackTitle, isPresented: $isShowingFeedback) {
                Button("好", role: .cancel) {}
            } message: {
                Text(feedbackMessage)
            }
            .confirmationDialog(pendingCommand?.title ?? "确认操作", isPresented: $isConfirmingCommand,
                                titleVisibility: .visible, presenting: pendingCommand) { command in
                Button("确认\(command.title)") {
                    guard UIApplication.shared.applicationState == .active,
                          isCommandEnabled(command) else { pendingCommand = nil; return }
                    if command == .startEngine {
                        bluetooth.sendCommand(command, engineDuration: UInt8(selectedEngineMinutes))
                    } else {
                        bluetooth.sendCommand(command)
                    }
                    pendingCommand = nil
                    pendingWidgetRoute = nil
                }
                Button("取消", role: .cancel) {
                    pendingCommand = nil
                    pendingWidgetRoute = nil
                }
            } message: { command in
                if command == .startEngine {
                    Text("请求启动，设置时长 \(selectedEngineMinutes) 分钟。请确认车辆已上锁、处于停车挡且不在维修中，并确保所在位置通风。")
                } else if command == .stopEngine {
                    Text("请确认车辆已安全停稳，再停止发动机。")
                } else if command == .openTrunk {
                    Text("请确认车辆和后备箱周围安全。此命令切换后备箱状态，实际开关能力由车辆决定。")
                } else {
                    Text("请确认现在对当前车辆执行\(command.title)。收到回包后仍需核对车辆实际状态。")
                }
            }
        }
    }

    private var showStartHint: Bool {
        isReady && bluetooth.vehicleControlsAllowed && !bluetooth.engineStartAllowed
    }

    private func vehiclePreview(height: CGFloat) -> some View {
        GeometryReader { area in
            let artWidth = min(area.size.width, height * 2)
            let artHeight = artWidth / 2
            ZStack {
                Ellipse()
                    .fill(Color.black.opacity(scheme == .dark ? 0.40 : 0.17))
                    .frame(width: artWidth * 0.87, height: artHeight * 0.10)
                    .blur(radius: 7)
                    .offset(y: artHeight * 0.382)
                    .accessibilityHidden(true)
                Image("SoulRedCX5")
                    .resizable()
                    .scaledToFit()
                    .frame(width: artWidth, height: artHeight)
                    .accessibilityHidden(true)
                // The source cutout is 2:1. Anchor the control at the front door
                // handle, accounting for any horizontal or vertical letterboxing.
                ZStack {
                    if let feedback = doorFeedback {
                        DoorRequestView(unlocking: feedback.unlocking)
                            .id(feedback.id)
                            .task(id: feedback.id) {
                                try? await Task.sleep(nanoseconds: 1_350_000_000)
                                if !Task.isCancelled, doorFeedback?.id == feedback.id {
                                    doorFeedback = nil
                                }
                            }
                    } else {
                        doorMenu
                    }
                }
                .offset(x: artWidth * 0.26, y: -artHeight * 0.10)
            }
            .frame(width: area.size.width, height: height)
        }
        .frame(height: height)
    }

    private var doorMenu: some View {
        Button { choosingDoorCommand = true } label: {
            Image(systemName: "key.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 33, height: 33)
                .background(.black.opacity(0.52), in: Circle())
                .overlay { Circle().strokeBorder(.white.opacity(0.82), lineWidth: 1.3) }
                .shadow(color: .black.opacity(0.20), radius: 4, y: 2)
                .frame(width: 68, height: 58)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("车门操作")
        .accessibilityHint("选择开锁或上锁")
        .accessibilityIdentifier("vehicle-door-menu")
        .confirmationDialog("车门操作", isPresented: $choosingDoorCommand, titleVisibility: .visible) {
            Button("开锁") { requestDoor(.unlock) }.disabled(!canSendCommand)
            Button("上锁") { requestDoor(.lock) }.disabled(!canSendCommand)
            Button("取消", role: .cancel) {}
        } message: {
            if !canSendCommand {
                Text(vehicleOperationBusy ? "正在处理其他操作" :
                        (isReady ? bluetooth.vehicleControlRestriction : "请先连接车辆并完成鉴权"))
            } else {
                Text("选择后发送一次请求，请核对车辆实际状态。")
            }
        }
    }

    private func requestDoor(_ command: VehicleCommand) {
        guard command == .lock || command == .unlock,
              UIApplication.shared.applicationState == .active, isCommandEnabled(command) else { return }
        pendingWidgetRoute = nil
        bluetooth.sendCommand(command)
        // Transient request feedback only. Neither a response nor this animation
        // tells us the physical lock position. Never infer the next command.
        if bluetooth.commandBusy {
            doorFeedback = DoorFeedback(unlocking: command == .unlock)
        }
    }

    private var compactStatus: some View {
        Button { showFeedback("连接状态", message: bluetooth.stateText) } label: {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    Image(systemName: isReady ? "checkmark.shield.fill" : "antenna.radiowaves.left.and.right")
                        .font(.system(size: statusIconSize, weight: .semibold))
                        .frame(width: statusIconSlot)
                        .foregroundStyle(connectionColor)
                        .accessibilityHidden(true)
                    Text(connectionHeadline)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "info.circle").font(.subheadline).foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                let direction = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                    : AnyLayout(HStackLayout(spacing: 4))
                direction {
                    statusIndicator("手机", value: bluetooth.bluetoothPoweredOn ? "蓝牙已开" : "未就绪",
                                    active: bluetooth.bluetoothPoweredOn)
                    statusIndicator("车辆", value: vehicleConnectionText, active: bluetooth.isConnected)
                    statusIndicator("鉴权", value: authenticationText, active: isReady)
                }
                if isReady && !bluetooth.vehicleControlsAllowed && connectionHeadline != bluetooth.vehicleControlRestriction {
                    Text(bluetooth.vehicleControlRestriction).font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 15)
            .padding(.vertical, 12)
            .modifier(DashboardSurface())
            .contentShape(RoundedRectangle(cornerRadius: 23))
        }
        .buttonStyle(.plain)
        .accessibilityHint("查看完整连接状态")
    }

    @ViewBuilder
    private var setupAction: some View {
        if !bluetooth.bindingLoaded {
            Button { beginImport() } label: {
                actionLabel("导入车辆绑定文件", image: "square.and.arrow.down")
                    .frame(maxWidth: .infinity)
            }
            .modifier(SetupActionStyle())
            .disabled(vehicleOperationBusy)
        } else if !bluetooth.isConnected {
            Button { activeSheet = .settings } label: {
                actionLabel("连接车辆", image: "antenna.radiowaves.left.and.right")
                    .frame(maxWidth: .infinity)
            }
            .modifier(SetupActionStyle())
            .disabled(vehicleOperationBusy)
        }
    }

    private func actionLabel(_ title: String, image: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: image)
                .font(.system(size: actionIconSize, weight: .semibold))
                .frame(width: actionIconSlot)
                .accessibilityHidden(true)
            Text(title)
        }
    }

    private var connectionHeadline: String {
        bluetooth.stateText
    }

    private var connectionColor: Color {
        if isReady { return bluetooth.vehicleControlsAllowed ? .green : .blue }
        if bluetooth.isConnected { return .blue }
        if bluetooth.connectionPhase == .unavailable { return .red }
        if bluetooth.connectionPhase == .disconnected { return .orange }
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
        switch bluetooth.connectionPhase {
        case .authenticating: return "进行中"
        case .disconnected, .unavailable: return "未完成"
        default: return "待开始"
        }
    }

    private func statusIndicator(_ title: String, value: String, active: Bool) -> some View {
        HStack(spacing: 5) {
            Circle().fill(active ? accentInk : Color.secondary.opacity(0.64))
                .frame(width: 6, height: 6).accessibilityHidden(true)
            Text(title).foregroundStyle(.secondary)
            Text(value).foregroundStyle(active ? accentInk : Color.primary)
        }
        .font(.caption.weight(.medium))
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var widgetShortcutPanel: some View {
        if let route = pendingWidgetRoute {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("小组件快捷操作").font(.subheadline.weight(.semibold))
                    Spacer()
                    Button("取消") {
                        pendingWidgetRoute = nil
                        pendingCommand = nil
                    }
                    .font(.subheadline)
                    .accessibilityIdentifier("widget-shortcut-cancel")
                }
                if case .action(let action) = route {
                    Button("确认\(action.title)") { confirmWidgetAction(action) }
                        .buttonStyle(.borderedProminent)
                        .disabled(!canSendCommand)
                        .accessibilityIdentifier("widget-confirm-command")
                } else {
                    HStack {
                        ForEach(VehicleWidgetAction.allCases, id: \.self) { action in
                            Button(action.title) { pendingWidgetRoute = .action(action) }
                                .buttonStyle(.bordered)
                                .accessibilityIdentifier("widget-shortcut-" + action.rawValue)
                        }
                    }
                }
                Text(widgetShortcutExplanation)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .modifier(DashboardSurface())
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("widget-shortcut-panel")
        }
    }

    private var widgetShortcutExplanation: String {
        if !bluetooth.bindingLoaded { return "请先导入车辆资料；尚未发送操作。" }
        if vehicleOperationBusy { return "请等待当前操作结束，再确认；不会自动发送。" }
        if canSendCommand {
            if pendingWidgetRoute == .action(.trunk) {
                return "确认周围安全后操作；命令切换后备箱状态，具体能力由车辆决定。"
            }
            return "请核对车辆；点击确认后发送一次操作。"
        }
        if !isReady && !bluetooth.autoConnectOnOpen { return "自动连接已关闭，请先在设置中连接车辆。" }
        if isReady { return bluetooth.vehicleControlRestriction }
        return "等待连接与车辆鉴权完成；不会自动发送操作。"
    }

    private func handleWidgetURL(_ url: URL) {
        guard let route = VehicleWidgetRoute.parse(url) else { return }
        // A deep link is navigation only. No command is queued for automatic delivery.
        pendingWidgetRoute = route
        pendingCommand = nil
        isConfirmingCommand = false
        isShowingFeedback = false
        if activeSheet == .settings { activeSheet = nil }
    }

    private func confirmWidgetAction(_ action: VehicleWidgetAction) {
        let command: VehicleCommand
        switch action {
        case .unlock: command = .unlock
        case .lock: command = .lock
        case .trunk: command = .openTrunk
        }
        guard UIApplication.shared.applicationState == .active,
              pendingWidgetRoute == .action(action), isCommandEnabled(command) else { return }
        // This explicitly labelled card button is the confirmation. Opening a URL never sends.
        pendingWidgetRoute = nil
        pendingCommand = nil
        if command == .unlock || command == .lock {
            requestDoor(command)
        } else {
            bluetooth.sendCommand(command)
        }
    }

    private func controlGrid(rowHeight: CGFloat) -> some View {
        let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
        return LazyVGrid(columns: columns, spacing: 10) {
            commandButton(.unlock, rowHeight: rowHeight)
            commandButton(.lock, rowHeight: rowHeight)
            commandButton(.startEngine, rowHeight: rowHeight)
            commandButton(.stopEngine, rowHeight: rowHeight)
            commandButton(.openWindows, rowHeight: rowHeight)
            commandButton(.closeWindows, rowHeight: rowHeight)
            commandButton(.openTrunk, rowHeight: rowHeight)
            Button { bluetooth.refreshVehicleStatus() } label: {
                controlLabel("刷新状态", image: "arrow.clockwise", enabled: isReady && !vehicleOperationBusy,
                             rowHeight: rowHeight)
            }
            .buttonStyle(VehicleControlButtonStyle())
            .disabled(!isReady || vehicleOperationBusy)
            .accessibilityIdentifier("home-command-refresh")
            .accessibilityLabel("刷新车辆状态")
            .accessibilityHint("重新连接并读取状态，不执行车辆操作")
        }
        .modifier(KeyGlassGroup())
    }

    private var durationMenu: some View {
        HStack {
            Image(systemName: "timer").frame(width: resultIconSlot).foregroundStyle(accentInk)
                .accessibilityHidden(true)
            Text("启动时长").font(.subheadline.weight(.medium))
            Spacer()
            Picker("启动运行时长", selection: $selectedEngineMinutes) {
                ForEach(engineMinuteChoices, id: \.self) { minutes in
                    Text("\(minutes) 分钟").tag(minutes)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .tint(accentInk)
            .disabled(vehicleOperationBusy)
        }
        .frame(minHeight: 44)
    }

    private var latestResult: some View {
        Button {
            showFeedback("最近操作", message: bluetooth.commandResult)
        } label: {
            HStack(spacing: 8) {
                if vehicleOperationBusy {
                    ProgressView().controlSize(.small).frame(width: resultIconSlot)
                } else {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: resultIconSize, weight: .regular))
                        .frame(width: resultIconSlot)
                        .foregroundStyle(accentInk)
                        .accessibilityHidden(true)
                }
                Text(vehicleOperationBusy ? "正在等待车辆响应…" : bluetooth.commandResult)
                    .font(.footnote)
                    .foregroundStyle(.primary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.system(size: resultIconSize * 0.75, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("home-latest-operation")
        .accessibilityLabel("最近操作：\(bluetooth.commandResult)")
        .accessibilityHint("点按查看完整结果")
    }

    private func commandButton(_ command: VehicleCommand, rowHeight: CGFloat) -> some View {
        Button {
            guard isCommandEnabled(command) else { return }
            pendingWidgetRoute = nil
            if command == .unlock || command == .lock {
                requestDoor(command)
            } else if command.requiresConfirmation {
                pendingCommand = command
                isConfirmingCommand = true
            } else {
                bluetooth.sendCommand(command)
            }
        } label: {
            controlLabel(command.title, image: command.systemImage, enabled: isCommandEnabled(command),
                         rowHeight: rowHeight, primary: command == .unlock || command == .lock)
        }
        .buttonStyle(VehicleControlButtonStyle())
        .disabled(!isCommandEnabled(command))
        .accessibilityLabel(command.title)
        .accessibilityIdentifier("home-command-" + command.rawValue)
    }

    private func controlLabel(_ title: String, image: String, enabled: Bool,
                              rowHeight: CGFloat, primary: Bool = false) -> some View {
        let stacked = rowHeight >= 64 && dynamicTypeSize <= .large
        let layout = stacked ? AnyLayout(VStackLayout(spacing: 5)) : AnyLayout(HStackLayout(spacing: 9))
        return layout {
            Image(systemName: image)
                .font(.system(size: controlIconSize + (primary ? 2 : 0), weight: .medium))
                .frame(width: controlIconSlot)
                .foregroundStyle(enabled ? (primary ? Color.white : accentInk) : Color.primary.opacity(0.60))
                .accessibilityHidden(true)
            Text(title)
                .foregroundStyle(enabled ? (primary ? Color.white : Color.primary) : Color.primary.opacity(0.62))
        }
            .font(primary ? .body.weight(.semibold) : .subheadline.weight(.medium))
            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: rowHeight)
            .contentShape(RoundedRectangle(cornerRadius: 23, style: .continuous))
            .modifier(KeyGlassButton(enabled: enabled, primary: primary))
    }

    private func isCommandEnabled(_ command: VehicleCommand) -> Bool {
        canSendCommand && (command != .startEngine || bluetooth.engineStartAllowed)
    }

    @ViewBuilder
    private func sheetContent(_ presentation: BindingPresentation) -> some View {
        switch presentation {
        case .settings:
            settingsView
        case .importOptions:
            importOptionsView
        case .document:
            BindingDocumentPicker { selection in
                switch selection {
                case .selected(let url): pendingImport = .file(url)
                case .invalid: pendingImport = .invalid
                case .cancelled: pendingImport = nil
                }
                activeSheet = nil
            }
        case .paste:
            pasteBindingView
        }
    }

    private var importOptionsView: some View {
        NavigationStack {
            List {
                Section {
                    Button { requestSheet(.document) } label: {
                        Label("选择文件", systemImage: "doc")
                    }
                    .accessibilityIdentifier("binding-import-file")
                    Button { requestSheet(.paste) } label: {
                        Label("粘贴绑定内容", systemImage: "doc.on.clipboard")
                    }
                    .accessibilityIdentifier("binding-import-paste")
                } footer: {
                    Text("支持 binding.json 或原 App 的 plist。文件无法打开时，可改为粘贴 JSON 或 XML 内容。")
                }
            }
            .scrollContentBackground(.hidden)
            .background { KeyBackdrop() }
            .navigationTitle("导入车辆绑定")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { activeSheet = nil }
                }
            }
        }
    }

    private var pasteBindingView: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("长按此处，选择粘贴", text: $pastedBinding)
                        .textContentType(nil)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                        .privacySensitive()
                        .submitLabel(.done)
                        .onSubmit(submitPastedBinding)
                        .accessibilityIdentifier("binding-paste-input")
                    Text(pastedBinding.isEmpty ? "尚未粘贴内容" : "已输入绑定内容，点击导入")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let pasteError {
                        Text(pasteError).font(.caption).foregroundStyle(.red)
                    }
                    Button("导入绑定") { submitPastedBinding() }
                        .disabled(pastedBinding.isEmpty || vehicleOperationBusy)
                        .accessibilityIdentifier("binding-paste-submit")
                } header: {
                    Text("粘贴完整 JSON 或 XML")
                } footer: {
                    Text("请先在文件中复制内容，再由你手动粘贴。输入以圆点保护，不会自动读取剪贴板。关闭此页面后清空输入。")
                }
            }
            .scrollContentBackground(.hidden)
            .background { KeyBackdrop() }
            .navigationTitle("粘贴绑定内容")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        pastedBinding = ""
                        pasteError = nil
                        activeSheet = nil
                    }
                }
            }
            .onChange(of: pastedBinding) { value in
                if value.utf8.count > BindingStore.maximumImportBytes {
                    pastedBinding = ""
                    pasteError = BindingStoreError.tooLarge.localizedDescription
                } else if !value.isEmpty {
                    pasteError = nil
                }
            }
            .onDisappear {
                pastedBinding = ""
            }
        }
    }

    private var settingsView: some View {
        NavigationStack {
            List {
                Section("当前状态") {
                    Label(connectionHeadline, systemImage: "antenna.radiowaves.left.and.right")
                        .foregroundStyle(connectionColor)
                    if !bluetooth.vehicleControlsAllowed {
                        Text(bluetooth.vehicleControlRestriction).font(.caption).foregroundStyle(.secondary)
                    }
                    if !bluetooth.engineStartAllowed {
                        Text(bluetooth.engineStartReason).font(.caption).foregroundStyle(.secondary)
                    }
                }
                backgroundWidgetSection
                connectionSection
                bindingSection
                diagnosticsSection
                Section("App 版本") {
                    Text(appVersion).font(.subheadline)
                }
            }
            .scrollContentBackground(.hidden)
            .background { KeyBackdrop() }
            .navigationTitle("连接与设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { activeSheet = nil }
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

    private var backgroundWidgetSection: some View {
        Section {
            Text(backgroundFeedback.lastResultText)
                .font(.subheadline)
                .accessibilityIdentifier("widget-background-last-result")
            if let date = backgroundFeedback.lastResultDate {
                Text(date.formatted(date: .abbreviated, time: .standard))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Button("允许操作结果通知") {
                Task { await backgroundFeedback.requestNotifications() }
            }
            .disabled(backgroundFeedback.requestingNotifications)
            .accessibilityIdentifier("widget-background-notification-permission")
            Text(backgroundFeedback.notificationStatus)
                .font(.caption).foregroundStyle(.secondary)
        } header: {
            Text("小组件与快捷指令")
        } footer: {
            Text("小组件或快捷指令直接请求一次操作，不打开 App、不再次确认。先在 App 成功连接过车辆，才可用记住的车辆后台连接；结果不等于车辆动作完成。")
        }
        .task { await backgroundFeedback.refreshNotificationStatus() }
    }

    private var connectionSection: some View {
        Section {
            Button {
                if bluetooth.isScanning { bluetooth.stopScan() }
                else { bluetooth.startScan() }
            } label: {
                HStack {
                    Label(bluetooth.isReleasingConnection ? "等待连接释放" : (bluetooth.isScanning ? "停止扫描" : "查找绑定车辆"),
                          systemImage: bluetooth.isScanning ? "stop.circle" : "magnifyingglass")
                    Spacer()
                    if bluetooth.isScanning { ProgressView() }
                }
            }
            .disabled(!canChangeScan)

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
                .disabled(vehicleOperationBusy)
            }
            Toggle("打开 App 自动连接", isOn: $bluetooth.autoConnectOnOpen)
                .accessibilityIdentifier("auto-connect-on-open")
            Toggle("断线后自动尝试重连", isOn: $bluetooth.autoReconnect)
            Button("断开连接", role: .destructive) { bluetooth.disconnect() }
        } header: {
            Text("连接车辆")
        } footer: {
            Text("开启自动连接后，打开或切回 App 时优先连接记住的车辆，失败再查找，最多查找 12 秒。主动断开后本次停止，下次打开再尝试。\n断线重连最多连续尝试 5 次；关闭开关停止后续重试。后台等待由 iOS 管理。")
        }
    }

    private var canChangeScan: Bool {
        guard bluetooth.bindingLoaded, bluetooth.bluetoothPoweredOn, !vehicleOperationBusy,
              !bluetooth.isReleasingConnection, !bluetooth.isConnected else { return false }
        return ![.connecting, .reconnecting, .discovering, .subscribing, .authenticating, .ready]
            .contains(bluetooth.connectionPhase)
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
            .disabled(vehicleOperationBusy)
            if bluetooth.bindingLoaded {
                Button("移除本机绑定", role: .destructive) { isConfirmingClear = true }
                    .disabled(vehicleOperationBusy)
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

    private func importCopiedFile(_ url: URL) {
        do {
            let accessGranted = url.startAccessingSecurityScopedResource()
            defer {
                removeSandboxedPickerCopy(url)
                if accessGranted { url.stopAccessingSecurityScopedResource() }
            }
            let resource = try url.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey])
            if resource.isDirectory == true { throw BindingStoreError.invalidDocument }
            if let size = resource.fileSize, size > BindingStore.maximumImportBytes {
                throw BindingStoreError.tooLarge
            }
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            var data = Data()
            while data.count <= BindingStore.maximumImportBytes {
                let remaining = BindingStore.maximumImportBytes + 1 - data.count
                guard let part = try handle.read(upToCount: remaining), !part.isEmpty else { break }
                data.append(part)
            }
            guard data.count <= BindingStore.maximumImportBytes else { throw BindingStoreError.tooLarge }
            try saveImportedData(data)
        } catch {
            reportImportFailure(error)
        }
    }

    /// Only an asCopy picker result in this app's temporary/Inbox folders is eligible.
    private func removeSandboxedPickerCopy(_ url: URL) {
        guard url.isFileURL else { return }
        let manager = FileManager.default
        let candidate = url.standardizedFileURL.resolvingSymlinksInPath()
        var allowedRoots = [manager.temporaryDirectory]
        if let documents = manager.urls(for: .documentDirectory, in: .userDomainMask).first {
            allowedRoots.append(documents.appendingPathComponent("Inbox", isDirectory: true))
        }
        let isWithinAllowedRoot = allowedRoots.contains { root in
            let resolved = root.standardizedFileURL.resolvingSymlinksInPath().path
            let prefix = resolved.hasSuffix("/") ? resolved : resolved + "/"
            return candidate.path.hasPrefix(prefix)
        }
        guard isWithinAllowedRoot,
              let values = try? candidate.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey]),
              values.isRegularFile == true, values.isDirectory != true else { return }
        try? manager.removeItem(at: candidate)
    }

    private var appVersion: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
        return "\(version)(\(build))"
    }

    private func beginImport() {
        pastedBinding = ""
        pasteError = nil
        pendingImport = nil
        requestSheet(.importOptions)
    }

    private func requestSheet(_ next: BindingPresentation) {
        guard !vehicleOperationBusy else { return }
        if activeSheet != nil {
            queuedSheet = next
            activeSheet = nil
        } else {
            activeSheet = next
        }
    }

    private func sheetDismissed() {
        pastedBinding = ""
        pasteError = nil
        if let completed = pendingImport {
            pendingImport = nil
            switch completed {
            case .file(let url): importCopiedFile(url)
            case .data(let data):
                do { try saveImportedData(data) }
                catch { reportImportFailure(error) }
            case .invalid: reportImportFailure(BindingStoreError.invalidDocument)
            }
        } else if let next = queuedSheet {
            queuedSheet = nil
            activeSheet = next
        }
    }

    private func submitPastedBinding() {
        guard !pastedBinding.isEmpty, !vehicleOperationBusy else { return }
        guard pastedBinding.utf8.count <= BindingStore.maximumImportBytes else {
            pastedBinding = ""
            pasteError = BindingStoreError.tooLarge.localizedDescription
            return
        }
        pendingImport = .data(Data(pastedBinding.utf8))
        pastedBinding = ""
        pasteError = nil
        activeSheet = nil
    }

    private func saveImportedData(_ data: Data) throws {
        guard data.count <= BindingStore.maximumImportBytes else { throw BindingStoreError.tooLarge }
        try bluetooth.importBinding(data: data)
        bindingMessage = "绑定已安全保存，可查找并连接车辆。"
        exportURL = nil
        showFeedback("导入成功", message: "绑定已保存到本机。请靠近车辆，点击“连接车辆”。")
    }

    private func reportImportFailure(_ error: Error) {
        bindingMessage = safeBindingError(error)
        showFeedback("导入失败", message: safeBindingError(error))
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

// Reserve space for the status, controls and result before sizing the illustration.
// At accessibility sizes ScrollView preserves full text and minimum tap targets.
private struct KeyLayout {
    let carHeight: CGFloat
    let rowHeight: CGFloat

    init(height: CGFloat, setup: Bool, warning: Bool, shortcut: Bool, enlarged: Bool) {
        let fixed: CGFloat = 278 + (setup ? 61 : 0) + (warning ? 33 : 0) + (shortcut ? 118 : 0)
        let flexible = height - fixed
        let car = shortcut ? 0 : min(196, max(100, flexible * 0.37))
        carHeight = car
        rowHeight = max(52, min(enlarged ? 72 : 94, floor((flexible - car) / 4)))
    }
}

private struct KeyBackdrop: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var opaque

    var body: some View {
        let dark = scheme == .dark
        ZStack {
            LinearGradient(colors: dark
                ? [Color(red: 0.08, green: 0.14, blue: 0.22), Color(red: 0.025, green: 0.052, blue: 0.105)]
                : [Color(red: 0.93, green: 0.97, blue: 1), Color(red: 0.81, green: 0.89, blue: 0.97)],
                startPoint: .top, endPoint: .bottom)
            if !opaque {
                RadialGradient(colors: [Color.white.opacity(dark ? 0.18 : 0.9), .clear],
                               center: UnitPoint(x: 0.48, y: 0.23), startRadius: 0, endRadius: 205)
                RadialGradient(colors: [Color.cyan.opacity(dark ? 0.25 : 0.22), .clear],
                               center: UnitPoint(x: 0, y: 0.43), startRadius: 0, endRadius: 285)
                RadialGradient(colors: [Color.indigo.opacity(dark ? 0.38 : 0.21), .clear],
                               center: UnitPoint(x: 1.04, y: 0.67), startRadius: 0, endRadius: 290)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct DashboardSurface: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 23, style: .continuous)
        if opaque || contrast == .increased {
            content.background(Color(uiColor: .secondarySystemGroupedBackground), in: shape)
                .overlay { shape.strokeBorder(.secondary.opacity(0.55)) }
        } else {
            content.background(.thinMaterial, in: shape)
                .overlay {
                    shape.strokeBorder(LinearGradient(colors: [.white.opacity(scheme == .dark ? 0.30 : 0.98),
                                                               .white.opacity(0.04), .white.opacity(0.28)],
                                                      startPoint: .topLeading, endPoint: .bottomTrailing),
                                       lineWidth: 0.8)
                }
        }
    }
}

private struct SetupActionStyle: ViewModifier {
    func body(content: Content) -> some View {
        let color = Color(red: 0.02, green: 0.36, blue: 0.64)
        if #available(iOS 26.0, *) {
            content.buttonStyle(.glassProminent).tint(color).controlSize(.large)
        } else {
            content.buttonStyle(.borderedProminent).buttonBorderShape(.capsule).tint(color).controlSize(.large)
        }
    }
}

private struct KeyGlassGroup: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: 4) { content }
        } else {
            content
        }
    }
}

private struct KeyGlassButton: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    let enabled: Bool
    let primary: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 23, style: .continuous)
        let blue = Color(red: 0.02, green: 0.33, blue: 0.63)
        if opaque || contrast == .increased {
            content.background(primary && enabled ? blue : Color(uiColor: .secondarySystemGroupedBackground), in: shape)
                .overlay { shape.strokeBorder(.secondary, lineWidth: 1) }
        } else if #available(iOS 26.0, *) {
            if enabled {
                content.glassEffect(.regular.tint(primary ? blue : nil).interactive(), in: shape)
            } else {
                content.glassEffect(.regular.tint(primary ? blue.opacity(0.12) : nil), in: shape)
            }
        } else if primary && enabled {
            content.background(blue.gradient, in: shape)
        } else {
            content.modifier(DashboardSurface())
        }
    }
}

private struct DoorFeedback: Identifiable {
    let id = UUID()
    let unlocking: Bool
}

private struct DoorRequestView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var moved = false
    let unlocking: Bool

    var body: some View {
        let open = reduceMotion || moved ? unlocking : !unlocking
        VStack(spacing: 3) {
            ZStack {
                Path { path in
                    path.move(to: CGPoint(x: 7, y: 15))
                    path.addLine(to: CGPoint(x: 7, y: 10))
                    path.addCurve(to: CGPoint(x: 21, y: 10),
                                  control1: CGPoint(x: 7, y: 0.7), control2: CGPoint(x: 21, y: 0.7))
                    path.addLine(to: CGPoint(x: 21, y: 15))
                }
                .stroke(.white, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(open ? -32 : 0), anchor: UnitPoint(x: 0.25, y: 0.54))
                .offset(x: open ? -1 : 0, y: open ? -2 : 0)
                RoundedRectangle(cornerRadius: 4).fill(.white).frame(width: 23, height: 15).offset(y: 6)
                Circle().fill(.black.opacity(0.8)).frame(width: 4, height: 4).offset(y: 6)
            }
            .frame(width: 28, height: 28)
            Text(unlocking ? "开锁请求" : "上锁请求").font(.caption2.weight(.medium))
                .foregroundStyle(.white).fixedSize()
        }
        .padding(.horizontal, 11).padding(.vertical, 8)
        .background(.black.opacity(0.8), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .allowsHitTesting(false)
        .onAppear {
            if !reduceMotion {
                withAnimation(.spring(response: 0.42, dampingFraction: 0.68).delay(0.12)) { moved = true }
            }
        }
    }
}

private enum BindingPresentation: String, Identifiable {
    case settings, importOptions, document, paste
    var id: String { rawValue }
}

private enum PendingBindingImport {
    case file(URL)
    case data(Data)
    case invalid
}

/// A custom style keeps disabled controls legible while .disabled still prevents actions.
private struct VehicleControlButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.82 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: configuration.isPressed)
    }
}

private struct BindingDocumentPicker: UIViewControllerRepresentable {
    enum Selection {
        case selected(URL)
        case cancelled
        case invalid
    }

    let onSelection: (Selection) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onSelection: onSelection)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.data, .content], asCopy: true)
        picker.allowsMultipleSelection = false
        picker.shouldShowFileExtensions = true
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {
        context.coordinator.onSelection = onSelection
    }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        var onSelection: (Selection) -> Void
        private var didComplete = false

        init(onSelection: @escaping (Selection) -> Void) {
            self.onSelection = onSelection
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let url = urls.first { finish(.selected(url)) }
            else { finish(.invalid) }
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            finish(.cancelled)
        }

        private func finish(_ selection: Selection) {
            guard !didComplete else { return }
            didComplete = true
            // The SwiftUI sheet owns dismissal. Its onDismiss then processes this copy.
            onSelection(selection)
        }
    }
}
