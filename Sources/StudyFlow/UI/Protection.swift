import SwiftUI
import UniformTypeIdentifiers

extension Session {
    func saveFile(_ bytes: Data, _ name: String, _ type: UTType, _ message: String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.allowedContentTypes = [type]
        panel.message = message
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            if let root, url.resolvingSymlinksInPath().path.hasPrefix(root.resolvingSymlinksInPath().path + "/") {
                throw Issue("请导出到工作目录以外")
            }
            try bytes.write(to:url,options:.atomic)
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch { show(displayError(error)) }
    }

    func exportCSV(filtered: Bool) {
        guard let store, let library else { return }
        let frozen = nav
        let order = frozen.recordOrder(grouped:prefs.records_view == "grouped")
        var current = filtered
        if filtered {
            let panel = NSAlert()
            panel.messageText = "导出学习记录"
            panel.informativeText = "当前正式版本 v\(library.version.data_version)。筛选结果将保留当前排序。"
            let hits = library.analytics.query(frozen.query).rows.count
            panel.addButton(withTitle:"当前结果（\(hits) 条）").isEnabled = hits > 0
            panel.addButton(withTitle:"全部记录（\(library.version.record_count) 条）").isEnabled = library.version.record_count > 0
            panel.addButton(withTitle:"取消")
            let choice = panel.runModal()
            guard choice == .alertFirstButtonReturn || choice == .alertSecondButtonReturn else { return }
            current = choice == .alertFirstButtonReturn
        }
        let query = current ? frozen.query : Query()
        let count = library.analytics.query(query).rows.count
        guard count > 0 else { show("没有可导出的记录"); return }
        do {
            let bytes = try store.csv(query:query,order:current ? order : [],version:library.version)
            saveFile(bytes,"StudyFlow-v\(library.version.data_version).csv",.commaSeparatedText,"导出 \(count) 条记录 · UTF-8 CSV")
        } catch { show(displayError(error)) }
    }

    func exportDiagnostic(_ source: Store? = nil) {
        guard let selected = source ?? store else { return }
        do {
            saveFile(try selected.diagnostic(),"StudyFlow-Diagnostic.json",.json,"导出版本、检查结果及关联标识，不含学习正文")
        } catch { show(displayError(error)) }
    }

    func exportPackage() {
        guard let store, library != nil, working.isEmpty else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.message = "选择独立存储位置。StudyFlow-Export 包含个人学习记录、规则、设置、备份、日志与历史反馈。"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        desktop.settings(0)
        working = "正在核验并导出完整数据包"
        let task = Task.detached {
            try store.export(to:url,cancelled:{ Task.isCancelled }) { phase in
                DispatchQueue.main.async { [weak self] in
                    if self?.job != nil { self?.working = phase }
                }
            }
        }
        job = Task {
            defer { working = ""; job = nil }
            do {
                let result = try await withTaskCancellationHandler(operation:{ try await task.value },onCancel:{ task.cancel() })
                NSWorkspace.shared.activateFileViewerSelecting([result])
                show("完整数据包已验证，请保留原包并另存副本")
            } catch { show(Task.isCancelled ? "已取消导出" : displayError(error)) }
        }
    }
}

