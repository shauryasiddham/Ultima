import Foundation

/// Writes symbols out the way a person says them, for the natural voice ("$12.50" came out as "dollar 12.50").
public enum SpokenText {
    private static let money: [(sign: String, one: String, many: String)] = [
        ("S\\$", "Singapore dollar", "Singapore dollars"), ("US\\$", "US dollar", "US dollars"), ("\\$", "dollar", "dollars"),
        ("€", "euro", "euros"), ("£", "pound", "pounds"), ("₹", "rupee", "rupees"), ("¥", "yen", "yen"),
    ]
    private static let units = [("\\s*°\\s*C\\b", " degrees"), ("\\s*°\\s*F\\b", " degrees Fahrenheit"), ("\\s*°", " degrees"),
                                ("\\s*km/h\\b", " kilometres an hour"), ("\\s*&\\s*", " and ")]

    public static func plain(_ text: String) -> String {
        var s = text.replacingOccurrences(of: "*", with: "").replacingOccurrences(of: "`", with: "")
        for m in money {
            let number = "(\\d[\\d,]*(?:\\.\\d+)?)(\\s(?:thousand|million|billion|trillion))?"
            s = s.replacingOccurrences(of: "(?<![A-Za-z])\(m.sign)\\s?1(?![\\d.,]*\\d)(?!\\s(?:thousand|million|billion|trillion))", with: "1 \(m.one)", options: .regularExpression)
            s = s.replacingOccurrences(of: "(?<![A-Za-z])\(m.sign)\\s?\(number)", with: "$1$2 \(m.many)", options: .regularExpression)
        }
        for (sign, words) in units { s = s.replacingOccurrences(of: sign, with: words, options: .regularExpression) }
        return s.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
    }
}
