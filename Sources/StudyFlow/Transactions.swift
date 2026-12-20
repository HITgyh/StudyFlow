import Foundation

struct Baseline {
    let version: Version
    let snapshot: Snapshot
    let bytes, metadata: Data
}

struct Backup: Codable, Equatable {
    let transaction_id, created_at, file_name, backup_hash: String
    let source_data_version, record_count, schema_version, size: Int
    var path: String { "system/backups/" + file_name }

    init(_ base: Baseline, _ txn: String) {
        transaction_id = txn
        created_at = timestamp()
        source_data_version = base.version.data_version
        record_count = base.snapshot.records.count
        schema_version = base.version.schema_version
        size = base.bytes.count
        backup_hash = base.bytes.digest
        file_name = "backup_v\(source_data_version)_\(txn).json"
    }
}

struct Transaction: Codable, Equatable {
    let transaction_id: String
    let old, new: Version
    let backup: Backup
    let diff: Difference
    let proposalID, proposalHash, source: String?
    var pending: String { "system/transactions/\(transaction_id).proposal" }
    var feedback: Feedback {
        Feedback(proposalID, hash: proposalHash ?? "", txn: transaction_id, version: new.data_version,
                 diff: diff, time: new.last_committed_at ?? backup.created_at)
    }
}

struct Journal: Codable {
    let state, timestamp: String
    let transaction: Transaction
}

extension Store {
    func baseline(_ days: Days = Days()) throws -> Baseline {
        let meta = try read(Workspace.version)
        let bytes = try read(Workspace.records)
        let v = try JSONDecoder().decode(Version.self, from: meta)
        let snapshot = try JSONDecoder().decode(Snapshot.self, from: bytes)
        try snapshot.validate(days)
        guard try read(Workspace.version) == meta, v.schema_version == 1, v.data_version > 0,
              v.base_hash == bytes.digest, v.record_count == snapshot.records.count else {
            throw Issue("正式数据与版本不一致")
        }
        return Baseline(version: v, snapshot: snapshot, bytes: bytes, metadata: meta)
    }

    func backups() throws -> [Backup] {
        let items = try decode([Backup].self, Self.manifest)
        guard Set(items.map(\.transaction_id)).count == items.count,
              items.allSatisfy({ UUID(uuidString: $0.transaction_id) != nil &&
                  $0.file_name == "backup_v\($0.source_data_version)_\($0.transaction_id).json" }) else {
            throw Issue("备份清单不一致")
        }
        return items
    }

    func verified(_ item: Backup) throws -> Data {
        guard try backups().contains(item) else { throw Issue("备份不在清单中") }
        return try verifyContents(item)
    }

    func backupHealth() throws -> [(backup: Backup, available: Bool)] {
        try locked {
            try backups().map { item in
                autoreleasepool { (item, (try? verifyContents(item)) != nil) }
            }
        }
    }

    func verifyContents(_ item: Backup) throws -> Data {
        let bytes = try read(item.path)
        let snapshot = try JSONDecoder().decode(Snapshot.self, from: bytes)
        try snapshot.validate(Days())
        guard bytes.count == item.size, bytes.digest == item.backup_hash,
              snapshot.records.count == item.record_count, snapshot.schema_version == item.schema_version else {
            throw Issue("备份校验失败")
        }
        return bytes
    }

    func record(_ state: String, _ t: Transaction) throws {
        try append(Journal(state: state, timestamp: timestamp(), transaction: t), Self.journal)
    }

    func commit(_ base: Baseline, candidate: Data, txn: String, proposalID: String? = nil,
                source: String? = nil, proposal: Data? = nil, days: Days = Days()) throws -> Transaction {
        let snapshot = try JSONDecoder().decode(Snapshot.self, from: candidate)
        try snapshot.validate(days)
        guard base.version.data_version < Int.max else { throw Issue("版本号已达上限") }
        let new = Version(data_version: base.version.data_version + 1, schema_version: 1,
                          base_hash: candidate.digest, record_count: snapshot.records.count,
                          last_committed_at: timestamp(),
                          coverage_start_date: base.version.coverage_start_date ?? days.key(days.today))
        var manifest = try backups()
        let backup = Backup(base, txn)
        let t = Transaction(transaction_id: txn, old: base.version, new: new, backup: backup,
                            diff: Difference(base.snapshot, snapshot), proposalID: proposalID,
                            proposalHash: proposal?.digest, source: source)
        let required = base.bytes.count + candidate.count + (proposal?.count ?? 0) + 65536
        guard try capacity(workspace.root) > required else {
            throw Issue("可用磁盘空间不足")
        }
        for dir in ["data","system/backups","system/transactions","system/logs","feedback/results","system/proposal_archive"] {
            guard access(try workspace.file(dir).path, W_OK) == 0 else { throw Issue("目录不可写：\(dir)") }
        }
        try checkpoint("beforeBackup")
        try write(base.bytes, backup.path, replace: false)
        manifest.append(backup)
        try write(encoded(manifest), Self.manifest)
        guard try verified(backup) == base.bytes else { throw Issue("备份不一致") }
        try checkpoint("backupVerified")
        if let proposal { try write(proposal, t.pending, replace: false) }
        try record("PREPARED", t)
        try checkpoint("journalPrepared")
        try write(encoded(t), Self.active)
        try checkpoint("prepared")
        let target = try workspace.file(Workspace.records)
        let temp = try stage(candidate, beside: target)
        defer { try? FileManager.default.removeItem(at: temp) }
        let check = try Data(contentsOf: temp)
        try JSONDecoder().decode(Snapshot.self, from: check).validate(days)
        guard check.digest == new.base_hash else { throw Issue("候选文件校验失败") }
        try checkpoint("candidateVerified")
        try record("COMMITTING", t)
        try checkpoint("beforeReplace")
        try checkRules()
        if let source, let proposal, try read(source) != proposal { throw Issue("提交前提案已变化") }
        guard try verified(backup) == base.bytes, try read(Workspace.version) == base.metadata,
              try read(Workspace.records) == base.bytes else { throw Issue("提交前基线已变更") }
        try publish(temp, to: target)
        try checkpoint("replaced")
        try finish(t, recovering: false)
        return t
    }

