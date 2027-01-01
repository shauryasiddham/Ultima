import XCTest
@testable import UltimaCore

final class AbilitiesTests: XCTestCase {
    private var cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Singapore")!; c.locale = Locale(identifier: "en_US"); return c }()
    private func day(_ s: String) -> Date { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = cal.timeZone; f.dateFormat = "yyyy-MM-dd HH:mm"; return f.date(from: s)! }

    func testMyApps() {
        let m = MyApps(["notes": "Folio", "browser": "Prime"])
        XCTAssertEqual(m.resolve("Notes"), "Folio")
        XCTAssertEqual(m.resolve("my notes app"), "Folio")
        XCTAssertEqual(m.resolve("my browser"), "Prime")
        XCTAssertEqual(m.resolve("Apple Notes"), "Notes")
        XCTAssertEqual(m.resolve("Safari"), "Safari")
        XCTAssertEqual(m.resolve("Music"), "Music")
        XCTAssertEqual(m.resolve("Apple Music"), "Apple Music")
        XCTAssertTrue(m.prompt.contains("Notes: Folio"))
        XCTAssertEqual(QuickIntent.parse("use Folio for notes instead of Apple Notes")?.actions, [.init("set_app", ["kind": "notes", "app": "Folio"])])
        XCTAssertEqual(QuickIntent.parse("use prime as my browser")?.actions, [.init("set_app", ["kind": "browser", "app": "prime"])])
    }

    func testQuickReminder() {
        XCTAssertEqual(QuickIntent.parse("Remind me to stretch in 10 minutes")?.actions, [.init("remind", ["text": "Stretch", "in": "600"])])
        XCTAssertEqual(QuickIntent.parse("remind me in an hour to call mum")?.actions, [.init("remind", ["text": "Call mum", "in": "3600"])])
        XCTAssertNil(QuickIntent.parse("remind me to send the draft at 3 pm"))
    }

    func testSchedule() {
        let now = day("2027-01-02 10:00")   // a Saturday
        XCTAssertEqual(Schedule(at: "2027-01-02 15:00", every: nil, now: now, calendar: cal)?.at, day("2027-01-02 15:00"))
        XCTAssertNil(Schedule(at: "2026-01-02 15:00", every: nil, now: now, calendar: cal))
        XCTAssertNil(Schedule(at: "soon", every: nil, now: now, calendar: cal))
        XCTAssertEqual(Schedule(at: "08:00", every: nil, now: now, calendar: cal)?.at, day("2027-01-03 08:00"))
        let w = Schedule(at: "2027-01-02 08:00", every: "every weekday", now: now, calendar: cal)!
        XCTAssertEqual(w.at, day("2027-01-04 08:00"))
        XCTAssertEqual(w.next(after: day("2027-01-08 09:00"), calendar: cal), day("2027-01-11 08:00"))
        let f = Schedule(at: "2027-01-08 09:00", every: "friday", now: now, calendar: cal)!
        XCTAssertEqual(f.next(after: day("2027-01-08 09:00"), calendar: cal), day("2027-01-15 09:00"))
        let m = Schedule(at: "2027-01-02 10:00", every: "30 minutes", now: now, calendar: cal)!
        XCTAssertEqual(m.next(after: day("2027-01-02 11:10"), calendar: cal), day("2027-01-02 11:30"))
        XCTAssertEqual(Schedule(at: day("2027-01-31 09:00"), every: "month").next(after: day("2027-02-28 10:00"), calendar: cal), day("2027-03-31 09:00"))
        XCTAssertNil(Schedule(at: nil, every: "blue moon", now: now, calendar: cal))
        XCTAssertNil(Schedule(at: nil, every: "5 seconds", now: now, calendar: cal))
    }

    func testDue() {
        let now = day("2027-01-04 08:00")
        var list = [Reminder(text: "once", schedule: Schedule(at: day("2027-01-03 08:00"))),
                    Reminder(text: "daily", schedule: Schedule(at: day("2027-01-01 08:00"), every: "day")),
                    Reminder(text: "old routine", schedule: Schedule(at: day("2027-01-03 20:00"), every: "day"), isRoutine: true),
                    Reminder(text: "later", schedule: Schedule(at: day("2027-01-05 08:00")))]
        XCTAssertEqual(Reminder.takeDue(&list, now: now, calendar: cal).map(\.text), ["once", "daily"])
        XCTAssertEqual(list.map(\.text), ["daily", "old routine", "later"])
        XCTAssertEqual(list[0].next, day("2027-01-05 08:00"))
        XCTAssertTrue(Reminder.takeDue(&list, now: now, calendar: cal).isEmpty)
    }

