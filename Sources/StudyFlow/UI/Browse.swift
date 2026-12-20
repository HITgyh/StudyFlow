import SwiftUI

struct Subjects: View {
    let a: Analytics
    let compact: Bool
    @EnvironmentObject var s: Session
    @Environment(\.colorScheme) var scheme
    var q: Query { Query(range:s.nav.range,subject:s.nav.subject) }
    var metrics: Metrics { a.metrics(q) }
    var selected: Binding<Bool> { Binding(get:{s.nav.focus != nil},set:{ if !$0 { s.nav.focus = nil } }) }
    func setSubject(_ value: String?) {
        s.nav.subject = value
        s.nav.focus = nil
        s.nav.module = nil
    }

    var body: some View {
        let m = metrics
        let name = s.nav.subject
        let groups = name.map { a.categories($0) } ?? a.subjects
        let values = name.map { subject in
            Dictionary(uniqueKeysWithValues:groups.map { ($0,m.modules[Module(subject:subject,category:$0),default:[]].minutes) })
        } ?? m.subjects
        HStack {
            Picker("科目",selection:Binding(get:{s.nav.subject},set:setSubject)) {
                Text("全部").tag(String?.none)
                ForEach(primarySubjects,id:\.self) { Text($0).tag(Optional($0)) }
            }.labelsHidden().pickerStyle(.segmented).frame(maxWidth:410)
            if a.subjects.count > 3 {
                Menu(name.map { primarySubjects.contains($0) ? "更多" : $0 } ?? "更多") {
                    ForEach(Array(a.subjects.dropFirst(3)),id:\.self) { key in Button(key) { setSubject(key) } }
                }.fixedSize()
            }
            Spacer()
        }.id("subjects")
        if let name {
            let c = a.compare(q)
            let calendar = s.prefs.average_mode == "calendar_days"
            HStack(alignment:.top,spacing:16) {
                Stat(title:name + "学习时长",value:duration(m.total),note:"累计" + delta(c?.minutes,"分钟"))
                Stat(title:"学习天数",value:"\(m.studyDays) 天",note:"共 \(m.calendarDays) 天" + delta(c?.days,"天"),symbol:"calendar")
                Stat(title:"日均学习",value:m.average(calendar:calendar).map { duration(Int($0.rounded())) } ?? "—",
                     note:(calendar ? "自然日" : "学习日") + delta(c?.average(calendar:calendar).map(Int.init),"分钟"))
            }.id("subjectStats")
        }
        if groups.count > 1 || name == nil {
            Card {
                Text(name == nil ? "科目分布" : "模块分布").font(.title3.bold())
                Distribution(names:groups,values:values,bars:true) { key in
                    if let name { s.nav.focus = Module(subject:name,category:key) }
                    else { setSubject(key) }
                }
                if m.total == 0 { Button("查看全部科目") { setSubject(nil); s.nav.range = nil } }
            }.id("distribution")
        }
        let buckets = a.buckets(Query(range:q.range,subject:name,module:s.nav.module))
        Card {
            HStack {
                let unit = buckets.first?.unit
                Text((unit == .month ? "每月" : unit == .weekOfYear ? "每周" : "每日") + "学习时长").font(.title3.bold())
                Spacer()
                if let name {
                    Picker("模块",selection:$s.nav.module) {
                        Text("全部模块").tag(Module?.none)
                        ForEach(groups,id:\.self) { key in Text(key).tag(Optional(Module(subject:name,category:key))) }
                    }.labelsHidden().fixedSize()
                }
            }
            if !buckets.isEmpty {
                Timeline(buckets:buckets,style:name == nil ? .stack : .line) { range in
                    s.records(Query(range:range,subject:name,module:s.nav.module))
                }
            } else { Text("这段时间暂无学习记录").foregroundStyle(.secondary) }
        }.id("subjectTimeline")
        LazyVGrid(columns:[GridItem(.adaptive(minimum:365),spacing:16)],alignment:.leading,spacing:16) {
            ForEach(name.map { [$0] } ?? a.subjects,id:\.self) { subject in
                modules(subject,m)
            }
        }.id("modules")
        .sheet(isPresented:Binding(get:{ compact && selected.wrappedValue },set:{ if !$0 { s.nav.focus = nil } })) {
            ModuleDetail(a:a).frame(width:420,height:510)
        }
    }
    func modules(_ subject: String, _ m: Metrics) -> some View {
        let modules = a.categories(subject).map { Module(subject:subject,category:$0) }
            .sorted { m.modules[$0,default:[]].minutes > m.modules[$1,default:[]].minutes }
        return Card {
            Text(subject + " · 模块明细").font(.title3.bold())
            ForEach(modules,id:\.self) { module in
                let rows = m.modules[module,default:[]]
                Button { s.nav.focus = module } label: {
                    HStack {
                        Circle().fill(subjectColor(module.category,s.prefs,scheme)).frame(width:8,height:8)
                        VStack(alignment:.leading) {
                            Text(module.category)
                            Text("\(Set(rows.map(\.date)).count) 天 · " + (m.last(module) ?? "暂无记录")).foregroundStyle(.secondary).font(.caption)
                        }
                        Spacer()
                        Text(duration(rows.minutes)).monospacedDigit()
                        Image(systemName:"chevron.right").foregroundStyle(.secondary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
    }
}

struct ModuleDetail: View {
    let a: Analytics
    @EnvironmentObject var s: Session
    var q: Query { Query(range:s.nav.range,subject:s.nav.subject) }
    var body: some View {
        if let module = s.nav.focus {
            let query = Query(range:q.range,subject:module.subject,module:module)
            let m = a.metrics(query)
            let parent = a.metrics(Query(range:q.range,subject:module.subject))
            ScrollView {
                VStack(alignment:.leading,spacing:16) {
                    HStack {
                        Text(module.category).font(.title2.bold())
                        Spacer()
                        Button("完成") { s.nav.focus = nil }.keyboardShortcut(.cancelAction)
                    }
                    LabeledContent("累计",value:duration(m.total))
                    LabeledContent("占本科目",value:percent(m.total,parent.total))
                    LabeledContent("学习天数",value:"\(m.studyDays) 天")
                    LabeledContent("日均",value:m.average(calendar:s.prefs.average_mode == "calendar_days").map { duration(Int($0.rounded())) } ?? "—")
                    LabeledContent("最近学习",value:m.last(module) ?? "暂无记录")
                    Divider()
                    ForEach(Array(m.modules[module,default:[]].prefix(5))) { row in
                        Text(row.date + " · " + row.content)
                    }
                    Button("查看全部记录") { s.records(query) }.buttonStyle(.borderedProminent)
                }.padding(20)
            }
        }
    }
}

struct RecordsPage: View {
    let a: Analytics
    let compact: Bool
    @EnvironmentObject var s: Session
    @FocusState var searching: Bool
    @State private var dragStart: CGFloat?
    @Environment(\.colorScheme) private var scheme
    var results: Results { a.query(s.nav.query) }
    var grouped: Bool { s.prefs.records_view == "grouped" }
    var q: Query { s.nav.query }

    var body: some View {
        let data = results
        let rows = data.rows.sorted(using:s.nav.recordOrder(grouped:grouped))
        let selected = rows.first { $0.id == s.nav.selected }
        HStack(spacing:0) {
            VStack(alignment:.leading,spacing:12) {
                HStack {
                    TextField("搜索科目、分类、内容或备注",text:$s.nav.query.text).textFieldStyle(.roundedBorder).focused($searching)
                        .onSubmit { searching = false }
                        .onKeyPress(.escape) { s.nav.query.text = ""; searching = false; return .handled }
                    if !q.text.isEmpty {
                        Button { s.nav.query.text = "" } label: { Image(systemName:"xmark.circle.fill") }
                            .accessibilityLabel("清除关键词").buttonStyle(.borderless)
                    }
                    Picker("视图",selection:s.preference("records_view",s.prefs.records_view)) {
                        Text("分组").tag("grouped")
                        Text("表格").tag("table")
                    }.labelsHidden().pickerStyle(.segmented).frame(width:128)
                    Menu("排序") {
                        Button("日期从新到旧") { s.nav.order = [KeyPathComparator(\Record.date,order:.reverse)] }
                        Button("日期从旧到新") { s.nav.order = [KeyPathComparator(\Record.date)] }
                        Button("学习时长从高到低") { s.nav.order = [KeyPathComparator(\Record.duration_minutes,order:.reverse)] }
                        Button("按科目及分类") { s.nav.order = [KeyPathComparator(\Record.subject),KeyPathComparator(\Record.category)] }
                    }.fixedSize()
                }
                ScrollView(.horizontal,showsIndicators:false) {
                    HStack {
                        Menu(q.subject ?? "全部科目") {
                            Button("全部科目") { s.nav.query.subject = nil }
                            ForEach(a.subjects,id:\.self) { key in
                                Button(key) {
                                    if s.nav.query.module?.subject != key { s.nav.query.module = nil }
                                    s.nav.query.subject = key
                                }
                            }
                        }.fixedSize()
                        Menu(q.module?.category ?? "全部分类") {
                            Button("全部分类") { s.nav.query.module = nil }
                            ForEach(q.subject.map { [$0] } ?? a.subjects,id:\.self) { name in
                                Section(name) {
                                    ForEach(a.categories(name),id:\.self) { key in
                                        Button(key) { s.nav.query.module = Module(subject:name,category:key) }
                                    }
                                }
                            }
                        }.fixedSize()
                        DateScope(range:$s.nav.query.range,days:a.days,future:true)
                        Button("清除筛选") { s.nav.query = Query(text:q.text) }.buttonStyle(.link)
                    }
                }
                HStack {
                    Text("\(rows.count) 条 · \(data.groups.count) 天 · " + duration(rows.minutes)).monospacedDigit()
                    if !data.future.isEmpty {
                        Text("未来日期 \(data.future.count) 条 · " + duration(data.future.minutes) + " 未计入分析").foregroundStyle(.orange)
                    }
                    Spacer()
                    Button("重置全部条件") { s.nav.query = Query() }.buttonStyle(.link)
                }.foregroundStyle(.secondary)
                if rows.isEmpty {
                    ContentUnavailableView("没有匹配记录",systemImage:"magnifyingglass",description:Text("请调整关键词或筛选条件"))
                } else {
                    resultsView(rows)
                        .onKeyPress(.return) { s.nav.inspect = true; return .handled }
                        .onKeyPress(.escape) { s.nav.inspect = false; return .handled }
                        .onCopyCommand {
                            guard let selected else { return [] }
                            return [NSItemProvider(object:selected.plainText as NSString)]
                        }
                }
            }.padding(.horizontal,28).padding(.bottom,18)
            .onChange(of:s.findToken,initial:true) { _,token in
                if token > 0 { searching = true; s.findToken = 0 }
            }
            .onChange(of:s.nav.selected) { _,id in if id != nil { DispatchQueue.main.async { if s.nav.page == .records { s.nav.inspect = true } } } }
            .sheet(isPresented:Binding(get:{compact && s.nav.inspect},set:{s.nav.inspect = $0})) {
                details(selected).frame(width:450,height:490)
            }
            if !compact && s.nav.inspect {
                Divider().frame(width:8).contentShape(Rectangle())
                    .gesture(DragGesture(coordinateSpace:.global).onChanged { point in
                        let start = dragStart ?? s.nav.detailWidth
                        dragStart = start
                        s.nav.detailWidth = min(340,max(300,start-point.translation.width))
                    }.onEnded { _ in dragStart = nil })
                    .accessibilityLabel("详情宽度")
                    .accessibilityAdjustableAction { direction in
                        s.nav.detailWidth = min(340,max(300,s.nav.detailWidth + (direction == .increment ? 10 : -10)))
                    }
                details(selected).frame(width:s.nav.detailWidth)
            }
        }
    }
    @ViewBuilder func resultsView(_ rows: [Record]) -> some View {
        if grouped {
            let groups = Dictionary(grouping:rows,by:\.date)
            let dates = NSOrderedSet(array:rows.map(\.date)).array as? [String] ?? []
            ScrollViewReader { proxy in
                List(selection:$s.nav.selected) {
                    ForEach(dates,id:\.self) { date in
                        let day = groups[date,default:[]]
                        Section(dayLabel(date) + "    \(day.count) 条 · " + duration(day.minutes)) {
                            ForEach(day) { row in
                                HStack(spacing:12) {
                                    highlight(row.subject).frame(width:78,alignment:.leading)
                                    highlight(row.category).frame(width:112,alignment:.leading)
                                    highlight(row.content).lineLimit(1)
                                    Spacer()
                                    Text(duration(row.duration_minutes)).monospacedDigit()
                                }.padding(.vertical,5).tag(row.id).id(row.id)
                                    .contextMenu { copyMenu(row) }
                            }
                        }
                    }
                }.listStyle(.inset(alternatesRowBackgrounds:true))
                .onAppear { if let id = s.nav.selected { proxy.scrollTo(id) } }
            }
        } else {
            RecordTable(rows:rows,today:a.days.key(a.days.today),search:q.text,
                        selected:s.nav.selected,order:s.nav.order,session:s)
        }
    }
    func dayLabel(_ date: String) -> String {
        let d = a.days
        guard let day = d.date(date) else { return date }
        let weekday = day.formatted(.dateTime.weekday(.wide).locale(Locale(identifier:"zh_CN")))
        let relative = day == d.today ? "今天 · " : day == d.shift(d.today,-1) ? "昨天 · " : day > d.today ? "未来日期 · " : ""
        return relative + date + " " + weekday
    }

    func highlight(_ text: String) -> Text {
        var output = AttributedString(text)
        if !q.text.isEmpty, let hit = output.range(of:q.text,options:.caseInsensitive) {
            output[hit].backgroundColor = Color.yellow.opacity(0.4)
        }
        return Text(output)
    }
    @ViewBuilder func copyMenu(_ row: Record) -> some View {
        Button("查看详情") { s.nav.selected = row.id; s.nav.inspect = true }
        Button("复制记录") { s.copy(row.plainText) }
        Button("复制记录 ID") { s.copy(row.id) }
        Divider()
        Button("查看同科目") { s.related(row,by:.subject) }
        Button("查看同分类") { s.related(row,by:.module) }
        Button("查看当天记录") { s.related(row,by:.day) }
    }
    @ViewBuilder func details(_ row: Record?) -> some View {
        if let row {
            ScrollView {
                VStack(alignment:.leading,spacing:16) {
                    HStack {
                        Text("记录详情").font(.title2.bold())
                        Spacer()
                        Button("完成") { s.nav.inspect = false }
                    }
                    if row.date > a.days.key(a.days.today) { Label("未来日期",systemImage:"calendar").foregroundStyle(.orange) }
                    Text(dayLabel(row.date)).font(.headline)
                    Text(duration(row.duration_minutes)).font(.title2.bold()).foregroundStyle(.tint)
                    HStack {
                        Circle().fill(subjectColor(row.subject,s.prefs,scheme)).frame(width:9,height:9)
                        highlight(row.subject + " / " + row.category)
                    }
                    Divider()
                    Text("学习内容").foregroundStyle(.secondary)
                    highlight(row.content)
                    if !row.notes.isEmpty {
                        Text("备注").foregroundStyle(.secondary)
                        highlight(row.notes)
                    }
                    DisclosureGroup("记录 ID") {
                        Text(row.id).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                    HStack {
                        Button("复制记录") { s.copy(row.plainText) }
                        Menu("更多") { copyMenu(row) }.fixedSize()
                    }
                }.textSelection(.enabled).padding(20)
            }
        } else { ContentUnavailableView("请选择一条记录",systemImage:"doc.text") }
    }
}

extension Record {
    var plainText: String {
        ["学习日期：\(date)","科目：\(subject)","分类：\(category)","学习时长（分钟）：\(duration_minutes)",
         "学习内容：\(content)","备注：\(notes)","记录 ID：\(id)"].joined(separator:"\n")
    }
}

enum RelatedFilter { case subject, module, day }

extension Session {
    func related(_ row: Record, by field: RelatedFilter) {
        switch field {
        case .subject: records(Query(subject:row.subject))
        case .module: records(Query(subject:row.subject,module:Module(subject:row.subject,category:row.category)))
        case .day:
            guard let date = library?.analytics.days.date(row.date) else { return }
            records(Query(range:date...date))
        }
    }
}

// Keep AppKit's delegate callbacks separate from SwiftUI's layout and data updates.
private struct RecordTable: NSViewRepresentable {
    let rows: [Record]
    let today: String
    let search: String
    let selected: String?
    let order: [KeyPathComparator<Record>]
    let session: Session

    static let columns: [(String,CGFloat,KeyPathComparator<Record>)] = [
        ("日期",100,KeyPathComparator(\Record.date)),
        ("科目",60,KeyPathComparator(\Record.subject)),
        ("分类",90,KeyPathComparator(\Record.category)),
        ("学习内容",140,KeyPathComparator(\Record.content)),
        ("学习时长",119,KeyPathComparator(\Record.duration_minutes))
    ]

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        let table = NativeTable()
        table.rowHeight = 29
        table.usesAlternatingRowBackgroundColors = true
        table.allowsMultipleSelection = false
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.setAccessibilityLabel("学习记录")
        for (name,width,_) in Self.columns {
            let col = NSTableColumn(identifier:.init(name))
            col.title = name
            col.minWidth = name == "学习时长" ? 114 : min(85,width)
            col.resizingMask = name == "学习内容" ? [.autoresizingMask,.userResizingMask] : [.userResizingMask]
            col.width = width
            col.sortDescriptorPrototype = NSSortDescriptor(key:name,ascending:true)
            table.addTableColumn(col)
        }
        let coordinator = context.coordinator
        table.delegate = coordinator
        table.dataSource = coordinator
        table.target = coordinator
        table.doubleAction = #selector(Coordinator.inspect)
        table.menu = NSMenu()
        for (name,selector) in [("查看详情",#selector(Coordinator.inspect)),("复制记录",#selector(Coordinator.copyRow)),("复制记录 ID",#selector(Coordinator.copyID)),
                                ("查看同科目",#selector(Coordinator.sameSubject)),("查看同分类",#selector(Coordinator.sameModule)),
                                ("查看当天记录",#selector(Coordinator.sameDay))] {
            table.menu?.addItem(withTitle:name,action:selector,keyEquivalent:"").target = coordinator
        }
        table.handler = coordinator
        scroll.documentView = table
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let table = scroll.documentView as? NativeTable else { return }
        let coordinator = context.coordinator
        let old = coordinator.input
        coordinator.input = self
        coordinator.updating = true
        defer { coordinator.updating = false }
        let descriptors = order.compactMap { key -> NSSortDescriptor? in
            guard let column = Self.columns.first(where:{ $0.2.keyPath == key.keyPath }) else { return nil }
            return NSSortDescriptor(key:column.0,ascending:key.order == .forward)
        }
        if table.sortDescriptors != descriptors { table.sortDescriptors = descriptors }
        if !coordinator.loaded || old.rows != rows || old.search != search || old.today != today {
            table.reloadData()
            coordinator.loaded = true
        }
        let index = selected.flatMap { id in rows.firstIndex { $0.id == id } } ?? -1
        if index != table.selectedRow {
            if index < 0 { table.deselectAll(nil) }
            else {
                table.selectRowIndexes(IndexSet(integer:index),byExtendingSelection:false)
                table.scrollRowToVisible(index)
            }
        }
    }

    final class NativeTable: NSTableView {
        weak var handler: Coordinator?
        override func keyDown(with event: NSEvent) {
            if event.keyCode == 36 { handler?.inspect(); return }
            if event.keyCode == 53 { handler?.input.session.nav.inspect = false; return }
            super.keyDown(with:event)
        }
        @objc func copy(_ sender: Any?) { handler?.copyRow() }
        override func menu(for event: NSEvent) -> NSMenu? {
            let index = row(at:convert(event.locationInWindow,from:nil))
            guard index >= 0 else { return nil }
            selectRowIndexes(IndexSet(integer:index),byExtendingSelection:false)
            return menu
        }
    }

    @MainActor final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        var input: RecordTable
        var loaded = false
        var updating = false
        init(_ input: RecordTable) { self.input = input }
        var selected: Record? { input.rows.first { $0.id == input.session.nav.selected } }
        @objc func inspect() { input.session.nav.inspect = true }
        @objc func copyRow() { if let selected { input.session.copy(selected.plainText) } }
        @objc func copyID() { if let selected { input.session.copy(selected.id) } }
        @objc func sameSubject() { if let selected { input.session.related(selected,by:.subject) } }
        @objc func sameModule() { if let selected { input.session.related(selected,by:.module) } }
        @objc func sameDay() { if let selected { input.session.related(selected,by:.day) } }

        func numberOfRows(in tableView: NSTableView) -> Int { input.rows.count }
        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let key = tableColumn?.identifier,input.rows.indices.contains(row) else { return nil }
            let record = input.rows[row]
            let value: String
            switch key.rawValue {
            case "日期": value = record.date + (record.date > input.today ? " · 未来日期" : "")
            case "科目": value = record.subject
            case "分类": value = record.category
            case "学习内容": value = record.content
            default: value = duration(record.duration_minutes)
            }
            let label = tableView.makeView(withIdentifier:key,owner:nil) as? NSTextField ?? NSTextField(labelWithString:"")
            label.identifier = key
            label.lineBreakMode = .byTruncatingTail
            label.toolTip = value
            let text = NSMutableAttributedString(string:value)
            if !input.search.isEmpty {
                let hit = (value as NSString).range(of:input.search,options:.caseInsensitive)
                if hit.location != NSNotFound { text.addAttribute(.backgroundColor,value:NSColor.systemYellow.withAlphaComponent(0.4),range:hit) }
            }
            label.attributedStringValue = text
            return label
        }
        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !updating, let table = notification.object as? NSTableView else { return }
            let row = table.selectedRow
            let id = input.rows.indices.contains(row) ? input.rows[row].id : nil
            DispatchQueue.main.async { [weak self] in
                guard let self, self.input.session.nav.page == .records else { return }
                self.input.session.nav.selected = id
            }
        }
        func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            guard !updating else { return }
            let order = tableView.sortDescriptors.compactMap { descriptor -> KeyPathComparator<Record>? in
                guard var comparator = RecordTable.columns.first(where: { $0.0 == descriptor.key })?.2 else { return nil }
                comparator.order = descriptor.ascending ? .forward : .reverse
                return comparator
            }
            DispatchQueue.main.async { [weak self] in self?.input.session.nav.order = order }
        }
    }
}
