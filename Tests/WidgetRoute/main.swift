import Foundation

// Pure URL parsing only. No app launch, Bluetooth access or vehicle command is
// linked into this test executable. A parsed route is only a navigation request.
enum WidgetRouteTestFailure: Error {
    case failed(String)
}

var checks = 0
func expect(_ condition: Bool, _ label: String) throws {
    checks += 1
    guard condition else { throw WidgetRouteTestFailure.failed(label) }
}

func parse(_ text: String) -> VehicleWidgetRoute? {
    guard let url = URL(string: text) else { return nil }
    return VehicleWidgetRoute.parse(url)
}

do {
    try expect(VehicleWidgetAction.allCases == [.unlock, .lock, .trunk], "only the three approved vehicle actions exist")
    let approved: [(String, VehicleWidgetRoute)] = [
        ("vehicleble://widget/panel", .panel),
        ("vehicleble://widget/unlock", .action(.unlock)),
        ("vehicleble://widget/lock", .action(.lock)),
        ("vehicleble://widget/trunk", .action(.trunk))
    ]
    for (index, item) in approved.enumerated() {
        try expect(parse(item.0) == item.1, "approved route \(index + 1) maps to its exact navigation intent")
        try expect(item.1.url.absoluteString == item.0, "route generator \(index + 1) emits the canonical allowlisted URL")
        try expect(VehicleWidgetRoute.parse(item.1.url) == item.1, "widget-generated route \(index + 1) round-trips")
    }

    let rejected: [(String, String)] = [
        ("wrong scheme", "https://widget/lock"),
        ("file scheme", "file://widget/lock"),
        ("similar scheme", "vehicle-ble://widget/lock"),
        ("scheme suffix", "vehiclebleevil://widget/lock"),
        ("uppercase scheme", "VEHICLEBLE://widget/lock"),
        ("mixed-case scheme", "Vehicleble://widget/lock"),
        ("wrong host", "vehicleble://control/lock"),
        ("host suffix", "vehicleble://widget.example/lock"),
        ("host trailing dot", "vehicleble://widget./lock"),
        ("uppercase host", "vehicleble://WIDGET/lock"),
        ("mixed-case host", "vehicleble://Widget/lock"),
        ("missing authority", "vehicleble:widget/lock"),
        ("missing host", "vehicleble:///lock"),
        ("one authority slash", "vehicleble:/widget/lock"),
        ("empty path", "vehicleble://widget"),
        ("root path", "vehicleble://widget/"),
        ("unknown action", "vehicleble://widget/alarm"),
        ("engine start", "vehicleble://widget/startEngine"),
        ("engine stop", "vehicleble://widget/stopEngine"),
        ("engine generic", "vehicleble://widget/engine"),
        ("window action", "vehicleble://widget/openWindows"),
        ("uppercase action", "vehicleble://widget/LOCK"),
        ("alternate trunk spelling", "vehicleble://widget/openTrunk"),
        ("trailing slash", "vehicleble://widget/lock/"),
        ("duplicate slash", "vehicleble://widget//lock"),
        ("nested action", "vehicleble://widget/action/lock"),
        ("dot path", "vehicleble://widget/./lock"),
        ("parent path", "vehicleble://widget/panel/../lock"),
        ("encoded action alias", "vehicleble://widget/%6cock"),
        ("encoded action suffix", "vehicleble://widget/loc%6b"),
        ("double encoded path", "vehicleble://widget/%256cock"),
        ("encoded slash", "vehicleble://widget/%2flock"),
        ("encoded traversal", "vehicleble://widget/%2e%2e/lock"),
        ("trailing encoded space", "vehicleble://widget/lock%20"),
        ("encoded zero", "vehicleble://widget/lock%00"),
        ("user information", "vehicleble://user@widget/lock"),
        ("password information", "vehicleble://user:password@widget/lock"),
        ("empty user", "vehicleble://@widget/lock"),
        ("authority lookalike", "vehicleble://widget@other/lock"),
        ("explicit port", "vehicleble://widget:443/lock"),
        ("empty port", "vehicleble://widget:/lock"),
        ("empty query", "vehicleble://widget/lock?"),
        ("query action", "vehicleble://widget/panel?action=unlock"),
        ("query confirmation", "vehicleble://widget/lock?confirm=true"),
        ("query conflicting action", "vehicleble://widget/lock?action=unlock"),
        ("empty fragment", "vehicleble://widget/lock#"),
        ("fragment action", "vehicleble://widget/panel#unlock"),
        ("fragment confirmation", "vehicleble://widget/lock#confirmed")
    ]
    for (index, item) in rejected.enumerated() {
        try expect(parse(item.1) == nil, "reject case \(index + 1): \(item.0)")
    }

    // No valid action accepts an appended parameter or deeper path that could be
    // interpreted as a confirmation, second action, or instruction to execute.
    for action in VehicleWidgetAction.allCases {
        for (index, suffix) in ["?", "?execute=1", "#", "#confirmed", "/", "/unlock"].enumerated() {
            try expect(parse("vehicleble://widget/\(action.rawValue)\(suffix)") == nil,
                       "action \(action.rawValue) rejects suffix case \(index + 1)")
        }
    }
    print("PASS: \(checks) widget URL allowlist assertions; navigation parsing only.")
    print("No vehicle command is executed by this test or by the route parser.")
} catch let WidgetRouteTestFailure.failed(label) {
    fputs("FAIL: \(label)\n", stderr)
    exit(1)
} catch {
    fputs("FAIL: unexpected widget route test error\n", stderr)
    exit(1)
}
