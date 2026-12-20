import Foundation

final class Monitor: @unchecked Sendable {
    private let workspace: Workspace
    private let queue = DispatchQueue(label: "StudyFlow.discovery")
    private var sources = [DispatchSourceFileSystemObject]()
    private var pending: DispatchWorkItem?
    private let automatic: Bool
    private var stopped = false
    private let onProgress: () -> Void
    private let onFeedback: (Feedback) -> Void
    private let report: (Result<[String], Error>) -> Void

    init(_ workspace: Workspace, automatic: Bool = false,
         onProgress: @escaping () -> Void = {}, onFeedback: @escaping (Feedback) -> Void = { _ in },
         report: @escaping (Result<[String], Error>) -> Void) {
        self.workspace = workspace
        self.report = report
        self.onProgress = onProgress
        self.onFeedback = onFeedback
        self.automatic = automatic
    }

    deinit {
        pending?.cancel()
        sources.forEach { $0.cancel() }
    }

    func start() {
        queue.async { [weak self] in self?.rebuild() }
    }

    func stop() {
        queue.sync {
            stopped = true
            pending?.cancel()
            sources.forEach { $0.cancel() }
        }
    }

    private func rebuild() {
        guard !stopped else { return }
        sources.forEach { $0.cancel() }
        sources.removeAll()
        do {
            for path in ["", "inbox", Workspace.inbox, "data", Workspace.records, Workspace.version, "data/settings.json", "README.md", "rules", "rules/DATA_SCHEMA.md", "rules/AI_EDITING_RULES.md", "rules/CATEGORIES.json"] {
                let fd = open(try workspace.file(path).path, O_EVTONLY | O_NOFOLLOW)
                guard fd >= 0 else { throw Issue("监听失败，请检查目录权限：\(path)") }
                let source = DispatchSource.makeFileSystemObjectSource(
                    fileDescriptor: fd, eventMask: [.write, .rename, .delete, .revoke, .attrib], queue: queue)
                source.setCancelHandler { close(fd) }
                source.setEventHandler { [weak self] in self?.schedule() }
                sources.append(source)
                source.resume()
            }
            scan(attempt: 0)
        } catch { report(.failure(error)) }
    }

    private func schedule() {
        pending?.cancel()
        let task = DispatchWorkItem { [weak self] in self?.rebuild() }
        pending = task
        queue.asyncAfter(deadline: .now() + .milliseconds(250), execute: task)
    }

    private func scan(attempt: Int) {
        guard !stopped else { return }
        do {
            let folder = try workspace.file(Workspace.inbox)
            let urls = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil,
                                                                   options: .skipsHiddenFiles)
            var seen = [String: String]()
            var failed = [String]()
            var stable = [(String, Data)]()
            var messages = [String]()
            let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
            var samples = [(URL, URLResourceValues, Data)]()
            for url in urls.sorted(by: { $0.path < $1.path }) where url.pathExtension == "json" {
                do {
                    let file = try workspace.file(Workspace.inbox + "/" + url.lastPathComponent)
                    let first = try file.resourceValues(forKeys: keys)
                    guard first.isRegularFile == true else { continue }
                    samples.append((file, first, try Data(contentsOf: file)))
                } catch { failed.append(url.lastPathComponent) }
            }
            if automatic && !samples.isEmpty { onProgress() }
            // All candidates share one stability interval on the serial discovery queue.
            if !samples.isEmpty { Thread.sleep(forTimeInterval: 0.08) }
            for (url, first, bytes) in samples {
                do {
                    let file = try workspace.file(Workspace.inbox + "/" + url.lastPathComponent)
                    let second = try URL(fileURLWithPath: file.path).resourceValues(forKeys: keys)
                    guard first.fileSize == second.fileSize, first.contentModificationDate == second.contentModificationDate,
                          try Data(contentsOf: file) == bytes else { throw Issue("文件写入中") }
                    if automatic {
                        if attempt < 3 && (try? Settings.object(bytes)) == nil { throw Issue("文件尚不可解析") }
                        stable.append((file.lastPathComponent, bytes))
                        continue
                    }
                    let p = try JSONDecoder().decode(Proposal.self, from: bytes)
                    guard p.proposal_schema_version == 2, !p.proposal_id.isEmpty else { throw Issue("协议不匹配") }
                    if let prior = seen[p.proposal_id], prior != bytes.digest { throw Issue("提案 ID 冲突") }
                    seen[p.proposal_id] = bytes.digest
                } catch { failed.append(url.lastPathComponent) }
            }
            for (name, bytes) in stable {
                let result = try Store(workspace).process(name, bytes: bytes)
                onFeedback(result)
                messages.append((result.proposal_id ?? name) + " · " + result.status + " · " + result.message)
            }
            if !failed.isEmpty && attempt < 3 {
                pending?.cancel()
                let task = DispatchWorkItem { [weak self] in self?.scan(attempt: attempt + 1) }
                pending = task
                queue.asyncAfter(deadline: .now() + .milliseconds(400), execute: task)
            } else {
                report(.success(messages + seen.keys.sorted() + failed.map { "需检查：\($0)" }))
            }
        } catch { report(.failure(error)) }
    }
}
