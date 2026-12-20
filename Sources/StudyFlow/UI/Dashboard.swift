import SwiftUI

struct Dashboard: View {
    @EnvironmentObject var s: Session
    @Environment(\.accessibilityReduceMotion) var reduce
    var body: some View {
        NavigationSplitView(columnVisibility:$s.sidebars) {
            VStack(alignment:.leading) {
                HStack { Brand(size:28); Text("StudyFlow").font(.title3.bold()) }.padding(.horizontal).padding(.top,14)
                VStack(spacing:4) {
                    ForEach(Page.allCases) { page in
                        let selected = s.nav.page == page
                        Button {
                            if !selected { s.go(page) }
                        } label: {
                            Label(page.rawValue,systemImage:page.icon).font(.system(size:14,weight:selected ? .semibold : .regular))
                                .foregroundStyle(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                                .padding(.horizontal,12).frame(maxWidth:.infinity,minHeight:34,alignment:.leading)
                                .background(.tint.opacity(selected ? 0.16 : 0),in:RoundedRectangle(cornerRadius:8))
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }.padding(10)
                Spacer()
                Divider()
                Button { desktop.settings() } label: {
                    Label("设置",systemImage:"gearshape").frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                }.buttonStyle(.plain).padding(.horizontal).padding(.top,6).help("设置 ⌘,")
                Button { desktop.settings(s.error == nil ? 3 : 4) } label: {
                    Label(s.status,systemImage:s.status == "数据正常" ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .foregroundStyle(s.status == "数据正常" ? Color.green : .orange)
                }.buttonStyle(.plain).font(.callout).padding([.horizontal,.bottom])
            }.navigationSplitViewColumnWidth(min:200,ideal:210,max:275)
        } detail: {
            VStack(spacing:0) {
                if let error = s.error {
                    HStack {
                        Label(error,systemImage:"exclamationmark.triangle.fill").foregroundStyle(.red)
                        Spacer()
                        Button("重新检查") { s.refresh() }
                        Button("备份与恢复") { desktop.settings(4) }
                    }.padding()
                } else if s.library?.needsRulesReview == true {
                    HStack {
                        Text("自动提交已暂停，请核对协议 2 规则")
                        Button("备份并升级规则…") { s.upgrade() }
                    }.padding()
                }
                if let library = s.library {
                    GeometryReader { geo in
                        VStack(spacing:0) {
                            header(library.analytics)
                            if s.nav.page == .records {
                                RecordsPage(a:library.analytics, compact:geo.size.width < 880)
                            } else {
                                HStack(spacing:0) {
                                    ScrollView {
                                        VStack(spacing:16) {
                                            switch s.nav.page {
                                            case .overview: Overview(library:library,compact:geo.size.width < 830)
                                            case .trends: Trends(a:library.analytics,compact:geo.size.width < 830)
                                            case .subjects: Subjects(a:library.analytics,compact:geo.size.width < 880)
                                            case .records: EmptyView()
                                            }
                                        }.scrollTargetLayout().frame(maxWidth:1350).padding(.horizontal,28).padding(.bottom,28)
                                            .frame(maxWidth:.infinity)
                                    }.scrollPosition(id:Binding(get:{ s.nav.anchors[s.nav.page] },set:{ s.nav.anchors[s.nav.page] = $0 }))
                                    if s.nav.page == .subjects && s.nav.focus != nil && geo.size.width >= 880 {
                                        Divider()
                                        ModuleDetail(a:library.analytics).frame(width:286)
                                    }
                                }
                            }
                        }.id(s.nav.page).transition(.opacity)
                    }.animation(reduce ? nil : .easeOut(duration:0.17),value:s.nav.page)
                } else {
                    ContentUnavailableView {
                        Label("需要检查学习数据",systemImage:"externaldrive.badge.exclamationmark")
                    } description: {
                        Text("统计已暂停 · 上次成功读取 " + (s.lastRead?.formatted() ?? "—"))
                    } actions: {
                        Button("重新选择目录") { s.choose() }
                        Button("导出诊断") { s.exportDiagnostic() }
                    }
                }
            }.background(Color(nsColor:.windowBackgroundColor))
        }.navigationSplitViewStyle(.balanced)
    }

    func header(_ a: Analytics) -> some View {
        HStack(spacing:10) {
            Button { s.sidebars = s.sidebars == .detailOnly ? .all : .detailOnly } label: { Image(systemName:"sidebar.left") }.help("切换侧边栏 ⌃⌘S").accessibilityLabel("切换侧边栏")
            Button { s.travel(false) } label: { Image(systemName:"chevron.left") }.disabled(s.back.isEmpty).help("返回 ⌘[").accessibilityLabel("返回")
            Button { s.travel(true) } label: { Image(systemName:"chevron.right") }.disabled(s.forward.isEmpty).help("前进 ⌘]").accessibilityLabel("前进")
            Text(s.nav.page.rawValue).font(.system(size:27,weight:.bold))
            Spacer()
            switch s.nav.page {
            case .overview:
                Text(a.days.today,format:.dateTime.month().day().weekday(.wide)).foregroundStyle(.secondary)
            case .trends:
                Picker("周期",selection:Binding(get:{s.nav.period},set:{s.nav.period = $0; s.nav.periodsAgo = 0})) {
                    ForEach([7,30,90],id:\.self) { Text("近 \($0) 天").tag($0) }
                }.labelsHidden().pickerStyle(.segmented).frame(width:255)
            case .subjects:
                DateScope(range:$s.nav.range,days:a.days)
            case .records:
                Button("导出 CSV…") { s.exportCSV(filtered:true) }.disabled(a.query().rows.isEmpty)
                Button { s.nav.inspect.toggle() } label: { Image(systemName:"sidebar.right") }.help("详情 ⌘I").accessibilityLabel("切换记录详情")
            }
        }.buttonStyle(.borderless).padding(.horizontal,28).padding(.vertical,18)
    }
}

struct Overview: View {
    let library: Library
    let compact: Bool
    @EnvironmentObject var s: Session
    @Environment(\.colorScheme) var scheme
    var a: Analytics { library.analytics }
    var d: Days { a.days }
    var body: some View {
        let exam = library.settings.exam
        let q = Query(range:d.recent(7))
        let metrics = a.metrics(q)
        if let count = exam.countdown(d) {
            HStack(spacing:18) {
                Image(systemName:"calendar.badge.clock").font(.largeTitle).foregroundStyle(.tint)
                VStack(alignment:.leading,spacing:8) {
                    Text(exam.name).font(.title3.bold())
                    Text(exam.date + (exam.date_status == "estimated" ? " · 预计" : "")).foregroundStyle(.secondary)
                }
                Spacer()
                Text(count.replacingOccurrences(of:"预计 · ",with:"")).font(.system(size:34,weight:.bold)).foregroundStyle(.tint)
                    .monospacedDigit().fixedSize()
            }.padding(22).frame(minHeight:96).background(.tint.opacity(0.09),in:RoundedRectangle(cornerRadius:18)).id("exam")
        }
        if library.version.record_count == 0 && !UserDefaults.standard.bool(forKey:s.historyKey) {
            Card {
                Label("开始记录你的第一次学习",systemImage:"sparkles").font(.title3.bold())
                Text("告诉你的 AI：“今天学习了两个小时的资料分析，主要练习增长率和基期量。”").foregroundStyle(.secondary)
                HStack {
                    Button("复制 AI 配置指令") { desktop.copyPrompt() }.buttonStyle(.borderedProminent)
                    Button("打开工作目录") { desktop.reveal() }
                }
            }.id("welcome")
        }
        LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:16),count:compact ? 2 : 4),spacing:16) {
            Stat(title:"今日",value:duration(a.metrics(Query(range:d.recent(1))).total),symbol:"sun.max")
            Stat(title:"本周",value:duration(a.metrics(Query(range:d.start(.weekOfYear,d.today)...d.today)).total),symbol:"calendar")
            Stat(title:"本月",value:duration(a.metrics(Query(range:d.start(.month,d.today)...d.today)).total),symbol:"calendar.badge.clock")
            Stat(title:"累计",value:duration(a.metrics().total),symbol:"sum")
        }.id("totals")
        let layout = compact ? AnyLayout(VStackLayout(spacing:16)) : AnyLayout(HStackLayout(alignment:.top,spacing:16))
        layout {
            Card {
                Jump(title:"学习趋势 · 最近 7 天") { s.trends() }
                Timeline(buckets:a.buckets(q)) { s.records(Query(range:$0)) }
            }
            Card {
                Jump(title:"科目分布 · 最近 7 天") { s.subjects(nil,range:q.range) }
                Distribution(names:a.subjects.filter { metrics.subjects[$0] != nil },values:metrics.subjects) {
                    s.subjects($0,range:q.range)
                }
            }
        }.id("charts")
        Card {
            HStack {
                Text("最近学习记录").font(.title3.bold())
                Spacer()
                Button("查看全部 ›") { s.records() }.buttonStyle(.link)
            }
            if a.recent.isEmpty { Text("暂无学习记录").foregroundStyle(.secondary) }
            ForEach(a.recent) { row in
                Divider()
                Button { s.records(selected:row.id) } label: {
                    HStack(spacing:14) {
                        Circle().fill(subjectColor(row.subject,s.prefs,scheme)).frame(width:9,height:9)
                        Text(row.subject).fontWeight(.medium)
                        Text(row.content).lineLimit(1)
                        Spacer()
                        Text(row.date == d.key(d.today) ? "今天" : row.date).foregroundStyle(.secondary)
                        Text(duration(row.duration_minutes)).monospacedDigit().frame(minWidth:94,alignment:.trailing)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }.id("recent")
    }
}

func delta(_ value: Int?, _ unit: String) -> String {
    guard let value else { return "" }
    return " · " + (value == 0 ? "持平" : (value > 0 ? "↑ " : "↓ ") + String(abs(value)) + " " + unit)
}

struct Trends: View {
    let a: Analytics
    let compact: Bool
    @EnvironmentObject var s: Session
    var body: some View {
        let interval = a.days.recent(s.nav.period,periodsAgo:s.nav.periodsAgo)
        let q = Query(range:interval)
        let m = a.metrics(q)
        let c = a.compare(q)
        let calendar = s.prefs.average_mode == "calendar_days"
        let mean = m.average(calendar:calendar)
        HStack {
            Text(a.days.key(interval.lowerBound) + "  —  " + a.days.key(interval.upperBound))
                .font(.headline).monospacedDigit()
            if c != nil { Text("与上个周期比较").foregroundStyle(.secondary) }
            Spacer()
            Button { s.nav.periodsAgo += 1 } label: { Image(systemName:"chevron.left") }
                .help("上一周期").accessibilityLabel("上一周期")
            Button("今天") { s.nav.periodsAgo = 0 }.disabled(s.nav.periodsAgo == 0)
            Button { s.nav.periodsAgo = max(0,s.nav.periodsAgo-1) } label: { Image(systemName:"chevron.right") }
                .help("下一周期").accessibilityLabel("下一周期").disabled(s.nav.periodsAgo == 0)
        }.id("period")
        HStack(alignment:.top,spacing:16) {
            Stat(title:"日均学习",value:mean.map { duration(Int($0.rounded())) } ?? "—",
                 note:(calendar ? "全部自然日" : "实际学习日") + delta(c?.average(calendar:calendar).map(Int.init),"分钟"))
            Stat(title:"学习天数",value:"\(m.studyDays) 天",note:"共 \(m.calendarDays) 天" + delta(c?.days,"天"),symbol:"calendar")
            Stat(title:"连续学习",value:"\(m.streak) 天",note:(m.throughYesterday ? "截至昨天 · " : "") + "最长 \(m.longest) 天" + delta(c?.streak,"天"),symbol:"flame")
        }.id("trendStats")
        let layout = compact ? AnyLayout(VStackLayout(spacing:16)) : AnyLayout(HStackLayout(alignment:.top,spacing:16))
        layout {
            Card {
                HStack {
                    Text("每日学习时长").font(.title3.bold())
                    Spacer()
                    Toggle("平均线",isOn:s.preference("show_average_line",s.prefs.show_average_line)).toggleStyle(.switch)
                }
                Timeline(buckets:a.buckets(q),mean:s.prefs.show_average_line ? mean : nil) { s.records(Query(range:$0)) }
                if m.total == 0 { Button("这段时间暂无学习记录 · 查看全部记录") { s.records() }.buttonStyle(.link) }
            }.id("daily")
            Card {
                Text("每周投入 · 最近 8 周").font(.title3.bold())
                Text("周一开始，本周截至今天").foregroundStyle(.secondary)
                Timeline(buckets:a.weeks,style:.weeks) { s.records(Query(range:$0)) }
            }.id("weeks")
        }.id("trendCharts")
        Heatmap(a:a).id("calendar")
    }
}

struct Heatmap: View {
    let a: Analytics
    @EnvironmentObject var s: Session
    @State private var hover: Date?
    var body: some View {
        let days = a.days
        let cells = a.heatmap(months:s.nav.months)
        let start = days.shift(days.shift(days.today,-s.nav.months,by:.month),1)
        let first = days.start(.weekOfYear,start)
        let daily = a.metrics().daily
        Card {
            HStack {
                Text("学习日历").font(.title3.bold())
                Spacer()
                Picker("月份",selection:$s.nav.months) {
                    ForEach([3,6,12],id:\.self) { Text("\($0) 个月").tag($0) }
                }.labelsHidden().pickerStyle(.segmented).frame(width:215)
            }
            HStack(alignment:.bottom) {
                VStack(spacing:4) {
                    ForEach(["一","二","三","四","五","六","日"],id:\.self) { Text($0).frame(height:16) }
                }.foregroundStyle(.secondary)
                ScrollView(.horizontal) {
                    HStack(spacing:4) {
                        ForEach(0..<(cells.count/7),id:\.self) { week in
                            column(week,cells,first,daily)
                        }
                    }.padding(1)
                }.defaultScrollAnchor(.trailing)
            }
            if let hover {
                let m = a.metrics(Query(range:hover...hover))
                let names = m.subjects.keys.sorted().map { name in name + " " + duration(m.subjects[name,default:0]) }
                Text(days.key(hover) + " " + hover.formatted(.dateTime.weekday(.wide).locale(Locale(identifier:"zh_CN"))) + " · " + duration(m.total) + "  " + names.joined(separator:" · "))
            } else {
                HStack {
                    Text("学习 \(cells.compactMap { $0 }.filter { $0 > 0 }.count) 天")
                    Spacer()
                    Text("少")
                    ForEach(0...5,id:\.self) { block($0) }
                    Text("多")
                }.foregroundStyle(.secondary)
            }
        }
    }
    func column(_ week: Int, _ cells: [Int?], _ first: Date, _ daily: [Date:Int]) -> some View {
        let days = a.days
        return Group {
            let monday = days.shift(first,week*7)
            VStack(spacing:4) {
                Text(days.calendar.component(.day,from:monday) <= 7 ? "\(days.calendar.component(.month,from:monday))月" : "")
                    .font(.caption2).fixedSize().frame(width:16,height:16)
                ForEach(0..<7,id:\.self) { n in
                    let date = days.shift(monday,n)
                    if let level = cells[week*7+n] {
                        Button { s.records(Query(range:date...date)) } label: {
                            block(level).overlay(RoundedRectangle(cornerRadius:3).stroke(.primary,lineWidth:date == days.today || hover == date ? 1.5 : 0))
                        }.buttonStyle(.plain).onHover { hover = $0 ? date : nil }
                            .accessibilityLabel(days.key(date) + " " + duration(daily[date,default:0]))
                    } else { Color.clear.frame(width:16,height:16) }
                }
            }
        }
    }
    func block(_ level: Int) -> some View {
        RoundedRectangle(cornerRadius:3).fill(level == 0 ? AnyShapeStyle(.secondary.opacity(0.15)) : AnyShapeStyle(.tint.opacity(Double(level)/5))).frame(width:16,height:16)
    }
}
