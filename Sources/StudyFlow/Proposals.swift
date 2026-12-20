import Foundation

struct Difference: Codable, Equatable {
    let added, modified, deleted: [String]

    init(_ from: Snapshot, _ to: Snapshot) {
        let old = Dictionary(uniqueKeysWithValues: from.records.map { ($0.id, $0) })
        let new = Dictionary(uniqueKeysWithValues: to.records.map { ($0.id, $0) })
        added = new.keys.filter { old[$0] == nil }.sorted()
        deleted = old.keys.filter { new[$0] == nil }.sorted()
        modified = new.keys.filter { old[$0] != nil && old[$0] != new[$0] }.sorted()
    }

    func matches(_ scope: Proposal.Scope) -> Bool {
        added == scope.added_ids.sorted() && modified == scope.modified_ids.sorted()
            && deleted == scope.deleted_ids.sorted()
    }
}

struct Failure: LocalizedError {
    let code, message: String
    var errorDescription: String? { message }
    init(_ code: String, _ message: String) { self.code = code; self.message = message }
}

struct Feedback: Codable, Equatable {
    let proposal_id: String?
    let proposal_hash, status, transaction_id: String
    let committed_version: Int?
    let records_added, records_modified, records_deleted: Int
    let error_code: String?
    let message, updated_at: String
    let action_required: String?

    init(_ id: String?, hash: String, txn: String, version: Int? = nil, diff: Difference? = nil,
         failure: Failure? = nil, time: String = timestamp()) {
        proposal_id = id
        proposal_hash = hash
        transaction_id = txn
        committed_version = version
        records_added = diff?.added.count ?? 0
        records_modified = diff?.modified.count ?? 0
        records_deleted = diff?.deleted.count ?? 0
        error_code = failure?.code
        message = failure?.message ?? "学习记录已成功更新。"
        updated_at = time
        status = failure == nil ? "ACCEPTED" : failure?.code == "STALE" ? "STALE" : "REJECTED"
        action_required = failure.map {
            "提案 \(id ?? "（无可靠 ID）")：\($0.message) 请核对原始请求，双读最新版本并验证正式文件原始 SHA-256，保留其他更新，用新 ID 提交协议 2 完整快照与三组变更 ID。仅匹配的 ACCEPTED 表示成功。"
        }
    }
}

struct ErrorEntry: Codable {
    let error_id, timestamp, error_code, message, details, recovery_action, status: String
    let transaction_id, proposal_id: String?
}

struct Audit: Codable {
    let event_id, transaction_id, timestamp, event_type, result: String
    let proposal_id, backup_path, previous_hash, current_hash: String?
    let previous_version, current_version: Int?
    let records_added, records_modified, records_deleted: Int
    let proposal_hash: String?
}

extension Store {
    func log(_ event: String, txn: String, id: String? = nil, hash: String? = nil,
             transaction t: Transaction? = nil, backup: String? = nil, result: String = "OK") throws {
        let key = txn + ":" + event
        guard try !lines(Audit.self, Self.audit).contains(where: { $0.event_id == key }) else { return }
        try append(Audit(event_id: key, transaction_id: txn, timestamp: timestamp(), event_type: event,
                         result: result, proposal_id: id ?? t?.proposalID, backup_path: backup ?? t?.backup.path,
                         previous_hash: t?.old.base_hash, current_hash: t?.new.base_hash,
                         previous_version: t?.old.data_version, current_version: t?.new.data_version,
                         records_added: t?.diff.added.count ?? 0, records_modified: t?.diff.modified.count ?? 0,
                         records_deleted: t?.diff.deleted.count ?? 0, proposal_hash: hash ?? t?.proposalHash), Self.audit)
    }

    func errorLog(_ code: String, _ message: String, txn: String? = nil, id: String? = nil,
                  detail: String = "", status: String = "NEEDS_RECOVERY") throws {
        try append(ErrorEntry(error_id: uniqueID(), timestamp: timestamp(), error_code: code,
                              message: message, details: detail, recovery_action: "检查文件与反馈后重试",
                              status: status, transaction_id: txn, proposal_id: id), Self.errors)
    }

