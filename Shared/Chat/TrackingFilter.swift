import Foundation

/// Document-navigation rules from uBlock and AdGuard tracking lists.
nonisolated struct TrackingFilter: Sendable {
    private struct Rule: Sendable {
        let exception: Bool
        let pattern: NSRegularExpression?
        let include: [String]
        let exclude: [String]
        let name: String
        let expression: NSRegularExpression?
        let inverse: Bool

        func matches(_ url: String, host: String) -> Bool {
            func matchesHost(_ domain: String) -> Bool { host == domain || host.hasSuffix("." + domain) }
            return (include.isEmpty || include.contains(where: matchesHost)) && !exclude.contains(where: matchesHost)
                && (pattern.map { $0.firstMatch(in: url, range: NSRange(url.startIndex..., in: url)) != nil } ?? true)
        }

        func selects(_ pair: Substring) -> Bool {
            if let expression {
                let raw = String(pair)
                let hit = [raw, raw.removingPercentEncoding ?? raw].contains {
                    expression.firstMatch(in: $0, range: NSRange($0.startIndex..., in: $0)) != nil
                }
                return hit != inverse
            }
            return name.isEmpty || ((pair.prefix { $0 != "=" } == name) != inverse)
        }
    }

    private let rules: [Rule]
    let lifetime: TimeInterval

    init?(_ text: String) {
        var parsed: [Rule] = []
        var lifetime: TimeInterval = 5 * 86400
        for line in text.split(whereSeparator: \.isNewline) {
            let line = line.trimmingCharacters(in: .whitespaces)
            if line.lowercased().hasPrefix("! expires:") {
                let parts = line.dropFirst(10).split(separator: " ")
                if let first = parts.first, let amount = Double(first), amount.isFinite {
                    lifetime = min(
                        30 * 86400,
                        max(3600, amount * (parts.dropFirst().first?.lowercased().hasPrefix("hour") == true ? 3600 : 86400)))
                }
            }
            if let rule = Self.parse(line) { parsed.append(rule) }
        }
        guard !parsed.isEmpty else { return nil }
        rules = parsed
        self.lifetime = lifetime
    }

    private static let optionSeparator = try? NSRegularExpression(
        pattern: #"\$(?=(?:[\w~-]+(?:=[^,]*)?,)*(?:removeparam|queryprune)(?:[=,]|$))"#)

    private static func parse(_ line: String) -> Rule? {
        guard !line.hasPrefix("!"), !line.hasPrefix("["), line.count < 8192,
            let match = optionSeparator?.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
            let separator = Range(match.range, in: line)
        else { return nil }
        var pattern = String(line[..<separator.lowerBound])
        let exception = pattern.hasPrefix("@@")
        if exception { pattern.removeFirst(2) }
        var include: [String] = [], exclude: [String] = []
        var selector: String?
        var sensitive = false
        for option in line[separator.upperBound...].split(separator: ",") {
            let parts = option.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            let value = parts.count == 2 ? String(parts[1]) : ""
            switch parts.first {
            case "removeparam", "queryprune": selector = value
            case "domain", "from", "denyallow":
                for domain in value.lowercased().split(separator: "|") {
                    if domain.hasPrefix("~") {
                        exclude.append(String(domain.dropFirst()))
                    } else if parts.first == "denyallow" {
                        exclude.append(String(domain))
                    } else {
                        include.append(String(domain))
                    }
                }
            case "match-case": sensitive = true
            case "document", "doc", "all", "~3p", "~third-party", "1p", "first-party", "important": continue
            default: return nil
            }
        }
        guard var name = selector else { return nil }
        let inverse = name.hasPrefix("~")
        if inverse { name.removeFirst() }
        var expression: NSRegularExpression?
        if name.hasPrefix("/") {
            guard let end = name.lastIndex(of: "/"), end != name.startIndex else { return nil }
            let flags = name[name.index(after: end)...]
            guard flags.isEmpty || flags == "i" else { return nil }
            expression = try? NSRegularExpression(
                pattern: String(name[name.index(after: name.startIndex)..<end]), options: flags == "i" ? .caseInsensitive : [])
            guard expression != nil else { return nil }
        }
        var matcher: NSRegularExpression?
        if !pattern.isEmpty && pattern != "*" {
            var regex = ""
            if pattern.hasPrefix("/"), pattern.hasSuffix("/"), pattern.count > 1 {
                regex = String(pattern.dropFirst().dropLast())
            } else {
                if pattern.hasPrefix("||") {
                    regex = #"^https?://(?:[^/?#@]*@)?(?:[^./?#:@]+\.)*"#
                    pattern.removeFirst(2)
                } else if pattern.hasPrefix("|") {
                    regex = "^"; pattern.removeFirst()
                }
                let anchoredEnd = pattern.hasSuffix("|")
                if anchoredEnd { pattern.removeLast() }
                for char in pattern {
                    switch char {
                    case "*": regex += ".*"
                    case "^": regex += #"(?:[^A-Za-z0-9_.%\-]|$)"#
                    default: regex += NSRegularExpression.escapedPattern(for: String(char))
                    }
                }
                if anchoredEnd { regex += "$" }
            }
            matcher = try? NSRegularExpression(pattern: regex, options: sensitive ? [] : .caseInsensitive)
            guard matcher != nil else { return nil }
        }
        return Rule(
            exception: exception, pattern: matcher, include: include, exclude: exclude, name: name, expression: expression,
            inverse: inverse)
    }

    func clean(_ raw: String, host: String) -> String {
        let fragment = raw.firstIndex(of: "#") ?? raw.endIndex
        guard let query = raw[..<fragment].firstIndex(of: "?") else { return raw }
        let matching = rules.filter { $0.matches(raw, host: host) }
        let pairs = raw[raw.index(after: query)..<fragment].split(separator: "&", omittingEmptySubsequences: false)
        let kept = pairs.filter { pair in
            matching.contains { $0.exception && $0.selects(pair) } || !matching.contains { !$0.exception && $0.selects(pair) }
        }
        guard kept.count != pairs.count else { return raw }
        return String(raw[..<query]) + (kept.isEmpty ? "" : "?" + kept.joined(separator: "&")) + raw[fragment...]
    }
}
