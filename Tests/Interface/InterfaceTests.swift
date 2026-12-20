import SwiftUI

@main @MainActor
struct InterfaceTests {
    static func pause() async throws { try await Task.sleep(for:.milliseconds(580)) }

    static func capture(_ window: NSWindow?, _ name: String) async throws {
        try await pause()
        guard let view = window?.contentView else { throw Issue("窗口未创建") }
        view.layoutSubtreeIfNeeded()
        guard let image = view.bitmapImageRepForCachingDisplay(in:view.bounds) else { throw Issue("无法获取视图") }
        view.cacheDisplay(in:view.bounds,to:image)
        let destination = URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent(".build/screens/"+name+".png")
        try image.representation(using:.png,properties:[:])?.write(to:destination)
        print("✓",name,view.bounds)
        fflush(stdout)
    }

    static func main() {
        let app = NSApplication.shared
        precondition(Bundle.main.bundleIdentifier == "local.studyflow.InterfaceTests")
        let restart = CommandLine.arguments.dropFirst().first
        if restart != "--resume" {
            UserDefaults.standard.removePersistentDomain(forName:"local.studyflow.InterfaceTests")
        }
        app.setActivationPolicy(.accessory)
        app.delegate = desktop
        Task {
            do {
                if let restart, ["--seed","--resume"].contains(restart) {
                    try await pause()
                    let session = desktop.session
                    let root = URL(fileURLWithPath:CommandLine.arguments[2],isDirectory:true)
                    if restart == "--seed" {
                        try session.open(root,create:true)
                        session.ready = true
                        UserDefaults.standard.set(true,forKey:"introCompleted")
                    } else {
                        try await eventually("重启未加载书签") {
                            session.library?.version.data_version == 1 && session.listening &&
                            session.root?.resolvingSymlinksInPath().path == root.resolvingSymlinksInPath().path &&
                            desktop.mainWindow?.isVisible == true
                        }
                    }
                    print("✓",restart)
                    fflush(stdout)
                    app.terminate(nil)
                    return
                }
                try await exercise()
                exit(0)
            }
            catch { print("界面测试中断",error); exit(1) }
        }
        app.run()
    }

    static func eventually(_ message: String, _ check: () -> Bool) async throws {
        for _ in 0..<60 {
            if check() { return }
            try await Task.sleep(for:.milliseconds(150))
        }
        throw Issue(message)
    }

    static func verifyPolicies() {
        for menu in [false,true] {
            for background in [false,true] {
                let policy = WindowPolicy(hasMenu:menu,background:background,alwaysDock:false)
                precondition(policy.openAtLaunch(login:false,loginWindow:false))
                precondition(policy.openAtLaunch(login:true,loginWindow:true))
                precondition(policy.openAtLaunch(login:true,loginWindow:false) == !(background && menu))
                precondition(!policy.hideDock(visibleWindow:true))
                precondition(policy.hideDock(visibleWindow:false) == (menu && background))
            }
        }
        precondition(!WindowPolicy(hasMenu:true,background:true,alwaysDock:true).hideDock(visibleWindow:false))
        print("✓ A11 菜单栏、Dock、登录与后台运行组合")
    }