    private func finish(_ t: Transaction, recovering: Bool) throws {
        let txn = t.transaction_id
        let bytes = try read(Workspace.records)
        let snapshot = try JSONDecoder().decode(Snapshot.self, from: bytes)
        try snapshot.validate(Days())
        let old = try JSONDecoder().decode(Snapshot.self, from: verified(t.backup))
        let version = try decode(Version.self, Workspace.version)
        guard t.old.data_version < Int.max, t.new.data_version == t.old.data_version + 1,
              t.new.schema_version == 1, t.backup.transaction_id == txn,
              t.old.base_hash == t.backup.backup_hash, t.old.data_version == t.backup.source_data_version,
              bytes.digest == t.new.base_hash, snapshot.records.count == t.new.record_count,
              t.diff == Difference(old, snapshot), version == t.old || version == t.new else {
            throw Issue("事务证据不足，请保留现场")
        }
        var raw: Data?
        if let id = t.proposalID {
            guard Self.safeID(id), let hash = t.proposalHash, try read(t.pending).digest == hash else {
                throw Issue("待归档提案不一致")
            }
            let proposalBytes = try read(t.pending)
            raw = proposalBytes
            let p = try JSONDecoder().decode(Proposal.self, from: proposalBytes)
            guard p.proposal_id == id, try encoded(p.data) == bytes else { throw Issue("提交内容不匹配") }
        }
        try log(t.proposalID == nil ? "RESTORE_COMMITTED" : "DATA_COMMITTED", txn: txn, transaction: t)
        try checkpoint("audited")
        if version == t.old {
            guard try read(Workspace.records) == bytes, try decode(Version.self, Workspace.version) == t.old else {
                throw Issue("替换后数据发生变化")
            }
            try write(encoded(t.new), Workspace.version)
        }
        try checkpoint("versioned")
        guard try baseline().version == t.new else { throw Issue("新版本验证失败") }
        if try lines(Journal.self, Self.journal).last?.state != "COMMITTED" { try record("COMMITTED", t) }
        try checkpoint("committed")
        if let raw {
            try feedback(t.feedback)
            try checkpoint("feedback")
            try archive(raw, source: t.source)
            try checkpoint("archived")
        }
        if recovering { try log("RECOVERY_COMPLETED", txn: txn, transaction: t) }
        try record("FINISHED", t)
        try checkpoint("finished")
        try clear(t)
    }

    private func clear(_ t: Transaction) throws {
        try write(Self.null, Self.active)
        if t.proposalID != nil, try exists(t.pending) {
            try FileManager.default.removeItem(at: workspace.file(t.pending))
        }
    }

