import XCTest
@testable import UltimaCore

final class FuzzyMatcherTests: XCTestCase {
    func score(_ q: String, _ c: String) -> Double? { FuzzyMatcher.match(q, in: c)?.score }

    func testTiersAreOrdered() throws {
        let exact = try XCTUnwrap(score("safari", "Safari"))
        let prefix = try XCTUnwrap(score("saf", "Safari"))
        let wordPrefix = try XCTUnwrap(score("stud", "Visual Studio Code"))
        let initials = try XCTUnwrap(score("vsc", "Visual Studio Code"))
        let substring = try XCTUnwrap(score("fari", "Safari"))
        let loose = try XCTUnwrap(score("sfri", "Safari"))
        XCTAssertGreaterThan(exact, prefix)
        XCTAssertGreaterThan(prefix, wordPrefix)
        XCTAssertGreaterThan(wordPrefix, initials)
        XCTAssertGreaterThan(initials, substring)
        XCTAssertGreaterThan(substring, loose)
    }

    func testCaseAndDiacriticsInsensitive() {
        XCTAssertNotNil(score("cafe", "Café Menu"))
        XCTAssertNotNil(score("FACETIME", "FaceTime"))
    }

    func testCamelCaseBoundaries() {
        // "time" starts a camelCase hump in "FaceTime" → word-prefix tier, not plain substring.
        XCTAssertGreaterThan(score("time", "FaceTime")!, 0.75)
    }

    func testSingleLetterOnlyMatchesWordStarts() {
        XCTAssertNotNil(score("c", "Google Chrome"))
        XCTAssertNil(score("h", "Google Chrome"))
    }

    func testNoMatch() {
        XCTAssertNil(score("xyz", "Safari"))
        XCTAssertNil(score("safari browser", "Safari"))
    }

    func testMultiWordQuery() {
        XCTAssertNotNil(score("studio code", "Visual Studio Code"))
        XCTAssertNotNil(score("code vis", "Visual Studio Code"))
    }

    func testHighlightIndices() {
        XCTAssertEqual(FuzzyMatcher.match("vsc", in: "Visual Studio Code")?.matchedIndices, [0, 7, 14])
        XCTAssertEqual(FuzzyMatcher.match("saf", in: "Safari")?.matchedIndices, [0, 1, 2])
    }
}

final class RankerTests: XCTestCase {
    let candidates = [
        RankCandidate(id: "chrome", title: "Google Chrome", keywords: ["Chrome"], kindBoost: 0.05),
        RankCandidate(id: "calendar", title: "Calendar", kindBoost: 0.05),
        RankCandidate(id: "calculator", title: "Calculator", kindBoost: 0.05),
        RankCandidate(id: "contacts", title: "Contacts", kindBoost: 0.05),
        RankCandidate(id: "pane.control", title: "Control Center", kindBoost: 0),
    ]

    func testBasicOrdering() {
        let r = Ranker.rank(query: "cal", candidates: candidates, usage: UsageData())
        XCTAssertEqual(Array(r.prefix(2)).map(\.id).sorted(), ["calculator", "calendar"])
    }

    func testLearningPromotesChosenItem() {
        var usage = UsageData()
        let before = Ranker.rank(query: "c", candidates: candidates, usage: usage)
        XCTAssertNotEqual(before.first?.id, "chrome")
        for _ in 0..<3 { usage.recordOpen(id: "chrome", query: "c") }
        let after = Ranker.rank(query: "c", candidates: candidates, usage: usage)
        XCTAssertEqual(after.first?.id, "chrome")
    }

    func testAffinityAppliesToPrefixesOfQuery() {
        var usage = UsageData()
        for _ in 0..<3 { usage.recordOpen(id: "calculator", query: "calc") }
        XCTAssertGreaterThan(usage.affinity(for: "calculator", query: "ca"), 0.5)
        let r = Ranker.rank(query: "ca", candidates: candidates, usage: usage)
        XCTAssertEqual(r.first?.id, "calculator")
    }

    func testAliasWins() {
        var usage = UsageData()
        usage.setAlias("C", for: "contacts")
        let r = Ranker.rank(query: "c", candidates: candidates, usage: usage)
        XCTAssertEqual(r.first?.id, "contacts")
    }

    func testAliasForNonMatchingTitle() {
        var usage = UsageData()
        usage.setAlias("gc", for: "calendar")
        XCTAssertEqual(Ranker.rank(query: "gc", candidates: candidates, usage: usage).first?.id, "calendar")
    }

    func testKeywordMatch() {
        let r = Ranker.rank(query: "chrome", candidates: candidates, usage: UsageData())
        XCTAssertEqual(r.first?.id, "chrome")
    }

    func testFrecencyDecays() {
        var usage = UsageData()
        let now = Date()
        usage.recordOpen(id: "a", query: "", at: now.addingTimeInterval(-30 * 86_400))
        usage.recordOpen(id: "b", query: "", at: now)
        XCTAssertGreaterThan(usage.frecency(for: "b", now: now), usage.frecency(for: "a", now: now))
        XCTAssertEqual(usage.frecency(for: "missing", now: now), 0)
    }

