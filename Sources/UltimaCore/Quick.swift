import Foundation

/// Sums and unit changes asked out loud: "what's 48 times 7 plus 19", "how many km in 5 miles".
public enum SpokenMath {
    /// The answer as a short sentence, or nil when it isn't clearly a sum.
    public static func answer(_ raw: String) -> String? {
        guard let s = expression(raw) else { return nil }
        if let r = UnitConverter.convert(s) {
            return "\(NumberDisplay.pretty(r.fromValue)) \(r.fromSymbol) is \(NumberDisplay.pretty((r.value * 1000).rounded() / 1000)) \(r.toSymbol)."
        }
        // "9-11" and "24/7" are names, dates or ranges as often as sums.
        guard s.range(of: #"^[0-9.,+*/^%()! -]+$|sqrt|% of"#, options: .regularExpression) != nil,
              s.range(of: #"^\d+(\s*[-/]\s*\d+)+$"#, options: .regularExpression) == nil || s.contains(" "),
              let v = Calculator.evaluate(s) else { return nil }
        let rounded = abs(v) >= 1e-3 ? (v * 10_000).rounded() / 10_000 : v
        return rounded == v ? "That's \(NumberDisplay.pretty(v))." : "That's about \(NumberDisplay.pretty(rounded))."
    }

    static func expression(_ raw: String) -> String? {
        var t = raw.lowercased().trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "?.=!")))
        t = t.replacingOccurrences(of: "’", with: "'")
        for p in Persona.calls.flatMap({ ["hey " + $0, $0] }) + ["please", "can you", "could you"] where t.hasPrefix(p) { t = String(t.dropFirst(p.count)).trimmingCharacters(in: CharacterSet(charactersIn: " ,")) }
        for p in ["what's ", "whats ", "what is ", "calculate ", "work out ", "how much is ", "compute ", "convert "] where t.hasPrefix(p) { t = String(t.dropFirst(p.count)); break }
        if let g = match(#"^how many (.+?) (?:are |is )?(?:there )?in (?:an? )?([0-9.,]*) ?(.+)$"#, t) { t = "\(g[1].isEmpty ? "1" : g[1]) \(g[2]) to \(g[0])" }
        // One to ninety in words, as dictation sometimes writes them.
        t = t.split(separator: " ").map { w in (QuickIntent.units[String(w)] ?? QuickIntent.tens[String(w)]).map(String.init) ?? String(w) }.joined(separator: " ")
        for (a, b) in [("multiplied by", "*"), ("divided by", "/"), ("to the power of", "^"), ("square root of", "sqrt"), ("the sqrt", "sqrt"), ("times", "*"), (" over ", " / "), ("plus", "+"), ("minus", "-"),
                       (" percent", "%"), (" per cent", "%"), (" squared", "^2"), (" cubed", "^3"), ("×", "*"), ("÷", "/"), ("−", "-")] { t = t.replacingOccurrences(of: a, with: b) }
        t = t.replacingOccurrences(of: #"(?<=\d) ?x ?(?=\d)"#, with: " * ", options: .regularExpression)
        t = t.replacingOccurrences(of: #"sqrt ([0-9.,]+)"#, with: "sqrt($1)", options: .regularExpression)
        return t.contains(where: \.isNumber) ? t : nil
    }

    static func match(_ pattern: String, _ s: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let m = re.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)) else { return nil }
        return (1..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : (s as NSString).substring(with: m.range(at: $0)) }
    }
}

/// What someone wants to know about the weather.
public struct WeatherQuestion: Equatable, Sendable {
    public var place: String
    /// today, tomorrow, week, a weekday, or YYYY-MM-DD.
    public var day: String
    /// A yes or no question about rain.
    public var rain: Bool
    public init(place: String = "", day: String = "today", rain: Bool = false) { self.place = place; self.day = day.isEmpty ? "today" : day.lowercased(); self.rain = rain }

    public static let weekdays = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]

    /// Only plain weather questions: anything longer is left to Claude.
    public static func parse(_ normalized: String) -> WeatherQuestion? {
        let when = "(today|tonight|tomorrow|this week|right now|(?:on |this )?(?:\(weekdays.joined(separator: "|"))))"
        let place = "(?: in ([a-z' .-]+?))?"
        let tail = "(?:\(place)(?: \(when))?|(?: \(when))\(place))"
        let asks = ["(?:what's |whats |what is |how's |hows |how is |tell me )?(?:the )?(?:weather|forecast|weather forecast|temperature)(?: like| going to be like| going to be)?",
                    "what(?:'s| is|s) the weather (?:going to be )?like", "what will the weather be(?: like)?", "how (?:hot|cold|warm) is it(?: outside)?"]
        let rains = ["is it going to rain", "will it rain", "is it raining", "do i need an umbrella", "should i (?:bring|take) an umbrella", "what(?:'s| is|s) the chance of rain"]
        for (list, rain) in [(asks, false), (rains, true)] {
            for a in list {
                guard let g = SpokenMath.match("^" + a + tail + "$", normalized) else { continue }
                let p = [g[0], g[3]].first { !$0.isEmpty } ?? "", w = [g[1], g[2]].first { !$0.isEmpty } ?? ""
                // "in the morning", "in an hour": not places.
                if ["the ", "a ", "an ", "my ", "this "].contains(where: { p.hasPrefix($0) }) { return nil }
                let day = w.replacingOccurrences(of: "on ", with: "").replacingOccurrences(of: "this week", with: "week").replacingOccurrences(of: "this ", with: "")
                return WeatherQuestion(place: p, day: ["tonight", "right now", ""].contains(day) ? "today" : day, rain: rain)
            }
        }
        return nil
    }
}

