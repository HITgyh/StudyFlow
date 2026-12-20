import Foundation

struct FileStamp: Codable, Equatable {
    let size: Int
    let sha256: String
    init(_ data: Data) { size = data.count; sha256 = data.digest }
}

struct PackageManifest: Codable {
    let package_version: Int
    let created_at: String
    let source: Version
    let files: [String: FileStamp]
    let pending: [String]
}

struct Diagnostic: Codable {
    let time: String
    let version: Int?
    let consistent: Bool
    let errors: [String]
    let transactions: [String]
}

extension Store {
    func csv(query: Query = Query(), order: [KeyPathComparator<Record>] = [], version: Version? = nil) throws -> Data {
        try locked {
            try recoverLocked()
            let library = try workspace.load()
            guard version == nil || version == library.version else { throw Issue("正式版本已更新，请重新导出") }
            let matches = library.analytics.query(query).rows
            let rows = order.isEmpty ? matches : matches.sorted(using: order)
            guard !rows.isEmpty else { throw Issue("没有可导出的记录") }
            func field(_ raw: String) -> String {
                var text = raw
                if raw.hasPrefix("\t") || raw.hasPrefix("\r") ||
                    raw.trimmingCharacters(in: .whitespacesAndNewlines).first.map({ "=+-@".contains($0) }) == true {
                    text = "'" + raw
                }
                if text.rangeOfCharacter(from: CharacterSet(charactersIn: "\"\r\n,")) != nil {
                    return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
                }
                return text
            }
            var output = "\u{feff}日期,科目,分类,学习时长（分钟）,学习内容,备注,记录ID\r\n"
            for row in rows {
                output += [row.date,row.subject,row.category,String(row.duration_minutes),row.content,
                           row.notes,row.id].map(field).joined(separator: ",") + "\r\n"
            }
            return Data(output.utf8)
        }
    }

    func diagnostic() throws -> Data {
        try locked {
            let base = try? baseline()
            let errors = (try? lines(ErrorEntry.self, Self.errors)) ?? []
            let idle = (try? read(Self.active)) == Self.null
            return try encoded(Diagnostic(time: timestamp(), version: base?.version.data_version,
                                          consistent: base != nil && idle,
                                          errors: errors.map(\.error_code).filter(Self.safeID),
                                          transactions: errors.compactMap(\.transaction_id).filter { UUID(uuidString: $0) != nil }))
        }
    }

    private func outside(_ target: URL) throws {
        let destination = target.resolvingSymlinksInPath().standardizedFileURL.path
        let root = workspace.root.resolvingSymlinksInPath().standardizedFileURL.path
        guard destination != root, !destination.hasPrefix(root + "/"),
              !FileManager.default.fileExists(atPath: target.path) else {
            throw Issue("请选择工作目录外尚不存在的目标")
        }
    }

    private func inventory(_ folder: String = "") throws -> [String: FileStamp] {
        var files = [String: FileStamp]()
        for name in try FileManager.default.contentsOfDirectory(atPath: workspace.file(folder).path) {
            let path = folder.isEmpty ? name : folder + "/" + name
            if path == "export_manifest.json" || name == ".DS_Store" { continue }
            try autoreleasepool {
                let url = try workspace.file(path)
                if try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true {
                    files.merge(try inventory(path)) { old, _ in old }
                } else { files[path] = try FileStamp(read(path)) }
            }
        }
        return files
    }

    private func sourceFiles() throws -> [String: FileStamp] {
        var files = [String: FileStamp]()
        for name in ["README.md", Workspace.records, Workspace.version, "data/settings.json"] {
            files[name] = try FileStamp(read(name))
        }
        for dir in ["rules","system","feedback",Workspace.inbox] {
            files.merge(try inventory(dir)) { old, _ in old }
        }
        return files
    }

    private func validateHistory() throws {
        try checkRules()
        guard try read(Self.active) == Self.null, try !exists(Self.deletion) else { throw Issue("存在活动事务") }
        let v = try baseline().version
        _ = try workspace.load()
        let items = try backups()
        for item in items { try autoreleasepool { _ = try verifyContents(item) } }
        let known = Set(items.map(\.path) + [Self.manifest])
        guard try Set(inventory("system/backups").keys) == known else { throw Issue("清单与备份目录不一致") }
        let journal = try lines(Journal.self, Self.journal)
        let events = try lines(Audit.self, Self.audit)
        _ = try lines(ErrorEntry.self, Self.errors)
        try checkHistory(journal, audit: events, repair: false)
        if let last = journal.last {
            guard ["FINISHED","ABORTED"].contains(last.state),
                  (last.state == "FINISHED" ? last.transaction.new : last.transaction.old) == v else {
                throw Issue("事务尚未完成或来源版本不一致")
            }
        }
        for event in events where event.event_type == "DATA_COMMITTED" || event.event_type == "PROPOSAL_REJECTED" {
            guard let hash = event.proposal_hash, try read(Self.archivePath(hash)).digest == hash else {
                throw Issue("缺少提案归档")
            }
            if let id = event.proposal_id {
                guard Self.safeID(id) else { throw Issue("反馈标识错误") }
                let result = try decode(Feedback.self, Self.resultPath(id))
                guard result.proposal_id == id, result.proposal_hash == hash,
                      result.transaction_id == event.transaction_id,
                      (result.status == "ACCEPTED") == (event.event_type == "DATA_COMMITTED") else {
                    throw Issue("提案终态证据不一致")
                }
            }
        }
        for entry in journal where entry.state == "FINISHED" {
            guard events.contains(where: { $0.transaction_id == entry.transaction.transaction_id &&
                $0.current_hash == entry.transaction.new.base_hash && $0.event_type.hasSuffix("_COMMITTED") })
            else { throw Issue("提交审计缺失") }
        }
    }

