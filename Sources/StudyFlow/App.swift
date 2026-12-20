import SwiftUI
import UserNotifications

func displayError(_ error: Error) -> String {
    if error is DecodingError { return "文件格式或必填字段异常，请检查数据完整性。" }
    if let issue = error as? Issue { return issue.message }
    if let failure = error as? Failure { return failure.message }
    if let cocoa = error as? CocoaError {
        switch cocoa.code {
        case .fileReadNoSuchFile, .fileNoSuchFile: return "找不到所需文件，请检查工作目录和存储设备。"
        case .fileReadNoPermission, .fileWriteNoPermission: return "目录权限不足，请重新选择工作目录进行授权。"
        case .fileWriteOutOfSpace: return "可用空间不足，请检查磁盘后重试。"
        case .fileReadCorruptFile: return "文件内容损坏，请检查数据完整性。"
        default: break
        }
    }
    let info = error as NSError
    return "操作未完成，请检查目录权限与文件状态（\(info.domain) · \(info.code)）。"
}

@MainActor
final class Session: ObservableObject {
    @Published var nav = Route()
    @Published var back = [Route]()
    @Published var forward = [Route]()
    @Published var tab = 0
    @Published var toast: String?
    @Published var listening = false
    @Published var processing = false
    @Published var latestResult: Feedback?
    private var receipts = [Feedback]()
    @Published var job: Task<Void,Never>?
    @Published var working = ""
    @Published var findToken = 0
    @Published var sidebars: NavigationSplitViewVisibility = .all
    @Published var ready = UserDefaults.standard.bool(forKey: "introCompleted")
    @Published var library: Library?
    @Published var proposals = [String]()
    @Published var error: String?
    @Published var root: URL?
    @Published var lastRead: Date?
    private var monitor: Monitor?
    private var scoped = false
    private var pendingScan = false
    private var generation = UUID()