    static func safeID(_ id: String) -> Bool {
        !id.isEmpty && id.utf8.count <= 180 && id.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
        }
    }

    static func resultPath(_ id: String) -> String { "feedback/results/\(id).result.json" }
    static func archivePath(_ hash: String) -> String { "system/proposal_archive/\(hash).json" }

    func archive(_ bytes: Data, source: String?) throws {
        let path = Self.archivePath(bytes.digest)
        if try !exists(path) { try write(bytes, path, replace: false) }
        guard try read(path) == bytes else { throw Issue("归档校验失败") }
        if let source, source.hasPrefix(Workspace.inbox + "/"), try exists(source), try read(source) == bytes {
            try FileManager.default.removeItem(at: workspace.file(source))
        }
    }

    func feedback(_ value: Feedback) throws {
        if let id = value.proposal_id {
            let path = Self.resultPath(id)
            if try exists(path) {
                guard try decode(Feedback.self, path) == value else { throw Issue("反馈身份不一致") }
            } else { try write(encoded(value), path, replace: false) }
        }
        try write(encoded(value), Self.latest)
    }

    func validate(_ raw: [String: Any], bytes: Data, base: Baseline, days: Days) throws -> Proposal {
        guard raw["proposal_schema_version"] as? Int == 2 else {
            throw Failure("UNSUPPORTED_PROPOSAL_SCHEMA", "请使用协议 2 和新提案 ID")
        }
        guard let scope = raw["change_scope"] as? [String: Any],
              Set(scope.keys) == ["added_ids","modified_ids","deleted_ids"],
              scope.values.allSatisfy({ $0 is [String] }) else {
            throw Failure("CHANGE_SCOPE_MISMATCH", "请完整声明新增、修改、删除三组 ID")
        }
        guard Set(raw.keys) == ["proposal_schema_version","proposal_id","created_at","base_version",
                                "base_hash","change_scope","operation_description","data"],
              let data = raw["data"] as? [String: Any], Set(data.keys) == ["schema_version","records"],
              let rows = data["records"] as? [[String: Any]],
              rows.allSatisfy({ Set($0.keys) == ["id","date","subject","category","duration_minutes","content","notes"] }),
              let proposal = try? JSONDecoder().decode(Proposal.self, from: bytes) else {
            throw Failure("INVALID_FIELDS", "只允许完整学习快照，请检查字段及类型")
        }
        let formatter = ISO8601DateFormatter()
        if formatter.date(from: proposal.created_at) == nil {
            formatter.formatOptions.insert(.withFractionalSeconds)
            guard formatter.date(from: proposal.created_at) != nil else {
                throw Failure("INVALID_TIMESTAMP", "created_at 必须是带时区的时间")
            }
        }
        guard proposal.base_hash == base.version.base_hash, proposal.base_version == base.version.data_version else {
            throw Failure("STALE", "基线版本或哈希已变化")
        }
        do { try proposal.data.validate(days) }
        catch { throw Failure("INVALID_RECORD", error.localizedDescription) }
        let diff = Difference(base.snapshot, proposal.data)
        guard diff.matches(proposal.change_scope) else {
            throw Failure("CHANGE_SCOPE_MISMATCH", "实际新增 \(diff.added.count)、修改 \(diff.modified.count)、删除 \(diff.deleted.count)，请核对声明")
        }
        let oldDates = Dictionary(uniqueKeysWithValues: base.snapshot.records.map { ($0.id, $0.date) })
        let today = days.key(days.today)
        for row in proposal.data.records where row.date > today && oldDates[row.id] != row.date {
            throw Failure("FUTURE_RECORD_DATE", "记录 \(row.id) 的日期 \(row.date) 晚于本地今天 \(today)")
        }
        return proposal
    }

    // The monitor supplies the exact bytes it observed twice. Never read a new candidate under an old ID.
    func process(_ name: String, bytes: Data, days: Days = Days()) throws -> Feedback {
        try locked {
            try recoverLocked()
            let path = Workspace.inbox + "/" + name
            guard name == (name as NSString).lastPathComponent, name.hasSuffix(".json"),
                  !name.hasPrefix("."), try read(path) == bytes else { throw Issue("提案已变化，等待重扫") }
            let raw = try? Settings.object(bytes)
            let id = (raw?["proposal_id"] as? String).flatMap { Self.safeID($0) ? $0 : nil }
            let hash = bytes.digest
            let txn = uniqueID()
            if let id, try exists(Self.resultPath(id)) {
                let previous = try decode(Feedback.self, Self.resultPath(id))
                let history = try lines(Audit.self, Self.audit)
                guard previous.proposal_id == id, history.contains(where: {
                    $0.transaction_id == previous.transaction_id && $0.proposal_id == id &&
                    $0.proposal_hash == previous.proposal_hash &&
                    ($0.event_type == "DATA_COMMITTED" || $0.event_type == "PROPOSAL_REJECTED")
                }) else { throw Issue("反馈与提案 ID 不匹配") }
                if previous.proposal_hash != hash {
                    try errorLog("ID_CONFLICT", "同一 ID 对应不同内容", txn: txn, id: id, detail: hash, status: "REJECTED")
                    try archive(bytes, source: path)
                    throw Issue("提案 ID 冲突，已保留原反馈")
                }
                try archive(bytes, source: path)
                return previous
            }
            if let id, try lines(Audit.self, Self.audit).contains(where: {
                $0.proposal_id == id && $0.event_type == "PROPOSAL_REJECTED"
            }) { throw Issue("拒绝反馈缺失，已阻止重放") }
            try checkRules()
            _ = try Settings(read("data/settings.json"), days: days)
            let base = try baseline(days)
            try log("PROPOSAL_DETECTED", txn: txn, id: id, hash: hash)
            var status = ["status":"PROCESSING", "transaction_id":txn, "updated_at":timestamp()]
            status["proposal_id"] = id
            try write(encoded(status), Self.latest)
            do {
                guard let id, let raw else { throw Failure("INVALID_PROPOSAL_ID", "JSON 无效或缺少安全提案 ID") }
                let proposal = try validate(raw, bytes: bytes, base: base, days: days)
                let data = try encoded(proposal.data)
                let t = try commit(base, candidate: data, txn: txn, proposalID: id,
                                   source: path, proposal: bytes, days: days)
                return t.feedback
            } catch let failure as Failure {
                let value = Feedback(id, hash: hash, txn: txn, failure: failure)
                try archive(bytes, source: nil)
                try log("PROPOSAL_REJECTED", txn: txn, id: id, hash: hash, result: failure.code)
                try errorLog(failure.code, failure.message, txn: txn, id: id, detail: name, status: value.status)
                try feedback(value)
                try archive(bytes, source: path)
                return value
            } catch {
                try? errorLog("COMMIT_INTERRUPTED", error.localizedDescription, txn: txn, id: id)
                let status = ["status":"NEEDS_RECOVERY", "proposal_id":id ?? "",
                              "transaction_id":txn, "updated_at":timestamp(), "message":"提交中断，请检查工作目录。"]
                try? write(encoded(status), Self.latest)
                throw error
            }
        }
    }
}
