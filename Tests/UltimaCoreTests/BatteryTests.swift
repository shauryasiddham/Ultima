import XCTest
@testable import UltimaCore

final class BatteryTests: XCTestCase {
    let sample = """
    Processes: 600 total
    PID    POWER COMMAND
    467    0.0   WindowServer
    4907   0.0   Stats
    Processes: 601 total
    Load Avg: 1.2
    PID    POWER COMMAND
    21549  8.4   top
    467    5.4   WindowServer
    19563  5.3   Prime Helper
    21327  3.3   Prime Helper (Renderer)
    4907   3.9   Stats
    439    1.3   launchservicesd
    """

    func testParsesLastSample() {
        let rows = PowerUsage.parseTop(sample)
        XCTAssertEqual(rows.count, 6)
        XCTAssertEqual(rows[2], PowerSample(pid: 19563, power: 5.3, command: "Prime Helper"))
        XCTAssertEqual(rows[3].command, "Prime Helper (Renderer)")
        XCTAssertEqual(PowerUsage.parseTop("nothing here"), [])
    }

    func testRanksAppsWithHelpers() {
        let apps = ["Prime", "Stats"]
        let ranked = PowerUsage.rank(PowerUsage.parseTop(sample)) { s in
            PowerUsage.owner(of: s.command, among: apps).map { (name: $0, iconPath: nil) }
        }
        XCTAssertEqual(ranked.map(\.name), ["Prime", "Stats"])
        XCTAssertEqual(ranked[0].power, 8.6, accuracy: 0.001)
    }

    func testOwnerPrefersLongestName() {
        XCTAssertEqual(PowerUsage.owner(of: "Code Helper (GPU)", among: ["Co", "Code"]), "Code")
        XCTAssertNil(PowerUsage.owner(of: "kernel_task", among: ["Safari"]))
    }

    func testHealthAndDuration() {
        XCTAssertEqual(BatteryMath.healthPercent(design: 6249, nominal: 6077), 97)
        XCTAssertEqual(BatteryMath.healthPercent(design: 5000, nominal: 5200), 100)
        XCTAssertNil(BatteryMath.healthPercent(design: 0, nominal: 10))
        XCTAssertEqual(BatteryMath.duration(minutes: 94), "1 h 34 min")
        XCTAssertEqual(BatteryMath.duration(minutes: 45), "45 min")
        XCTAssertEqual(BatteryMath.duration(minutes: 120), "2 h")
    }
}