    func export(to parent: URL, cancelled: () -> Bool = { false },
                progress: (String) -> Void = { _ in }) throws -> URL {
        try locked {
            let destination = parent.appendingPathComponent("StudyFlow-Export", isDirectory: true)
            try outside(destination)
            if cancelled() { throw CancellationError() }
            progress("正在核对版本、备份和事务历史")
            try validateHistory()
            let initial = try sourceFiles()
            let source = try baseline()
            let required = initial.values.reduce(Int64(65536)) { $0 + Int64($1.size) }
            guard try capacity(parent) > required else { throw Issue("导出目标磁盘空间不足") }
            let temp = parent.appendingPathComponent(".StudyFlow-\(uniqueID())", isDirectory: true)
            let fm = FileManager.default
            try fm.createDirectory(at: temp, withIntermediateDirectories: false)
            defer { if fm.fileExists(atPath: temp.path) { try? fm.removeItem(at: temp) } }
            let copy = Store(Workspace(root: temp))
            var files = [String: FileStamp]()
            var pending = [String]()
            for dir in [Workspace.inbox,"feedback/results","system/proposal_archive","system/recovery"] {
                try fm.createDirectory(at: copy.workspace.file(dir), withIntermediateDirectories: true)
            }
            progress("正在复制文件 · 0 / \(initial.count)")
            for (path, stamp) in initial {
                if cancelled() { throw CancellationError() }
                try autoreleasepool {
                    var out = path
                    if path.hasPrefix(Workspace.inbox + "/") {
                        guard path.hasSuffix(".json") else { throw Issue("提案仍在写入，请稍后导出") }
                        out = "system/export_pending/\(uniqueID())/" + String(path.dropFirst(Workspace.inbox.count + 1))
                        pending.append(out)
                    }
                    let data = try read(path)
                    guard FileStamp(data) == stamp else { throw Issue("导出时文件发生变化") }
                    try fm.createDirectory(at: copy.workspace.file(out).deletingLastPathComponent(), withIntermediateDirectories: true)
                    try copy.write(data, out, replace: false)
                    files[out] = stamp
                    if files.count == initial.count || files.count.isMultiple(of: max(1,initial.count / 100)) {
                        progress("正在复制文件 · \(files.count) / \(initial.count)")
                    }
                }
            }
            if !pending.isEmpty { Thread.sleep(forTimeInterval: 0.25) }
            let manifest = PackageManifest(package_version: 1, created_at: timestamp(), source: source.version,
                                           files: files, pending: pending.sorted())
            try copy.write(encoded(manifest), "export_manifest.json", replace: false)
            if cancelled() { throw CancellationError() }
            progress("正在复核导出清单和文件摘要")
            try copy.verifyCopy()
            try checkpoint("exportStaged")
            guard try sourceFiles() == initial, !cancelled() else { throw Issue("导出取消或来源已变化") }
            try publish(temp, to: destination, replace: false)
            return destination
        }
    }

    func verifyCopy() throws {
        let manifest = try decode(PackageManifest.self, "export_manifest.json")
        guard manifest.package_version == 1, try inventory() == manifest.files,
              try inventory(Workspace.inbox).isEmpty, try baseline().version == manifest.source else {
            throw Issue("导出副本校验失败")
        }
        try validateHistory()
    }

    func activateCopy() throws {
        try verifyCopy()
        let target = try workspace.file("system/recovery/activated-\(uniqueID()).json")
        try publish(workspace.file("export_manifest.json"), to: target, replace: false)
    }

    // Source remains read-only, even if its production files are missing.
    func rebuild(confirmed backup: Backup, to destination: URL) throws -> Workspace {
        try locked {
            try outside(destination)
            let data = try verified(backup)
            let journal = try lines(Journal.self, Self.journal)
            guard journal.contains(where: { $0.transaction.backup == backup &&
                $0.transaction.old.base_hash == backup.backup_hash &&
                $0.transaction.old.data_version == backup.source_data_version }) else {
                throw Issue("无法核实备份历史")
            }
            let target = Workspace(root: destination)
            let copy = Store(target)
            let fm = FileManager.default
            try fm.createDirectory(at: destination, withIntermediateDirectories: false)
            let identity = uniqueID()
            try target.initialize(rebuilding: identity)
            let evidence = "system/recovery/" + identity
            try fm.createDirectory(at: target.file(evidence), withIntermediateDirectories: false)
            var info = ["workspace_id": identity, "created_at": timestamp(), "source_version": String(backup.source_data_version)]
            for path in [Workspace.records, Workspace.version, Self.journal, Self.manifest, Self.active,
                         Self.audit, Self.errors, backup.path] {
                guard try exists(path) else { info[path] = "missing"; continue }
                let bytes = try read(path)
                let out = evidence + "/" + path.replacingOccurrences(of: "/", with: "_")
                try copy.write(bytes, out, replace: false)
                info[path] = bytes.digest
            }
            guard try verified(backup) == data else { throw Issue("重建期间备份已变化") }
            try copy.write(encoded(info), evidence + "/origin.json")
            let days = Days()
            let v = Version(data_version: 1, schema_version: 1, base_hash: data.digest,
                            record_count: backup.record_count, last_committed_at: timestamp(),
                            coverage_start_date: days.key(days.today))
            try copy.write(data, Workspace.records)
            try copy.write(encoded(v), Workspace.version)
            try copy.log("DISASTER_RECOVERY_CREATED", txn: identity, hash: data.digest, backup: backup.path)
            try checkpoint("rebuilt")
            try copy.validateHistory()
            _ = try target.load().analytics.metrics()
            try fm.removeItem(at: target.file(".incomplete"))
            return target
        }
    }
}