    func restore() {
        guard root == nil, let data = UserDefaults.standard.data(forKey: "workspaceBookmark") else { return }
        do {
            var stale = false
            let url = try URL(resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI],
                              bookmarkDataIsStale: &stale)
            guard !stale else { throw Issue("目录授权过期，请重新选择") }
            try open(url, create: false)
        } catch { self.error = "请重新选择目录。\(displayError(error))" }
    }

    func choose(existing: Bool = false, draft: Settings.Object? = nil, exam: Exam? = nil) {
        guard working.isEmpty else { show("请等待当前任务结束"); return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.message = "选择已有 StudyFlow 工作目录，或选择空目录初始化"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if url.path.contains("Mobile Documents") || url.path.contains("CloudStorage") {
            guard confirm("目录可能会同步到云端", "建议使用本机非同步目录，避免同步冲突。", "仍然使用") else { return }
        }
        do { try open(url, create: !existing, draft: draft, exam: exam) } catch { self.error = displayError(error) }
    }

    func open(_ url: URL, create: Bool, draft: Settings.Object? = nil, exam: Exam? = nil) throws {
        let access = url.startAccessingSecurityScopedResource()
        do {
            let workspace = Workspace(root: url)
            let bookmark = try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil,
                                                relativeTo: nil)
            if create, (try FileManager.default.contentsOfDirectory(atPath: url.path)).isEmpty {
                try workspace.initialize()
                if let draft { try workspace.load().settings.update(draft, in: workspace) }
                if let exam { try workspace.load().settings.save(exam, in: workspace) }
            }
            let store = Store(workspace)
            if try store.exists("export_manifest.json") {
                let manifest = try store.decode(PackageManifest.self, "export_manifest.json")
                guard confirm("验证并启用导出副本？", "来源 v\(manifest.source.data_version) · 隔离提案 \(manifest.pending.count) 项。请先保留原包，启用后此目录将作为工作目录。", "验证并打开") else {
                    if access { url.stopAccessingSecurityScopedResource() }
                    return
                }
            }
            let loaded = try store.openLibrary()
            monitor?.stop()
            if root != nil { desktop.closeWorkspaceDetails() }
            if scoped { root?.stopAccessingSecurityScopedResource() }
            scoped = access
            root = url
            nav = Route()
            back = []
            forward = []
            listening = false
            library = loaded
            rememberRecords()
            lastRead = Date()
            error = nil
            proposals = []
            receipts.removeAll()
            latestResult = nil
            processing = false
            pendingScan = false
            toast = nil
            UserDefaults.standard.set(bookmark, forKey: "workspaceBookmark")
            generation = UUID()
            let token = generation
            monitor = Monitor(workspace, automatic:true, onProgress:{ [weak self] in
                DispatchQueue.main.asyncAfter(deadline:.now()+0.3) {
                    guard let self, self.generation == token, self.pendingScan else { return }
                    self.processing = true
                }
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.generation == token else { return }
                    self.pendingScan = true
                }
            }, onFeedback:{ [weak self] receipt in
                DispatchQueue.main.async {
                    guard let self, self.generation == token else { return }
                    self.receipts.append(receipt)
                }
            }) { [weak self] result in
                DispatchQueue.main.async {
                    guard let self, self.generation == token else { return }
                    self.pendingScan = false
                    self.processing = false
                    let previous = self.library?.version
                    self.reload()
                    defer { self.receipts.removeAll() }
                    do {
                        let updates = try result.get()
                        self.listening = true
                        if !updates.isEmpty {
                            self.proposals = updates
                            if self.library != nil, let receipt = self.receipts.last {
                                self.latestResult = receipt
                                self.handleResult(receipt,previous)
                            }
                        }
                    }
                    catch { self.listening = false; self.error = displayError(error) }
                    desktop.updateStatus()
                }
            }
            monitor?.start()
            desktop.updateStatus()
        } catch {
            if access { url.stopAccessingSecurityScopedResource() }
            throw error
        }
    }

    func reload() {
        guard let root else { return }
        defer { desktop.updateStatus() }
        do {
            library = try Store(Workspace(root: root)).openLibrary()
            rememberRecords()
            if let selected = nav.selected, library?.analytics.query().rows.contains(where: { $0.id == selected }) == false {
                nav.selected = nil
                nav.inspect = false
                show("所选记录已删除")
            }
            lastRead = Date()
            error = nil
        } catch {
            library = nil
            toast = nil
            self.error = "统计和自动提交已暂停。" + displayError(error)
        }
    }

    func upgrade() {
        guard let root else { return }
        let alert = NSAlert()
        alert.messageText = "启用自动提交？"
        alert.informativeText = "将备份并更新第一阶段的 README。现有和后续有效提案（含删除）都将自动备份并提交。自定义规则不会被覆盖。"
        alert.addButton(withTitle: "升级并启用")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            try Store(Workspace(root: root)).upgradeDetectionTemplate()
            refresh()
        } catch { self.error = displayError(error) }
    }

    func stop() {
        generation = UUID()
        monitor?.stop()
        pendingScan = false
        processing = false
        listening = false
    }

    func refresh() {
        reload()
        monitor?.start()
    }
}

enum Page: String, CaseIterable, Identifiable {
    case overview = "总览", trends = "趋势", subjects = "科目", records = "记录"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .overview: return "square.grid.2x2"
        case .trends: return "chart.xyaxis.line"
        case .subjects: return "chart.pie"
        case .records: return "list.bullet.rectangle"
        }
    }
}

struct Route {
    var page = Page.overview
    var period = 30
    var periodsAgo = 0
    var detailWidth: CGFloat = 320
    var months = 6
    var subject: String?
    var range: ClosedRange<Date>? = Days().recent(30)
    var module: Module?
    var focus: Module?
    var query = Query()
    var selected: String?
    var inspect = false
    var order = [KeyPathComparator(\Record.date, order: .reverse)]
    var anchors = [Page:String]()

    func recordOrder(grouped: Bool) -> [KeyPathComparator<Record>] {
        guard grouped, order.first?.keyPath != \Record.date else { return order }
        return [KeyPathComparator(\Record.date,order:.reverse)] + order
    }
}

@MainActor
func confirm(_ title: String, _ message: String, _ action: String) -> Bool {
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = message
    alert.addButton(withTitle: action)
    alert.addButton(withTitle: "取消")
    return alert.runModal() == .alertFirstButtonReturn
}

