import Foundation

struct Exam: Codable, Equatable {
    var name, date, date_status, date_source: String
    var countdown_enabled: Bool

    func countdown(_ days: Days) -> String? {
        guard countdown_enabled, let target = days.date(date) else { return nil }
        let delta = days.distance(days.today, target)
        let label = date_status == "estimated" ? "预计 · " : ""
        return label + (delta > 0 ? "还有 \(delta) 天" : delta == 0 ? "今天考试" : "考试已结束")
    }
}

struct Preferences: Decodable {
    let appearance, week_start, theme, average_mode, records_view: String
    let custom_theme_hex: String?
    let subject_colors: [String: String]
    let show_average_line: Bool

    var resolvedTheme: String {
        let themes = ["vital_green","ocean_blue","indigo","sunset_orange","rose_red","ice_cyan","sakura_pink"]
        if theme == "custom", custom_theme_hex?.range(of: "^#[0-9a-fA-F]{6}$", options: .regularExpression) != nil {
            return theme
        }
        return themes.contains(theme) ? theme : "vital_green"
    }
}

struct Settings {
    typealias Object = [String: Any]
    let original: Data
    let exam: Exam
    let preferences: Preferences

    static func object(_ bytes: Data) throws -> Object {
        guard let dict = try JSONSerialization.jsonObject(with: bytes) as? Object else {
            throw Issue("设置格式错误")
        }
        return dict
    }

    init(_ bytes: Data, days: Days) throws {
        original = bytes
        let raw = try Self.object(bytes)
        let defaults = try Self.object(Data(Templates.settings.utf8))
        guard raw["settings_schema_version"] as? Int == 1 else { throw Issue("不支持的设置版本") }
        func merged(_ key: String) throws -> Data {
            guard let base = defaults[key] as? Object, let values = (raw[key] ?? Object()) as? Object
            else { throw Issue("设置字段无效：\(key)") }
            return try JSONSerialization.data(withJSONObject: base.merging(values) { _, new in new })
        }
        exam = try JSONDecoder().decode(Exam.self, from: merged("exam"))
        preferences = try JSONDecoder().decode(Preferences.self, from: merged("preferences"))
        guard days.date(exam.date) != nil, ["estimated","official"].contains(exam.date_status),
              !exam.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { throw Issue("请检查考试名称、日期和状态") }
    }

    func save(_ updated: Exam, in workspace: Workspace) throws {
        try Store(workspace).locked { try saveLocked(updated, in: workspace) }
    }

    func update(_ changes: Object, in workspace: Workspace) throws {
        try Store(workspace).locked {
            var raw = try Self.object(original)
            var preferences = raw["preferences"] as? Object ?? [:]
            preferences.merge(changes) { _, new in new }
            raw["preferences"] = preferences
            try persist(raw, in: workspace)
        }
    }

    private func saveLocked(_ updated: Exam, in workspace: Workspace) throws {
        var raw = try Self.object(original)
        var fields = raw["exam"] as? Object ?? [:]
        var value = updated
        if value.date != exam.date { value.date_source = "user_input" }
        fields.merge(try Self.object(JSONEncoder().encode(value))) { _, new in new }
        raw["exam"] = fields
        try persist(raw, in: workspace)
    }

    private func persist(_ raw: Object, in workspace: Workspace) throws {
        let bytes = try JSONSerialization.data(withJSONObject: raw, options: [.prettyPrinted, .sortedKeys])
        _ = try Settings(bytes, days: Days())
        let url = try workspace.file("data/settings.json")
        guard try Data(contentsOf: url) == original else { throw Issue("设置已变化，请重新打开目录") }
        let backup = url.deletingLastPathComponent().appendingPathComponent("settings.\(UUID()).bak")
        try original.write(to: backup, options: .withoutOverwriting)
        guard try Data(contentsOf: backup) == original, try Data(contentsOf: url) == original
        else { throw Issue("设置备份校验失败或文件已改变") }
        try bytes.write(to: url, options: .atomic)
    }
}
