import Foundation

/// Emits YAML 1.2 double-quoted scalars for front matter string values.
public enum YamlEscape {
    private static let indicatorPrefixes: Set<Character> = [
        "-", "?", "&", "*", "!", "|", ">", "[", "{", "@", "#", "'", "\"", ":",
    ]

    public static func escape(_ value: String) -> String {
        if needsQuoting(value) {
            return "\"" + escapeDoubleQuoted(value) + "\""
        }
        return value
    }

    /// Inverse of `escape` for double-quoted YAML 1.2 scalars.
    /// Strips exactly one enclosing quote pair when present, then unescapes.
    public static func unescape(_ value: String) -> String {
        guard value.count >= 2, value.first == "\"", value.last == "\"" else {
            return value
        }
        let inner = value.dropFirst().dropLast()
        return unescapeDoubleQuoted(String(inner))
    }

    private static func needsQuoting(_ value: String) -> Bool {
        if value.isEmpty {
            return true
        }
        if let first = value.first, indicatorPrefixes.contains(first) {
            return true
        }
        if value.first?.isWhitespace == true || value.last?.isWhitespace == true {
            return true
        }
        if value.contains(where: { $0.isNewline || $0 < "\u{20}" }) {
            return true
        }
        if value.contains(":") || value.contains("#") || value.contains("\"") || value.contains("\\") {
            return true
        }
        if looksLikeBoolean(value) || looksLikeNumber(value) {
            return true
        }
        return false
    }

    private static func escapeDoubleQuoted(_ value: String) -> String {
        var result = ""
        for char in value {
            switch char {
            case "\\":
                result += "\\\\"
            case "\"":
                result += "\\\""
            case "\n":
                result += "\\n"
            case "\r":
                result += "\\r"
            case "\t":
                result += "\\t"
            default:
                if char < "\u{20}" {
                    let code = char.unicodeScalars.first!.value
                    result += String(format: "\\u%04x", code)
                } else {
                    result.append(char)
                }
            }
        }
        return result
    }

    private static func unescapeDoubleQuoted(_ value: String) -> String {
        var result = ""
        var index = value.startIndex
        while index < value.endIndex {
            let char = value[index]
            if char != "\\" {
                result.append(char)
                index = value.index(after: index)
                continue
            }

            let next = value.index(after: index)
            guard next < value.endIndex else {
                result.append("\\")
                break
            }

            switch value[next] {
            case "\\":
                result.append("\\")
                index = value.index(after: next)
            case "\"":
                result.append("\"")
                index = value.index(after: next)
            case "n":
                result.append("\n")
                index = value.index(after: next)
            case "r":
                result.append("\r")
                index = value.index(after: next)
            case "t":
                result.append("\t")
                index = value.index(after: next)
            case "u":
                let hexStart = value.index(after: next)
                if value.distance(from: hexStart, to: value.endIndex) >= 4 {
                    let hexEnd = value.index(hexStart, offsetBy: 4)
                    let hex = String(value[hexStart ..< hexEnd])
                    if let code = UInt32(hex, radix: 16),
                       let scalar = Unicode.Scalar(code)
                    {
                        result.append(Character(scalar))
                        index = hexEnd
                    } else {
                        result.append("\\")
                        result.append(value[next])
                        index = value.index(after: next)
                    }
                } else {
                    result.append("\\")
                    result.append(value[next])
                    index = value.index(after: next)
                }
            default:
                result.append("\\")
                result.append(value[next])
                index = value.index(after: next)
            }
        }
        return result
    }

    private static func looksLikeBoolean(_ value: String) -> Bool {
        switch value.lowercased() {
        case "true", "false", "yes", "no", "on", "off":
            true
        default:
            false
        }
    }

    private static func looksLikeNumber(_ value: String) -> Bool {
        if value.hasPrefix("0") && value.count > 1 && !value.hasPrefix("0.") {
            return true
        }

        if value.hasPrefix("0x") || value.hasPrefix("-0x") || value.hasPrefix("+0x") {
            let hexStart = value.hasPrefix("-") || value.hasPrefix("+") ? 3 : 2
            let hex = String(value.dropFirst(hexStart))
            if !hex.isEmpty, hex.allSatisfy(\.isHexDigit) {
                return true
            }
        }

        let scanner = Scanner(string: value)
        scanner.locale = Locale(identifier: "en_US_POSIX")
        if scanner.scanDouble() != nil, scanner.isAtEnd {
            return true
        }
        return false
    }
}
