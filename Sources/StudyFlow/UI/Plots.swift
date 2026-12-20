import SwiftUI
import Charts

struct Timeline: View {
    enum Style { case line, stack, weeks, mini }
    let buckets: [Bucket]
    var style: Style = .line
    var mean: Double?
    let select: (ClosedRange<Date>) -> Void
    @EnvironmentObject var session: Session
    @Environment(\.colorScheme) var scheme
    @State private var index: Int?
    @State private var highlight: String?
    @FocusState var focused: Bool
    var tint: Color { accent(session.prefs.resolvedTheme,session.prefs.custom_theme_hex,scheme) }
    private var series: [String] {
        let names = Set(buckets.flatMap { $0.subjects.keys })
        return primarySubjects.filter(names.contains) + names.subtracting(primarySubjects).sorted()
    }
    private var active: Bucket? {
        guard let index, buckets.indices.contains(index) else { return nil }
        return buckets[index]
    }
    func label(_ b: Bucket) -> String {
        let d = Days()
        let start = d.key(b.range.lowerBound)
        let end = d.key(b.range.upperBound)
        let date = start == end ? start + " " + b.range.lowerBound.formatted(.dateTime.weekday().locale(Locale(identifier:"zh_CN"))) : start + " – " + end
        return date + " · " + duration(b.minutes)
    }
    func choose(_ x: CGFloat, proxy: ChartProxy, geometry: GeometryProxy) -> Int? {
        guard let frame = proxy.plotFrame, let raw: Double = proxy.value(atX:x - geometry[frame].minX),
              !buckets.isEmpty else { return nil }
        return max(0,min(buckets.count-1,Int(raw.rounded())))
    }

    @ChartContentBuilder
    func marks(_ i: Int, _ b: Bucket, _ names: [String]) -> some ChartContent {
        let x = PlottableValue.value("周期", Double(i))
        let y = PlottableValue.value("分钟", b.minutes)
        if style == .line {
            AreaMark(x:x,y:y).foregroundStyle(LinearGradient(colors:[tint.opacity(0.18),.clear],startPoint:.top,endPoint:.bottom))
            LineMark(x:x,y:y).lineStyle(StrokeStyle(lineWidth:2.5,lineCap:.round,lineJoin:.round)).foregroundStyle(.tint)
            if buckets.count <= 10 || index == i {
                PointMark(x:x,y:y).symbolSize(index == i ? 70 : 28).foregroundStyle(.tint)
            }
        } else if style == .mini {
            BarMark(x:x,y:y,width:.fixed(23)).cornerRadius(4)
                .foregroundStyle(tint.opacity(i == buckets.count-1 || index == i ? 1 : 0.42))
        } else {
            ForEach(names,id:\.self) { name in
                let minutes = b.subjects[name,default:0]
                let color = subjectColor(name,session.prefs,scheme)
                if style == .weeks {
                    BarMark(x:x,y:.value("分钟",minutes),width:.fixed(26))
                        .foregroundStyle(color).opacity(index == nil || index == i ? 1 : 0.4)
                        .accessibilityLabel(name + " " + label(b)).accessibilityValue(duration(minutes))
                } else {
                    AreaMark(x:x,y:.value("分钟",minutes),series:.value("科目",name),stacking:.standard)
                        .foregroundStyle(color.opacity(highlight == nil || highlight == name ? 0.75 : 0.18))
                }
            }
        }
    }

