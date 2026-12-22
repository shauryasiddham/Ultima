import Foundation

/// Colour codes for the colour picker.
public enum ColorHex {
    /// "#RRGGBB" from 0…1 sRGB components (clamped, rounded to the nearest step).
    public static func string(red: Double, green: Double, blue: Double) -> String {
        func c(_ v: Double) -> Int { Int((min(1, max(0, v.isFinite ? v : 0)) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", c(red), c(green), c(blue))
    }
}
