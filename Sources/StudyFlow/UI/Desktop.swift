import SwiftUI
import ServiceManagement

struct WindowPolicy {
    let hasMenu: Bool
    let background: Bool
    let alwaysDock: Bool

    func openAtLaunch(login: Bool, loginWindow: Bool) -> Bool {
        !login || loginWindow || !background || !hasMenu
    }

    func hideDock(visibleWindow: Bool) -> Bool {
        !visibleWindow && hasMenu && background && !alwaysDock
    }
}

@MainActor let desktop = Desktop()

#if !INTERFACE_TESTS
@main
#endif
@MainActor
final class Desktop: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let session = Session()
    let defaults = UserDefaults.standard
    var mainWindow: NSWindow?
    var settingsWindow: NSWindow?
    var introWindow: NSWindow?
    var comparisonWindow: NSWindow?
    var logWindow: NSWindow?

    func closeWorkspaceDetails() {
        comparisonWindow?.close()
        logWindow?.close()
    }
    func compare(_ preview: Preview) {
        comparisonWindow?.close()
        let view = RestoreComparison(preview:preview) { [weak self] in self?.comparisonWindow?.close() }
        comparisonWindow = window(view,title:"版本比较",size:.init(width:820,height:620),min:.init(width:630,height:470))
        present(comparisonWindow)
    }
    func logs(_ source: Store) {
        logWindow?.close()
        logWindow = window(LogViewer(source:source),title:"操作与错误日志",size:.init(width:790,height:580),min:.init(width:550,height:410))
        present(logWindow)
    }
    var item: NSStatusItem?
    var policy: WindowPolicy {
        WindowPolicy(hasMenu:item != nil, background:defaults.bool(forKey:"background"),
                     alwaysDock:defaults.bool(forKey:"alwaysDock"))
    }
    let popup = NSPopover()
    var actions = [() -> Void]()
    var observers = [NSObjectProtocol]()

    static func main() {
        let app = NSApplication.shared
        app.delegate = desktop
        app.setActivationPolicy(.regular)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        defaults.register(defaults: ["menuVisible":true,"background":true,"menuMode":"icon_duration"])
        menus()
        session.restore()
        updateStatus()
        let event = NSAppleEventManager.shared().currentAppleEvent
        let login = event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        if !session.ready || session.root == nil {
            if session.root == nil && (session.ready || defaults.integer(forKey:"introStep") > 3) { defaults.set(3, forKey:"introStep") }
            intro()
        } else if policy.openAtLaunch(login:login, loginWindow:defaults.bool(forKey:"loginWindow")) {
            open()
        } else { dock() }
        for name in [Notification.Name.NSCalendarDayChanged, .NSSystemTimeZoneDidChange, NSApplication.didChangeScreenParametersNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.session.reload() }
            })
        }
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.didWakeNotification,object:nil,queue:.main) { [weak self] _ in
            Task { @MainActor in self?.session.refresh() }
        })
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        open()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) { session.stop() }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if window === comparisonWindow { comparisonWindow = nil }
        if window === logWindow { logWindow = nil }
        if window === mainWindow && !policy.background { NSApp.terminate(nil); return }
        if window === introWindow && !session.ready { NSApp.terminate(nil); return }
        DispatchQueue.main.async { self.dock() }
    }

    func dock() {
        let visible = NSApp.windows.contains { $0.isVisible && $0.canBecomeMain }
        let hide = policy.hideDock(visibleWindow:visible)
        NSApp.setActivationPolicy(hide ? .accessory : .regular)
    }

    func window<V: View>(_ view: V, title: String, size: NSSize, min: NSSize) -> NSWindow {
        let host = NSHostingController(rootView: Themed(content: view).environmentObject(session))
        host.sizingOptions = []
        let w = NSWindow(contentViewController: host)
        w.title = title
        w.styleMask = [.titled,.closable,.miniaturizable,.resizable,.fullSizeContentView]
        w.isReleasedWhenClosed = false
        w.setContentSize(size)
        w.contentMinSize = min
        w.center()
        w.delegate = self
        return w
    }

    func present(_ w: NSWindow?) {
        popup.performClose(nil)
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps:true)
        w?.makeKeyAndOrderFront(nil)
    }

    func open() {
        guard session.ready, session.root != nil else { intro(); return }
        if mainWindow == nil {
            mainWindow = window(Dashboard(),title:"StudyFlow",size:.init(width:1180,height:780),min:.init(width:900,height:620))
            mainWindow?.titleVisibility = .hidden
            mainWindow?.setFrameAutosaveName("StudyFlow.Main")
        }
        present(mainWindow)
    }

    func intro() {
        if introWindow == nil {
            introWindow = window(Introduction(), title:"StudyFlow",size:.init(width:680,height:570),min:.init(width:640,height:540))
        }
        present(introWindow)
    }

    func settings(_ tab: Int = 0) {
        session.tab = tab
        if settingsWindow == nil {
            settingsWindow = window(PreferencesWindow(),title:"设置",size:.init(width:740,height:630),min:.init(width:680,height:520))
        }
        present(settingsWindow)
    }

    func updateStatus() {
        if !defaults.bool(forKey:"menuVisible") {
            if let item { NSStatusBar.system.removeStatusItem(item); self.item = nil }
            NSApp.setActivationPolicy(.regular)
            return
        }
        if item == nil {
            item = NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
            item?.button?.target = self
            item?.button?.action = #selector(statusClick)
            item?.button?.sendAction(on:[.leftMouseUp,.rightMouseUp])
            popup.behavior = .transient
            popup.contentViewController = NSHostingController(rootView: Themed(content: TodayPanel()).environmentObject(session))
        }
        guard let button = item?.button else { return }
        let image = NSImage(named:"MenuBarIcon") ?? Bundle.main.url(forResource:"MenuBarIcon",withExtension:"png").flatMap { NSImage(contentsOf:$0) }
        image?.isTemplate = true
        image?.size = NSSize(width:18,height:18)
        let mode = defaults.string(forKey:"menuMode")
        button.image = mode == "duration" ? nil : image
        button.imagePosition = mode == "duration" ? .noImage : .imageLeading
        var label = "—"
        if let a = session.library?.analytics {
            label = duration(a.metrics(Query(range:a.days.recent(1))).total, compact:true)
            if mode == "icon_countdown" { label = session.library?.settings.exam.countdown(a.days)?.replacingOccurrences(of:"预计 · ",with:"") ?? "" }
            if mode == "icon" { label = "" }
        }
        let warning = session.error != nil || session.library?.needsRulesReview == true || session.status == "提案未通过"
        button.title = (warning ? " ⚠︎" : "") + (label.isEmpty ? "" : " " + label)
        button.toolTip = "StudyFlow · " + session.status
    }

    @objc func statusClick() {
        guard let button = item?.button else { return }
        if NSApp.currentEvent?.type == .rightMouseUp {
            popup.performClose(nil)
            item?.menu = quick
            button.performClick(nil)
            item?.menu = nil
        } else if popup.isShown { popup.performClose(nil) }
        else { popup.show(relativeTo:button.bounds,of:button,preferredEdge:.minY) }
    }

    let quick = NSMenu()
    @objc func runAction(_ sender: NSMenuItem) { actions[sender.tag]() }
    func add(_ menu: NSMenu, _ title: String, _ key: String = "", _ mods: NSEvent.ModifierFlags = [.command],
             _ action: @escaping () -> Void) {
        let entry = menu.addItem(withTitle:title,action:#selector(runAction(_:)),keyEquivalent:key)
        entry.target = self
        entry.keyEquivalentModifierMask = mods
        entry.tag = actions.count
        actions.append(action)
    }

    func menus() {
        let bar = NSMenu()
        func section(_ title: String) -> NSMenu {
            let menu = NSMenu(title:title)
            bar.addItem(withTitle:title,action:nil,keyEquivalent:"").submenu = menu
            return menu
        }
        let app = section("StudyFlow")
        add(app,"关于 StudyFlow") { self.settings(5) }
        add(app,"设置…",",") { self.settings() }
        app.addItem(.separator())
        app.addItem(withTitle:"隐藏 StudyFlow",action:#selector(NSApplication.hide(_:)),keyEquivalent:"h")
        app.addItem(withTitle:"隐藏其他",action:#selector(NSApplication.hideOtherApplications(_:)),keyEquivalent:"h").keyEquivalentModifierMask = [.command,.option]
        app.addItem(withTitle:"全部显示",action:#selector(NSApplication.unhideAllApplications(_:)),keyEquivalent:"")
        add(app,"退出 StudyFlow","q") { NSApp.terminate(nil) }
        let file = section("文件")
        add(file,"打开主窗口") { self.open() }
        add(file,"打开工作目录") { self.reveal() }
        add(file,"立即刷新","r") { self.session.refresh() }
        add(file,"导出学习记录…","e") { self.session.exportCSV(filtered:self.session.nav.page == .records) }
        add(file,"导出完整数据包…") { self.session.exportPackage() }
        file.addItem(withTitle:"关闭",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        let edit = section("编辑")
        for (name,command,key) in [("撤销","undo:","z"),("重做","redo:","Z"),("剪切","cut:","x"),("复制","copy:","c"),("粘贴","paste:","v"),("全选","selectAll:","a")] {
            edit.addItem(withTitle:name,action:Selector(command),keyEquivalent:key)
        }
        add(edit,"查找","f") {
            self.open()
            if self.session.nav.page != .records { self.session.go(.records) }
            self.session.findToken += 1
        }
        add(edit,"复制记录 ID","c",[.command,.shift]) {
            if self.session.nav.page == .records, let id = self.session.nav.selected { self.session.copy(id) }
        }
        let view = section("显示")
        add(view,"切换侧边栏","s",[.command,.control]) {
            self.session.sidebars = self.session.sidebars == .detailOnly ? .all : .detailOnly
        }
        add(view,"切换检查器","i") {
            if self.session.nav.page == .records { self.session.nav.inspect.toggle() }
            if self.session.nav.page == .subjects {
                self.session.nav.focus = self.session.nav.focus == nil ? self.session.nav.module : nil
            }
        }
        add(view,"按日期分组") { self.session.change(["records_view":"grouped"]) }
        add(view,"表格") { self.session.change(["records_view":"table"]) }
        add(view,"切换全屏","f",[.command,.control]) { NSApp.keyWindow?.toggleFullScreen(nil) }
        let go = section("前往")
        add(go,"返回","[") { self.session.travel(false) }
        add(go,"前进","]") { self.session.travel(true) }
        for (index,page) in Page.allCases.enumerated() {
            add(go,page.rawValue,String(index+1)) { self.open(); self.session.go(page) }
        }
        let windows = section("窗口")
        windows.addItem(withTitle:"最小化",action:#selector(NSWindow.performMiniaturize(_:)),keyEquivalent:"m")
        NSApp.windowsMenu = windows
        let help = section("帮助")
        add(help,"使用指南") { self.settings(5) }
        add(help,"重看引导") { self.defaults.set(0,forKey:"introStep"); self.intro() }
        add(help,"复制 AI 配置指令") { self.copyPrompt() }
        add(help,"查看编辑规则") { self.reveal("rules/AI_EDITING_RULES.md") }
        add(help,"检查数据完整性") { self.settings(4) }
        NSApp.mainMenu = bar
        add(quick,"打开 StudyFlow") { self.open() }
        add(quick,"今日学习记录") { self.session.records(Query(range:Days().recent(1))); self.open() }
        add(quick,"查看学习趋势") { self.session.trends(); self.open() }
        add(quick,"立即刷新数据") { self.session.refresh() }
        add(quick,"打开工作目录") { self.reveal() }
        add(quick,"复制 AI 初始化指令") { self.copyPrompt() }
        add(quick,"设置…") { self.settings() }
        add(quick,"关于") { self.settings(5) }
        add(quick,"退出") { NSApp.terminate(nil) }
    }
    func reveal(_ path: String = "") {
        if let target = try? session.store?.workspace.file(path) { NSWorkspace.shared.open(target) }
    }
    func copyPrompt() { if session.root != nil { session.copy(session.prompt) } }
}

struct Themed<Content: View>: View {
    @EnvironmentObject var session: Session
    @Environment(\.colorScheme) var scheme
    @Environment(\.accessibilityReduceMotion) var reduce
    let content: Content
    var body: some View {
        let p = session.prefs
        let appearance: ColorScheme? = p.appearance == "light" ? .light : p.appearance == "dark" ? .dark : nil
        content.background(Color(nsColor:.windowBackgroundColor)).environment(\.locale,Locale(identifier:"zh_CN"))
            .preferredColorScheme(appearance)
            .tint(accent(p.resolvedTheme,p.custom_theme_hex,appearance ?? scheme))
            .overlay(alignment:.bottom) {
                if let toast = session.toast {
                    Text(toast).padding(.horizontal,16).padding(.vertical,10).background(.regularMaterial,in:Capsule())
                        .padding().allowsHitTesting(false)
                }
            }.transaction { if reduce { $0.disablesAnimations = true } }
    }
}
