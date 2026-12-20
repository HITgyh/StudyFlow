import Foundation

struct Preview: Equatable {
    let root: URL
    let version: Version
    let backup: Backup
    let current, target: [Record]
    let diff: Difference
}

struct Deletion: Codable, Equatable {
    let root: URL
    let backup: Backup
    let digest: String
    let onlyUsable: Bool
    var quarantine: String { "system/recovery/delete-\(backup.transaction_id).tmp" }
}

extension Store {
    private func comparison(_ backup: Backup) throws -> Preview {
        let base = try baseline()
        let target = try JSONDecoder().decode(Snapshot.self, from: verified(backup))
        return Preview(root: workspace.root, version: base.version, backup: backup,
                       current: base.snapshot.records, target: target.records,
                       diff: Difference(base.snapshot, target))
    }

    func preview(_ backup: Backup) throws -> Preview {
        try locked {
            try recoverLocked()
            return try comparison(backup)
        }
    }

    func restore(confirmed preview: Preview) throws {
        try locked {
            try recoverLocked()
            try checkRules()
            guard try comparison(preview.backup) == preview else { throw Issue("预览已失效，请重新比较") }
            let base = try baseline()
            guard base.version == preview.version else { throw Issue("当前版本已变化") }
            _ = try commit(base, candidate: verified(preview.backup), txn: uniqueID())
        }
    }

    private func checkIdle() throws {
        guard try read(Self.active) == Self.null, try !exists(Self.deletion),
              try !exists("export_manifest.json"), try !exists(".incomplete") else { throw Issue("备份被占用") }
        if let last = try lines(Journal.self, Self.journal).last,
           !["FINISHED","ABORTED"].contains(last.state) { throw Issue("有未完成事务") }
    }

    private func deletionPlan(_ backup: Backup) throws -> Deletion {
        try checkIdle()
        _ = try baseline()
        try checkHistory(lines(Journal.self, Self.journal), audit: lines(Audit.self, Self.audit), repair: false)
        let items = try backups()
        guard items.contains(backup) else { throw Issue("备份已变更") }
        let valid = items.filter { (try? verifyContents($0)) != nil }
        return Deletion(root: workspace.root, backup: backup, digest: try read(backup.path).digest,
                        onlyUsable: valid == [backup])
    }

    func previewDeletion(_ backup: Backup) throws -> Deletion {
        try locked { try deletionPlan(backup) }
    }

    func delete(confirmed plan: Deletion, secondConfirmation: Bool) throws {
        guard secondConfirmation else { return }
        try locked {
            guard try deletionPlan(plan.backup) == plan else { throw Issue("删除预览已失效") }
            try write(encoded(plan), Self.deletion, replace: false)
            try checkpoint("deleteIntent")
            try resumeDeletion()
        }
    }

    func resumeDeletion() throws {
        guard try exists(Self.deletion) else { return }
        let plan = try decode(Deletion.self, Self.deletion)
        let item = plan.backup
        let txn = item.transaction_id
        guard plan.root == workspace.root, UUID(uuidString: txn) != nil,
              item.file_name == "backup_v\(item.source_data_version)_\(txn).json",
              try read(Self.active) == Self.null else { throw Issue("删除事务身份不明") }
        var items = try backups()
        let done = try lines(Audit.self, Self.audit).contains { $0.event_id == txn + ":BACKUP_DELETED" }
        if try exists(item.path) {
            guard items.contains(item), !done, try !exists(plan.quarantine),
                  try read(item.path).digest == plan.digest else { throw Issue("删除目标变化") }
            let source = try workspace.file(item.path)
            try publish(source, to: workspace.file(plan.quarantine), replace: false)
            try syncParent(source)
        }
        try checkpoint("quarantined")
        if try exists(plan.quarantine) {
            guard try read(plan.quarantine).digest == plan.digest else { throw Issue("隔离文件不匹配") }
            if items.contains(item) {
                items.removeAll { $0 == item }
                try write(encoded(items), Self.manifest)
            }
            try checkpoint("manifestDeleted")
            try log("BACKUP_DELETED", txn: txn, backup: item.path)
            try checkpoint("deleteLogged")
            try FileManager.default.removeItem(at: workspace.file(plan.quarantine))
        } else if !done || items.contains(item) { throw Issue("无法确认删除进度") }
        try FileManager.default.removeItem(at: workspace.file(Self.deletion))
    }

    func openLibrary() throws -> Library {
        try locked {
            if try exists("export_manifest.json") { try activateCopy() }
            try recoverLocked()
            return try workspace.load()
        }
    }
}
