import Foundation

struct Library {
    let version: Version
    let settings: Settings
    let analytics: Analytics
    let needsRulesReview: Bool
}

struct Workspace {
    let root: URL
    private let fm = FileManager.default
    static let inbox = "inbox/proposals"
    static let records = "data/study_records.json"
    static let version = "data/current_version.json"

    func file(_ path: String) throws -> URL {
        var url = root
        for part in path.split(separator: "/") {
            guard part != "..", part != "." else { throw Issue("路径无效") }
            url.appendPathComponent(String(part))
            if (try? fm.destinationOfSymbolicLink(atPath: url.path)) != nil {
                throw Issue("请检查目录中的符号链接：\(path)")
            }
        }
        return url
    }

    func initialize(days: Days = Days(), rebuilding: String? = nil) throws {
        guard try fm.contentsOfDirectory(atPath: root.path).isEmpty else {
            throw Issue("仅可在空目录初始化，已有内容保持原样")
        }
        if let rebuilding { try Data(rebuilding.utf8).write(to: file(".incomplete"), options: .withoutOverwriting) }
        for dir in ["rules", "data", Self.inbox, "feedback/results", "system/proposal_archive",
                    "system/recovery", "system/backups", "system/logs", "system/transactions"] {
            try fm.createDirectory(at: file(dir), withIntermediateDirectories: true)
        }
        func create(_ path: String, _ text: String) throws {
            try Data(text.utf8).write(to: file(path), options: .withoutOverwriting)
        }
        try create("README.md", Templates.readme)
        try create("rules/AI_EDITING_RULES.md", Templates.rules)
        try create("rules/DATA_SCHEMA.md", Templates.schema)
        try JSONEncoder().encode(Templates.categories).write(to: file("rules/CATEGORIES.json"), options: .withoutOverwriting)
        try create("data/settings.json", Templates.settings)
        for log in ["logs/audit", "logs/errors", "transactions/journal"] {
            try create("system/\(log).jsonl", "")
        }
        try create("system/transactions/active_transaction.json", "null")
        try create("system/backups/backup_manifest.json", "[]")
        try create("feedback/latest_status.json", "null")
        let bytes = try JSONEncoder().encode(Snapshot(schema_version: 1, records: []))
        try bytes.write(to: file(Self.records), options: .withoutOverwriting)
        let v = Version(data_version: 1, schema_version: 1, base_hash: bytes.digest, record_count: 0,
                        last_committed_at: nil, coverage_start_date: days.key(days.today))
        var fields = try Settings.object(JSONEncoder().encode(v))
        fields["last_committed_at"] = NSNull()
        try JSONSerialization.data(withJSONObject: fields).write(to: file(Self.version), options: .withoutOverwriting)
    }

    func load(days: Days = Days()) throws -> Library {
        func read(_ path: String) throws -> Data { try Data(contentsOf: file(path)) }
        let active = try file("system/transactions/active_transaction.json")
        if fm.fileExists(atPath: active.path),
           try String(contentsOf: active, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines) != "null" {
            throw Issue("检测到未完成事务，已暂停读取")
        }
        let a = try read(Self.version)
        let bytes = try read(Self.records)
        let version = try JSONDecoder().decode(Version.self, from: a)
        let snapshot = try JSONDecoder().decode(Snapshot.self, from: bytes)
        guard try read(Self.version) == a, version.schema_version == 1, version.data_version > 0,
              version.base_hash == bytes.digest, version.record_count == snapshot.records.count else {
            throw Issue("版本、哈希或记录条数不一致，已暂停读取")
        }
        try snapshot.validate(days)
        let settings = try Settings(read("data/settings.json"), days: days)
        let coverage = version.coverage_start_date.flatMap(days.date)
        let rules: Void? = try? Store(self).checkRules()
        return Library(version: version, settings: settings,
                       analytics: try Analytics(snapshot.records, days: days, coverage: coverage),
                       needsRulesReview: rules == nil)
    }
}
