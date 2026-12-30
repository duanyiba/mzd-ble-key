import AppIntents

/// Installed only in the app. Shortcuts, lock-screen controls and widgets invoke
/// the same closed background action set. The trunk open/close entries are
/// convenience labels for the one captured trunk control command.
@available(iOS 17.0, *)
struct VehicleAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: UnlockVehicleIntent(),
            phrases: ["用\(.applicationName)给车辆开锁"],
            shortTitle: "车辆开锁",
            systemImageName: "lock.open.fill"
        )
        AppShortcut(
            intent: LockVehicleIntent(),
            phrases: ["用\(.applicationName)给车辆上锁"],
            shortTitle: "车辆上锁",
            systemImageName: "lock.fill"
        )
        AppShortcut(
            intent: ToggleVehicleLockIntent(),
            phrases: ["用\(.applicationName)切换车辆上锁"],
            shortTitle: "切换上锁",
            systemImageName: "arrow.triangle.2.circlepath"
        )
        AppShortcut(
            intent: ControlVehicleTrunkIntent(),
            phrases: ["用\(.applicationName)控制后备箱"],
            shortTitle: "后备箱控制",
            systemImageName: "car.fill"
        )
        AppShortcut(
            intent: OpenVehicleTrunkIntent(),
            phrases: ["用\(.applicationName)打开后备箱"],
            shortTitle: "打开后备箱",
            systemImageName: "car.fill"
        )
        AppShortcut(
            intent: CloseVehicleTrunkIntent(),
            phrases: ["用\(.applicationName)关闭后备箱"],
            shortTitle: "关闭后备箱",
            systemImageName: "car.fill"
        )
        AppShortcut(
            intent: ToggleVehicleTrunkIntent(),
            phrases: ["用\(.applicationName)切换后备箱"],
            shortTitle: "切换后备箱",
            systemImageName: "car.fill"
        )
    }

    static var shortcutTileColor: ShortcutTileColor { .teal }
}