struct BackupsView: View {
    @EnvironmentObject var s: Session
    @State private var health = [(backup:Backup,available:Bool)]()
    @State private var problem: String?
    @State private var inspecting = false
    @State private var alternate: URL?
    @State private var checking = false
    @State private var recreated: URL?
    @State private var refreshID = UUID()
    var source: Store? { alternate.map { Store(Workspace(root:$0)) } ?? s.store }
    var trusted: Bool { alternate == nil && s.library != nil }
    var body: some View {
        Form {
            Section("数据完整性") {
                if let problem { Text(problem).foregroundStyle(.red).textSelection(.enabled) }
                if let url = source?.workspace.root {
                    Text(url.path).foregroundStyle(.secondary).textSelection(.enabled)
                    if trusted, let v = s.library?.version {
                        LabeledContent("当前版本",value:"v\(v.data_version) · \(v.record_count) 条记录")
                    } else {
                        Label("无法比较 · 仅允许检查或在独立目录重建",systemImage:"exclamationmark.triangle").foregroundStyle(.orange)
                    }
                    HStack {
                        Button("完整性详情…") { inspecting = true }
                        Button("重新检查") { if alternate == nil { s.refresh() }; scan() }
                        Button("导出诊断…") { s.exportDiagnostic(source) }
                    }
                }
                HStack {
                    Button("检查其他受损目录…") { chooseDamaged() }
                    if alternate != nil { Button("返回当前目录") { alternate = nil; scan() } }
                }
                if let recreated {
                    Text("已通过验证 · " + recreated.path).textSelection(.enabled)
                    Button("切换到重建目录…") {
                        do {
                            try s.open(recreated,create:false)
                            alternate = nil
                            self.recreated = nil
                            s.tab = 3
                            s.show("已切换，请重新复制 AI 指令")
                        } catch { problem = displayError(error) }
                    }
                }
            }
            Section("历史备份 · 永久保留") {
                if checking { ProgressView("核验清单、文件与摘要…") }
                else if health.isEmpty && problem == nil && source != nil {
                    Text("暂无历史备份。首次正式更新前会自动创建。").foregroundStyle(.secondary)
                } else if !health.isEmpty {
                    Text("\(health.count) 份 · " + ByteCountFormatter.string(fromByteCount:Int64(health.reduce(0) { $0 + $1.backup.size }),countStyle:.file))
                    ForEach(health.indices,id:\.self) { i in
                        let item = health[i]
                        HStack {
                            VStack(alignment:.leading,spacing:5) {
                                Text("v\(item.backup.source_data_version) · \(item.backup.record_count) 条").bold()
                                Text(item.backup.created_at).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Label(item.available ? "可用" : "损坏或缺失",systemImage:item.available ? "checkmark.circle" : "exclamationmark.triangle")
                                .foregroundStyle(item.available ? Color.green : .red)
                            if trusted {
                                Button("比较…") { compare(item.backup) }.disabled(!item.available)
                                Button("删除…",role:.destructive) { delete(item.backup) }
                            } else {
                                Button("重建到新目录…") { rebuild(item.backup) }.disabled(!item.available)
                            }
                            Button {
                                if let url = try? source?.workspace.file(item.backup.path) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                            } label: { Image(systemName:"folder") }.help("在访达中显示").accessibilityLabel("在访达中显示")
                        }
                    }
                }
            }
        }.disabled(!s.working.isEmpty)
        .onAppear { scan() }
        .onChange(of:s.root) { _,_ in alternate = nil; scan() }
        .onChange(of:s.library?.version) { _,_ in scan() }
        .sheet(isPresented:$inspecting) { if let source { Integrity(source:source) } }
    }

    func chooseDamaged() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.message = "选择需要检查的源目录，保留原现场"
        if panel.runModal() == .OK, let url = panel.url {
            alternate = url.standardizedFileURL == s.root?.standardizedFileURL ? nil : url
            scan()
        }
    }
    func scan() {
        let token = UUID()
        refreshID = token
        health = []
        problem = nil
        guard let source else { checking = false; return }
        checking = true
        Task {
            let task = Task.detached { try source.backupHealth() }
            let result = await task.result
            guard refreshID == token else { return }
            checking = false
            do { health = Array(try result.get().reversed()) }
            catch { problem = displayError(error) }
        }
    }
    func compare(_ backup: Backup) {
        do { if let source { desktop.compare(try source.preview(backup)) } }
        catch { problem = displayError(error) }
    }

