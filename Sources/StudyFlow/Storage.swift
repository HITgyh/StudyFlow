import Foundation
import Darwin

func encoded<T: Encodable>(_ value: T) throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    return try encoder.encode(value)
}

func timestamp() -> String { ISO8601DateFormatter().string(from: Date()) }
func uniqueID() -> String { UUID().uuidString }

struct Store {
    static let active = "system/transactions/active_transaction.json"
    static let journal = "system/transactions/journal.jsonl"
    static let manifest = "system/backups/backup_manifest.json"
    static let audit = "system/logs/audit.jsonl"
    static let errors = "system/logs/errors.jsonl"
    static let latest = "feedback/latest_status.json"
    static let deletion = "system/transactions/deletion.json"
    static let null = Data("null".utf8)
    let workspace: Workspace
    let capacity: (URL) throws -> Int64
    let checkpoint: (String) throws -> Void

    init(_ workspace: Workspace, checkpoint: @escaping (String) throws -> Void = { _ in },
         capacity: @escaping (URL) throws -> Int64 = Store.availableSpace) {
        self.workspace = workspace
        self.capacity = capacity
        self.checkpoint = checkpoint
    }

    static func availableSpace(_ root: URL) throws -> Int64 {
        let attrs = try FileManager.default.attributesOfFileSystem(forPath: root.path)
        guard let free = attrs[.systemFreeSize] as? NSNumber else { throw Issue("无法核实磁盘空间") }
        return free.int64Value
    }

    // Lock the directory inode so opening a read-only source never creates a lock file.
    func locked<T>(_ body: () throws -> T) throws -> T {
        let fd = open(workspace.root.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard fd >= 0 else { throw Issue("无法打开工作目录") }
        defer { close(fd) }
        guard flock(fd, LOCK_EX) == 0 else { throw Issue("无法锁定工作目录") }
        defer { flock(fd, LOCK_UN) }
        return try body()
    }

    func exists(_ path: String) throws -> Bool {
        FileManager.default.fileExists(atPath: try workspace.file(path).path)
    }

    func read(_ path: String) throws -> Data {
        let url = try workspace.file(path)
        guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw Issue("需要常规文件：\(path)")
        }
        return try Data(contentsOf: url)
    }

    func decode<T: Decodable>(_ type: T.Type, _ path: String) throws -> T {
        try JSONDecoder().decode(type, from: read(path))
    }

    func syncParent(_ url: URL) throws {
        let fd = open(url.deletingLastPathComponent().path, O_RDONLY | O_DIRECTORY)
        guard fd >= 0 else { throw Issue("无法打开父目录") }
        defer { close(fd) }
        if fsync(fd) != 0 && errno != EINVAL && errno != ENOTSUP { throw Issue("目录同步失败") }
    }

    func stage(_ bytes: Data, beside url: URL) throws -> URL {
        let temp = url.deletingLastPathComponent().appendingPathComponent(".\(uniqueID()).tmp")
        try bytes.write(to: temp, options: .withoutOverwriting)
        do {
            let handle = try FileHandle(forWritingTo: temp)
            try handle.synchronize()
            try handle.close()
            guard try Data(contentsOf: temp) == bytes else { throw Issue("回读校验失败") }
            return temp
        } catch {
            try? FileManager.default.removeItem(at: temp)
            throw error
        }
    }

    func publish(_ temp: URL, to url: URL, replace: Bool = true) throws {
        let flags = replace ? UInt32(0) : UInt32(RENAME_EXCL)
        guard renamex_np(temp.path, url.path, flags) == 0 else {
            throw Issue("无法原子写入 \(url.lastPathComponent)：\(String(cString: strerror(errno)))")
        }
        try syncParent(url)
    }

    func write(_ bytes: Data, _ path: String, replace: Bool = true) throws {
        let url = try workspace.file(path)
        let temp = try stage(bytes, beside: url)
        defer { try? FileManager.default.removeItem(at: temp) }
        try publish(temp, to: url, replace: replace)
        guard try read(path) == bytes else { throw Issue("文件写入后不一致：\(path)") }
    }

    func lines<T: Decodable>(_ type: T.Type, _ path: String) throws -> [T] {
        let bytes = try read(path)
        guard bytes.isEmpty || bytes.last == 10 else { throw Issue("日志尾部不完整：\(path)") }
        return try bytes.split(separator: 10).map { try JSONDecoder().decode(type, from: Data($0)) }
    }

    func append<T: Encodable>(_ entry: T, _ path: String) throws {
        let line = try encoded(entry) + Data([10])
        let url = try workspace.file(path)
        let fd = open(url.path, O_WRONLY | O_APPEND | O_NOFOLLOW)
        guard fd >= 0 else { throw Issue("日志不可写：\(path)") }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        try handle.write(contentsOf: line)
        try handle.synchronize()
        try handle.close()
    }

    func upgradeDetectionTemplate() throws {
        try locked {
            try recoverLocked()
            try checkRules(allowLegacy: true)
            let old = Data(Templates.detectionOnly.utf8)
            guard try read("README.md") == old else { throw Issue("模板有自定义内容，已保留原件") }
            try write(old, "system/recovery/README-\(uniqueID()).md", replace: false)
            guard try read("README.md") == old else { throw Issue("模板已变化") }
            try write(Data(Templates.readme.utf8), "README.md")
            try checkRules()
        }
    }

    func checkRules(allowLegacy: Bool = false) throws {
        let text = try read("README.md")
        guard text == Data(Templates.readme.utf8) || (allowLegacy && text == Data(Templates.detectionOnly.utf8))
        else { throw Issue("请先核对工作目录 README 并升级规则") }
        guard try read("rules/DATA_SCHEMA.md") == Data(Templates.schema.utf8),
              try read("rules/AI_EDITING_RULES.md") == Data(Templates.rules.utf8),
              try decode([String:[String]].self, "rules/CATEGORIES.json") == Templates.categories else {
            throw Issue("规则有变化，请核对协议 2 模板后再提交")
        }
    }

    func preserve(_ reason: String) throws {
        let paths = [Workspace.records, Workspace.version, Self.active, Self.journal, Self.manifest,
                     Self.audit, Self.errors, Self.deletion]
        let folder = "system/recovery/" + uniqueID()
        try FileManager.default.createDirectory(at: workspace.file(folder), withIntermediateDirectories: false)
        var hashes = [String: String]()
        for path in paths {
            guard try exists(path) else { hashes[path] = "missing"; continue }
            let bytes = try read(path)
            try write(bytes, folder + "/" + path.replacingOccurrences(of: "/", with: "_"), replace: false)
            hashes[path] = bytes.digest
        }
        hashes["timestamp"] = timestamp()
        hashes["reason"] = reason
        try write(encoded(hashes), folder + "/evidence.json", replace: false)
    }
}
