import Foundation

/// Inline calculator for the command bar.
///
/// Supports + − × ÷ ^ (right-assoc), parentheses, implicit multiplication ("2pi", "3(4+1)"),
/// postfix ! and %, "20% of 150", "150 + 10%" (= 165), thousands separators ("1,000"),
/// functions (sqrt cbrt sin cos tan asin acos atan ln log log2 abs round floor ceil exp)
/// and constants (pi π e tau).
///
/// Returns nil for anything that isn't clearly math, so typing "e" or "42" doesn't
/// show a calculator row.
public enum Calculator {

    public static func evaluate(_ input: String) -> Double? {
        guard let tokens = Lexer.tokenize(input), !tokens.isEmpty else { return nil }
        guard looksLikeMath(tokens) else { return nil }
        var parser = Parser(tokens: tokens)
        guard let operand = parser.parseExpression(0), parser.atEnd else { return nil }
        let value = operand.value
        guard value.isFinite else { return nil }
        // Tame floating point noise: 0.1 + 0.2 → 0.3
        return Double(String(format: "%.12g", value)) ?? value
    }

    // MARK: - Tokens

    enum Token: Equatable {
        case number(Double)
        case op(Character)          // + - * / ^ ! %
        case lparen, rparen
        case function(String)
        case constant(Double)
    }

    static let functions: [String: (Double) -> Double] = [
        "sqrt": { $0.squareRoot() }, "cbrt": { cbrt($0) },
        "sin": { sin($0) }, "cos": { cos($0) }, "tan": { tan($0) },
        "asin": { asin($0) }, "acos": { acos($0) }, "atan": { atan($0) },
        "ln": { log($0) }, "log": { log10($0) }, "log2": { log2($0) },
        "abs": { Swift.abs($0) }, "round": { $0.rounded() }, "floor": { $0.rounded(.down) },
        "ceil": { $0.rounded(.up) }, "exp": { exp($0) },
    ]

    static let constants: [String: Double] = [
        "pi": .pi, "π": .pi, "e": M_E, "tau": 2 * .pi,
    ]

    static func looksLikeMath(_ tokens: [Token]) -> Bool {
        var operands = 0
        for t in tokens {
            switch t {
            case .op, .function: return true
            case .number, .constant: operands += 1
            default: break
            }
        }
        // "2pi" (implicit multiplication) is math; a lone "42" or "pi" is not.
        return operands >= 2
    }

    // MARK: - Lexer

    enum Lexer {
        static func tokenize(_ s: String) -> [Token]? {
            let chars = Array(s.lowercased())
            var tokens: [Token] = []
            var i = 0

            func prevIsValue() -> Bool {
                switch tokens.last {
                case .number, .constant, .rparen, .op("!"), .op("%"): return true
                default: return false
                }
            }

            while i < chars.count {
                let ch = chars[i]
                if ch.isWhitespace { i += 1; continue }

                if ch.isNumber || (ch == "." && i + 1 < chars.count && chars[i + 1].isNumber) {
                    var text = ""
                    while i < chars.count {
                        let c = chars[i]
                        if c.isNumber || c == "." {
                            text.append(c); i += 1
                        } else if c == ",", isThousandsSeparator(chars, at: i) {
                            i += 1
                        } else {
                            break
                        }
                    }
                    guard let v = Double(text) else { return nil }
                    tokens.append(.number(v))
                    continue
                }

                switch ch {
                case "+", "-", "*", "/", "^", "!", "%":
                    tokens.append(.op(ch)); i += 1; continue
                case "×", "·": tokens.append(.op("*")); i += 1; continue
                case "÷": tokens.append(.op("/")); i += 1; continue
                case "−": tokens.append(.op("-")); i += 1; continue
                case "(": tokens.append(.lparen); i += 1; continue
                case ")": tokens.append(.rparen); i += 1; continue
                default: break
                }

                if ch.isLetter || ch == "π" {
                    var word = ""
                    while i < chars.count, chars[i].isLetter || chars[i] == "π" || (chars[i].isNumber && word == "log") {
                        word.append(chars[i]); i += 1
                    }
                    if word == "x" && prevIsValue() { tokens.append(.op("*")); continue }
                    if word == "of" && tokens.last == .op("%") { tokens.append(.op("*")); continue }
                    if functions[word] != nil { tokens.append(.function(word)); continue }
                    if let c = constants[word] { tokens.append(.constant(c)); continue }
                    return nil
                }
                return nil
            }
            return tokens
        }

