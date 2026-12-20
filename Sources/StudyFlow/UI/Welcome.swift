import SwiftUI
import ServiceManagement

struct LookPicker: View {
    @Binding var appearance: String
    @Binding var theme: String
    @Binding var custom: String
    @Environment(\.colorScheme) var scheme
    var body: some View {
        VStack(spacing:16) {
            HStack(spacing:20) {
                ForEach(["light","dark","system"],id:\.self) { mode in
                    Button { appearance = mode } label: {
                        VStack {
                            HStack(spacing:6) {
                                RoundedRectangle(cornerRadius:4).fill(.tint).frame(width:18,height:26)
                                VStack {
                                    ForEach(0..<3,id:\.self) { _ in Capsule().fill(.gray.opacity(0.6)).frame(height:4) }
                                }
                            }.padding(10).frame(width:108,height:62)
                                .background(mode == "light" ? Color.white : mode == "dark" ? Color.black : Color(nsColor:.windowBackgroundColor),in:RoundedRectangle(cornerRadius:9))
                                .overlay(RoundedRectangle(cornerRadius:9).stroke(.tint,lineWidth:appearance == mode ? 3 : 0))
                            Text(mode == "light" ? "浅色" : mode == "dark" ? "深色" : "跟随系统")
                        }
                    }.buttonStyle(.plain).accessibilityAddTraits(appearance == mode ? .isSelected : [])
                }
            }
            HStack(spacing:14) {
                ForEach(themes.indices,id:\.self) { i in
                    let item = themes[i]
                    Button { theme = item.0 } label: {
                        Circle().fill(accent(item.0,nil,scheme)).frame(width:26,height:26)
                            .overlay { if theme == item.0 { Image(systemName:"checkmark").bold().foregroundStyle(scheme == .dark ? .black : .white) } }
                    }.buttonStyle(.plain).help(item.1).accessibilityLabel(item.1)
                        .accessibilityAddTraits(theme == item.0 ? .isSelected : [])
                }
                ColorPicker("自定义",selection:Binding(get:{Color(hex:custom)},set:{custom = $0.hex; theme = "custom"}),supportsOpacity:false)
            }
        }.frame(maxWidth:.infinity).padding(.vertical,8)
    }
}

struct ExamForm: View {
    @Binding var exam: Exam
    var body: some View {
        Toggle("启用考试倒计时",isOn:$exam.countdown_enabled)
        TextField("考试名称",text:$exam.name)
        DatePicker("考试日期",selection:Binding(get:{Days().date(exam.date) ?? Date()},set:{
            exam.date = Days().key($0)
            exam.date_status = "estimated"
            exam.date_source = "user_input"
        }),displayedComponents:.date)
        Picker("日期状态",selection:$exam.date_status) {
            Text("预计").tag("estimated")
            Text("官方确认").tag("official")
        }.pickerStyle(.segmented)
        if exam.date_status == "estimated" {
            Text("此日期为估算，尚未标记为官方确认。").font(.callout).foregroundStyle(.secondary)
        }
    }
}