    var body: some View {
        let names = series
        VStack(alignment:.leading,spacing:8) {
            if style == .mini, let active {
                Text(label(active)).font(.caption)
            }
            if style != .mini {
                HStack {
                    Text(active.map(label) ?? "累计 " + duration(buckets.reduce(0) { $0 + $1.minutes }))
                    Spacer()
                    if let mean { Text("日均 \(Int(mean.rounded())) 分钟") }
                }.font(.callout).foregroundStyle(.secondary).monospacedDigit()
            }
            Chart {
                ForEach(buckets.indices,id:\.self) { i in marks(i,buckets[i],names) }
                if let mean {
                    RuleMark(y:.value("日均",mean)).lineStyle(StrokeStyle(dash:[5,4])).foregroundStyle(.orange)
                }
                if let index, active != nil {
                    RuleMark(x:.value("定位",Double(index))).foregroundStyle(.secondary.opacity(0.45))
                }
            }
            .chartXScale(domain: -0.45...max(0.45,Double(buckets.count)-0.55))
            .chartYAxis {
                if style != .mini {
                    AxisMarks(position:.leading, values:.automatic(desiredCount:4)) { value in
                        AxisGridLine(stroke:StrokeStyle(dash:[3,4]))
                        AxisValueLabel { if let n = value.as(Int.self) { Text(n % 60 == 0 ? "\(n/60)h" : "\(n)m") } }
                    }
                }
            }
            .chartXAxis {
                AxisMarks(values: Array(stride(from:0,to:buckets.count,by:max(1,(buckets.count+7)/8))).map { Double($0) }) { v in
                    if let raw = v.as(Double.self), buckets.indices.contains(Int(raw)) {
                        let b = buckets[Int(raw)]
                        AxisValueLabel(centered:false,anchor:.top) {
                            if style == .mini { if raw == Double(buckets.count-1) { Text("今") } else { Text(b.range.lowerBound,format:.dateTime.weekday(.narrow)) } }
                            else if b.unit == .month { Text(b.range.lowerBound,format:.dateTime.year(.twoDigits).month(.twoDigits)) }
                            else { Text(b.range.lowerBound,format:.dateTime.month(.defaultDigits).day()).fixedSize() }
                        }
                    }
                }
            }
            .chartOverlay { proxy in
                GeometryReader { geo in
                    Rectangle().fill(.clear).contentShape(Rectangle())
                        .onContinuousHover { phase in
                            if case let .active(point) = phase { index = choose(point.x, proxy:proxy, geometry:geo) }
                            else { index = nil }
                        }.onTapGesture { point in
                            if let i = choose(point.x,proxy:proxy,geometry:geo) { select(buckets[i].range) }
                        }
                }
            }
            .focusable().focused($focused).focusEffectDisabled()
            .onKeyPress(.leftArrow) { index = max(0,(index ?? 1)-1); return .handled }
            .onKeyPress(.rightArrow) { index = min(buckets.count-1,(index ?? -1)+1); return .handled }
            .onKeyPress(.return) { if let active { select(active.range) }; return .handled }
            .onChange(of:focused) { _, new in if !new { index = nil } }
            .frame(height:style == .mini ? 78 : 220)
            .accessibilityLabel(active.map(label) ?? "学习时长，左右键选取周期，回车查看记录")
            if style == .stack || style == .weeks {
                LazyVGrid(columns:[GridItem(.adaptive(minimum:130))],alignment:.leading) {
                    ForEach(names,id:\.self) { name in
                        HStack {
                            Circle().fill(subjectColor(name,session.prefs,scheme)).frame(width:8,height:8)
                            Text(name)
                            if let active { Text(duration(active.subjects[name,default:0])) }
                        }.onHover { highlight = $0 ? name : nil }
                    }
                }.font(.callout)
            }
        }.onChange(of:buckets.count) { _,_ in index = nil }
    }
}

struct Distribution: View {
    let names: [String]
    let values: [String:Int]
    var bars = false
    let choose: (String) -> Void
    @EnvironmentObject var session: Session
    @Environment(\.colorScheme) var scheme
    @State private var focus: String?
    func color(_ name: String) -> Color { subjectColor(name,session.prefs,scheme) }
    var total: Int { values.values.reduce(0,+) }
    func sector(_ point: CGPoint, _ size: CGSize) -> String? {
        let x = point.x - size.width/2, y = point.y - size.height/2
        let radius = hypot(x,y) / (min(size.width,size.height)/2)
        guard radius > 0.64, radius <= 1 else { return nil }
        let turn = (atan2(x,-y)/(2 * .pi) + 1).truncatingRemainder(dividingBy:1)
        var remaining = turn * CGFloat(total)
        for name in names {
            remaining -= CGFloat(values[name,default:0])
            if remaining < 0 { return name }
        }
        return nil
    }
    var ring: some View {
        Chart(names,id:\.self) { name in
            if let value = values[name], value > 0 {
                SectorMark(angle:.value("分钟",value),innerRadius:.ratio(0.69),outerRadius:.ratio(focus == name ? 1 : 0.95),angularInset:1.3)
                    .cornerRadius(4).foregroundStyle(color(name)).opacity(focus == nil || focus == name ? 1 : 0.5)
                    .accessibilityLabel(name).accessibilityValue(duration(value))
            }
        }.overlay {
            VStack(spacing:4) {
                Text(focus ?? "总时长").foregroundStyle(.secondary)
                Text(duration(focus.map { values[$0,default:0] } ?? total)).bold().monospacedDigit()
                if let focus { Text(percent(values[focus,default:0],total)) }
            }.frame(maxWidth:110).multilineTextAlignment(.center)
        }.overlay {
            GeometryReader { geo in
                Color.clear.contentShape(Rectangle()).onContinuousHover { phase in
                    if case let .active(p) = phase { focus = sector(p,geo.size) } else { focus = nil }
                }.onTapGesture { point in if let name = sector(point,geo.size) { choose(name) } }
            }
        }.frame(width:bars ? 225 : 174,height:bars ? 225 : 174)
    }
    var legend: some View {
        VStack(spacing:12) {
            ForEach(names,id:\.self) { name in
                let value = values[name,default:0]
                Button {
                    choose(name)
                } label: {
                    VStack {
                        HStack {
                            Circle().fill(color(name)).frame(width:9,height:9)
                            Text(name).bold(focus == name)
                            Spacer()
                            if bars { Text(duration(value)) }
                            Text(percent(value,total)).foregroundStyle(.secondary)
                        }
                        if bars {
                            ProgressView(value:Double(value),total:Double(max(total,1))).tint(color(name))
                        }
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).onHover { focus = $0 ? name : nil }
                    .accessibilityLabel(name + " " + duration(value) + " " + percent(value,total))
            }
        }.frame(minWidth:140)
    }
    var body: some View {
        if total == 0 { ContentUnavailableView("这段时间暂无学习记录",systemImage:"chart.pie") }
        else {
            ViewThatFits(in:.horizontal) {
                HStack(spacing:18) { ring; legend }
                VStack { ring; legend }
            }.frame(maxWidth:.infinity,minHeight:240).animation(.easeOut(duration:0.15),value:focus)
        }
    }
}