    func delete(_ backup: Backup) {
        guard let source else { return }
        do {
            let plan = try source.previewDeletion(backup)
            let warning = plan.onlyUsable ? "删除后将没有可用恢复点。" : ""
            let summary = "v\(backup.source_data_version) · \(backup.record_count) 条 · \(backup.size) 字节。将失去此恢复点。" + warning
            guard confirm("删除这份备份？",summary,"继续"), confirm("此操作无法撤销",summary,"永久删除") else { return }
            try source.delete(confirmed:plan,secondConfirmation:true)
            scan()
        } catch { problem = displayError(error) }
    }
    func rebuild(_ backup: Backup) {
        guard let source else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "StudyFlow-Recovered-" + Days().key(Date())
        panel.message = "指定独立的新目录名称，不可位于原目录内或覆盖已有文件"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let missing = [Workspace.records,Workspace.version,Store.journal,Store.audit,Store.errors].filter { (try? source.exists($0)) != true }
        let info = "来源 \(source.workspace.root.path)\n备份 v\(backup.source_data_version) · \(backup.created_at) · \(backup.record_count) 条\n缺失项：" + (missing.isEmpty ? "无" : missing.joined(separator:"、")) + "\n目标 \(url.path)\n无法比较。备份之后的更新可能丢失。保留原目录，新目录从 v1 开始。"
        guard confirm("确认在独立目录重建？",info,"重建并验证") else { return }
        s.working = "正在保全证据并验证重建目录"
        Task {
            defer { s.working = "" }
            do {
                let result = try await Task.detached { try source.rebuild(confirmed:backup,to:url) }.value
                recreated = result.root
            } catch { problem = displayError(error) }
        }
    }
}

struct Integrity: View {
    let source: Store
    @Environment(\.dismiss) var dismiss
    @State var report = ""
    @State var checkedHash: String?
    var body: some View {
        VStack(alignment:.leading) {
            Text("数据完整性").font(.title.bold())
            ScrollView { Text(report).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading) }
            HStack {
                Button("重新检查") { check() }
                Button("查看日志") {
                    dismiss()
                    DispatchQueue.main.async { desktop.logs(source) }
                }
                if let hash = checkedHash {
                    Button("复制完整哈希") { desktop.session.copy(hash) }
                }
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width:620,height:470).onAppear { check() }
    }
    func check() {
        checkedHash = nil
        do {
            report = try source.locked {
                var lines = [String]()
                do {
                    let v = try source.baseline().version
                    checkedHash = v.base_hash
                    lines.append("正式文件、JSON、Schema \(v.schema_version)、版本及哈希一致\nv\(v.data_version) · \(v.record_count) 条\nSHA-256  \(v.base_hash)")
                } catch { lines.append("正式数据异常 · " + displayError(error)) }
                lines.append((try? source.checkRules()) == nil ? "规则待核对" : "协议 2 规则一致")
                lines.append((try? source.read(Store.active)) == Store.null ? "无活动事务" : "事务待检查")
                let backups = try source.backups()
                let valid = backups.filter { (try? source.verifyContents($0)) != nil }
                lines.append("可用备份 \(valid.count) / \(backups.count)")
                let events = try source.lines(Audit.self,Store.audit)
                let journal = try source.lines(Journal.self,Store.journal)
                try source.checkHistory(journal,audit:events,repair:false)
                lines.append("最近事务 · " + (journal.last?.state ?? "暂无"))
                lines.append("审计事件\n" + events.suffix(8).map { $0.timestamp + "  " + $0.event_type }.joined(separator:"\n"))
                let errors = try source.lines(ErrorEntry.self,Store.errors)
                lines.append(errors.isEmpty ? "暂无错误记录" : "错误记录\n" + errors.suffix(8).map { $0.error_code + " · " + $0.message }.joined(separator:"\n"))
                return lines.joined(separator:"\n\n")
            }
        } catch { report = "检查未完成 · " + displayError(error) }
    }
}

