import Foundation

/// "10 km to mi", "72f in c", "3 cups to ml", "1.5 gb in mb".
public enum UnitConverter {

    public struct Result: Equatable, Sendable {
        public let value: Double
        public let fromValue: Double
        public let fromSymbol: String
        public let toSymbol: String
    }

    struct Entry {
        let symbol: String
        let category: String
        let unit: Dimension
    }

    public static func convert(_ input: String) -> Result? {
        guard let parsed = parse(input),
              let from = lookup(parsed.from), let to = lookup(parsed.to),
              from.category == to.category, from.symbol != to.symbol else { return nil }
        let base = from.unit.converter.baseUnitValue(fromValue: parsed.value)
        let out = to.unit.converter.value(fromBaseUnitValue: base)
        guard out.isFinite else { return nil }
        // Six significant digits: precise enough to be useful, short enough to read at a glance.
        let tidy = Double(String(format: "%.6g", out)) ?? out
        return Result(value: tidy, fromValue: parsed.value, fromSymbol: from.symbol, toSymbol: to.symbol)
    }

    // MARK: Parsing

    static let pattern = try! NSRegularExpression(
        pattern: #"^\s*(-?[0-9][0-9.,]*)\s*([a-z°²/ .]+?)\s+(?:to|in|into|as|=|->|→)\s+([a-z°²/ .]+?)\s*$"#,
        options: [.caseInsensitive]
    )

    static func parse(_ input: String) -> (value: Double, from: String, to: String)? {
        let s = input.lowercased()
        let range = NSRange(s.startIndex..., in: s)
        guard let m = pattern.firstMatch(in: s, range: range), m.numberOfRanges == 4,
              let r1 = Range(m.range(at: 1), in: s), let r2 = Range(m.range(at: 2), in: s), let r3 = Range(m.range(at: 3), in: s),
              let value = Double(s[r1].replacingOccurrences(of: ",", with: ""))
        else { return nil }
        return (value, String(s[r2]).trimmingCharacters(in: .whitespaces), String(s[r3]).trimmingCharacters(in: .whitespaces))
    }

    static func lookup(_ name: String) -> Entry? {
        table[name] ?? table[name.hasSuffix("s") ? String(name.dropLast()) : name]
    }

    // MARK: Units

    static let day = UnitDuration(symbol: "d", converter: UnitConverterLinear(coefficient: 86_400))
    static let week = UnitDuration(symbol: "wk", converter: UnitConverterLinear(coefficient: 604_800))
    static let year = UnitDuration(symbol: "yr", converter: UnitConverterLinear(coefficient: 31_557_600))

