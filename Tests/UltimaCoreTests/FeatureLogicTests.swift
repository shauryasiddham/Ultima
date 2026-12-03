import XCTest
@testable import UltimaCore

final class TimerParserTests: XCTestCase {
    func testForms() {
        XCTAssertEqual(TimerParser.parse("timer 5m"), TimerRequest(seconds: 300, label: ""))
        XCTAssertEqual(TimerParser.parse("timer 1h 30m tea"), TimerRequest(seconds: 5400, label: "tea"))
        XCTAssertEqual(TimerParser.parse("timer 90s"), TimerRequest(seconds: 90, label: ""))
        XCTAssertEqual(TimerParser.parse("timer 2 min pasta"), TimerRequest(seconds: 120, label: "pasta"))
        XCTAssertEqual(TimerParser.parse("timer 1:30"), TimerRequest(seconds: 90, label: ""))
        XCTAssertEqual(TimerParser.parse("Timer 10"), TimerRequest(seconds: 600, label: ""))
    }

    func testRejects() {
        XCTAssertNil(TimerParser.parse("timer"))
        XCTAssertNil(TimerParser.parse("timer tea"))
        XCTAssertNil(TimerParser.parse("timers 5m"))
        XCTAssertNil(TimerParser.parse("timer 30h"))
    }

    func testDurationText() {
        XCTAssertEqual(DurationText.clock(65), "1:05")
        XCTAssertEqual(DurationText.clock(3725), "1:02:05")
        XCTAssertEqual(DurationText.clock(0.2), "0:01")
        XCTAssertEqual(DurationText.words(5400), "1 hr 30 min")
        XCTAssertEqual(DurationText.words(45), "45 sec")
    }
}

final class AutoQuitPolicyTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_000_000)
    func obs(front: Bool = false, idle: TimeInterval = 0, windows: Int = 1, noWindowsFor: TimeInterval? = nil, audio: Bool = false) -> AppObservation {
        AppObservation(isFrontmost: front, lastActive: now.addingTimeInterval(-idle), windowCount: windows,
                       noWindowsSince: noWindowsFor.map { now.addingTimeInterval(-$0) }, isPlayingAudio: audio)
    }

    func testNoWindows() {
        let rule = AutoQuitRule(bundleID: "a", appName: "A", noWindowsMinutes: 10)
        XCTAssertEqual(AutoQuitPolicy.decide(rule: rule, app: obs(windows: 0, noWindowsFor: 601), now: now, paused: false),
                       .quit(reason: "no windows for 10 min"))
        XCTAssertEqual(AutoQuitPolicy.decide(rule: rule, app: obs(windows: 0, noWindowsFor: 300), now: now, paused: false), .keep)
        XCTAssertEqual(AutoQuitPolicy.decide(rule: rule, app: obs(windows: 2, noWindowsFor: 900), now: now, paused: false), .keep)
    }

    func testIdle() {
        let rule = AutoQuitRule(bundleID: "a", appName: "A", idleMinutes: 30)
        XCTAssertEqual(AutoQuitPolicy.decide(rule: rule, app: obs(idle: 1801), now: now, paused: false), .quit(reason: "unused for 30 min"))
        XCTAssertEqual(AutoQuitPolicy.decide(rule: rule, app: obs(idle: 60), now: now, paused: false), .keep)
    }

    func testSafety() {
        let rule = AutoQuitRule(bundleID: "a", appName: "A", idleMinutes: 1)
        XCTAssertEqual(AutoQuitPolicy.decide(rule: rule, app: obs(idle: 999, audio: true), now: now, paused: false), .keep)
        XCTAssertEqual(AutoQuitPolicy.decide(rule: rule, app: obs(front: true, idle: 999), now: now, paused: false), .keep)
        XCTAssertEqual(AutoQuitPolicy.decide(rule: rule, app: obs(idle: 999), now: now, paused: true), .keep)
        var off = rule; off.enabled = false
        XCTAssertEqual(AutoQuitPolicy.decide(rule: off, app: obs(idle: 999), now: now, paused: false), .keep)
        let finder = AutoQuitRule(bundleID: "com.apple.finder", appName: "Finder", idleMinutes: 1)
        XCTAssertEqual(AutoQuitPolicy.decide(rule: finder, app: obs(idle: 999), now: now, paused: false), .keep)
    }

    func testSummary() {
        XCTAssertEqual(AutoQuitRule(bundleID: "a", appName: "A", idleMinutes: 5, noWindowsMinutes: 2).summary,
                       "after 2 min with no windows or after 5 min unused")
    }
}

final class FanPolicyTests: XCTestCase {
    func testProfiles() {
        let curve = FanCurve(startTemp: 60, fullTemp: 80)
        XCTAssertNil(FanPolicy.target(profile: .automatic, curve: curve, temperature: 99, min: 1000, max: 5000))
        XCTAssertEqual(FanPolicy.target(profile: .max, curve: curve, temperature: 30, min: 1000, max: 5000), 5000)
        XCTAssertNil(FanPolicy.target(profile: .custom, curve: curve, temperature: 50, min: 1000, max: 5000))
        XCTAssertEqual(FanPolicy.target(profile: .custom, curve: curve, temperature: 70, min: 1000, max: 5000), 3000)
        XCTAssertEqual(FanPolicy.target(profile: .custom, curve: curve, temperature: 120, min: 1000, max: 5000), 5000)
        XCTAssertNil(FanPolicy.target(profile: .custom, curve: curve, temperature: nil, min: 1000, max: 5000))
    }