    // A missing terminal result may be reconstructed only from the committed
    // transaction and its exact archived input. Never replay the proposal.
    func checkHistory(_ journal: [Journal], audit: [Audit], repair: Bool) throws {
        let ids = Set(audit.map(\.event_id))
        guard ids.count == audit.count else { throw Issue("重复的审计事件") }
        let manifest = try backups()
        let listed = Set(manifest.map(\.transaction_id))
        let entries = Dictionary(uniqueKeysWithValues: manifest.map { ($0.transaction_id, $0) })
        let deleted = Set(audit.filter { $0.event_type == "BACKUP_DELETED" }.map(\.transaction_id))
        let finished = journal.filter { $0.state == "FINISHED" }.map(\.transaction)
        let completed = Set(finished.map(\.transaction_id))
        let committed = audit.filter { ["DATA_COMMITTED", "RESTORE_COMMITTED"].contains($0.event_type) }
        let byTransaction = Dictionary(grouping: committed, by: \.transaction_id)
        guard completed.count == finished.count, listed.isDisjoint(with: deleted) else {
            throw Issue("事务或删除记录不一致")
        }
        var previous: Version?
        for entry in journal where entry.state == "PREPARED" {
            let t = entry.transaction
            guard entries[t.transaction_id] == t.backup || deleted.contains(t.transaction_id) else {
                throw Issue("事务依赖的备份清单条目缺失")
            }
        }
        for t in finished {
            let txn = t.transaction_id
            guard previous == nil || previous == t.old,
                  let events = byTransaction[txn], events.count == 1, let event = events.first,
                  event.current_version == t.new.data_version, event.current_hash == t.new.base_hash,
                  event.previous_hash == t.old.base_hash, event.proposal_id == t.proposalID,
                  event.proposal_hash == t.proposalHash else { throw Issue("提交历史或审计不连续") }
            previous = t.new
            if let id = t.proposalID {
                guard Self.safeID(id), let hash = t.proposalHash, hash.count == 64,
                      hash.allSatisfy({ $0.isHexDigit }) else { throw Issue("提案身份异常") }
                let path = Self.resultPath(id)
                if try !exists(path), repair {
                    guard try read(Self.archivePath(hash)).digest == hash else { throw Issue("归档校验失败") }
                    try write(encoded(t.feedback), path, replace: false)
                }
                guard try decode(Feedback.self, path) == t.feedback else { throw Issue("终态反馈不匹配") }
            }
        }
        if let last = journal.last, !["FINISHED","ABORTED"].contains(last.state) {
            guard previous == nil || previous == last.transaction.old else { throw Issue("活动事务基线不一致") }
        }
        for event in committed where !completed.contains(event.transaction_id) {
            guard let last = journal.last, last.transaction.transaction_id == event.transaction_id,
                  ["COMMITTING","COMMITTED","PREPARED"].contains(last.state) else { throw Issue("提交缺少事务日志") }
        }
    }

    func recoverLocked() throws {
        guard try !exists("export_manifest.json"), try !exists(".incomplete") else {
            throw Issue("请先验证导出副本或检查未完成的重建")
        }
        do {
            try repairTails()
            try resumeDeletion()
            let journal = try lines(Journal.self, Self.journal)
            let active = try decode(Transaction?.self, Self.active)
            let audit = try lines(Audit.self, Self.audit)
            _ = try lines(ErrorEntry.self, Self.errors)
            try checkHistory(journal, audit: audit, repair: true)
            guard let last = journal.last else {
                guard active == nil, !audit.contains(where: { $0.event_type == "DATA_COMMITTED" || $0.event_type == "RESTORE_COMMITTED" })
                else { throw Issue("事务日志缺失") }
                _ = try baseline()
                return
            }
            let t = last.transaction
            guard active == nil || active == t, UUID(uuidString: t.transaction_id) != nil else {
                throw Issue("活动事务与日志不一致")
            }
            switch last.state {
            case "FINISHED", "ABORTED":
                if active != nil { try clear(t) }
            case "PREPARED", "COMMITTING", "COMMITTED":
                let hash = try read(Workspace.records).digest
                if hash == t.new.base_hash {
                    try finish(t, recovering: true)
                } else if hash == t.old.base_hash, last.state != "COMMITTED",
                          try baseline().version == t.old,
                          !audit.contains(where: { $0.transaction_id == t.transaction_id && $0.event_type.hasSuffix("_COMMITTED") }) {
                    _ = try verified(t.backup)
                    try record("ABORTED", t)
                    try clear(t)
                } else { throw Issue("正式文件与事务证据不符") }
            default: throw Issue("未知事务状态")
            }
            let current = try baseline()
            let expected = try lines(Journal.self, Self.journal).last
            guard current.version == (expected?.state == "FINISHED" ? t.new : t.old) else {
                throw Issue("正式版本偏离事务历史")
            }
        } catch {
            try preserve("RECOVERY_REQUIRED")
            let status = ["status":"NEEDS_RECOVERY", "error_code":"RECOVERY_REQUIRED",
                          "message":"提交状态需要核对，请停止重试并检查工作目录。", "updated_at":timestamp()]
            try? write(encoded(status), Self.latest)
            try? errorLog("RECOVERY_REQUIRED", error.localizedDescription)
            throw error
        }
    }

    func repairTails() throws {
        for path in [Self.audit, Self.errors, Self.journal] {
            let bytes = try read(path)
            guard !bytes.isEmpty, bytes.last != 10 else { continue }
            try write(bytes, "system/recovery/\(uniqueID()).partial", replace: false)
            let start = bytes.lastIndex(of: 10).map { $0 + 1 } ?? 0
            let tail = Data(bytes.dropFirst(start))
            let valid = (try? Settings.object(tail)) != nil
            try write(valid ? bytes + Data([10]) : Data(bytes.prefix(start)), path)
        }
    }
}
