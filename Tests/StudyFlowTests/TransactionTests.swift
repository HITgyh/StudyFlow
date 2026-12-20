import Foundation

private func expect(_ value: @autoclosure () throws -> Bool, line: Int = #line) throws {
    guard try value() else { throw Issue("断言失败，TransactionTests.swift 第 \(line) 行") }
}

private func fails<T>(_ body: () throws -> T, line: Int = #line) throws {
    do { _ = try body() } catch { return }
    throw Issue("预期失败，TransactionTests.swift 第 \(line) 行")
}

private struct Fixture {
    let store: Store
    let base: Version
    let row = Record(id: "a", date: "2024-01-01", subject: "行测", category: "模块", duration_minutes: 90,
                     content: "  =SECRET", notes: "笔记,\"内容\"\n换行")

    init(_ parent: URL) throws {
        let root = parent.appendingPathComponent(uniqueID(), isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        let w = Workspace(root: root)
        try w.initialize()
        store = Store(w)
        base = try store.baseline().version
    }

    func proposal(_ id: String = "p", version: Version? = nil, added: [String] = ["a"],
                  rows: [Record]? = nil) throws -> Data {
        let v = version ?? base
        return try encoded(Proposal(proposal_schema_version: 2, proposal_id: id, created_at: timestamp(),
            base_version: v.data_version, base_hash: v.base_hash,
            change_scope: .init(added_ids: added, modified_ids: [], deleted_ids: []),
            operation_description: "新增", data: Snapshot(schema_version: 1, records: rows ?? [row])))
    }

    @discardableResult
    func send(_ data: Data, stop: String = "") throws -> Feedback {
        let name = uniqueID() + ".json"
        try store.write(data, Workspace.inbox + "/" + name)
        return try Store(store.workspace) { if $0 == stop { throw Issue("注入中断 " + stop) } }
            .process(name, bytes: data)
    }
}

func transactionTests() throws {
    if CommandLine.arguments.count == 4, CommandLine.arguments[1] == "--interrupt-test" {
        let folder = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        let child = Store(Workspace(root: folder)) { if $0 == CommandLine.arguments[3] { _exit(73) } }
        _ = try child.process("crash.json", bytes: child.read(Workspace.inbox + "/crash.json"))
        throw Issue("未到达中断点")
    }
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(uniqueID(), isDirectory: true)
    try fm.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: root) }
    let crash = try Fixture(root)
    let child = Process()
    child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
    child.arguments = ["--interrupt-test", crash.store.workspace.root.path, "replaced"]
    try crash.store.write(crash.proposal(), Workspace.inbox + "/crash.json")
    try child.run()
    child.waitUntilExit()
    try expect(child.terminationStatus == 73)
    try expect(crash.store.openLibrary().version.data_version == 2)
    try expect(crash.store.backups().count == 1)
    let resultFile = try crash.store.workspace.file(Store.resultPath("p"))
    try fm.removeItem(at: resultFile)
    try expect(crash.store.openLibrary().version.data_version == 2)
    try expect(crash.store.decode(Feedback.self, Store.resultPath("p")).status == "ACCEPTED")
    try crash.store.write(Data("{}".utf8), Store.resultPath("p"))
    try fails { try crash.store.openLibrary() }
    try expect(crash.store.baseline().version.data_version == 2)
    print("✓ 子进程在原子替换后直接退出、重启补齐、反馈缺失与错配保护")

    let legacy = try Fixture(root)
    try legacy.store.write(Data(Templates.detectionOnly.utf8), "README.md")
    try fails { try legacy.send(legacy.proposal()) }
    try expect(legacy.store.backups().isEmpty)
    try legacy.store.upgradeDetectionTemplate()
    try legacy.store.checkRules()
    try legacy.store.write(Data("custom".utf8), "README.md")
    try fails { try legacy.store.upgradeDetectionTemplate() }
    try expect(legacy.store.read("README.md") == Data("custom".utf8))

    let blocked = try Fixture(root)
    let badTarget = try blocked.store.workspace.file("system/backups")
    let saved = try blocked.store.workspace.file("system/backups.saved")
    let broken = Store(blocked.store.workspace) { point in
        if point == "beforeBackup" { try fm.moveItem(at: badTarget, to: saved) }
    }
    let attempted = try blocked.proposal()
    try blocked.store.write(attempted, Workspace.inbox + "/test.json")
    try fails { try broken.process("test.json", bytes: attempted) }
    try expect(blocked.store.baseline().version == blocked.base)
    try expect(!blocked.store.exists(Store.resultPath("p")))
    try fm.moveItem(at: saved, to: badTarget)
    try expect(blocked.store.backups().isEmpty)

    let full = Store(blocked.store.workspace, capacity: { _ in 0 })
    try fails { try full.process("test.json", bytes: attempted) }
    try expect(blocked.store.backups().isEmpty && blocked.store.baseline().version == blocked.base)
    try fails { try full.export(to: root) }
    try expect(!fm.fileExists(atPath: root.appendingPathComponent("StudyFlow-Export").path))

    let unsafe = try Fixture(root)
    try fails { try unsafe.send(unsafe.proposal(), stop: "replaced") }
    let unknown = Data("external change".utf8)
    try unsafe.store.write(unknown, Workspace.records)
    try fails { try unsafe.store.previewDeletion(unsafe.store.backups()[0]) }
    try fails { try unsafe.store.openLibrary() }
    try expect(unsafe.store.read(Workspace.records) == unknown)
    try expect(!unsafe.store.exists(Store.resultPath("p")))
    let evidence = try fm.contentsOfDirectory(atPath: unsafe.store.workspace.file("system/recovery").path)
    try expect(!evidence.isEmpty)
    print("✓ 旧模板升级、实际备份路径失效、活动事务删除保护与未知哈希保全")

    let batch = try Fixture(root)
    let records = (0..<802).map { i in
        Record(id: "r" + String(i), date: "2024-02-29", subject: "扩展", category: "自定义",
               duration_minutes: 5, content: "练习", notes: "")
    }
    try batch.send(batch.proposal("batch", added: records.map(\.id), rows: records))
    let batchVersion = try batch.store.baseline().version
    let loss = try batch.proposal("loss", version: batchVersion, added: [], rows: Array(records.prefix(2)))
    try expect(batch.send(loss).error_code == "CHANGE_SCOPE_MISMATCH")
    try expect(batch.store.backups().count == 1)
    var mixed = Array(records.dropFirst(2))
    mixed.append(batch.row)
    mixed.append(Record(id: "r0", date: "2024-02-28", subject: "行测", category: "模块",
                        duration_minutes: 15, content: "", notes: "更新"))
    var body = try Settings.object(batch.proposal("mixed", version: batchVersion, rows: mixed))
    body["change_scope"] = ["added_ids":["a"],"modified_ids":["r0"],"deleted_ids":["r1"]]
    let mixedResult = try batch.send(JSONSerialization.data(withJSONObject: body))
    try expect(mixedResult.records_added == 1 && mixedResult.records_deleted == 1 && mixedResult.records_modified == 1)
    let filtered = Query(subject:"扩展",module:Module(subject:"扩展",category:"自定义"),text:"练习")
    let sortedCSV = try batch.store.csv(query:filtered,order:[KeyPathComparator(\Record.date),KeyPathComparator(\Record.id,order:.reverse)])
    let exportedLines = String(decoding:sortedCSV,as:UTF8.self).components(separatedBy:"\r\n")
    try expect(exportedLines.count == 802 && exportedLines[1].hasSuffix(",r801"))
    try fails { try batch.store.csv(query:filtered,version:batchVersion) }
    let appSettings = try batch.store.workspace.load().settings
    let baseline = try batch.store.baseline()
    try appSettings.update(["theme":"custom","custom_theme_hex":"#FFFFFF","records_view":"table",
                            "subject_colors":["行测":"#123456"]],in:batch.store.workspace)
    let reload = try batch.store.workspace.load()
    try expect(reload.settings.preferences.records_view == "table" && reload.settings.preferences.subject_colors["行测"] == "#123456")
    try expect(reload.version == baseline.version && reload.settings.exam == appSettings.exam)
    try fails { try appSettings.update(["appearance":"dark"],in:batch.store.workspace) }
    print("✓ A02/A06/A07 偏好独立保存、分类交集、多列排序导出和旧版本保护")
    print("✓ 800 条漏报拒绝、混合增删改、提交与导出空间不足")

    let f = try Fixture(root)
    let s = f.store
    let raw = try f.proposal()
    let result = try f.send(raw)
    try expect(result.status == "ACCEPTED" && result.committed_version == 2)
    try expect(f.send(raw) == result)
    try expect(f.send(f.proposal("stale")).status == "STALE")
    try fails { try f.send(raw + Data([32])) }
    try expect(f.send(Data("{}".utf8)).proposal_id == nil)
    try expect(f.send(Data(#"{"proposal_id":"old","proposal_schema_version":1}"#.utf8)).error_code == "UNSUPPORTED_PROPOSAL_SCHEMA")
    let v = try s.baseline().version
    try expect(f.send(f.proposal("truncated", version: v, added: [], rows: [])).error_code == "CHANGE_SCOPE_MISMATCH")
    let future = Record(id: "a", date: "9999-01-01", subject: "测试", category: "测试", duration_minutes: 10, content: "", notes: "")
    var changed = try Settings.object(f.proposal("future", version: v, rows: [future]))
    changed["change_scope"] = ["added_ids": [], "modified_ids": ["a"], "deleted_ids": []]
    try expect(f.send(JSONSerialization.data(withJSONObject: changed)).error_code == "FUTURE_RECORD_DATE")
    try expect(s.backups().count == 1 && s.baseline().version == v)
    let csv = try String(decoding: s.csv(), as: UTF8.self)
    try expect(csv.contains("'  =SECRET") && csv.contains("\"笔记,\"\"内容\"\"\n换行\""))
    let report = try String(decoding: s.diagnostic(), as: UTF8.self)
    try expect(!report.contains("SECRET") && !report.contains(root.path))
    print("✓ A07–A08 协议、反馈、去重、范围、未来日期、CSV 和诊断脱敏")

    let edge = try Fixture(root)
    try expect(edge.send(Data("{".utf8)).status == "REJECTED")
    try expect(edge.send(edge.proposal("dupe", rows: [edge.row,edge.row])).status == "REJECTED")
    for field in ["data","base_version","base_hash"] {
        let id = "invalid-" + field
        var bad = try Settings.object(edge.proposal(id))
        switch field {
        case "data": bad.removeValue(forKey:field)
        case "base_version": bad[field] = 2
        default: bad[field] = String(repeating:"0",count:64)
        }
        let reply = try edge.send(JSONSerialization.data(withJSONObject:bad))
        try expect(reply.status == (field == "data" ? "REJECTED" : "STALE"))
        try expect(edge.store.decode(Feedback.self,Store.resultPath(id)) == reply)
    }
    try expect(edge.store.backups().isEmpty && edge.store.baseline().version == edge.base)
    try expect(edge.send(edge.proposal("corrected")).status == "ACCEPTED")
    let audit = try edge.store.read(Store.audit)
    let partial = audit + Data("{".utf8)
    try edge.store.write(partial,Store.audit)
    try expect(edge.store.openLibrary().version.data_version == 2)
    try expect(edge.store.read(Store.audit) == audit)
    let recovery = try fm.contentsOfDirectory(at:edge.store.workspace.file("system/recovery"),includingPropertiesForKeys:nil)
    try expect(recovery.contains { (try? Data(contentsOf:$0)) == partial })
    print("✓ 独立版本与哈希冲突、截断、重复记录、缺字段、重提和审计尾部保全")

    for stop in ["beforeBackup","backupVerified","journalPrepared","prepared","candidateVerified","beforeReplace","replaced","audited","versioned","committed","feedback","archived","finished"] {
        let item = try Fixture(root)
        let worker = Process()
        worker.executableURL = child.executableURL
        worker.arguments = ["--interrupt-test", item.store.workspace.root.path, stop]
        try item.store.write(item.proposal(), Workspace.inbox + "/crash.json")
        try worker.run()
        worker.waitUntilExit()
        try expect(worker.terminationStatus == 73)
        let store = item.store
        let original = ["beforeBackup","backupVerified","journalPrepared","prepared","candidateVerified","beforeReplace"].contains(stop)
        for _ in 0..<2 {
            let reopened = try store.openLibrary()
            try expect(reopened.version.data_version == (original ? 1 : 2))
            try expect(store.backups().count == (stop == "beforeBackup" ? 0 : 1))
            try expect(store.lines(Audit.self, Store.audit).filter { $0.event_type == "DATA_COMMITTED" }.count == (original ? 0 : 1))
            try expect(store.exists(Store.resultPath("p")) == !original)
        }
    }
    let same = try Fixture(root)
    try same.send(same.proposal())
    let current = try same.store.baseline()
    let identical = try same.proposal("same", version: current.version, added: [])
    try fails { try same.send(identical, stop: "prepared") }
    try expect(same.store.openLibrary().version.data_version == 3)
    try expect(same.store.openLibrary().version.data_version == 3)
    print("✓ A09 十三个子进程强退点、同内容事务、重复启动和幂等审计")

    let first = try s.backups()[0]
    let preview = try s.preview(first)
    try f.send(f.proposal("same", version: v, added: []))
    try fails { try s.restore(confirmed: preview) }
    try s.restore(confirmed: s.preview(first))
    try expect(s.baseline().version.data_version == 4 && s.baseline().snapshot.records.isEmpty)
    let plan = try s.previewDeletion(first)
    try s.delete(confirmed: plan, secondConfirmation: false)
    try expect(s.exists(first.path))
    for point in ["deleteIntent","quarantined","manifestDeleted","deleteLogged"] {
        let item = try Fixture(root)
        try item.send(item.proposal())
        let store = item.store
        let plan = try store.previewDeletion(store.backups()[0])
        try expect(plan.onlyUsable)
        let interrupted = Store(store.workspace) { if $0 == point { throw Issue(point) } }
        try fails { try interrupted.delete(confirmed: plan, secondConfirmation: true) }
        _ = try store.openLibrary()
        _ = try store.openLibrary()
        try expect(store.backups().isEmpty && !store.exists(plan.backup.path))
        try expect(store.lines(Audit.self, Store.audit).filter { $0.event_type == "BACKUP_DELETED" }.count == 1)
    }
    print("✓ A10 恢复预览过期、恢复递增版本、删除取消和四处删除中断")

    let pending = try f.proposal("pending", version: s.baseline().version)
    try s.write(pending, Workspace.inbox + "/pending.json")
    try fails { try s.export(to: root, cancelled: { true }) }
    var phases = [String]()
    var cancelAfterCopy = false
    try fails {
        try s.export(to:root, cancelled:{ cancelAfterCopy }, progress:{ stage in
            if stage.hasPrefix("正在复制文件 · 1 /") { cancelAfterCopy = true }
        })
    }
    try expect(cancelAfterCopy && !fm.fileExists(atPath:root.appendingPathComponent("StudyFlow-Export").path))
    let package = try s.export(to: root, progress:{ phases.append($0) })
    try expect(phases.first?.contains("核对版本") == true && phases.last?.contains("复核导出清单") == true)
    let duplicate = root.appendingPathComponent("invalid", isDirectory: true)
    try fm.copyItem(at: package, to: duplicate)
    let bad = Store(Workspace(root: duplicate))
    try bad.write(Data("bad".utf8), Workspace.records)
    try fails { try bad.openLibrary() }
    let copy = Store(Workspace(root: package))
    try expect(copy.openLibrary().version.data_version == 4)
    try expect(copy.openLibrary().version.data_version == 4)
    try expect(!copy.exists(Workspace.inbox + "/pending.json"))
    try copy.write(raw, Workspace.inbox + "/repeat.json")
    try expect(copy.process("repeat.json", bytes: raw) == result)
    try expect(copy.backups().count == 3)
    try s.write(Data("corrupt".utf8), first.path)
    try fails { try s.preview(first) }
    try expect(s.backupHealth().filter { !$0.available }.count == 1)
    try expect(f.send(pending).status == "ACCEPTED")
    let emptyParent = root.appendingPathComponent("ExportAgain")
    try fm.createDirectory(at: emptyParent, withIntermediateDirectories: false)
    try fails { try s.export(to: emptyParent) }
    try expect(fm.contentsOfDirectory(atPath: emptyParent.path).isEmpty)
    let backup = try s.backups()[1]
    try s.write(Data("damaged".utf8), Workspace.records)
    try fails { try s.openLibrary() }
    try expect(s.read(Workspace.records) == Data("damaged".utf8))
    let new = try s.rebuild(confirmed: backup, to: root.appendingPathComponent("Recovered"))
    try expect(new.load().version.data_version == 1 && new.load().analytics.metrics().total == 90)
    try expect(s.read(Workspace.records) == Data("damaged".utf8))
    print("✓ A12–A13 现场保全、独立重建、导出取消、篡改拒绝、隔离和副本去重")

    let concurrent = try Fixture(root)
    let during = try concurrent.proposal()
    try concurrent.store.write(during, Workspace.inbox + "/queued.json")
    let started = DispatchSemaphore(value: 0)
    let done = DispatchSemaphore(value: 0)
    let exporter = Store(concurrent.store.workspace) { point in
        if point == "exportStaged" {
            DispatchQueue.global().async {
                started.signal()
                _ = try? concurrent.store.process("queued.json", bytes: during)
                done.signal()
            }
            try expect(started.wait(timeout: .now() + 3) == .success)
            try expect(done.wait(timeout: .now() + 0.1) == .timedOut)
        }
    }
    let exported = try exporter.export(to: emptyParent)
    try expect(done.wait(timeout: .now() + 5) == .success)
    try expect(concurrent.store.baseline().version.data_version == 2)
    try expect(Store(Workspace(root: exported)).openLibrary().version.data_version == 1)
    print("✓ 导出持锁时并发提交等待，来源与副本分别保持正确版本")

    let live = try Fixture(root)
    let signal = DispatchSemaphore(value: 0)
    let monitor = Monitor(live.store.workspace, automatic: true) { update in
        if case .success(let list) = update, list.contains(where: { $0.contains("ACCEPTED") }) { signal.signal() }
    }
    monitor.start()
    try live.store.write(live.proposal(), Workspace.inbox + "/live.json")
    try expect(signal.wait(timeout: .now() + 6) == .success)
    monitor.stop()
    try expect(live.store.openLibrary().version.data_version == 2)
    try live.store.write(live.proposal("next", version: live.store.baseline().version, added: []),
                         Workspace.inbox + "/old.json")
    monitor.start()
    Thread.sleep(forTimeInterval: 0.5)
    try expect(live.store.baseline().version.data_version == 2)
    print("✓ 原生监听自动提交与停止后的旧目录隔离")
}
