import Foundation

/// Formats numbers for the command bar: grouped for reading, plain for copying.
public enum NumberDisplay {
    public static func pretty(_ v: Double, locale: Locale = .current) -> String {
        if v != 0 && (abs(v) >= 1e15 || abs(v) < 1e-6) {
            return String(format: "%.6g", v)
        }
        let f = NumberFormatter()
        f.locale = locale
        f.numberStyle = .decimal
        f.maximumFractionDigits = 10
        f.usesGroupingSeparator = true
        return f.string(from: NSNumber(value: v)) ?? String(v)
    }

    /// For the clipboard: no grouping, "." decimal separator, no trailing ".0".
    public static func plain(_ v: Double) -> String {
        if v == v.rounded() && abs(v) < 1e15 { return String(Int64(v)) }
        return String(format: "%.12g", v)
    }
}
