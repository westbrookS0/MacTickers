import AppKit
import WebKit
import UniformTypeIdentifiers

private let name = "系统行情"
private let bg = NSColor(srgbRed: 11/255, green: 16/255, blue: 25/255, alpha: 1)

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, WKScriptMessageHandler, WKNavigationDelegate {
    private var window: NSWindow!
    private var web: WKWebView!
    private var ready = false
    private var paused = false
    private var showing = true
    private var statusItem: NSStatusItem!
    private var pauseItems = [NSMenuItem]()
    private var detailItems = [NSMenuItem]()
    private var recent: Reading?
    private let names = ["CPU 占用", "RAM 内存", "Swap 交换", "风扇转速", "电池温度", "整机功耗", "GPU 占用", "CPU 温度"]
    // Stable identifiers keep users’ 1.1 menu selections associated with the same fields.
    private let metricOrder = [0, 6, 1, 2, 3, 7, 4, 5]
    private var launchMetric: Int? = {
        let opts = [("--show-temperature", 4), ("--show-power", 5),
                    ("--show-ram", 1), ("--show-cpu", 0), ("--show-gpu", 6)]
        return opts.first { CommandLine.arguments.contains($0.0) }?.1
    }()
    private var menuFields: [Int] { defaults.array(forKey: "menuFields") as? [Int] ?? [0,1] }
    private var activity: NSObjectProtocol?
    private let defaults = UserDefaults.standard
    private let monitor = Monitor(folder: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("MacTickers", isDirectory: true)
        .appendingPathComponent("SystemTicker", isDirectory: true))

    func applicationDidFinishLaunching(_ notification: Notification) {
        defaults.register(defaults: ["menuFields": [0, 1], "floating": false, "selectedMetricV2": 5, "saveGPURanks": false,
                                     "identifyPython": false, "saveSystemRanks": false])
        NSApp.appearance = NSAppearance(named: .darkAqua)
        setupMenus()
        let area = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let size = NSSize(width: min(1200, area.width - 44), height: min(824, area.height - 32))
        window = NSWindow(contentRect: .init(origin: .zero, size: size),
                          styleMask: [.titled, .resizable, .miniaturizable, .closable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        window.title = name
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.backgroundColor = bg
        window.isReleasedWhenClosed = false
        window.isMovableByWindowBackground = true
        window.minSize = NSSize(width: 898, height: 630)
        window.center()
        window.level = defaults.bool(forKey: "floating") ? .floating : .normal
        window.setFrameAutosaveName("SystemTickerWindow")
        window.delegate = self
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(self, name: "native")
        web = WKWebView(frame: window.contentLayoutRect, configuration: config)
        web.underPageBackgroundColor = bg
        web.navigationDelegate = self
        web.allowsMagnification = false
        window.contentView = web
        loadUI()
        monitor.send = { [weak self] data in
            DispatchQueue.main.async { self?.post(data) }
        }
        monitor.status = { [weak self] row, stopped in
            DispatchQueue.main.async { self?.updateStatus(row, paused: stopped) }
        }
        monitor.setIdentifyPython(defaults.bool(forKey:"identifyPython"))
        monitor.setSaveRanks(defaults.bool(forKey:"saveGPURanks"))
        monitor.setSaveSystemRanks(defaults.bool(forKey:"saveSystemRanks"))
        monitor.start()
        // Disable timer coalescing without preventing display or system sleep.
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep],
                                                         reason: "每秒采集系统指标，允许电脑自动睡眠")
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(wake),
            name: NSWorkspace.didWakeNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(sleeping),
            name: NSWorkspace.willSleepNotification, object: nil)
        showWindow()
    }

    private func loadUI() {
        let index = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "UI")!
        web.loadFileURL(index, allowingReadAccessTo: index.deletingLastPathComponent())
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        ready = false
        monitor.setVisible(false)
        loadUI()
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        // Only the bundled UI may navigate or send native commands.
        let index = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "UI")
        guard let url = navigationAction.request.url, let index, url.isFileURL,
              navigationAction.targetFrame?.isMainFrame == true, url.path == index.path else {
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func applicationWillTerminate(_ notification: Notification) {
        monitor.stop()
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }
    @objc private func sleeping() { monitor.prepareForSleep() }
    @objc private func wake() { monitor.resetAfterWake() }
    @objc func showWindow() {
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        if !showing { showing = true; if ready { monitor.setVisible(true) } }
    }
    func windowWillClose(_ notification: Notification) {
        showing = false
        monitor.setVisible(false)
    }
    func windowDidMiniaturize(_ notification: Notification) { showing = false; monitor.setVisible(false) }
    func windowDidDeminiaturize(_ notification: Notification) {
        showing = true
        if ready { monitor.setVisible(true) }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow()
        return true
    }

    @objc func pauseToggle() {
        paused.toggle()
        pauseItems.forEach { $0.title = paused ? "继续监控" : "暂停监控" }
        monitor.setPaused(paused)
    }
    @objc func goToday() { showWindow(); monitor.choose("today") }

    private func setupMenus() {
        let main = NSMenu()
        func menu(_ title: String) -> NSMenu {
            let holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let child = NSMenu(title: title)
            main.addItem(holder); holder.submenu = child
            return child
        }
        func addPause(_ menu: NSMenu, _ shortcut: String) {
            let item = menu.addItem(withTitle: "暂停监控", action: #selector(pauseToggle), keyEquivalent: shortcut)
            item.target = self
            pauseItems.append(item)
        }
        let app = menu(name)
        app.addItem(withTitle: "关于" + name, action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "隐藏" + name, action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "退出" + name, action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let view = menu("监控")
        view.addItem(withTitle: "显示系统行情", action: #selector(showWindow), keyEquivalent: "1").target = self
        view.addItem(withTitle: "回到今天", action: #selector(goToday), keyEquivalent: "t").target = self
        addPause(view, "p")
        let edit = menu("编辑")
        for (title, action, key) in [("撤销","undo:","z"),("剪切","cut:","x"),("复制","copy:","c"),("粘贴","paste:","v"),("全选","selectAll:","a")] {
            edit.addItem(withTitle: title, action: Selector(action), keyEquivalent: key)
        }
        let win = menu("窗口")
        win.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        win.addItem(withTitle: "缩放", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        win.addItem(withTitle: "关闭窗口并继续监控", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        NSApp.windowsMenu = win
        NSApp.mainMenu = main

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
        let pop = NSMenu()
        pop.addItem(withTitle: "打开系统行情", action: #selector(showWindow), keyEquivalent: "").target = self
        pop.addItem(.separator())
        for index in metricOrder {
            let title = names[index]
            let item = pop.addItem(withTitle: title, action: #selector(openMetric(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            item.image = NSImage(systemSymbolName: ["cpu","memorychip","arrow.left.arrow.right","fanblades","thermometer.medium","bolt.fill","rectangle.on.rectangle","thermometer.medium"][index],
                                 accessibilityDescription: title)
            detailItems.append(item)
        }
        pop.addItem(.separator())
        addPause(pop, "")
        pop.addItem(.separator())
        pop.addItem(withTitle: "退出" + name, action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = pop
        updateStatus(nil, paused: false)
    }
    @objc private func openMetric(_ sender: NSMenuItem) {
        let index = sender.tag
        defaults.set(index, forKey:"selectedMetricV2")
        showWindow()
        monitor.choose("today")
        post(["type":"select", "metric":index])
    }
    private func updateStatus(_ row: Reading?, paused: Bool) {
        guard let button = statusItem.button else { return }
        recent = row
        func value(_ i: Int, _ divisor: Double, _ pattern: String) -> String {
            guard let v = row?.values[i] else { return "—" }
            return String(format: pattern, v/divisor)
        }
        let gb = 1073741824.0
        var memory = "—"
        if let used = row?.values[1], let total = row?.values[8], total > 0 {
            memory = String(format:"%.0f%%", 100*used/total)
        }
        let values = [value(0,1,"%.1f%%"), value(1,gb,"%.2f GB") + "  ·  " + memory, value(2,gb,"%.2f GB"),
                      value(3,1,"%.0f RPM"), value(4,1,"%.1f °C"), value(19,1,"%.1f W"), value(22,1,"%.1f%%"), value(26,1,"%.1f °C")]
        let short = ["CPU " + value(0,1,"%.0f%%"), "RAM " + memory, "SW " + value(2,gb,"%.1fG"),
                     "风扇 " + value(3,1,"%.0f"), "电池 " + value(4,1,"%.1f°"), value(19,1,"%.1f W"), "GPU " + value(22,1,"%.0f%%"),
                     "CPU " + value(26,1,"%.1f°")]
        for item in detailItems {
            let index = item.tag
            item.title = names[index] + "     " + values[index]
        }
        let selectedFields = menuFields
        let fields = metricOrder.filter { selectedFields.contains($0) }
        if !fields.isEmpty && !paused {
            button.image = nil
            button.title = fields.map { short[$0] }.joined(separator: "  ")
        } else {
            button.title = ""
            button.image = NSImage(systemSymbolName: paused ? "pause.circle" : "cpu", accessibilityDescription: name)
        }
        button.toolTip = paused ? "已暂停，显示最近一次读数" : detailItems.map(\.title).joined(separator:"\n")
    }
    private func post(_ message: [String: Any]) {
        guard ready && showing else { return }
        web.callAsyncJavaScript("window.receive(payload)", arguments: ["payload": message],
                                in: nil, in: .page) { result in
            if case .failure(let error) = result { NSLog("UI delivery: %@", error.localizedDescription) }
        }
    }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.webView === web else { return }
        guard message.frameInfo.isMainFrame, let body = message.body as? [String: Any],
              let action = body["action"] as? String else { return }
        switch action {
        case "ready":
            ready = true
            post(["type":"settings", "menuFields":menuFields, "device":Monitor.device,
                  "identifyPython":defaults.bool(forKey:"identifyPython"),
                  "saveGPURanks":defaults.bool(forKey:"saveGPURanks"),
                  "saveSystemRanks":defaults.bool(forKey:"saveSystemRanks"),
                  "floating":defaults.bool(forKey:"floating"), "metric":launchMetric ?? defaults.integer(forKey:"selectedMetricV2")])
            launchMetric = nil
            monitor.setVisible(showing)
        case "day":
            if let key = body["key"] as? String { monitor.choose(key) }
        case "gpuRank":
            if let time = body["at"] as? Int64, time > 0 { monitor.requestRank(at:time) }
        case "systemRank":
            if let time=body["at"] as? Int64, let metric=body["metric"] as? Int {
                monitor.requestSystemRank(at:time,metric:metric)
            }
        case "pause": pauseToggle()
        case "setting":
            if let identify = body["identifyPython"] as? Bool {
                defaults.set(identify,forKey:"identifyPython")
                monitor.setIdentifyPython(identify)
            }
            if let save = body["saveSystemRanks"] as? Bool {
                defaults.set(save,forKey:"saveSystemRanks")
                monitor.setSaveSystemRanks(save)
            }
            if let save = body["saveGPURanks"] as? Bool {
                defaults.set(save,forKey:"saveGPURanks")
                monitor.setSaveRanks(save)
            }
            if let fields = body["menuFields"] as? [Int], fields.count <= 3,
               Set(fields).count == fields.count, fields.allSatisfy({ names.indices.contains($0) }) {
                defaults.set(fields.sorted(), forKey:"menuFields")
                updateStatus(recent, paused:paused)
            }
            if let floating = body["floating"] as? Bool {
                defaults.set(floating, forKey:"floating")
                window.level = floating ? .floating : .normal
            }
            if let metric = body["metric"] as? Int, names.indices.contains(metric) {
                defaults.set(metric, forKey:"selectedMetricV2")
            }
        case "export":
            if let key = body["key"] as? String, key.range(of: "^[0-9]{4}-[0-9]{2}-[0-9]{2}$", options: .regularExpression) != nil {
                export(key)
            }
        default: break
        }
    }
    private func export(_ key: String) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "系统行情-" + key + ".csv"
        panel.beginSheetModal(for: window) { [weak self] result in
            guard let self, result == .OK, let url = panel.url else { return }
            self.monitor.export(key, to: url) { [weak self] error in
                DispatchQueue.main.async {
                    self?.post(["type": "notice", "text": error ?? "CSV 已保存"])
                }
            }
        }
    }
}
let application = NSApplication.shared
let delegate = AppDelegate()
application.delegate = delegate
application.setActivationPolicy(.regular)
application.run()
