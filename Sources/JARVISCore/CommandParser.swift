import Foundation

/// What the user asked for, worked out from what they typed or said.
public enum Command: Equatable {
    case empty
    case help
    case briefing
    case greeting
    case thanks
    case settings
    case open(AppSection)
    case remind(text: String, at: Date)
    /// "remind me to stretch" with no time, or a time that makes no sense.
    case remindMissingTime
    case unknown(String)
}

/// Turns plain English into a `Command` using fixed rules.
///
/// This is the "rules first" layer from the plan: common commands are handled
/// here instantly and exactly. The local AI model (Stage 1) only sees what
/// these rules cannot handle.
public struct CommandParser {
    public var calendar: Calendar

    public init(calendar: Calendar = .current) {
        self.calendar = calendar
    }

    public func parse(_ raw: String, now: Date) -> Command {
        let text = clean(raw)
        if text.isEmpty { return .empty }

        if matches(#"^(?:help|what can you do|what can i say|commands)$"#, text) {
            return .help
        }
        if matches(#"^(?:briefing|daily briefing|my briefing|morning briefing|brief me|good morning|show (?:me )?(?:my |the )?briefing)$"#, text) {
            return .briefing
        }
        if matches(#"^(?:hi|hello|hey|hey jarvis|hello jarvis|good afternoon|good evening)$"#, text) {
            return .greeting
        }
        if matches(#"^(?:thanks|thank you|cheers)(?: jarvis)?$"#, text) {
            return .thanks
        }
        if matches(#"^(?:open |show )?(?:settings|preferences)$"#, text) {
            return .settings
        }
        if let groups = capture(#"^(?:open|show(?: me)?|go to|switch to)\s+(?:the\s+|my\s+)?(today|calendar|fitness|nutrition)(?:\s+(?:tab|page|view))?$"#, text),
           let name = groups[0]?.lowercased(),
           let section = AppSection(rawValue: name) {
            return .open(section)
        }
        if matches(#"^(?:remind me|set (?:a |an )?reminder)\b"#, text) {
            return parseReminder(text, now: now) ?? .remindMissingTime
        }
        return .unknown(text)
    }

    // MARK: - Reminders

    private static let timePattern = #"(\d{1,2})(?::(\d{2}))?\s*(am|pm|a\.m\.|p\.m\.)?"#

    /// The longest a reminder can be set ahead: 7 days.
    static let maxReminderSeconds = 7 * 24 * 3600

    private func parseReminder(_ raw: String, now: Date) -> Command? {
        let text = normalizeReminder(raw)
        // "remind me for 5pm" / "set a reminder for 10 seconds": "for" can
        // mean either a length of time or a clock time, so try both.
        if let g = capture(#"^remind me (?:for|after) (.+)$"#, text), let rest = g[0] {
            return parseReminderForm("remind me in " + rest, now: now)
                ?? parseReminderForm("remind me at " + rest, now: now)
        }
        return parseReminderForm(text, now: now)
    }

    private func parseReminderForm(_ text: String, now: Date) -> Command? {
        let time = Self.timePattern

        // "remind me in 10 seconds (to stretch)", "remind me in half an hour to eat"
        if let g = capture(#"^remind me in\s+(.+)$"#, text), let body = g[0] {
            let words = body.split(separator: " ").map(String.init)
            // The longest run of leading words that reads as a duration.
            for count in stride(from: words.count, to: 0, by: -1) {
                let prefix = words[0..<count].joined(separator: " ")
                guard let seconds = Self.parseDuration(prefix) else { continue }
                var rest = words[count...].joined(separator: " ")
                if let range = rest.range(of: #"^to\s+"#, options: [.regularExpression, .caseInsensitive]) {
                    rest.removeSubrange(range)
                }
                return relative(seconds: seconds, text: rest, now: now)
            }
        }
        // "remind me to stretch in 10 seconds" (splits at the last " in ")
        if let g = capture(#"^remind me\s+(?:to\s+)?(.+)\s+in\s+(.+)$"#, text),
           let tail = g[1], let seconds = Self.parseDuration(tail) {
            return relative(seconds: seconds, text: g[0], now: now)
        }
        // "remind me (tomorrow) at 5pm"
        if let g = capture(#"^remind me\s+(tomorrow\s+)?at\s+"# + time + "$", text) {
            return absolute(hour: g[1], minute: g[2], meridiem: g[3], tomorrow: g[0] != nil, text: nil, now: now)
        }
        // "remind me (tomorrow) at 5pm to go to the gym"
        if let g = capture(#"^remind me\s+(tomorrow\s+)?at\s+"# + time + #"\s+(?:to\s+)?(.+)$"#, text) {
            return absolute(hour: g[1], minute: g[2], meridiem: g[3], tomorrow: g[0] != nil, text: g[4], now: now)
        }
        // "remind me to go to the gym (tomorrow) at 5pm"
        if let g = capture(#"^remind me\s+(?:to\s+)?(.+?)\s+at\s+"# + time + "$", text) {
            var task = g[0] ?? ""
            var tomorrow = false
            if let range = task.range(of: #"\s+tomorrow$"#, options: [.regularExpression, .caseInsensitive]) {
                task.removeSubrange(range)
                tomorrow = true
            }
            return absolute(hour: g[1], minute: g[2], meridiem: g[3], tomorrow: tomorrow, text: task, now: now)
        }
        return nil
    }

    /// Rewrites other ways of asking into the "remind me ..." forms above.
    private func normalizeReminder(_ text: String) -> String {
        let rewrites: [(String, String)] = [
            (#"^set (?:a |an )?reminder\s+(for|in|at|after)\s+"#, "remind me $1 "),
            (#"^set (?:a |an )?reminder\s+"#, "remind me "),
            (#"\bat noon\b"#, "at 12pm"),
            (#"\bat midnight\b"#, "at 12am"),
            (#"\s*o['’]?clock\b"#, ""),
            (#"\s+"#, " "),
        ]
        var result = text
        for (pattern, template) in rewrites {
            result = result.replacingOccurrences(
                of: pattern, with: template, options: [.regularExpression, .caseInsensitive]
            )
        }
        return result.trimmingCharacters(in: .whitespaces)
    }

    private func relative(seconds: Int, text: String?, now: Date) -> Command? {
        guard seconds >= 1, seconds <= Self.maxReminderSeconds else { return nil }
        return .remind(text: tidy(text) ?? "", at: now.addingTimeInterval(TimeInterval(seconds)))
    }

    // MARK: - Durations

    private static let unitSeconds: [String: Double] = [
        "s": 1, "sec": 1, "secs": 1, "second": 1, "seconds": 1,
        "m": 60, "min": 60, "mins": 60, "minute": 60, "minutes": 60,
        "h": 3600, "hr": 3600, "hrs": 3600, "hour": 3600, "hours": 3600,
        "d": 86400, "day": 86400, "days": 86400,
        "week": 604_800, "weeks": 604_800,
    ]

    private static let smallNumbers: [String: Double] = [
        "a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5,
        "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10, "eleven": 11,
        "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16,
        "seventeen": 17, "eighteen": 18, "nineteen": 19,
    ]

    private static let onesWords: Set<String> = [
        "one", "two", "three", "four", "five", "six", "seven", "eight", "nine",
    ]

    private static let tens: [String: Double] = [
        "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50,
        "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90,
    ]

    /// Reads a length of time in everyday English and returns whole seconds:
    /// "10 seconds", "90 sec", "a minute", "half an hour", "an hour and a half",
    /// "1 hour 30 minutes", "1h30m", "2.5 hours", "twenty five minutes".
    /// Returns nil if any part of the text is not a duration.
    public static func parseDuration(_ raw: String) -> Int? {
        var text = raw.lowercased()
        let rewrites: [(String, String)] = [
            (#"\b(?:an?|one) (second|minute|hour|day|week) and a half\b"#, "1.5 $1s"),
            (#"\bhalf (?:an?|one) (second|minute|hour|day|week)\b"#, "0.5 $1s"),
            (#"\ba half (second|minute|hour|day|week)\b"#, "0.5 $1s"),
            (#"\b(?:a )?quarter (?:of an )?hour\b"#, "15 minutes"),
            (#"\ba couple(?: of)?\b"#, "2"),
            (#"\ba few\b"#, "3"),
            (#"(\d+(?:\.\d+)?) and a half\b"#, "$1.5"),
            (#"(\d)([a-z])"#, "$1 $2"),
            (#"([a-z])(\d)"#, "$1 $2"),
            (#"[,\-]"#, " "),
        ]
        for (pattern, template) in rewrites {
            text = text.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }

        let tokens = text.split(separator: " ").map(String.init).filter { $0 != "and" }
        guard !tokens.isEmpty else { return nil }

        var index = 0
        var total = 0.0
        while index < tokens.count {
            guard let parsed = number(in: tokens, at: index) else { return nil }
            index += parsed.used
            guard index < tokens.count, let unit = unitSeconds[tokens[index]] else { return nil }
            total += parsed.value * unit
            index += 1
        }
        guard total.isFinite, total >= 1, total <= Double(Int32.max) else { return nil }
        return Int(total.rounded())
    }

    /// A number written as digits ("10", "2.5") or words ("a", "twenty five").
    private static func number(in tokens: [String], at index: Int) -> (value: Double, used: Int)? {
        let token = tokens[index]
        if let value = Double(token) {
            return value.isFinite && value > 0 ? (value, 1) : nil
        }
        if let value = smallNumbers[token] {
            return (value, 1)
        }
        if let value = tens[token] {
            // "twenty five"
            if index + 1 < tokens.count, onesWords.contains(tokens[index + 1]),
               let ones = smallNumbers[tokens[index + 1]] {
                return (value + ones, 2)
            }
            return (value, 1)
        }
        return nil
    }

    private func absolute(hour: String?, minute: String?, meridiem: String?, tomorrow: Bool, text: String?, now: Date) -> Command? {
        guard let hour = hour.flatMap({ Int($0) }) else { return nil }
        let task = tidy(text) ?? ""
        let minuteValue = minute.flatMap { Int($0) } ?? 0
        guard let date = resolveTime(hour: hour, minute: minuteValue, meridiem: meridiem, dayOffset: tomorrow ? 1 : 0, now: now) else {
            return nil
        }
        return .remind(text: task, at: date)
    }

    /// The next moment matching the clock time. Without am/pm, "at 7" means
    /// whichever of 7:00 or 19:00 comes next.
    func resolveTime(hour: Int, minute: Int, meridiem: String?, dayOffset: Int, now: Date) -> Date? {
        guard (0...59).contains(minute) else { return nil }

        let hours: [Int]
        if let meridiem = meridiem?.replacingOccurrences(of: ".", with: "").lowercased() {
            guard (1...12).contains(hour) else { return nil }
            let base = hour % 12
            hours = [meridiem == "pm" ? base + 12 : base]
        } else {
            guard (0...23).contains(hour) else { return nil }
            hours = (1...11).contains(hour) ? [hour, hour + 12] : [hour]
        }

        let today = calendar.startOfDay(for: now)
        guard let day = calendar.date(byAdding: .day, value: dayOffset, to: today) else { return nil }
        let options = hours
            .compactMap { calendar.date(bySettingHour: $0, minute: minute, second: 0, of: day) }
            .sorted()
        if let next = options.first(where: { $0 > now }) {
            return next
        }
        // Already passed today: the earliest matching time tomorrow.
        if dayOffset == 0, let first = options.first {
            return calendar.date(byAdding: .day, value: 1, to: first)
        }
        return nil
    }

    // MARK: - Text helpers

    /// Trims whitespace and trailing punctuation, and drops a leading
    /// "Jarvis," or "please" and a trailing "please".
    private func clean(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while let last = text.last, ".!?".contains(last) {
            text.removeLast()
        }
        for pattern in [#"^(?:hey\s+)?jarvis[,:]?\s+(?=\S)"#, #"^please\s+"#, #",?\s+please$"#] {
            if let range = text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) {
                text.removeSubrange(range)
            }
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func tidy(_ text: String?) -> String? {
        guard var task = text?.trimmingCharacters(in: .whitespacesAndNewlines), !task.isEmpty else { return nil }
        while let last = task.last, ".,;:".contains(last) {
            task.removeLast()
        }
        return task.isEmpty ? nil : task
    }

    private func matches(_ pattern: String, _ text: String) -> Bool {
        capture(pattern, text) != nil
    }

    /// Returns the capture groups (nil where a group did not take part), or
    /// nil if the whole pattern does not match.
    private func capture(_ pattern: String, _ text: String) -> [String?]? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: range) else { return nil }
        guard match.numberOfRanges > 1 else { return [] }
        return (1..<match.numberOfRanges).map { index in
            let groupRange = match.range(at: index)
            guard groupRange.location != NSNotFound, let swiftRange = Range(groupRange, in: text) else {
                return nil
            }
            return String(text[swiftRange])
        }
    }
}