/// A forecast from Open-Meteo, and how to say it.
public struct Forecast: Sendable {
    public struct Day: Equatable, Sendable { public var date: String; public var code: Int; public var low: Double; public var high: Double; public var rain: Int? }
    public var now: (temp: Double, code: Int)?
    public var days: [Day]

    public init?(_ data: Data) {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let d = o["daily"] as? [String: Any], let dates = d["time"] as? [String] else { return nil }
        func list(_ k: String) -> [Double?] { (d[k] as? [Any] ?? []).map { ($0 as? NSNumber)?.doubleValue } }
        let codes = list("weather_code"), hi = list("temperature_2m_max"), lo = list("temperature_2m_min"), rain = list("precipitation_probability_max")
        days = dates.enumerated().compactMap { i, t in
            guard i < codes.count, i < hi.count, i < lo.count, let c = codes[i], let h = hi[i], let l = lo[i] else { return nil }
            return Day(date: t, code: Int(c), low: l, high: h, rain: i < rain.count ? rain[i].map { Int($0) } : nil)
        }
        if let c = o["current"] as? [String: Any], let t = (c["temperature_2m"] as? NSNumber)?.doubleValue, let w = (c["weather_code"] as? NSNumber)?.intValue { now = (t, w) }
        guard !days.isEmpty else { return nil }
    }

    /// WMO weather codes in plain words.
    public static func words(_ code: Int) -> String {
        switch code {
        case 0: return "clear skies"
        case 1: return "mostly clear"
        case 2: return "partly cloudy"
        case 3: return "cloudy"
        case 45, 48: return "fog"
        case 51...57: return "drizzle"
        case 61, 66: return "light rain"
        case 63: return "rain"
        case 65, 67: return "heavy rain"
        case 71...77: return "snow"
        case 80: return "light showers"
        case 81: return "showers"
        case 82: return "heavy showers"
        case 85, 86: return "snow showers"
        case 95...99: return "thunderstorms"
        default: return "mixed weather"
        }
    }

    static func weekday(_ date: String) -> Int? {
        let p = date.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3, (1...12).contains(p[1]) else { return nil }
        // Sakamoto's method: 0 is Sunday.
        let t = [0, 3, 2, 5, 0, 3, 5, 1, 4, 6, 2, 4], y = p[1] < 3 ? p[0] - 1 : p[0]
        return (y + y / 4 - y / 100 + y / 400 + t[p[1] - 1] + p[2]) % 7
    }

    public static func dayName(_ date: String) -> String { weekday(date).map { WeatherQuestion.weekdays[$0].capitalized } ?? date }

    /// The day asked about. The first day in a forecast is today, where the place is.
    public func day(_ name: String) -> (day: Day, name: String)? {
        switch name {
        case "today", "week", "now": return (days[0], "Today")
        case "tomorrow": return days.count > 1 ? (days[1], "Tomorrow") : nil
        default:
            let hit = days.first { $0.date == name } ?? days.first { Self.weekday($0.date).map { WeatherQuestion.weekdays[$0] == name } ?? false }
            return hit.map { d in (d, d == days[0] ? "Today" : days.count > 1 && d == days[1] ? "Tomorrow" : Self.dayName(d.date)) }
        }
    }

    public func say(_ q: WeatherQuestion, place: String) -> String {
        guard let (d, name) = day(q.day) else { return "I can only see about two weeks ahead." }
        func t(_ v: Double) -> String { "\(Int(v.rounded()))" }
        let chance = d.rain.map { ", with \([8, 11, 18].contains($0) || (80...89).contains($0) ? "an" : "a") \($0)% chance of rain" } ?? ""
        if q.rain {
            // Code 51 and up is something falling from the sky.
            let verdict = (d.rain ?? (d.code >= 51 ? 70 : 10)) >= 60 ? "Yes, probably" : (d.rain ?? 0) >= 30 ? "Maybe" : "Probably not"
            return "\(verdict). \(name) in \(place): \(Self.words(d.code))\(chance)."
        }
        if q.day == "week" {
            let lo = days.prefix(7).map(\.low).min() ?? d.low, hi = days.prefix(7).map(\.high).max() ?? d.high
            let wet = days.prefix(7).filter { ($0.rain ?? 0) >= 60 }.count
            return "This week in \(place): \(t(lo)) to \(t(hi)) degrees, and rain is likely on \(wet == 0 ? "none" : wet == 7 ? "all" : "\(wet)") of the next seven days."
        }
        let start = name == "Today" ? now.map { "It's \(t($0.temp)) degrees in \(place) now, \(Self.words($0.code)). Today: " } : nil
        return (start ?? "\(name) in \(place): ") + "\(Self.words(d.code)), \(t(d.low)) to \(t(d.high)) degrees\(chance)."
    }
}