    func testTextEdits() {
        let r = TextEdit.apply([.init("teh", "the", all: true), .init("nope", "x"), .init("", "The end")], to: "teh cat, teh dog")
        XCTAssertEqual(r.text, "the cat, the dog\nThe end")
        XCTAssertEqual(r.missed.map(\.find), ["nope"])
        XCTAssertEqual(TextEdit.decode("{\"say\":\"ok\",\"edits\":[{\"find\":\"a\",\"replace\":\"b\"}]}")?.edits, [.init("a", "b")])
    }

    func testWordEdits() {
        let xml = "<w:body><w:p w:rsid=\"1\"><w:pPr><w:b/></w:pPr><w:r><w:rPr><w:i/></w:rPr><w:t>Hello wor</w:t></w:r><w:r><w:t>ld &amp; co</w:t></w:r></w:p><w:p/><w:p><w:r><w:t>Second</w:t></w:r></w:p><w:sectPr/></w:body>"
        XCTAssertEqual(WordText.paragraphs(xml), ["Hello world & co", "Second"])
        var r = WordText.apply([.init("world &", "there <all>\nNew one")], to: xml)
        XCTAssertTrue(r.missed.isEmpty)
        XCTAssertEqual(WordText.paragraphs(r.xml), ["Hello there <all> co", "New one", "Second"])
        XCTAssertTrue(r.xml.contains("<w:pPr><w:b/></w:pPr><w:r><w:rPr><w:i/></w:rPr><w:t xml:space=\"preserve\">New one"))
        r = WordText.apply([.init("Second", ""), .init("", "Last"), .init("absent", "x")], to: xml)
        XCTAssertEqual(WordText.paragraphs(r.xml), ["Hello world & co", "Last"])
        XCTAssertEqual(r.missed.count, 1)
        XCTAssertTrue(r.xml.hasSuffix("<w:sectPr/></w:body>"))
        XCTAssertEqual(WordText.paragraphs(WordText.apply([.init("o", "oo", all: true)], to: xml).xml), ["Helloo woorld & coo", "Secoond"])
    }

    func testAskMode() {
        let plan: [AssistantAction] = [.init("set_volume", ["percent": "30"]), .init("tell", ["what": "time"]), .init("open_app", ["app": "Folio"])]
        XCTAssertNil(AskMode.never.question(for: plan))
        XCTAssertNil(AskMode.risky.question(for: plan))
        XCTAssertEqual(AskMode.always.question(for: plan), "Set the volume to 30% and open Folio?")
        // Only looking, or a step that asks its own question: nothing extra.
        XCTAssertNil(AskMode.always.question(for: [.init("look_up", ["question": "x"])]))
        XCTAssertNil(AskMode.always.question(for: [.init("send_message", ["to": "Mum", "text": "hi"])]))
        // Everything that isn't just looking has to be covered one way or the other.
        for s in ActionCatalog.all where !s.risky && !AskMode.harmless.contains(s.name) { XCTAssertNotNil(AskMode.always.question(for: [.init(s.name)]), s.name) }
        for n in AskMode.harmless { XCTAssertNotNil(ActionCatalog.spec(n), n) }
    }

    func testSheets() {
        let sheet = "<sheetData><row r=\"1\"><c r=\"A1\" t=\"s\"><v>0</v></c><c r=\"C1\"><v>4.5</v></c></row><row r=\"2\"><c r=\"A2\" t=\"s\"><v>1</v></c><c r=\"B2\"/><c r=\"C2\"><f>A1</f><v>7</v></c></row></sheetData>"
        XCTAssertEqual(SheetText.csv(sheet, shared: "<sst><si><t>Name</t></si><si><r><t>Tom, </t></r><r><t>Jo</t></r></si></sst>"), "Name,,4.5\n\"Tom, Jo\",,7")
        XCTAssertEqual(SheetText.words("<a:p><a:r><a:t>One </a:t></a:r><a:r><a:t>&amp; two</a:t></a:r></a:p><a:p/>"), ["One & two"])
    }

    func testCard() {
        let r = Card.decode("{\"say\":\"Here.\",\"card\":{\"title\":\"T\",\"blocks\":[{\"type\":\"text\",\"text\":\"hi\"}]}}")
        XCTAssertEqual(r?.card?.title, "T")
        XCTAssertNil(Card.decode("{\"say\":\"Here.\",\"card\":{\"title\":\"T\",\"blocks\":[]}}")?.card)
        XCTAssertNil(Card.decode("hello"))
    }
}
