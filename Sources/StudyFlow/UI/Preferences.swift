import SwiftUI
import ServiceManagement
import UserNotifications

struct PreferencesWindow: View {
    @EnvironmentObject var s: Session
    let tabs = [("通用","gearshape"),("外观","paintpalette"),("考试","calendar"),
                ("工作目录","folder"),("备份与恢复","externaldrive"),("关于","info.circle")]
    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:10) {
                ForEach(tabs.indices,id:\.self) { i in
                    Button { s.tab = i } label: {
                        VStack(spacing:6) {
                            Image(systemName:tabs[i].1).font(.title2)
                            Text(tabs[i].0)
                        }.frame(width:90,height:58)
                            .foregroundStyle(i == s.tab ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                            .background(.tint.opacity(i == s.tab ? 0.12 : 0),in:RoundedRectangle(cornerRadius:10))
                    }.buttonStyle(.plain).accessibilityAddTraits(i == s.tab ? .isSelected : [])
                }
            }.padding(.vertical,10)
            Divider()
            if let error = s.error { Text(error).foregroundStyle(.red).textSelection(.enabled).padding(8) }
            if !s.working.isEmpty {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(s.working)
                    if let job = s.job { Button("取消导出") { job.cancel() } }
                }.padding(8)
            }
            Group {
                switch s.tab {
                case 0: GeneralSettings()
                case 1: AppearanceSettings()
                case 2:
                    if let settings = s.library?.settings { ExamSettings(settings:settings).id(s.root) }
                    else { Text("请先选择可信工作目录") }
                case 3: WorkspaceSettings()
                case 4: BackupsView()
                default:
                    ScrollView {
                        VStack(spacing:16) {
                            Brand(size:112)
                            Text("StudyFlow").font(.largeTitle.bold())
                            Text("版本 " + (Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "—"))
                            Text("时间有迹，成长可见。").font(.title3)
                            Text("数据保存在本机工作目录，无需账号。").foregroundStyle(.secondary)
                            Divider()
                            Text("使用指南").font(.headline)
                            Text("选择本机工作目录，在工作目录设置中复制配置指令。让外部 AI 按规则写入学习提案，收到 ACCEPTED 后即可查看统计。定期将完整数据包另存到独立存储。")
                            Button("重看引导") { desktop.defaults.set(0,forKey:"introStep"); desktop.intro() }
                        }.padding(32).frame(maxWidth:590)
                    }
                }
            }.formStyle(.grouped).frame(maxWidth:.infinity,maxHeight:.infinity)
        }
    }
}

struct GeneralSettings: View {
    @EnvironmentObject var s: Session
    @AppStorage("menuVisible") var visible = true
    @AppStorage("menuMode") var mode = "icon_duration"
    @AppStorage("background") var background = true
    @AppStorage("alwaysDock") var dock = false
    @AppStorage("loginWindow") var loginWindow = false
    @AppStorage("notifyOK") var success = false
    @AppStorage("notifyError") var failure = false
    @State var login = SMAppService.mainApp.status
    func permission(_ binding: Binding<Bool>) -> Binding<Bool> {
        Binding(get:{ binding.wrappedValue },set:{ enabled in
            if !enabled { binding.wrappedValue = false; return }
            UNUserNotificationCenter.current().requestAuthorization(options:[.alert]) { ok,_ in
                DispatchQueue.main.async {
                    binding.wrappedValue = ok
                    if !ok { s.show("通知未获授权，请检查系统设置") }
                }
            }
        })
    }
    var body: some View {
        Form {
            Section("学习数据") {
                LabeledContent(s.status,value:s.lastRead?.formatted() ?? "—")
                HStack {
                    Text(s.library.map { "v\($0.version.data_version) · \($0.version.record_count) 条记录" } ?? "—")
                    Spacer()
                    Button("立即刷新") { s.refresh() }
                    Button("检查完整性") { s.tab = 4 }
                }
                Picker("日均计算",selection:s.preference("average_mode",s.prefs.average_mode)) {
                    Text("实际学习日").tag("study_days")
                    Text("全部自然日").tag("calendar_days")
                }.disabled(s.library == nil)
                LabeledContent("每周开始于",value:"周一")
            }
            Section("菜单栏与后台运行") {
                Toggle("显示菜单栏入口",isOn:$visible)
                Picker("显示方式",selection:$mode) {
                    Text("仅图标").tag("icon")
                    Text("图标与今日时长").tag("icon_duration")
                    Text("仅今日时长").tag("duration")
                    Text("图标与倒计时").tag("icon_countdown")
                }.disabled(!visible)
                Toggle("关闭主窗口后继续在后台运行",isOn:$background)
                Toggle("始终显示 Dock 图标",isOn:$dock).disabled(!visible)
                LoginSwitch()
                Toggle("登录时打开主窗口",isOn:$loginWindow).disabled(login != .enabled || !background)
                if !background || !visible { Text("登录启动时会打开主窗口，确保仍可访问应用。").foregroundStyle(.secondary) }
            }
            Section("通知") {
                Toggle("更新成功",isOn:permission($success))
                Toggle("出现异常",isOn:permission($failure))
            }
            Section("导出") {
                HStack {
                    Button("导出全部记录 CSV…") { s.exportCSV(filtered:false) }.disabled((s.library?.version.record_count ?? 0) == 0)
                    Button("导出完整数据包…") { s.exportPackage() }.disabled(s.library == nil)
                    Button("导出诊断…") { s.exportDiagnostic() }
                }
            }
        }.onChange(of:visible) { _,_ in desktop.updateStatus() }
            .onChange(of:mode) { _,_ in desktop.updateStatus() }
            .onChange(of:background) { _, enabled in
                if !enabled && desktop.mainWindow?.isVisible != true && s.ready { desktop.open() }
            }
            .onChange(of:dock) { _,_ in desktop.dock() }
            .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in login = SMAppService.mainApp.status }
            .onReceive(NotificationCenter.default.publisher(for:Notification.Name("StudyFlow.login"))) { _ in login = SMAppService.mainApp.status }
    }
}

