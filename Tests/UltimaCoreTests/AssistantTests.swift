import XCTest
@testable import UltimaCore

final class AssistantTests: XCTestCase {
    private func action(_ s: String) -> AssistantAction? { QuickIntent.parse(s)?.actions.first }

    func testVolume() {
        XCTAssertEqual(action("Set the volume to 30%"), AssistantAction("set_volume", ["percent": "30"]))
        XCTAssertEqual(action("Hey Ultron, volume thirty five please"), AssistantAction("set_volume", ["percent": "35"]))
        XCTAssertEqual(action("Ultron, volume thirty five"), AssistantAction("set_volume", ["percent": "35"]))
        XCTAssertEqual(action("Hey Jarvis, volume thirty five please"), AssistantAction("set_volume", ["percent": "35"]))
        XCTAssertEqual(action("turn the volume to max"), AssistantAction("set_volume", ["percent": "100"]))
        XCTAssertEqual(action("Turn it up"), AssistantAction("change_volume", ["direction": "up"]))
        XCTAssertEqual(action("quieter"), AssistantAction("change_volume", ["direction": "down"]))
        XCTAssertEqual(action("mute"), AssistantAction("mute", ["on": "true"]))
        XCTAssertEqual(action("unmute"), AssistantAction("mute", ["on": "false"]))
    }

    func testBrightnessAndKeyboard() {
        XCTAssertEqual(action("brightness 70"), AssistantAction("set_brightness", ["percent": "70"]))
        XCTAssertEqual(action("make the screen darker"), AssistantAction("change_brightness", ["direction": "down"]))
        XCTAssertEqual(action("turn the keyboard light off"), AssistantAction("set_keyboard_light", ["percent": "0"]))
        XCTAssertEqual(action("keyboard brightness to 40"), AssistantAction("set_keyboard_light", ["percent": "40"]))
    }

    func testSwitches() {
        XCTAssertEqual(action("turn on dark mode"), AssistantAction("dark_mode", ["on": "true"]))
        XCTAssertEqual(action("light mode"), AssistantAction("dark_mode", ["on": "false"]))
        XCTAssertEqual(action("turn wi-fi off"), AssistantAction("wifi", ["on": "false"]))
        XCTAssertEqual(action("Bluetooth on"), AssistantAction("bluetooth", ["on": "true"]))
        XCTAssertEqual(action("keep my mac awake"), AssistantAction("keep_awake", ["on": "true"]))
        XCTAssertEqual(action("mute the microphone"), AssistantAction("mic_mute", ["on": "true"]))
    }

    func testAppsAndFolders() {
        XCTAssertEqual(action("Open Safari."), AssistantAction("open_app", ["app": "safari"]))
        XCTAssertEqual(action("could you launch visual studio code"), AssistantAction("open_app", ["app": "visual studio code"]))
        XCTAssertEqual(action("quit spotify"), AssistantAction("quit_app", ["app": "spotify"]))
        XCTAssertEqual(action("open my downloads folder"), AssistantAction("open_folder", ["folder": "downloads"]))
        XCTAssertEqual(action("go to youtube.com"), AssistantAction("open_url", ["url": "youtube.com"]))
        XCTAssertNil(QuickIntent.parse("close everything"))
        XCTAssertNil(QuickIntent.parse("close the window"))
    }

    func testWindows() {
        XCTAssertEqual(action("put safari on the left"), AssistantAction("arrange_window", ["position": "left", "app": "safari"]))
        XCTAssertEqual(action("move this window to the right"), AssistantAction("arrange_window", ["position": "right"]))
        XCTAssertEqual(action("maximize notes"), AssistantAction("arrange_window", ["position": "full", "app": "notes"]))
    }

    func testTimersMediaAndMore() {
        XCTAssertEqual(action("set a timer for 10 minutes"), AssistantAction("timer", ["seconds": "600"]))
        XCTAssertEqual(action("set a timer for ten minutes for pasta"), AssistantAction("timer", ["seconds": "600", "label": "pasta"]))
        XCTAssertEqual(action("timer for an hour"), AssistantAction("timer", ["seconds": "3600"]))
        XCTAssertEqual(action("next song"), AssistantAction("media", ["command": "next"]))
        XCTAssertEqual(action("pause the music"), AssistantAction("media", ["command": "pause"]))
        XCTAssertEqual(action("run my morning shortcut"), AssistantAction("run_shortcut", ["name": "morning"]))
        XCTAssertEqual(action("search for best pizza near me"), AssistantAction("web_search", ["query": "best pizza near me"]))
        XCTAssertEqual(action("what time is it?"), AssistantAction("tell", ["what": "time"]))
        XCTAssertEqual(QuickIntent.parse("remember that my work app is Slack")?.remember, "my work app is slack")
    }

    func testHardRequestsGoToClaude() {
        XCTAssertNil(QuickIntent.parse("close everything except safari and put notes on the right"))
        XCTAssertNil(QuickIntent.parse("what's the capital of australia"))
        XCTAssertNil(QuickIntent.parse("write an email to my teacher saying I'm sick"))
    }

    func testRiskyActions() {
        XCTAssertTrue(ActionCatalog.isRisky(AssistantAction("empty_trash")))
        XCTAssertTrue(ActionCatalog.isRisky(AssistantAction("made_up_action")))
        XCTAssertFalse(ActionCatalog.isRisky(AssistantAction("open_app", ["app": "notes"])))
    }

    func testDecodeClaudeReply() {
        let envelope = """
        {"type":"result","result":"ignored","structured_output":{"say":"Done.","actions":[{"name":"set_volume","args":{"percent":30}},{"name":"open_app","args":{"app":"Safari"}}],"remember":""}}
        """.data(using: .utf8)!
        let plan = AssistantPlan.decode(claudeEnvelope: envelope)
        XCTAssertEqual(plan?.say, "Done.")
        XCTAssertEqual(plan?.actions, [AssistantAction("set_volume", ["percent": "30"]), AssistantAction("open_app", ["app": "Safari"])])
        XCTAssertNil(plan?.remember)

        let textOnly = #"{"type":"result","result":"Here you go: {\"say\":\"Hi\",\"actions\":[]}"}"#.data(using: .utf8)!
        XCTAssertEqual(AssistantPlan.decode(claudeEnvelope: textOnly)?.say, "Hi")
        let prose = #"{"type":"result","result":"Canberra is the capital."}"#.data(using: .utf8)!
        XCTAssertEqual(AssistantPlan.decode(claudeEnvelope: prose)?.say, "Canberra is the capital.")
    }

    func testWidgetRows() {
        let rows = WidgetLayout.rows([(id: "music", compact: true), (id: "system", compact: true), (id: "timers", compact: false),
                                      (id: "calendar", compact: true), (id: "actions", compact: false)])
        XCTAssertEqual(rows, [["music", "system"], ["timers"], ["calendar"], ["actions"]])
    }

    func testCharactersKeepTheRules() {
        for p in Persona.allCases { for m in UltronManner.allCases {
            let c = p.character(m)
            XCTAssertTrue(c.hasPrefix("You are \(p.name)"))
            XCTAssertTrue(c.contains("sir"))   // never call the user that
            XCTAssertFalse(p.sample(m).isEmpty)
        } }
        XCTAssertTrue(Persona.ultron.character(.villain).contains("Never insult or threaten"))
        XCTAssertEqual(SpokenMath.answer("Ultron, what's 6 times 7"), "That's 42.")
    }
}