    static let table: [String: Entry] = {
        var t: [String: Entry] = [:]
        func add(_ category: String, _ symbol: String, _ unit: Dimension, _ names: [String]) {
            let e = Entry(symbol: symbol, category: category, unit: unit)
            for n in names + [symbol.lowercased()] { t[n] = e }
        }
        // Length
        add("length", "m", UnitLength.meters, ["meter", "metre"])
        add("length", "km", UnitLength.kilometers, ["kilometer", "kilometre", "kms"])
        add("length", "cm", UnitLength.centimeters, ["centimeter", "centimetre"])
        add("length", "mm", UnitLength.millimeters, ["millimeter", "millimetre"])
        add("length", "mi", UnitLength.miles, ["mile"])
        add("length", "ft", UnitLength.feet, ["foot", "feet"])
        add("length", "in", UnitLength.inches, ["inch", "inche"])
        add("length", "yd", UnitLength.yards, ["yard"])
        add("length", "nmi", UnitLength.nauticalMiles, ["nautical mile"])
        // Mass
        add("mass", "kg", UnitMass.kilograms, ["kilo", "kilogram", "kgs"])
        add("mass", "g", UnitMass.grams, ["gram", "gr"])
        add("mass", "mg", UnitMass.milligrams, ["milligram"])
        // Foundation rounds these; use the exact international definitions.
        add("mass", "lb", UnitMass(symbol: "lb", converter: UnitConverterLinear(coefficient: 0.45359237)), ["lbs", "pound"])
        add("mass", "oz", UnitMass(symbol: "oz", converter: UnitConverterLinear(coefficient: 0.028349523125)), ["ounce"])
        add("mass", "st", UnitMass.stones, ["stone"])
        add("mass", "t", UnitMass.metricTons, ["tonne", "metric ton"])
        // Temperature
        add("temperature", "°C", UnitTemperature.celsius, ["c", "celsius", "°c", "degc"])
        add("temperature", "°F", UnitTemperature.fahrenheit, ["f", "fahrenheit", "°f", "degf"])
        add("temperature", "K", UnitTemperature.kelvin, ["k", "kelvin"])
        // Volume
        add("volume", "L", UnitVolume.liters, ["l", "liter", "litre"])
        add("volume", "mL", UnitVolume.milliliters, ["ml", "milliliter", "millilitre"])
        add("volume", "gal", UnitVolume.gallons, ["gallon"])
        add("volume", "qt", UnitVolume.quarts, ["quart"])
        add("volume", "pt", UnitVolume.pints, ["pint"])
        add("volume", "cup", UnitVolume.cups, ["cups"])
        add("volume", "fl oz", UnitVolume.fluidOunces, ["floz", "fluid ounce"])
        add("volume", "tbsp", UnitVolume.tablespoons, ["tablespoon"])
        add("volume", "tsp", UnitVolume.teaspoons, ["teaspoon"])
        add("volume", "m³", UnitVolume.cubicMeters, ["m3", "cubic meter"])
        // Speed
        add("speed", "mph", UnitSpeed.milesPerHour, [])
        add("speed", "km/h", UnitSpeed.kilometersPerHour, ["kph", "kmh"])
        add("speed", "m/s", UnitSpeed.metersPerSecond, ["mps"])
        add("speed", "kn", UnitSpeed.knots, ["knot", "kt"])
        // Area
        add("area", "m²", UnitArea.squareMeters, ["m2", "sqm", "square meter"])
        add("area", "km²", UnitArea.squareKilometers, ["km2", "square kilometer"])
        add("area", "ft²", UnitArea.squareFeet, ["ft2", "sqft", "square feet", "square foot"])
        add("area", "mi²", UnitArea.squareMiles, ["mi2", "sqmi", "square mile"])
        add("area", "ac", UnitArea.acres, ["acre"])
        add("area", "ha", UnitArea.hectares, ["hectare"])
        // Data (decimal, like Finder)
        add("data", "B", UnitInformationStorage.bytes, ["b", "byte"])
        add("data", "bit", UnitInformationStorage.bits, [])
        add("data", "KB", UnitInformationStorage.kilobytes, ["kb", "kilobyte"])
        add("data", "MB", UnitInformationStorage.megabytes, ["mb", "megabyte"])
        add("data", "GB", UnitInformationStorage.gigabytes, ["gb", "gigabyte"])
        add("data", "TB", UnitInformationStorage.terabytes, ["tb", "terabyte"])
        add("data", "GiB", UnitInformationStorage.gibibytes, ["gib", "gibibyte"])
        add("data", "MiB", UnitInformationStorage.mebibytes, ["mib", "mebibyte"])
        // Time
        add("time", "ms", UnitDuration.milliseconds, ["millisecond"])
        add("time", "s", UnitDuration.seconds, ["sec", "second"])
        add("time", "min", UnitDuration.minutes, ["minute", "mins"])
        add("time", "h", UnitDuration.hours, ["hr", "hrs", "hour"])
        add("time", "d", day, ["day"])
        add("time", "wk", week, ["week"])
        add("time", "yr", year, ["year"])
        // Energy
        add("energy", "kcal", UnitEnergy.kilocalories, ["calorie", "cal"])
        add("energy", "kJ", UnitEnergy.kilojoules, ["kj", "kilojoule"])
        add("energy", "J", UnitEnergy.joules, ["j", "joule"])
        add("energy", "kWh", UnitEnergy.kilowattHours, ["kwh"])
        return t
    }()
}