    static func exercise() async throws {
        verifyPolicies()
        try await pause()
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(uniqueID(),isDirectory:true)
        try fm.createDirectory(at:root,withIntermediateDirectories:false)
        defer { desktop.session.stop(); try? fm.removeItem(at:root) }
        let s = desktop.session
        for step in 0...3 {
            desktop.defaults.set(step,forKey:"introStep")
            try await capture(desktop.introWindow,"intro-\(step)")
        }
        try s.open(root,create:true)
        for step in 4...5 {
            desktop.defaults.set(step,forKey:"introStep")
            try await capture(desktop.introWindow,"intro-\(step)")
        }
        s.ready = true
        desktop.introWindow?.close()
        desktop.open()
        try await capture(desktop.mainWindow,"empty")
        let d = Days()
        let rows = (0..<24).map { i in
            Record(id:"r\(i)",date:d.key(d.shift(d.today,-i)),subject:i%3 == 2 ? "申论" : "行测",
                   category:i%3 == 2 ? "综合分析" : i%3 == 1 ? "资料分析" : "数量关系",
                   duration_minutes:45+(i*73)%160,content:"专项练习 · 第 \(i+1) 组",notes:"复盘")
        }
        let version = try s.store!.baseline().version
        let p = Proposal(proposal_schema_version:2,proposal_id:uniqueID(),created_at:timestamp(),base_version:1,
                         base_hash:version.base_hash,change_scope:.init(added_ids:rows.map(\.id),modified_ids:[],deleted_ids:[]),
                         operation_description:"界面测试",data:Snapshot(schema_version:1,records:rows))
        try s.store!.write(encoded(p),Workspace.inbox+"/study.json")
        for _ in 0..<12 {
            if s.library?.version.data_version == 2 { break }
            try await pause()
        }
        precondition(s.library?.version.data_version == 2)
        s.change(["appearance":"light"])
        precondition(desktop.item?.button?.image != nil)
        desktop.statusClick()
        try await capture(desktop.popup.contentViewController?.view.window,"menu")
        desktop.popup.performClose(nil)
        for (id,w,h) in [("compact",900,620),("normal",1180,780),("wide",1460,850)] {
            desktop.mainWindow?.setContentSize(.init(width:w,height:h))
            s.nav.page = .overview
            try await capture(desktop.mainWindow,id)
        }
        desktop.mainWindow?.setContentSize(.init(width:1180,height:780))
        for page in [Page.trends,.subjects,.records] {
            s.go(page)
            try await capture(desktop.mainWindow,page.rawValue)
        }
        s.go(.trends)
        s.nav.period = 7
        s.nav.periodsAgo = 1
        let prior = d.recent(7,periodsAgo:1)
        try await capture(desktop.mainWindow,"history")
        s.records(Query(range:prior))
        precondition(s.library?.analytics.query(s.nav.query).rows.count == 7)
        s.travel(false)
        precondition(s.nav.periodsAgo == 1 && s.nav.page == .trends)
        s.travel(true)
        precondition(s.nav.query.range == prior)
        s.related(rows[0],by:.module)
        precondition(s.nav.query.module == Module(subject:rows[0].subject,category:rows[0].category))
        s.related(rows[0],by:.day)
        precondition(s.library?.analytics.query(s.nav.query).rows.map(\.id) == ["r0"])
        let expected = ["学习日期：" + d.key(d.today),"科目：行测","分类：数量关系","学习时长（分钟）：45",
                        "学习内容：专项练习 · 第 1 组","备注：复盘","记录 ID：r0"]
        guard rows[0].plainText.components(separatedBy:"\n") == expected else { throw Issue("七项记录复制字段不一致") }
        s.change(["records_view":"table","appearance":"dark"])
        s.records(Query(subject:"行测",text:"复盘"),selected:"r0")
        try await capture(desktop.mainWindow,"table")
        func findTable(_ view: NSView) -> NSTableView? {
            if let table = view as? NSTableView, table.numberOfColumns == 5 { return table }
            return view.subviews.compactMap(findTable).first
        }
        guard let table = findTable(desktop.mainWindow!.contentView!) else { throw Issue("记录表格未加载") }
        precondition(table.numberOfRows == 16 && table.selectedRow == 0)
        precondition(table.rect(ofColumn:4).maxX <= table.visibleRect.maxX + 2)
        table.sortDescriptors = [NSSortDescriptor(key:"学习时长",ascending:false)]
        try await pause()
        precondition(s.nav.order.first?.keyPath == \Record.duration_minutes)
        precondition(s.nav.selected == "r0")
        let ordered = s.nav.recordOrder(grouped:true)
        precondition(ordered.first?.keyPath == \Record.date && ordered.last?.keyPath == \Record.duration_minutes)
        s.travel(false)
        precondition(s.nav.query.text.isEmpty)
        try await pause()
        s.subjects("行测",range:d.recent(7))
        try await pause()
        s.nav.focus = Module(subject:"行测",category:"资料分析")
        try await capture(desktop.mainWindow,"subject")
        for index in 0..<6 {
            desktop.settings(index)
            try await capture(desktop.settingsWindow,"settings-\(index)")
        }
        let trusted = s.store!
        let oldCopy = try trusted.backups()[0]
        let plan = try trusted.preview(oldCopy)
        guard plan.diff.deleted.count == 24, plan.diff.added.isEmpty else { throw Issue("恢复差异方向不正确") }
        desktop.compare(plan)
        try await capture(desktop.comparisonWindow,"comparison")
        desktop.comparisonWindow?.close()
        desktop.logs(trusted)
        try await capture(desktop.logWindow,"audit-log")
        desktop.logWindow?.close()
        desktop.settingsWindow?.close()
        s.change(["theme":"custom","custom_theme_hex":"#000000"])
        s.nav.page = .overview
        try await capture(desktop.mainWindow,"custom-dark")
        s.change(["appearance":"light","custom_theme_hex":"#FFFFFF"])
        try await capture(desktop.mainWindow,"custom-light")
        s.change(["appearance":"system","theme":"vital_green"])
        s.nav.page = .trends
        try await pause()
        s.nav.anchors[.trends] = "calendar"
        try await capture(desktop.mainWindow,"heatmap")
        desktop.mainWindow?.close()
        try await pause()
        precondition(s.listening)
        let hiddenVersion = try s.store!.baseline().version
        let extra = Record(id:"later",date:d.key(d.today),subject:"扩展",category:"资料分析",duration_minutes:15,
                           content:String(repeating:"长内容与换行\n",count:60),notes:"多行\n备注")
        let pending = Proposal(proposal_schema_version:2,proposal_id:uniqueID(),created_at:timestamp(),
                               base_version:hiddenVersion.data_version,base_hash:hiddenVersion.base_hash,
                               change_scope:.init(added_ids:[extra.id],modified_ids:[],deleted_ids:[]),
                               operation_description:"关窗后写入",data:Snapshot(schema_version:1,records:rows+[extra]))
        let store = s.store!
        try store.write(encoded(pending),Workspace.inbox+"/hidden.json")
        try await eventually("后台提交没有生效") { s.library?.version.data_version == 3 }
        precondition(desktop.mainWindow?.isVisible == false)
        precondition(s.library?.analytics.metrics(Query(range:d.recent(1))).total == 60)
        precondition(desktop.item?.button?.title.contains("1h") == true)
        let stale = Proposal(proposal_schema_version:2,proposal_id:uniqueID(),created_at:timestamp(),
                             base_version:1,base_hash:version.base_hash,change_scope:p.change_scope,
                             operation_description:"过期",data:p.data)
        try store.write(encoded(stale),Workspace.inbox+"/stale.json")
        try await eventually("过期状态未显示") { s.status == "提案未通过" }
        precondition(s.library?.version.data_version == 3 && desktop.mainWindow?.isVisible == false)
        desktop.defaults.set(false,forKey:"menuVisible")
        desktop.updateStatus()
        precondition(desktop.item == nil && NSApp.activationPolicy() == .regular)
        desktop.defaults.set(true,forKey:"menuVisible")
        desktop.updateStatus()
        desktop.open()
        s.records(Query(subject:"扩展"),selected:"later")
        try await capture(desktop.mainWindow,"reopened")
        let current = try store.read(Workspace.records)
        try store.write(Data("corrupt".utf8),Workspace.records)
        try await eventually("损坏数据未暂停显示") { s.library == nil && s.error != nil }
        try await capture(desktop.mainWindow,"integrity-error")
        guard s.toast == nil, s.error?.contains("暂停") == true else { throw Issue("数据故障提示不正确") }
        try store.write(current,Workspace.records)
        s.refresh()
        try await eventually("重新检查没有恢复可信版本") { s.library?.version.data_version == 3 && s.listening }
        s.stop()
        let reopened = Session()
        reopened.restore()
        try await eventually("重新授权后未加载可信版本") { reopened.library?.version.data_version == 3 }
        precondition(reopened.nav.page == .overview && reopened.nav.query.text.isEmpty)
        reopened.stop()
        print("✓ A01/A06/A11/A12/A14 书签重开、筛选返回、后台真实提交、过期提示、损坏暂停与重检")
    }
}