    func testNeverOutsideLimits() {
        let bad = FanCurve(startTemp: 80, fullTemp: 60)
        XCTAssertNil(FanPolicy.target(profile: .custom, curve: bad, temperature: 90, min: 1000, max: 5000))
        XCTAssertNil(FanPolicy.target(profile: .max, curve: .balanced, temperature: 90, min: 5000, max: 1000))
        XCTAssertEqual(FanPolicy.clamp(200, min: 1000, max: 5000), 1000)
        XCTAssertEqual(FanPolicy.clamp(9000, min: 1000, max: 5000), 5000)
    }

    func testHeatWatch() {
        var w = HeatWatch(threshold: 90, sustain: 30, cooldown: 600)
        let t0 = Date(timeIntervalSince1970: 0)
        XCTAssertFalse(w.update(temperature: 95, now: t0))
        XCTAssertFalse(w.update(temperature: 95, now: t0.addingTimeInterval(10)))
        XCTAssertTrue(w.update(temperature: 95, now: t0.addingTimeInterval(31)))
        XCTAssertFalse(w.update(temperature: 95, now: t0.addingTimeInterval(60)))    // cooling down
        XCTAssertFalse(w.update(temperature: 70, now: t0.addingTimeInterval(70)))    // reset
    }

    func testStripANSI() {
        XCTAssertEqual(TextClean.stripANSI("\u{1B}[32mHello\u{1B}[0m\r"), "Hello")
    }

    func testLevelStepNeverSticks() {
        let step = 1.0 / 16
        // Readbacks just below / above a grid point (what CoreAudio and DisplayServices really return).
        XCTAssertEqual(LevelStep.next(from: 0.4375 - 0.00002, up: true, step: step), 0.5, accuracy: 1e-9)
        XCTAssertEqual(LevelStep.next(from: 0.375 + 0.00003, up: false, step: step), 0.3125, accuracy: 1e-9)
        XCTAssertEqual(LevelStep.next(from: 0.9375 + 0.0001, up: false, step: step), 0.875, accuracy: 1e-9)
        XCTAssertEqual(LevelStep.next(from: 1.0, up: true, step: step), 1.0)
        XCTAssertEqual(LevelStep.next(from: 0.0, up: false, step: step), 0.0)
        // Off-grid values snap to the next grid point in the pressed direction.
        XCTAssertEqual(LevelStep.next(from: 0.40, up: true, step: step), 0.4375, accuracy: 1e-9)
        XCTAssertEqual(LevelStep.next(from: 0.40, up: false, step: step), 0.375, accuracy: 1e-9)
        // Walk the whole range both ways with slightly-off readbacks: every press moves.
        var v = 0.0
        for i in 1...16 { v = LevelStep.next(from: v - 0.00004, up: true, step: step); XCTAssertEqual(v, Double(i) * step, accuracy: 1e-9) }
        for i in (0..<16).reversed() { v = LevelStep.next(from: v + 0.00004, up: false, step: step); XCTAssertEqual(v, Double(i) * step, accuracy: 1e-9) }
    }

    func testDeviceIconsForRealDevices() {
        XCTAssertEqual(DeviceIcon.kind(name: "Baseus Bass BP1 Pro", major: 0x04, minor: 0x01), .earbuds)
        XCTAssertEqual(DeviceIcon.kind(name: "Dyson Ontrac", major: 0x04, minor: 0x01), .headphones)
        XCTAssertEqual(DeviceIcon.kind(name: "BOOM 3", major: 0, minor: 0), .speaker)
        XCTAssertEqual(DeviceIcon.kind(name: "Portable Devialet Speaker (Mania)", major: 0x04, minor: 0x05), .speaker)
        XCTAssertEqual(DeviceIcon.kind(name: "SB ROAR SR20A", major: 0x04, minor: 0x07), .speaker)
        XCTAssertEqual(DeviceIcon.kind(name: "MX Master 2S", major: 0x05, minor: 0x20), .mouse)
        XCTAssertEqual(DeviceIcon.kind(name: "Unknown thing", major: 0x04, minor: 0x06), .headphones)
        XCTAssertEqual(DeviceIcon.symbol(.earbuds, name: "Baseus Bass BP1 Pro"), "earbuds")
        XCTAssertEqual(DeviceIcon.symbol(.headphones, name: "AirPods Max"), "airpodsmax")
    }

    func testBluetoothReportBattery() {
        let json = """
        {"SPBluetoothDataType":[{"device_connected":[
          {"Dyson Ontrac":{"device_address":"44:6F:F8:6B:8C:A1","device_batteryLevelMain":"70%"}},
          {"Baseus Bass BP1 Pro":{"device_address":"67:0A:DB:31:66:B8","device_batteryLevelLeft":"80%","device_batteryLevelRight":"60%","device_batteryLevelCase":"20%"}}
        ]}]}
        """.data(using: .utf8)!
        XCTAssertEqual(BluetoothReport.battery(in: json, address: "44-6f-f8-6b-8c-a1"), 70)
        XCTAssertEqual(BluetoothReport.battery(in: json, address: "67:0A:DB:31:66:B8"), 60)
        XCTAssertNil(BluetoothReport.battery(in: json, address: "00:00:00:00:00:00"))
    }
}