struct Introduction: View {
    @EnvironmentObject var s: Session
    @AppStorage("introStep") var step = 0
    @AppStorage("draftAppearance") var appearance = "system"
    @AppStorage("draftTheme") var theme = "vital_green"
    @AppStorage("draftHex") var hex = "#548A00"
    @AppStorage("draftExam") var draft = Data()
    @AppStorage("menuVisible") var menu = true
    @State private var exam = Session.defaults.exam
    @Environment(\.colorScheme) var scheme
    @Environment(\.accessibilityReduceMotion) var reduce
    let titles = ["欢迎使用 StudyFlow","选择你的外观","设置考试目标","选择学习数据存储位置","使用 AI 记录学习","一切准备就绪"]
    var body: some View {
        let mode: ColorScheme? = appearance == "system" ? nil : appearance == "dark" ? .dark : .light
        VStack(spacing:18) {
            Spacer()
            if step == 0 { Brand(size:108) }
            if step == 5 { Image(systemName:"checkmark.circle.fill").font(.system(size:58)).foregroundStyle(.tint) }
            Text(titles[step]).font(.system(size:29,weight:.bold))
            Group {
                switch step {
                case 0:
                    Text("时间有迹，成长可见。").font(.title3).foregroundStyle(.secondary)
                    VStack(alignment:.leading,spacing:14) {
                        Label("回顾每天的学习投入",systemImage:"calendar")
                        Label("看见时间的分配",systemImage:"chart.pie")
                        Label("数据由你掌握",systemImage:"lock.shield")
                    }.font(.body).padding()
                case 1:
                    LookPicker(appearance:$appearance,theme:$theme,custom:$hex)
                    Card {
                        HStack {
                            Text("效果预览").foregroundStyle(.secondary)
                            Spacer()
                            Text("2 小时 30 分钟").font(.title.bold()).foregroundStyle(.tint)
                        }
                    }.frame(width:410)
                case 2:
                    Text(exam.countdown(Days()) ?? "倒计时已关闭").font(.system(size:46,weight:.bold)).foregroundStyle(.tint)
                    Form { ExamForm(exam:$exam) }.frame(width:420)
                    Button("暂不设置考试目标") { exam.countdown_enabled = false; step = 3 }.buttonStyle(.link)
                case 3:
                    Text("推荐使用本机非同步目录，例如 ~/Documents/StudyFlow/").foregroundStyle(.secondary)
                    HStack {
                        Button("选择或新建空目录…") {
                            s.choose(draft:["theme":theme,"appearance":appearance,"custom_theme_hex":hex],exam:exam)
                        }
                        Button("打开已有目录…") { s.choose(existing:true) }
                    }.controlSize(.large)
                    if let root = s.root, let library = s.library {
                        Text(root.path).textSelection(.enabled)
                        Text("v\(library.version.data_version) · \(library.version.record_count) 条 · " + duration(library.analytics.metrics().total) + " · \((try? s.store?.backups().count) ?? 0) 份备份")
                        Button("在访达中显示") { desktop.reveal() }
                    }
                case 4:
                    Text("外部 AI    ⇄    工作目录    ⇄    StudyFlow").font(.title3.bold()).foregroundStyle(.tint)
                    Text("打开豆包等工具并授予必要的文件访问权限。协议 2 要求双读版本、核验原始 SHA-256 并声明三组变更 ID，无法验证时停止写入。")
                    ScrollView { Text(s.prompt).textSelection(.enabled).font(.callout) }.padding(12).frame(height:112).background(.quaternary,in:RoundedRectangle(cornerRadius:10))
                    Button("复制 AI 配置指令") { desktop.copyPrompt() }
                    Text("StudyFlow 不会主动上传学习数据。使用外部 AI 时，请留意其文件访问权限和隐私设置。").foregroundStyle(.secondary)
                default:
                    Text("时间有迹，成长可见。").font(.title3)
                    Text(s.root?.path ?? "请选择工作目录").textSelection(.enabled)
                    Text(s.listening ? "文件监听已启动 · 正式更新前自动完整备份" : "等待监听启动")
                    Toggle("在菜单栏显示 StudyFlow",isOn:$menu).onChange(of:menu) { _,_ in desktop.updateStatus() }
                    LoginSwitch()
                }
            }.id(step).transition(.opacity)
            if let error = s.error {
                HStack { Text(error).foregroundStyle(.red).lineLimit(3); Button("检查与恢复") { desktop.settings(4) } }
            }
            Spacer()
            Button {
                if step == 5 {
                    s.ready = true
                    UserDefaults.standard.set(true,forKey:"introCompleted")
                    desktop.open()
                    desktop.introWindow?.close()
                    step = 0
                } else { step += 1 }
            } label: {
                Text(step == 5 ? "进入 StudyFlow" : step == 0 ? "开始使用" : step == 3 ? "使用此目录并继续" : "继续").frame(width:200,height:27)
            }.controlSize(.large).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                .disabled((step >= 3 && s.library == nil) || (step == 2 && exam.name.trimmingCharacters(in:.whitespaces).isEmpty))
            HStack {
                Button("返回") { step = max(0,step-1) }.disabled(step == 0)
                Spacer()
                ForEach(0..<6,id:\.self) { i in
                    Circle().fill(i == step ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary)).frame(width:8,height:8)
                }
                Spacer()
                Button("稍后配置") { step = 5 }.opacity(step == 4 ? 1 : 0).disabled(step != 4)
            }.buttonStyle(.plain)
        }.padding(32).frame(maxWidth:.infinity,maxHeight:.infinity)
            .tint(accent(theme,hex,mode ?? scheme)).preferredColorScheme(mode)
            .animation(reduce ? nil : .smooth(duration:0.25),value:step)
            .onAppear { exam = s.library?.settings.exam ?? (try? JSONDecoder().decode(Exam.self,from:draft)) ?? Session.defaults.exam }
            .onChange(of:exam) { _,value in draft = (try? encoded(value)) ?? Data() }
    }
}