extension Session {
    var prefs: Preferences { library?.settings.preferences ?? Self.defaults.preferences }
    static let defaults = try! Settings(Data(Templates.settings.utf8), days: Days())
    var store: Store? { root.map { Store(Workspace(root: $0)) } }
    var status: String {
        if !working.isEmpty { return working }
        if error != nil || library == nil { return "需要检查数据" }
        if library?.needsRulesReview == true { return "规则待核对" }
        if processing { return "正在接收提案" }
        if latestResult?.status == "REJECTED" || latestResult?.status == "STALE" { return "提案未通过" }
        if proposals.contains(where:{ $0.hasPrefix("需检查：") }) { return "提案待核对" }
        return listening ? "数据正常" : "等待监听"
    }
    var historyKey: String { "studyHistory." + Data((root?.path ?? "").utf8).digest }
    func rememberRecords() {
        if (library?.version.record_count ?? 0) > 0 { UserDefaults.standard.set(true, forKey: historyKey) }
    }
    func handleResult(_ info: Feedback, _ previous: Version?) {
        let key = "lastResult." + historyKey
        guard UserDefaults.standard.string(forKey: key) != info.transaction_id else { return }
        UserDefaults.standard.set(info.transaction_id, forKey: key)
        let success = info.status == "ACCEPTED"
        guard !success || (previous != library?.version && library?.version.data_version == info.committed_version) else { return }
        let message = success ? "新增 \(info.records_added) 条，修改 \(info.records_modified) 条，删除 \(info.records_deleted) 条" : info.message
        show(message)
        if UserDefaults.standard.bool(forKey: success ? "notifyOK" : "notifyError") {
            let body = UNMutableNotificationContent()
            body.title = "StudyFlow"
            body.body = message
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: info.transaction_id, content: body, trigger: nil)) { _ in }
        }
    }
    func show(_ text: String) {
        toast = text
        DispatchQueue.main.asyncAfter(deadline: .now()+2.5) { [weak self] in
            if self?.toast == text { self?.toast = nil }
        }
    }
    func copy(_ value: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
        show("已复制到剪贴板")
    }
    var prompt: String {
        "请协助我维护 StudyFlow 学习记录。工作目录为 \(root?.path ?? "")。先读 README.md 和 rules/ 下的编辑规则、Schema、分类。依次读取版本 A、完整原始数据、版本 B，核验版本、记录数及原始字节 SHA-256，不能验证就停止。保留既有 ID，使用 proposal_schema_version 2，按原始请求声明 change_scope 三组 ID，不新增未来日期。带入对应版本与原始哈希，用新提案 ID 将完整快照写入 inbox/proposals/。不要修改其他文件。读取对应 feedback/results/{proposal_id}.result.json，只有匹配的 ACCEPTED 才能报告成功。未收到结果时说明仍待处理。REJECTED 或 STALE 时先读原因并基于最新数据修正，NEEDS_RECOVERY 时停止重试并提示检查应用。"
    }
    func change(_ fields: Settings.Object) {
        guard let store, let library else { return }
        do {
            try library.settings.update(fields, in: store.workspace)
            reload()
        } catch { self.error = displayError(error) }
    }
    func preference<T>(_ key: String, _ value: T) -> Binding<T> {
        Binding(get: { value }, set: { self.change([key:$0]) })
    }
    func go(_ page: Page, _ configure: (inout Route) -> Void = { _ in }) {
        back.append(nav)
        forward.removeAll()
        nav.page = page
        configure(&nav)
    }
    func travel(_ next: Bool) {
        if next, let target = forward.popLast() { back.append(nav); nav = target }
        if !next, let target = back.popLast() { forward.append(nav); nav = target }
    }
    func records(_ query: Query = Query(), selected: String? = nil) {
        go(.records) {
            $0.query = query
            $0.selected = selected
            $0.inspect = selected != nil
            $0.anchors[.records] = selected
        }
    }
    func subjects(_ name: String?, range: ClosedRange<Date>?) {
        go(.subjects) {
            $0.subject = name
            $0.range = range
            $0.focus = nil
            $0.module = nil
            $0.anchors[.subjects] = nil
        }
    }
    func trends() { go(.trends) { $0.period = 7; $0.periodsAgo = 0; $0.anchors[.trends] = nil } }
}
