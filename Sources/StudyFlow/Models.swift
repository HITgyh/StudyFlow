import Foundation
import CryptoKit

struct Issue: LocalizedError {
    let message: String
    init(_ text: String) { message = text }
    var errorDescription: String? { message }
}

extension Data {
    var digest: String { SHA256.hash(data: self).map { String(format: "%02x", $0) }.joined() }
}

struct Record: Codable, Identifiable, Equatable {
    let id, date, subject, category: String
    let duration_minutes: Int
    let content, notes: String
}

struct Snapshot: Codable {
    let schema_version: Int
    let records: [Record]

    func validate(_ days: Days) throws {
        guard schema_version == 1 else { throw Issue("不支持的学习数据版本") }
        var ids = Set<String>()
        var dates = Set<String>()
        var total = 0
        for row in records {
            guard !row.id.isEmpty, ids.insert(row.id).inserted,
                  !dates.insert(row.date).inserted || days.date(row.date) != nil, row.duration_minutes > 0,
                  row.duration_minutes <= Int.max - total else {
                throw Issue("学习记录异常：\(row.id)")
            }
            total += row.duration_minutes
        }
    }
}

struct Version: Codable, Equatable {
    let data_version, schema_version: Int
    let base_hash: String
    let record_count: Int
    let last_committed_at, coverage_start_date: String?
}

struct Proposal: Codable {
    struct Scope: Codable {
        let added_ids, modified_ids, deleted_ids: [String]
    }
    let proposal_schema_version: Int
    let proposal_id, created_at: String
    let base_version: Int
    let base_hash: String
    let change_scope: Scope
    let operation_description: String
    let data: Snapshot
}

struct Days {
    let calendar: Calendar
    let today: Date

    init(now: Date = Date(), zone: TimeZone = .current) {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        cal.firstWeekday = 2
        calendar = cal
        today = cal.startOfDay(for: now)
    }

    func key(_ day: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: day)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    func date(_ key: String) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard key.utf8.count == 10, parts.count == 3, (1...9999).contains(parts[0]),
              (1...12).contains(parts[1]), (1...31).contains(parts[2]),
              let value = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])),
              self.key(value) == key else { return nil }
        return calendar.startOfDay(for: value)
    }

    func shift(_ day: Date, _ n: Int, by unit: Calendar.Component = .day) -> Date {
        calendar.startOfDay(for: calendar.date(byAdding: unit, value: n, to: day)!)
    }

    func distance(_ a: Date, _ b: Date) -> Int {
        calendar.dateComponents([.day], from: a, to: b).day!
    }

    func start(_ unit: Calendar.Component, _ day: Date) -> Date {
        calendar.dateInterval(of: unit, for: day)!.start
    }

    func recent(_ n: Int, periodsAgo: Int = 0) -> ClosedRange<Date> {
        let end = shift(today, -max(0, periodsAgo) * n)
        return shift(end, 1 - n)...end
    }
}