struct AppearanceSettings: View {
    @EnvironmentObject var s: Session
    @Environment(\.colorScheme) var scheme
    var body: some View {
        let p = s.prefs
        Form {
            Section("外观与主题") {
                LookPicker(appearance:s.preference("appearance",p.appearance),
                           theme:s.preference("theme",p.resolvedTheme),
                           custom:Binding(get:{p.custom_theme_hex ?? "#548A00"},set:{s.change(["theme":"custom","custom_theme_hex":$0])}))
                if p.theme != p.resolvedTheme { Text("主题值无效，正在使用默认主题").foregroundStyle(.orange) }
                HStack {
                    Text("效果预览").foregroundStyle(.secondary)
                    Spacer()
                    Text("2 小时 30 分钟").font(.title.bold()).foregroundStyle(.tint)
                }
            }
            Section("科目颜色") {
                ForEach(primarySubjects,id:\.self) { name in
                    ColorPicker(name,selection:Binding(get:{
                        if let hex = p.subject_colors[name] { return Color(hex:hex) }
                        return subjectColor(name,p,scheme)
                    },set:{ value in
                        var colors = p.subject_colors
                        colors[name] = value.hex
                        s.change(["subject_colors":colors])
                    }),supportsOpacity:false)
                }
                if Set(p.subject_colors.values).count < p.subject_colors.count {
                    Label("部分科目配色相同，请结合文字标签区分",systemImage:"exclamationmark.triangle")
                }
                Button("恢复默认配色") { s.change(["subject_colors":[String:String](),"theme":"vital_green","custom_theme_hex":NSNull()]) }
            }
        }.disabled(s.library == nil)
    }
}

struct ExamSettings: View {
    let settings: Settings
    @EnvironmentObject var s: Session
    @State private var value: Exam
    init(settings: Settings) {
        self.settings = settings
        _value = State(initialValue:settings.exam)
    }
    var body: some View {
        Form {
            Section("倒计时预览") {
                Text(value.countdown(Days()) ?? "倒计时已关闭").font(.largeTitle.bold()).foregroundStyle(.tint)
            }
            Section("考试目标") { ExamForm(exam:$value) }
        }.onChange(of:settings.exam) { _,new in value = new }
        .onChange(of:value) { _,new in
            guard new != settings.exam, let store = s.store else { return }
            do { try settings.save(new,in:store.workspace); s.reload() }
            catch { value = settings.exam; s.error = displayError(error) }
        }
    }
}

struct WorkspaceSettings: View {
    @EnvironmentObject var s: Session
    var body: some View {
        Form {
            Section("工作目录") {
                Text(s.root?.path ?? "尚未授权").textSelection(.enabled)
                HStack {
                    Button("重新选择…") { s.choose() }
                    Button("打开已有工作目录…") { s.choose(existing:true) }
                    Button("在访达中显示") { desktop.reveal() }.disabled(s.root == nil)
                    Button("复制路径") { if let path = s.root?.path { s.copy(path) } }.disabled(s.root == nil)
                }
                LabeledContent("目录访问",value:s.root.map { FileManager.default.isReadableFile(atPath:$0.path) ? "可读取" : "不可读取" } ?? "未授权")
                LabeledContent("文件监听",value:s.listening ? "已启动" : "待检查")
                LabeledContent("最近成功更新",value:s.library?.version.last_committed_at ?? "—")
                LabeledContent("最近成功读取",value:s.lastRead?.formatted() ?? "—")
            }
            Section("外部 AI · 提案协议 2") {
                Text("使用前请确认外部工具能双读版本、校验原始字节 SHA-256 并声明变更范围。复制指令不会授予权限。")
                HStack {
                    Button("复制 AI 配置指令") { desktop.copyPrompt() }
                    Button("查看规则") { desktop.reveal("rules/AI_EDITING_RULES.md") }
                    if s.library?.needsRulesReview == true { Button("备份并升级规则…") { s.upgrade() } }
                }.disabled(s.root == nil)
            }
            Section("处理结果") {
                ForEach(s.proposals.indices,id:\.self) { i in Text(s.proposals[i]).textSelection(.enabled) }
                if let latest = s.latestResult {
                    Text(latest.updated_at + " · " + latest.status + " · " + latest.message)
                    if let instruction = latest.action_required, s.library != nil {
                        Button("复制修复指令") { s.copy(instruction) }
                    }
                }
                Button("查看独立反馈文件") { desktop.reveal("feedback/results") }
            }
        }
    }
}