        /// "1,000" yes; "1,2" no; "f(1,2)" no.
        static func isThousandsSeparator(_ chars: [Character], at i: Int) -> Bool {
            guard i + 3 < chars.count else { return false }
            for k in 1...3 { guard chars[i + k].isNumber else { return false } }
            if i + 4 < chars.count, chars[i + 4].isNumber { return false }
            return true
        }
    }

    // MARK: - Pratt parser

    struct Operand {
        var value: Double
        var isPercent = false
    }

    struct Parser {
        let tokens: [Token]
        var pos = 0
        var atEnd: Bool { pos == tokens.count }

        init(tokens: [Token]) { self.tokens = tokens }

        mutating func peek() -> Token? { pos < tokens.count ? tokens[pos] : nil }
        mutating func next() -> Token? { defer { pos += 1 }; return peek() }

        static func infixPower(_ t: Token) -> (left: Int, right: Int)? {
            switch t {
            case .op("+"), .op("-"): return (10, 11)
            case .op("*"), .op("/"): return (20, 21)
            case .op("^"): return (41, 40)          // right associative
            // Implicit multiplication: a value followed directly by "(", a number, a constant or a function.
            case .lparen, .number, .constant, .function: return (20, 21)
            default: return nil
            }
        }

        mutating func parseExpression(_ minPower: Int) -> Operand? {
            guard var lhs = parsePrefix() else { return nil }

            while let t = peek() {
                // Postfix operators bind tightest.
                if t == .op("!") {
                    pos += 1
                    guard lhs.value >= 0, lhs.value <= 170, lhs.value == lhs.value.rounded() else { return nil }
                    lhs = Operand(value: factorial(lhs.value))
                    continue
                }
                if t == .op("%") {
                    pos += 1
                    lhs = Operand(value: lhs.value / 100, isPercent: true)
                    continue
                }
                guard let power = Self.infixPower(t), power.left >= minPower else { break }

                let implicit: Bool
                switch t {
                case .op: implicit = false; pos += 1
                default: implicit = true    // don't consume; the operand parser will
                }
                guard let rhs = parseExpression(power.right) else { return nil }

                if implicit {
                    lhs = Operand(value: lhs.value * rhs.value)
                    continue
                }
                switch t {
                case .op("+"): lhs = Operand(value: rhs.isPercent ? lhs.value * (1 + rhs.value) : lhs.value + rhs.value)
                case .op("-"): lhs = Operand(value: rhs.isPercent ? lhs.value * (1 - rhs.value) : lhs.value - rhs.value)
                case .op("*"): lhs = Operand(value: lhs.value * rhs.value)
                case .op("/"):
                    guard rhs.value != 0 else { return nil }
                    lhs = Operand(value: lhs.value / rhs.value)
                case .op("^"): lhs = Operand(value: pow(lhs.value, rhs.value))
                default: return nil
                }
            }
            return lhs
        }

        mutating func parsePrefix() -> Operand? {
            guard let t = next() else { return nil }
            switch t {
            case .number(let v): return Operand(value: v)
            case .constant(let v): return Operand(value: v)
            case .op("-"):
                // Unary minus binds looser than ^ so -2^2 = -4.
                guard let v = parseExpression(30) else { return nil }
                return Operand(value: -v.value, isPercent: v.isPercent)
            case .op("+"):
                return parseExpression(30)
            case .lparen:
                guard let v = parseExpression(0), next() == .rparen else { return nil }
                return Operand(value: v.value)
            case .function(let name):
                guard let f = Calculator.functions[name] else { return nil }
                // Accept "sqrt(9)" and "sqrt 9".
                guard let arg = parseExpression(30) else { return nil }
                return Operand(value: f(arg.value))
            default:
                return nil
            }
        }

        func factorial(_ n: Double) -> Double {
            var r = 1.0
            var i = 2.0
            while i <= n { r *= i; i += 1 }
            return r
        }
    }
}
