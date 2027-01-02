import Foundation
import UltimaCore

/// Forecasts from Open-Meteo: free, no account and no key. It gets a city's name and position, nothing else.
enum Weather {
    static let cityKey = "jarvisCity"
    private static let lock = NSLock()
    private static var places: [String: (name: String, lat: Double, lon: Double)] = [:]
    private static var kept: [String: (Forecast, Date)] = [:]

    /// Your city from Settings, or else the one your Mac's clock is set to.
    static var home: String {
        let c = (UserDefaults.standard.string(forKey: cityKey) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return c.isEmpty ? clockCity : c
    }
    static var clockCity: String { TimeZone.current.identifier.split(separator: "/").last.map { $0.replacingOccurrences(of: "_", with: " ") } ?? "" }

    struct Problem: Error { let say: String }

    static func ask(_ q: WeatherQuestion) async throws -> (place: String, forecast: Forecast) {
        let wanted = q.place.isEmpty || q.place == "here" ? home : q.place
        guard !wanted.isEmpty else { throw Problem(say: "Which city? You can set yours in Settings, \(Persona.current.name).") }
        let key = wanted.lowercased()
        let (known, old) = lock.withLock { (places[key], kept[key]) }
        if let known, let old, Date().timeIntervalSince(old.1) < 900 { return (known.name, old.0) }
        let p: (name: String, lat: Double, lon: Double)
        if let known { p = known } else {
            let d = try await get("https://geocoding-api.open-meteo.com/v1/search", ["name": wanted, "count": "1", "language": "en", "format": "json"])
            let hit = ((try? JSONSerialization.jsonObject(with: d) as? [String: Any])?["results"] as? [[String: Any]])?.first
            guard let hit, let lat = (hit["latitude"] as? NSNumber)?.doubleValue, let lon = (hit["longitude"] as? NSNumber)?.doubleValue else { throw Problem(say: "I couldn't find a place called \(wanted).") }
            p = (hit["name"] as? String ?? wanted, lat, lon)
        }
        var ask = ["latitude": "\(p.lat)", "longitude": "\(p.lon)", "timezone": "auto", "forecast_days": "14", "current": "temperature_2m,weather_code",
                   "daily": "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max"]
        if Locale.current.measurementSystem == .us { ask["temperature_unit"] = "fahrenheit" }
        guard let f = Forecast(try await get("https://api.open-meteo.com/v1/forecast", ask)) else { throw Problem(say: "The weather service sent something I couldn't read. Try again later?") }
        lock.withLock { places[key] = p; kept[key] = (f, Date()) }
        return (p.name, f)
    }

    private static func get(_ url: String, _ query: [String: String]) async throws -> Data {
        var c = URLComponents(string: url)!
        c.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        var r = URLRequest(url: c.url!, timeoutInterval: 8)
        r.setValue("weather", forHTTPHeaderField: "User-Agent")
        do {
            let (d, response) = try await URLSession.shared.data(for: r)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Problem(say: "The weather service isn't answering right now.") }
            return d
        } catch let p as Problem { throw p } catch { throw Problem(say: "I can't reach the weather service. Are you online?") }
    }

    static func card(_ f: Forecast, place: String) -> Card? {
        let unit = Locale.current.measurementSystem == .us ? "°F" : "°C"
        let rows = f.days.prefix(7).enumerated().map { i, d in
            [i == 0 ? "Today" : Forecast.dayName(d.date), Forecast.words(d.code).prefix(1).uppercased() + Forecast.words(d.code).dropFirst(), "\(Int(d.low.rounded())) to \(Int(d.high.rounded()))\(unit)", d.rain.map { "\($0)%" } ?? ""]
        }
        return Card(["title": "Weather in \(place)", "blocks": [["type": "table", "columns": ["Day", "Weather", "Temperature", "Rain"], "rows": rows]], "sources": [["title": "Open-Meteo", "url": "https://open-meteo.com/"]]])
    }
}
