import Foundation

@main
struct CoreTests {
    static func main() throws {
        try transactionTests()
        let zone = TimeZone(identifier: "America/Los_Angeles")!
        let base = Days(zone: zone)
        let d = Days(now: base.date("2024-03-11")!, zone: zone)
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fileManager.removeItem(at: root) }
        let w = Workspace(root: root)
        try w.initialize(days: d)
        let library = try w.load(days: d)
        precondition(library.version.data_version == 1 && library.version.coverage_start_date == "2024-03-11")
        precondition(library.analytics.metrics().average(calendar: true) == nil)
        let records = try w.file(Workspace.records)
        let version = try w.file(Workspace.version)
        let original = try Data(contentsOf: records)
        let meta = try Data(contentsOf: version)
        do { try w.initialize(); fatalError("重复初始化") } catch {}
        let settings = try w.file("data/settings.json")
        let old = Data(##"{"settings_schema_version":1,"preferences":{"theme":"custom","custom_theme_hex":"#FFFFFF"},"extra":7,"exam":{"other":9}}"##.utf8)
        try old.write(to: settings)
        let legacy = try w.load().settings
        let unchanged = try Data(contentsOf: settings)
        precondition(unchanged == old && legacy.preferences.resolvedTheme == "custom")
        precondition(legacy.preferences.average_mode == "study_days" && !legacy.preferences.show_average_line)
        var exam = legacy.exam
        exam.date = "2024-03-12"
        exam.date_status = "official"
        try legacy.save(exam, in: w)
        let updated = try w.load().settings
        let fields = try Settings.object(updated.original)
        precondition(fields["extra"] as? Int == 7 && (fields["exam"] as? Settings.Object)?["other"] as? Int == 9)
        precondition(updated.exam.countdown(d) == "还有 1 天" && updated.exam.date_source == "user_input")
        exam.date = "2024-03-11"
        precondition(exam.countdown(d) == "今天考试")
        exam.date = "2024-03-10"
        precondition(exam.countdown(d) == "考试已结束")
        exam.countdown_enabled = false
        precondition(exam.countdown(d) == nil)
        print("✓ A01–A02 空库、旧设置、未知键、独立保存和倒计时")

        func row(_ id: String, _ date: String, _ subject: String, _ minutes: Int) -> Record {
            Record(id: id, date: date, subject: subject, category: "练习", duration_minutes: minutes,
                   content: "阅读", notes: "Note")
        }
        let rows = [row("a","2024-03-05","行测",60), row("b","2024-03-10","申论",150),
                    row("c","2024-03-12","扩展",100)]
        let a = try Analytics(rows, days: d, coverage: d.date("2024-02-27"))
        let q = Query(range: d.recent(7))
        for length in [7,30,90] {
            let now = d.recent(length)
            let previous = d.recent(length,periodsAgo:1)
            precondition(d.shift(previous.upperBound,1) == now.lowerBound)
            precondition(d.distance(previous.lowerBound,previous.upperBound) == length-1)
            precondition(d.recent(length,periodsAgo:-1) == now)
            precondition(a.buckets(Query(range:previous)).count == length)
        }
        let m = a.metrics(q)
        precondition(m.total == 210 && m.average(calendar: true) == 30 && m.average(calendar: false) == 105)
        precondition(a.buckets(q).map(\.minutes) == [60,0,0,0,0,150,0])
        precondition(a.metrics(Query(range: d.recent(7), subject: "行测")).total == 60)
        precondition(a.query(Query(text: "note")).rows.minutes == 310 && a.query().future.minutes == 100)
        precondition(a.recent.count == 2 && m.share(Module(subject: "行测", category: "练习")) == 1)
        precondition(a.compare(q)?.minutes == 210 && a.compare(q)?.average(calendar: false) == nil)
        precondition(a.compare(Query()) == nil && a.compare(Query(range: d.recent(8))) == nil)
        print("✓ A03 日均、补零、筛选、未来记录、模块和覆盖范围")

        precondition(d.date("2023-02-29") == nil && d.key(d.shift(d.date("2024-03-01")!, -1)) == "2024-02-29")
        precondition(d.key(d.start(.weekOfYear, d.date("2025-01-01")!)) == "2024-12-30")
        precondition(d.distance(d.date("2024-03-10")!, d.today) == 1)
        precondition(Days(now: d.today, zone: TimeZone(identifier: "Pacific/Honolulu")!).key(d.today) == "2024-03-10")
        let streak = try Analytics(rows + [row("d","2024-03-09","扩展",1)], days: d)
        let today = streak.metrics(Query(range: d.recent(1)))
        precondition(today.streak == 2 && today.throughYesterday && today.longest == 2)
        let gap = d.date("2024-03-08")!
        precondition(streak.metrics(Query(range: gap...gap)).streak == 0)
        let january = Days(now: d.date("2024-01-30")!, zone: d.calendar.timeZone)
        let practice = (1...10).reversed().map { i in
            row(String(i), String(format:"2024-01-%02d",i), "扩展", 300)
        }
        let januaryMetrics = try Analytics(practice, days:january).metrics()
        precondition(januaryMetrics.total == 3000 && januaryMetrics.average(calendar:true) == 100)
        precondition(a.buckets(Query(range: d.recent(90))).first?.unit == .day)
        precondition(a.buckets(Query(range: d.recent(365))).first?.unit == .weekOfYear)
        precondition(a.buckets(Query(range: d.recent(91))).first?.unit == .weekOfYear)
        precondition(a.buckets(Query(range: d.recent(366))).first?.unit == .month)
        precondition(a.weeks.count == 8 && a.weeks.last?.minutes == 0)
        precondition([0,1,59,60,119,120,239,240,359,360].map(Analytics.level) == [0,1,1,2,2,3,3,4,4,5])
        let heat = a.heatmap(months: 3)
        precondition(heat.count % 7 == 0 && heat.suffix(6).allSatisfy { $0 == nil })
        print("✓ A04–A05 闰日、跨年、夏令时、时区、连续天数、分桶和热力图")

        let proposal = Proposal(proposal_schema_version: 2, proposal_id: UUID().uuidString,
            created_at: "2024-03-11T12:00:00-07:00", base_version: 1, base_hash: original.digest,
            change_scope: .init(added_ids: ["a"], modified_ids: [], deleted_ids: []),
            operation_description: "新增", data: Snapshot(schema_version: 1, records: [rows[0]]))
        let temp = try w.file("inbox/proposals/new.tmp")
        try JSONEncoder().encode(proposal).write(to: temp)
        let ready = DispatchSemaphore(value: 0)
        let found = DispatchSemaphore(value: 0)
        let monitor = Monitor(w) { result in
            switch result {
            case .failure(let error): fatalError(error.localizedDescription)
            case .success(let ids):
                if ids.isEmpty { ready.signal() }
                if ids == [proposal.proposal_id] { found.signal() }
            }
        }
        try withExtendedLifetime(monitor) {
            monitor.start()
            precondition(ready.wait(timeout: .now() + 5) == .success)
            try fileManager.moveItem(at: temp, to: w.file("inbox/proposals/new.json"))
            precondition(found.wait(timeout: .now() + 5) == .success)
            try fileManager.copyItem(at: w.file("inbox/proposals/new.json"), to: w.file("inbox/proposals/copy.json"))
            precondition(found.wait(timeout: .now() + 5) == .success)
        }
        let after = try Data(contentsOf: records)
        let afterMeta = try Data(contentsOf: version)
        precondition(original == after && meta == afterMeta)
        // Simulate an existing library, including a legacy version without coverage metadata.
        let existing = try JSONEncoder().encode(Snapshot(schema_version: 1, records: rows))
        try existing.write(to: records)
        let v = Version(data_version: 2, schema_version: 1, base_hash: existing.digest,
                        record_count: 3, last_committed_at: nil, coverage_start_date: nil)
        try JSONEncoder().encode(v).write(to: version)
        let loaded = try w.load(days: d)
        precondition(loaded.analytics.metrics().total == 210 && loaded.analytics.compare(q) == nil)
        try (existing + Data(" ".utf8)).write(to: records)
        do { _ = try w.load(); fatalError("哈希校验失败") } catch {}
        try fileManager.removeItem(at: version)
        do { _ = try w.load(); fatalError("缺版本") } catch {}
        do { try w.initialize(); fatalError("覆盖已有文件") } catch {}
        print("✓ 真实文件事件、临时文件、重命名、去重、正式数据隔离、哈希异常与缺版本保护")
    }
}