struct LoginSwitch: View {
    @State private var status = SMAppService.mainApp.status
    @EnvironmentObject var s: Session
    var body: some View {
        Toggle("登录时启动",isOn:Binding(get:{status == .enabled},set:{ enabled in
            do {
                if enabled { try SMAppService.mainApp.register() }
                else { try SMAppService.mainApp.unregister() }
            } catch { s.show(error.localizedDescription) }
            status = SMAppService.mainApp.status
            NotificationCenter.default.post(name:Notification.Name("StudyFlow.login"),object:nil)
        })).onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in status = SMAppService.mainApp.status }
        if status == .requiresApproval {
            Button("在系统设置中允许登录启动") { SMAppService.openSystemSettingsLoginItems() }
        }
    }
}

struct TodayPanel: View {
    @EnvironmentObject var s: Session
    @Environment(\.colorScheme) var scheme
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:16) {
                HStack {
                    Text("StudyFlow").font(.headline)
                    Spacer()
                    Button { s.refresh() } label: { Image(systemName:"arrow.clockwise") }.accessibilityLabel("刷新").help("刷新")
                    Button { desktop.settings() } label: { Image(systemName:"gearshape") }.accessibilityLabel("设置").help("设置")
                }.buttonStyle(.plain)
                if let library = s.library {
                    let a = library.analytics
                    let q = Query(range:a.days.recent(1))
                    let m = a.metrics(q)
                    let week = a.buckets(Query(range:a.days.recent(7)))
                    VStack(alignment:.leading,spacing:8) {
                        HStack {
                            Text("今日学习").bold()
                            Spacer()
                            Text(a.days.today,format:.dateTime.month().day())
                        }
                        Text(duration(m.total)).font(.system(size:35,weight:.bold)).foregroundStyle(.tint)
                        if m.total == 0 { Text("今天暂无学习记录").foregroundStyle(.secondary) }
                        else {
                            if let c = a.compare(q) { Text("昨日全天 " + duration(c.previous.total)).foregroundStyle(.secondary) }
                            GeometryReader { geo in
                                HStack(spacing:0) {
                                    ForEach(m.subjects.keys.sorted(),id:\.self) { key in
                                        subjectColor(key,s.prefs,scheme).frame(width:geo.size.width * CGFloat(m.subjects[key,default:0])/CGFloat(m.total))
                                    }
                                }
                            }.frame(height:8).clipShape(Capsule())
                            Text(m.subjects.keys.sorted().map { $0 + " " + duration(m.subjects[$0,default:0]) }.joined(separator:" · ")).font(.caption)
                        }
                    }
                    Divider()
                    HStack {
                        Jump(title:"最近 7 天") { s.trends(); desktop.open() }
                        Spacer()
                        Text(duration(week.reduce(0) { $0+$1.minutes }))
                    }
                    Timeline(buckets:week,style:.mini) { range in s.records(Query(range:range)); desktop.open() }
                    if let count = library.settings.exam.countdown(a.days) {
                        Button { desktop.settings(2) } label: {
                            VStack(alignment:.leading,spacing:5) {
                                Text(library.settings.exam.name).lineLimit(2)
                                HStack {
                                    Text(library.settings.exam.date).foregroundStyle(.secondary)
                                    Spacer()
                                    Text(count).font(.title3.bold()).foregroundStyle(.tint)
                                }
                            }.padding(12).background(.tint.opacity(0.09),in:RoundedRectangle(cornerRadius:12))
                        }.buttonStyle(.plain)
                    }
                } else { Text("—  当前没有可信数据") }
                HStack {
                    Button(s.status) { desktop.settings(s.error == nil ? 3 : 4) }.buttonStyle(.link)
                    Spacer()
                    Button("打开主窗口 ›") { desktop.open() }
                }
            }.padding(18)
        }.frame(width:352,height:s.library?.settings.exam.countdown_enabled == true ? 485 : 406)
    }
}
