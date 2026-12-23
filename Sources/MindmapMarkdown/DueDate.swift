import Foundation

/// The day a task is due, without a time. In the file it's `📅 2026-12-31` at the end of the topic,
/// which is how the Tasks plugin for Obsidian writes it.
struct DueDate: Hashable, Comparable, Sendable {
    let iso: String

    static func < (a: DueDate, b: DueDate) -> Bool { a.iso < b.iso }
    static var today: DueDate { DueDate(Date()) }

    private static var calendar: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = .current; return c }

    /// `nil` when there's no such day, such as February 30.
    init?(year: Int, month: Int, day: Int) {
        guard (1...9999).contains(year), (1...12).contains(month), (1...31).contains(day) else { return nil }
        let wanted = DateComponents(year: year, month: month, day: day, hour: 12)
        guard let date = Self.calendar.date(from: wanted), Self.calendar.component(.day, from: date) == day else { return nil }
        iso = String(format: "%04d-%02d-%02d", year, month, day)
    }

    init?(iso: String) {
        let parts = iso.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, parts.map(\.count) == [4, 2, 2], let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]) else { return nil }
        self.init(year: y, month: m, day: d)
    }

    init(_ date: Date) {
        let c = Self.calendar.dateComponents([.year, .month, .day], from: date)
        iso = String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    private var parts: [Int] { iso.split(separator: "-").compactMap { Int($0) } }
    /// Noon, so that changing the clocks never moves it to another day.
    var date: Date { Self.calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12)) ?? Date() }

    func adding(_ unit: Calendar.Component, _ count: Int) -> DueDate { Self.calendar.date(byAdding: unit, value: count, to: date).map { DueDate($0) } ?? self }

    /// The first Monday after this day.
    var nextWeek: DueDate { next(weekday: 2) }
    /// The first such day after this one. 1 is Sunday.
    private func next(weekday: Int) -> DueDate {
        let ahead = (weekday - Self.calendar.component(.weekday, from: date) + 7) % 7
        return adding(.day, ahead == 0 ? 7 : ahead)
    }

    // MARK: In words

    private static func formatter(_ template: String) -> DateFormatter {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.setLocalizedDateFormatFromTemplate(template)
        return f
    }
    private static let short = formatter("MMMd"), withYear = formatter("yMMMd"), full = formatter("yMMMMEEEEd")

    func label(today: DueDate = .today) -> String {
        if self == today { return "Today" }
        if self == today.adding(.day, 1) { return "Tomorrow" }
        if self == today.adding(.day, -1) { return "Yesterday" }
        return (parts[0] == today.parts[0] ? Self.short : Self.withYear).string(from: date)
    }
    var spelledOut: String { Self.full.string(from: date) }

    // MARK: Reading what someone typed

    private static let months = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"]
    private static let weekdays = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
    private static func position(of word: String, in names: [String]) -> Int? {
        guard word.count >= 3 else { return nil }
        // Besides three letters, people write "sept", "tues" and "thurs".
        return names.firstIndex { $0 == word || ($0.hasPrefix(word) && word.count <= 5) }.map { $0 + 1 }
    }
    /// Whether 1/2 is January 2 here, or February 1.
    static let monthComesFirst: Bool = {
        let format = DateFormatter.dateFormat(fromTemplate: "Md", options: 0, locale: .current) ?? "M/d"
        guard let m = format.firstIndex(of: "M"), let d = format.firstIndex(of: "d") else { return true }
        return m < d
    }()

    /// Understands `2026-12-31`, `dec 31`, `31 dec 2027`, `12/31`, `friday`, `today`, `tomorrow`,
    /// `next week` and `in 3 days`. A day without a year is the next one there is.
    init?(typed text: String, today: DueDate = .today, monthFirst: Bool = DueDate.monthComesFirst) {
        let words = text.lowercased().replacingOccurrences(of: ",", with: " ").split(whereSeparator: \.isWhitespace).map(String.init)
        func upcoming(_ month: Int, _ day: Int, _ year: Int?) -> DueDate? {
            if let year { return DueDate(year: year < 100 ? 2000 + year : year, month: month, day: day) }
            // February 29 can be a few years away.
            return (0...8).lazy.compactMap { DueDate(year: today.parts[0] + $0, month: month, day: day) }.first { $0 >= today }
        }
        func number(_ word: String) -> Int? {
            let digits = ["st", "nd", "rd", "th"].contains { word.hasSuffix($0) } ? String(word.dropLast(2)) : word
            return digits.allSatisfy { "0123456789".contains($0) } && digits.count <= 4 ? Int(digits) : nil
        }
        func found() -> DueDate? {
            switch words.count {
            case 1:
                let word = words[0]
                if word == "today" { return today }
                if word == "tomorrow" { return today.adding(.day, 1) }
                if let day = Self.position(of: word, in: Self.weekdays) { return today.next(weekday: day) }
                if let date = DueDate(iso: word) { return date }
                let numbers = word.split(separator: "/", omittingEmptySubsequences: false).map { number(String($0)) }
                guard (2...3).contains(numbers.count), let a = numbers[0], let b = numbers[1], numbers.count == 2 || numbers[2] != nil else { return nil }
                return upcoming(monthFirst ? a : b, monthFirst ? b : a, numbers.count == 3 ? numbers[2] : nil)
            case 2 where words == ["next", "week"]: return today.nextWeek
            case 2 where words == ["next", "month"]: return today.adding(.month, 1)
            case 2 where words[0] == "next": return Self.position(of: words[1], in: Self.weekdays).map { today.next(weekday: $0) }
            case 3 where words[0] == "in":
                guard let count = ["a", "an", "one"].contains(words[1]) ? 1 : number(words[1]) else { return nil }
                switch words[2] {
                case "day", "days": return today.adding(.day, count)
                case "week", "weeks": return today.adding(.day, count * 7)
                case "month", "months": return today.adding(.month, count)
                default: return nil
                }
            case 2, 3:
                let year = words.count == 3 ? number(words[2]) : nil
                if words.count == 3 && year == nil { return nil }
                if let month = Self.position(of: words[0], in: Self.months), let day = number(words[1]) { return upcoming(month, day, year) }
                if let month = Self.position(of: words[1], in: Self.months), let day = number(words[0]) { return upcoming(month, day, year) }
                return nil
            default: return nil
            }
        }
        guard let date = found() else { return nil }
        self = date
    }

    // MARK: In a topic's title

    private static let mark = try! NSRegularExpression(pattern: #"(?<!\S)[\x{1F4C5}\x{1F4C6}\x{1F5D3}]\x{FE0F}?\s*([0-9]{4}-[0-9]{2}-[0-9]{2})(?!\S)"#)
    private static let typed = try! NSRegularExpression(pattern: #"^(.*\S)\s+@([^\s@#\[\]][^@#\[\]]{1,17}?)((?:\s+#\S+)*)$"#)

    var text: String { "📅 " + iso }

    /// Takes the date out of a title. `nil` when there's none, or nothing else.
    static func split(_ title: String) -> (rest: String, due: DueDate)? {
        guard title.unicodeScalars.contains(where: { [0x1F4C5, 0x1F4C6, 0x1F5D3].contains($0.value) }) else { return nil }
        for m in mark.matches(in: title, range: NSRange(title.startIndex..., in: title)) {
            guard let whole = Range(m.range, in: title), let day = Range(m.range(at: 1), in: title), let due = DueDate(iso: String(title[day])) else { continue }
            let rest = [title[..<whole.lowerBound], title[whole.upperBound...]].map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            return rest.isEmpty ? nil : (rest.joined(separator: " "), due)
        }
        return nil
    }

    /// Reads `Pay rent @friday #home` as someone types it: the words without the date, and the date.
    static func read(_ text: String, today: DueDate = .today) -> (rest: String, due: DueDate)? {
        guard text.contains("@"), let m = typed.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let words = Range(m.range(at: 1), in: text), let day = Range(m.range(at: 2), in: text), let tags = Range(m.range(at: 3), in: text),
              let due = DueDate(typed: String(text[day]), today: today) else { return nil }
        return (String(text[words]) + text[tags], due)
    }
}

extension MindNode {
    var due: DueDate? { TitleParts(title).due }

    /// Something with a due date is a task, so it becomes one. A topic without words can't have a date.
    mutating func setDue(_ due: DueDate?) {
        var parts = TitleParts(title)
        guard !parts.words.isEmpty else { return }
        parts.due = due
        if due != nil, parts.done == nil { parts.done = false }
        title = parts.title
    }

    /// Like `setLabel`, for words someone typed, where `@friday` at the end is a due date.
    mutating func setTyped(_ text: String, today: DueDate = .today) {
        guard let (rest, due) = DueDate.read(text, today: today) else { setLabel(text); return }
        setLabel(rest)
        setDue(due)
    }

    init(typed text: String, today: DueDate = .today) {
        self.init(title: text)
        if let (rest, due) = DueDate.read(text, today: today) { title = rest; setDue(due) }
    }

    /// The date for formats that have no place of their own for it.
    var dueSuffix: String { due.map { " " + $0.text } ?? "" }
}
