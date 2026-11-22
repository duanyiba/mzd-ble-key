import AppIntents

/// Installed only in the app. Shortcuts and widgets invoke the same closed action set.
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
            intent: ControlVehicleTrunkIntent(),
            phrases: ["用\(.applicationName)控制后备箱"],
            shortTitle: "后备箱控制",
            systemImageName: "car.fill"
        )
    }

    static var shortcutTileColor: ShortcutTileColor { .teal }
}