    func testRecentHistoryIsCapped() {
        var usage = UsageData()
        for _ in 0..<50 { usage.recordOpen(id: "a", query: "") }
        XCTAssertEqual(usage.records["a"]?.recent.count, UsageData.recentCap)
        XCTAssertEqual(usage.records["a"]?.count, 50)
    }

    func testEmptyQueryReturnsNothing() {
        XCTAssertTrue(Ranker.rank(query: "  ", candidates: candidates, usage: UsageData()).isEmpty)
    }

    func testUsageRoundTripsThroughDisk() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ultima-usage-\(UUID()).json")
        let store = UsageStore(fileURL: url)
        store.update { $0.setAlias("c", for: "chrome") }
        // Writes are async; wait briefly.
        let exp = expectation(description: "write")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { exp.fulfill() }
        wait(for: [exp], timeout: 2)
        XCTAssertEqual(UsageStore(fileURL: url).data.itemID(forAlias: "c"), "chrome")
    }
}

final class CalculatorTests: XCTestCase {
    func eval(_ s: String) -> Double? { Calculator.evaluate(s) }

    func testArithmetic() {
        XCTAssertEqual(eval("2+3*4"), 14)
        XCTAssertEqual(eval("(2+3)*4"), 20)
        XCTAssertEqual(eval("10 / 4"), 2.5)
        XCTAssertEqual(eval("2^3^2"), 512)       // right associative
        XCTAssertEqual(eval("-2^2"), -4)
        XCTAssertEqual(eval("0.1+0.2"), 0.3)
        XCTAssertEqual(eval("7 − 2"), 5)
        XCTAssertEqual(eval("6 × 7"), 42)
        XCTAssertEqual(eval("9 ÷ 3"), 3)
        XCTAssertEqual(eval("3x4"), 12)
    }

    func testPercent() {
        XCTAssertEqual(eval("20% of 150"), 30)
        XCTAssertEqual(eval("150 + 10%"), 165)
        XCTAssertEqual(eval("200 - 25%"), 150)
        XCTAssertEqual(eval("50%*8"), 4)
    }

    func testFunctionsAndConstants() {
        XCTAssertEqual(eval("sqrt(16)"), 4)
        XCTAssertEqual(eval("sqrt 16 + 1"), 5)
        XCTAssertEqual(eval("2pi")!, 2 * .pi, accuracy: 1e-9)
        XCTAssertEqual(eval("log(1000)"), 3)
        XCTAssertEqual(eval("log2(8)"), 3)
        XCTAssertEqual(eval("5!"), 120)
        XCTAssertEqual(eval("3(4+1)"), 15)
    }

    func testThousandsSeparators() {
        XCTAssertEqual(eval("1,000 * 3"), 3000)
        XCTAssertEqual(eval("1,234,567 + 1"), 1_234_568)
    }

    func testNotMath() {
        XCTAssertNil(eval("42"))
        XCTAssertNil(eval("e"))
        XCTAssertNil(eval("pi"))
        XCTAssertNil(eval("chrome"))
        XCTAssertNil(eval("1password"))
        XCTAssertNil(eval("2+"))
        XCTAssertNil(eval("(2+3"))
        XCTAssertNil(eval("1/0"))
        XCTAssertNil(eval(""))
    }
}

final class UnitConverterTests: XCTestCase {
    func testLength() throws {
        let r = try XCTUnwrap(UnitConverter.convert("10 km to mi"))
        XCTAssertEqual(r.value, 6.213711922, accuracy: 1e-6)
        XCTAssertEqual(r.toSymbol, "mi")
        XCTAssertEqual(try XCTUnwrap(UnitConverter.convert("12 inches in cm")).value, 30.48, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(UnitConverter.convert("5 in in cm")).value, 12.7, accuracy: 1e-9)
    }

    func testTemperature() throws {
        XCTAssertEqual(try XCTUnwrap(UnitConverter.convert("212 f to c")).value, 100, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(UnitConverter.convert("0c in f")).value, 32, accuracy: 1e-9)
    }

    func testOtherCategories() throws {
        XCTAssertEqual(try XCTUnwrap(UnitConverter.convert("1 gb to mb")).value, 1000, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(UnitConverter.convert("2 hours in minutes")).value, 120, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(UnitConverter.convert("1 lb to g")).value, 453.59237, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(UnitConverter.convert("1 day to h")).value, 24, accuracy: 1e-9)
    }

    func testRejectsNonsense() {
        XCTAssertNil(UnitConverter.convert("10 km to kg"))       // different dimensions
        XCTAssertNil(UnitConverter.convert("10 km to km"))
        XCTAssertNil(UnitConverter.convert("10 bananas to mi"))
        XCTAssertNil(UnitConverter.convert("how to cook"))
    }
}

final class NumberDisplayTests: XCTestCase {
    func testPretty() {
        let us = Locale(identifier: "en_US")
        XCTAssertEqual(NumberDisplay.pretty(1234567.5, locale: us), "1,234,567.5")
        XCTAssertEqual(NumberDisplay.pretty(0.3, locale: us), "0.3")
    }

    func testPlain() {
        XCTAssertEqual(NumberDisplay.plain(42), "42")
        XCTAssertEqual(NumberDisplay.plain(2.5), "2.5")
    }
}
