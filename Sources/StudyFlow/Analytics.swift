import Foundation

struct Module: Hashable {
    let subject, category: String
}

struct Query {
    var range: ClosedRange<Date>?
    var subject: String?
    var module: Module?
    var text = ""

    func matches(_ row: Record) -> Bool {
        (subject == nil || subject == row.subject)
        && (module == nil || module == Module(subject: row.subject, category: row.category))
        && (text.isEmpty || [row.subject, row.category, row.content, row.notes].contains {
            $0.localizedCaseInsensitiveContains(text)
        })
    }
}

extension Array where Element == Record {
    var minutes: Int { reduce(0) { $0 + $1.duration_minutes } }
}

struct Results {
    let rows: [Record]
    let future: [Record]
    var groups: [String: [Record]] { Dictionary(grouping: rows, by: \.date) }
}

struct Metrics {
    let daily: [Date: Int]
    let subjects: [String: Int]
    let modules: [Module: [Record]]
    let calendarDays, streak, longest: Int
    let throughYesterday: Bool
    var total: Int { subjects.values.reduce(0, +) }
    var studyDays: Int { daily.count }
    func average(calendar: Bool) -> Double? {
        let count = calendar ? calendarDays : studyDays
        return count > 0 ? Double(total) / Double(count) : nil
    }
    func share(_ subject: String) -> Double? {
        total > 0 ? Double(subjects[subject, default: 0]) / Double(total) : nil
    }
    func share(_ module: Module) -> Double? {
        guard let denominator = subjects[module.subject] else { return nil }
        return Double(modules[module, default: []].minutes) / Double(denominator)
    }
    func last(_ module: Module) -> String? { modules[module]?.first?.date }
}

struct Comparison {
    let current, previous: Metrics
    var minutes: Int { current.total - previous.total }
    var days: Int { current.studyDays - previous.studyDays }
    var streak: Int { current.streak - previous.streak }
    func average(calendar: Bool) -> Double? {
        guard let a = current.average(calendar: calendar),
              let b = previous.average(calendar: calendar) else { return nil }
        return (a - b).rounded()
    }
}

struct Bucket {
    let range: ClosedRange<Date>
    let unit: Calendar.Component
    let subjects: [String: Int]
    var minutes: Int { subjects.values.reduce(0, +) }
}

struct Analytics {
    let days: Days
    let coverage: Date?
    private let history: [(day: Date, row: Record)]

    init(_ records: [Record], days: Days, coverage: Date? = nil) throws {
        self.days = days
        self.coverage = coverage
        var dates = [String: Date]()
        history = try records.map { row -> (day: Date, row: Record) in
            guard let day = dates[row.date] ?? days.date(row.date) else { throw Issue("日期无效") }
            dates[row.date] = day
            return (day, row)
        }.sorted { $0.day > $1.day }
    }

    func query(_ q: Query = Query()) -> Results {
        let hits = history.filter { (q.range?.contains($0.day) ?? true) && q.matches($0.row) }
        return Results(rows: hits.map(\.row), future: hits.prefix { $0.day > days.today }.map(\.row))
    }

    var recent: [Record] { Array(history.lazy.filter { $0.day <= days.today }.prefix(5).map(\.row)) }

    func metrics(_ q: Query = Query()) -> Metrics {
        let end = min(q.range?.upperBound ?? days.today, days.today)
        let past = history.filter { $0.day <= end && q.matches($0.row) }
        let start = q.range?.lowerBound ?? past.last?.day
        let count = start.map { max(0, days.distance($0, end) + 1) } ?? 0
        let hits = past.filter { q.range?.contains($0.day) ?? true }
        let rows = hits.map(\.row)
        let dates = Set(past.map(\.day))
        let yesterday = days.shift(end, -1)
        let fallback = end == days.today && !dates.contains(end) && dates.contains(yesterday)
        var cursor = fallback ? yesterday : end
        var streak = 0, longest = 0, run = 0
        while dates.contains(cursor) {
            streak += 1
            cursor = days.shift(cursor, -1)
        }
        for date in dates.sorted() {
            run = dates.contains(days.shift(date, -1)) ? run + 1 : 1
            longest = max(longest, run)
        }
        return Metrics(
            daily: Dictionary(grouping: hits, by: \.day).mapValues { $0.map(\.row).minutes },
            subjects: Dictionary(grouping: rows, by: \.subject).mapValues(\.minutes),
            modules: Dictionary(grouping: rows) { Module(subject: $0.subject, category: $0.category) },
            calendarDays: count, streak: streak, longest: longest, throughYesterday: fallback)
    }

    func compare(_ q: Query) -> Comparison? {
        guard let range = q.range, let coverage, range.upperBound <= days.today else { return nil }
        let n = days.distance(range.lowerBound, range.upperBound) + 1
        let start = days.shift(range.lowerBound, -n)
        guard start >= coverage else { return nil }
        var previous = q
        previous.range = start...days.shift(range.lowerBound, -1)
        return Comparison(current: metrics(q), previous: metrics(previous))
    }

    func buckets(_ q: Query, unit forced: Calendar.Component? = nil) -> [Bucket] {
        let hits = history.filter { $0.day <= days.today && q.matches($0.row) && (q.range?.contains($0.day) ?? true) }
        guard var start = q.range?.lowerBound ?? hits.last?.day else { return [] }
        let end = min(q.range?.upperBound ?? days.today, days.today)
        let n = days.distance(start, end) + 1
        let unit = forced ?? (n <= 90 ? .day : n <= 365 ? .weekOfYear : .month)
        let grouped = Dictionary(grouping: hits) { days.start(unit, $0.day) }
        var result = [Bucket]()
        while start <= end {
            let anchor = days.start(unit, start)
            let next = days.shift(anchor, 1, by: unit)
            let rows = grouped[anchor, default: []].map(\.row)
            result.append(Bucket(range: start...min(end, days.shift(next, -1)), unit: unit,
                                 subjects: Dictionary(grouping: rows, by: \.subject).mapValues(\.minutes)))
            start = next
        }
        return result
    }

    var weeks: [Bucket] {
        let start = days.shift(days.start(.weekOfYear, days.today), -7, by: .weekOfYear)
        return buckets(Query(range: start...days.today), unit: .weekOfYear)
    }

    static func level(_ minutes: Int) -> Int {
        [1, 60, 120, 240, 360].filter { minutes >= $0 }.count
    }

    func heatmap(months: Int) -> [Int?] {
        let start = days.shift(days.shift(days.today, -months, by: .month), 1)
        let first = days.start(.weekOfYear, start)
        let last = days.shift(days.start(.weekOfYear, days.today), 6)
        let daily = metrics().daily
        return (0...days.distance(first, last)).map {
            let day = days.shift(first, $0)
            return day < start || day > days.today ? nil : Self.level(daily[day, default: 0])
        }
    }
}
