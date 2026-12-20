import SwiftUI

let themes = [
    ("vital_green","活力绿","548A00","B6FF00"), ("ocean_blue","海洋蓝","007AFF","0A84FF"),
    ("indigo","靛紫色","5856D6","7D7AFF"), ("sunset_orange","日落橙","D96B00","FF9F0A"),
    ("rose_red","玫瑰红","E00047","FF375F"), ("ice_cyan","冰川青","008A99","64D2FF"),
    ("sakura_pink","樱花粉","D2468C","FF85BC")
]
let primarySubjects = ["行测","申论","其他"]

extension Color {
    init(hex: String, scheme: ColorScheme? = nil) {
        let n = Int(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0x808080
        var rgb = [n >> 16, n >> 8 & 255, n & 255].map { Double($0) / 255 }
        let y = rgb[0]*0.2126 + rgb[1]*0.7152 + rgb[2]*0.0722
        if scheme == .dark && y < 0.38 { rgb = rgb.map { $0 + (1-$0)*0.42 } }
        if scheme == .light && y > 0.52 { rgb = rgb.map { $0 * 0.44 / y } }
        self.init(red: rgb[0], green: rgb[1], blue: rgb[2])
    }
    var hex: String {
        let c = NSColor(self).usingColorSpace(.sRGB) ?? .gray
        return "#" + [c.redComponent,c.greenComponent,c.blueComponent].map {
            String(format: "%02X", Int((max(0,min(1,$0))*255).rounded()))
        }.joined()
    }
}

func accent(_ theme: String, _ custom: String?, _ scheme: ColorScheme) -> Color {
    if theme == "custom", let custom { return Color(hex: custom, scheme: scheme) }
    let item = themes.first { $0.0 == theme } ?? themes[0]
    return Color(hex: scheme == .dark ? item.3 : item.2)
}

func subjectColor(_ name: String, _ preferences: Preferences, _ scheme: ColorScheme) -> Color {
    if let custom = preferences.subject_colors[name] { return Color(hex: custom, scheme: scheme) }
    switch name {
    case "行测": return .blue
    case "申论": return .orange
    case "其他": return .gray
    default:
        let palettes: [String:[Color]] = ["行测":[.blue,.indigo,.cyan,.purple,.mint],
                                          "申论":[.orange,.red,.yellow,.pink,.purple]]
        for (subject, palette) in palettes {
            if let i = Templates.categories[subject]?.firstIndex(of: name) { return palette[i] }
        }
        return .gray
    }
}

func duration(_ minutes: Int, compact: Bool = false) -> String {
    let h = minutes / 60, m = minutes % 60
    if compact {
        if h == 0 { return "\(m)m" }
        return "\(h)h" + (m == 0 ? "" : String(format:"%02dm",m))
    }
    if h == 0 { return "\(m) 分钟" }
    return "\(h) 小时" + (m == 0 ? "" : " \(m) 分钟")
}

func percent(_ part: Int, _ total: Int) -> String {
    total > 0 ? (Double(part)/Double(total)).formatted(.percent.precision(.fractionLength(0))) : "—"
}

struct Card<Content: View>: View {
    @Environment(\.colorSchemeContrast) var contrast
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 14, content: content)
            .padding(20).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.primary.opacity(contrast == .increased ? 0.4 : 0.04)))
    }
}

struct Stat: View {
    let title: String
    let value: String
    var note = ""
    var symbol = "clock"
    private var formattedValue: Text {
        let words = value.split(separator:" ")
        return words.enumerated().reduce(Text("")) { text, item in
            let value = Text((item.offset == 0 ? "" : " ") + String(item.element))
            return text + (Int(item.element) == nil ? value.font(.system(size:14,weight:.medium)) : value)
        }
    }
    @Environment(\.accessibilityReduceMotion) var reduce
    var body: some View {
        Card {
            Label(title, systemImage: symbol).foregroundStyle(.secondary).font(.headline)
            formattedValue.font(.system(size: 28,weight:.semibold)).monospacedDigit()
                .foregroundStyle(.tint).minimumScaleFactor(0.8).fixedSize(horizontal: false, vertical: true)
                .contentTransition(.numericText()).animation(reduce ? nil : .smooth(duration: 0.38), value: value)
            if !note.isEmpty { Text(note).font(.callout).foregroundStyle(.secondary) }
        }.accessibilityElement(children: .combine)
    }
}

struct Jump: View {
    let title: String
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack {
                Text(title).font(.title3.bold())
                Image(systemName: "chevron.right").foregroundStyle(hover ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hover = $0 }
    }
}

struct DateScope: View {
    @Binding var range: ClosedRange<Date>?
    let days: Days
    var future = false
    @State private var custom = false
    @State private var from = Date()
    @State private var to = Date()
    var body: some View {
        Menu {
            Button("今天") { range = days.recent(1) }
            Button("本周") { range = days.start(.weekOfYear, days.today)...days.today }
            Button("本月") { range = days.start(.month, days.today)...days.today }
            ForEach([7,30,90], id: \.self) { n in Button("最近 \(n) 天") { range = days.recent(n) } }
            Button("全部时间") { range = nil }
            Button("自定义范围…") {
                from = range?.lowerBound ?? days.today
                to = range?.upperBound ?? days.today
                custom = true
            }
        } label: {
            Label(range.map { days.key($0.lowerBound) + " – " + days.key($0.upperBound) } ?? "全部时间",
                  systemImage: "calendar")
        }.fixedSize().sheet(isPresented: $custom) {
            Form {
                DatePicker("开始", selection: $from, displayedComponents: .date)
                DatePicker("结束", selection: $to, displayedComponents: .date)
                HStack {
                    Button("取消") { custom = false }.keyboardShortcut(.cancelAction)
                    Button("应用") {
                        range = days.calendar.startOfDay(for: from)...days.calendar.startOfDay(for: to)
                        custom = false
                    }.disabled(from > to || (!future && days.calendar.startOfDay(for: to) > days.today))
                        .keyboardShortcut(.defaultAction)
                }
            }.padding(30)
        }
    }
}

struct Brand: View {
    let size: CGFloat
    static let logo = Bundle.main.url(forResource:"BrandLogo",withExtension:"png").flatMap { NSImage(contentsOf:$0) }
        ?? NSImage(named:"BrandLogo") ?? NSApp.applicationIconImage!
    var body: some View {
        Image(nsImage:Self.logo).resizable().scaledToFit().frame(width: size,height: size).accessibilityHidden(true)
    }
}

extension Analytics {
    var subjects: [String] {
        primarySubjects + Set(query().rows.map(\.subject)).subtracting(primarySubjects).sorted()
    }
    func categories(_ subject: String) -> [String] {
        let known = Templates.categories[subject] ?? []
        return known + Set(query(Query(subject: subject)).rows.map(\.category)).subtracting(known).sorted()
    }
}