struct RestoreComparison: View {
    let preview: Preview
    let done: () -> Void
    @EnvironmentObject var s: Session
    @State var filter = "全部"
    @State var problem: String?
    var body: some View {
        let d = preview.diff
        let current = Dictionary(uniqueKeysWithValues:preview.current.map { ($0.id,$0) })
        let target = Dictionary(uniqueKeysWithValues:preview.target.map { ($0.id,$0) })
        let ids = d.added + d.modified + d.deleted
        let summary = "新增 \(d.added.count) · 修改 \(d.modified.count) · 删除 \(d.deleted.count)"
        VStack(alignment:.leading,spacing:16) {
            Text("版本比较").font(.title.bold())
            Text("当前 v\(preview.version.data_version) · \(current.count) 条 · " + duration(preview.current.minutes))
            Text("目标 v\(preview.backup.source_data_version) · \(target.count) 条 · " + duration(preview.target.minutes))
            Text(summary).bold()
            Picker("筛选",selection:$filter) { ForEach(["全部","新增","修改","删除"],id:\.self) { Text($0) } }.pickerStyle(.segmented)
            List(ids,id:\.self) { id in
                let kind = current[id] == nil ? "新增" : target[id] == nil ? "删除" : "修改"
                if filter == "全部" || filter == kind {
                    VStack(alignment:.leading,spacing:6) {
                        Text(kind + " · " + id).foregroundStyle(kind == "新增" ? Color.green : kind == "修改" ? .orange : .red)
                        if let old = current[id] { Text("当前  " + old.plainText) }
                        if let new = target[id] { Text("恢复后  " + new.plainText) }
                    }.textSelection(.enabled)
                }
            }
            if let problem { Text(problem).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("取消",action:done).keyboardShortcut(.cancelAction)
                Button("恢复此版本…") {
                    guard let store = s.store, confirm("恢复 v\(preview.backup.source_data_version) 的内容？",
                        "先完整备份当前数据，再创建 v\(preview.version.data_version + 1)。\(summary)","确认恢复") else { return }
                    do { try store.restore(confirmed:preview); s.refresh(); done() }
                    catch { problem = displayError(error) }
                }.buttonStyle(.borderedProminent)
                    .disabled(s.library?.version != preview.version || s.root != preview.root)
                if s.library?.version != preview.version { Text("版本已变化，请重新比较").foregroundStyle(.orange) }
            }
        }.padding(24).frame(maxWidth:.infinity,maxHeight:.infinity)
    }
}

struct LogViewer: View {
    let source: Store
    @State private var section = 0
    @State private var entries = [String]()
    @State private var error: String?
    @State private var refresh = UUID()

    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            HStack {
                Picker("日志",selection:$section) {
                    Text("审计").tag(0)
                    Text("事务").tag(1)
                    Text("错误").tag(2)
                }.labelsHidden().pickerStyle(.segmented).frame(width:280)
                Spacer()
                Button("重新读取") { refresh = UUID() }
                Button("在访达中显示") {
                    if let dir = try? source.workspace.file(section == 1 ? "system/transactions" : "system/logs") {
                        NSWorkspace.shared.open(dir)
                    }
                }
            }
            Text(source.workspace.root.path).foregroundStyle(.secondary).textSelection(.enabled)
            if let error { Text(error).foregroundStyle(.red) }
            else if entries.isEmpty { ContentUnavailableView("暂无日志",systemImage:"doc.text") }
            else {
                List(entries.indices,id:\.self) { index in
                    Text(entries[index]).textSelection(.enabled).font(.system(.body,design:.monospaced)).padding(.vertical,6)
                }
            }
        }.padding(22)
        .onChange(of:section) { _,_ in refresh = UUID() }
        .task(id:refresh) {
            let mode = section
            let source = self.source
            entries = []
            error = nil
            let task = Task.detached {
                try source.locked {
                    switch mode {
                    case 0:
                        return try source.lines(Audit.self,Store.audit).reversed().map {
                            "\($0.timestamp)   \($0.event_type) · \($0.result)\n事务 \($0.transaction_id)    新增 \($0.records_added)  修改 \($0.records_modified)  删除 \($0.records_deleted)"
                        }
                    case 1:
                        return try source.lines(Journal.self,Store.journal).reversed().map {
                            "\($0.timestamp)   \($0.state) · v\($0.transaction.old.data_version) → v\($0.transaction.new.data_version)\n事务 \($0.transaction.transaction_id)"
                        }
                    default:
                        return try source.lines(ErrorEntry.self,Store.errors).reversed().map {
                            "\($0.timestamp)   \($0.error_code) · \($0.status)\n\($0.message)\n\($0.details)  \($0.recovery_action)"
                        }
                    }
                }
            }
            let result = await task.result
            guard !Task.isCancelled else { return }
            do { entries = try result.get() } catch { self.error = displayError(error) }
        }
    }
}
