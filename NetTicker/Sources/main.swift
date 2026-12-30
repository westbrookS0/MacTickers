import AppKit
import WebKit
import UniformTypeIdentifiers

private let name = "网速行情"
private let bg = NSColor(srgbRed: 11/255, green: 16/255, blue: 25/255, alpha: 1)

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, WKScriptMessageHandler, WKNavigationDelegate {
    private var window: NSWindow!
    private var web: WKWebView!
    private var ready = false
    private var paused = false
    private var showing = true
    private var statusItem: NSStatusItem!
    private var pauseItems = [NSMenuItem]()
    private var activity: NSObjectProtocol?
    private let traffic = TrafficReader()
    private let inspector = DownloadInspector()
    private var openToken: Int?
    private var appsVisible = CommandLine.arguments.contains("--apps")
    private var requestedSort = "down"
    private var trafficMenu = [[NSMenuItem]]()
    private var iconIDs = Set<String>()
    private var latest = TrafficResult(state: "starting")
    private var period = 1
    private let defaults = UserDefaults.standard
    private let monitor = Monitor(folder: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("MacTickers", isDirectory: true)
        .appendingPathComponent("NetTicker", isDirectory: true))

    func applicationDidFinishLaunching(_ notification: Notification) {
        defaults.register(defaults: ["menuSpeeds": true, "unit": "auto"])
        NSApp.appearance = NSAppearance(named: .darkAqua)
        setupMenus()
        let area = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let size = NSSize(width: min(1160, area.width - 44), height: min(816, area.height - 32))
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
        window.minSize = NSSize(width: 844, height: 606)
        window.center()
        window.setFrameAutosaveName("NetTickerWindow")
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
        monitor.status = { [weak self] down, up, stopped in
            DispatchQueue.main.async { self?.updateStatus(down, up, paused: stopped) }
        }
        inspector.deliver = { [weak self] packet in
            DispatchQueue.main.async {
                guard let self, let token = packet["token"] as? Int, token == self.openToken else { return }
                self.post(packet)
            }
        }
        traffic.deliver = { [weak self] live, detail, seconds in
            DispatchQueue.main.async {
                guard let self, self.paused == (live.state == "paused") else { return }
                self.updateMenu(live)
                if self.period == seconds {
                    self.latest = detail
                    self.sendTraffic()
                }
            }
        }
        traffic.setActive(true)
        monitor.start()
        // Disable timer coalescing without preventing display or system sleep.
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep],
                                                         reason: "每秒记录网卡流量")
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(wake),
            name: NSWorkspace.didWakeNotification, object: nil)
        showWindow()
    }

    private func loadUI() {
        let index = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "UI")!
        web.loadFileURL(index, allowingReadAccessTo: index.deletingLastPathComponent())
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        dismissDownload()
        ready = false
        monitor.setVisible(false)
        loadUI()
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        // The native bridge belongs exclusively to the bundled document.
        guard let page = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "UI"),
              navigationAction.targetFrame?.isMainFrame == true,
              navigationAction.request.url?.absoluteString == page.absoluteString else {
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func applicationWillTerminate(_ notification: Notification) {
        inspector.close()
        traffic.stop()
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
    }
    @objc private func wake() {
        monitor.resetAfterWake()
        traffic.setActive(!paused, restart: true)
    }
    @objc func showWindow() {
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        if !showing { showing = true; if ready { monitor.setVisible(true); sendTraffic() } }
    }
    func windowWillClose(_ notification: Notification) {
        dismissDownload()
        showing = false
        monitor.setVisible(false)
    }
    func windowDidMiniaturize(_ notification: Notification) { dismissDownload(); showing = false; monitor.setVisible(false) }
    func windowDidDeminiaturize(_ notification: Notification) {
        showing = true
        if ready { monitor.setVisible(true); sendTraffic() }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow()
        return true
    }

    @objc func pauseToggle() {
        dismissDownload()
        paused.toggle()
        pauseItems.forEach { $0.title = paused ? "继续监控" : "暂停监控" }
        monitor.setPaused(paused)
        traffic.setActive(!paused)
    }
    @objc func showApps(_ sender: NSMenuItem) {
        dismissDownload()
        appsVisible = true
        requestedSort = sender.tag == 1 ? "up" : "down"
        showWindow()
        post(["type": "view", "apps": true, "sort": requestedSort])
        sendTraffic()
    }
    @objc func showChart() {
        dismissDownload()
        appsVisible = false
        showWindow()
        post(["type": "view", "apps": false])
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
        view.addItem(withTitle: "网速走势", action: #selector(showChart), keyEquivalent: "1").target = self
        view.addItem(withTitle: "应用排行", action: #selector(showApps(_:)), keyEquivalent: "2").target = self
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
        pop.addItem(withTitle: "打开网速行情", action: #selector(showWindow), keyEquivalent: "").target = self
        pop.addItem(withTitle: "查看应用排行…", action: #selector(showApps(_:)), keyEquivalent: "").target = self
        for (index, title) in ["↓  下载最多", "↑  上传最多"].enumerated() {
            pop.addItem(.separator())
            pop.addItem(withTitle: title, action: nil, keyEquivalent: "")
            var entries = [NSMenuItem]()
            for _ in 0..<3 {
                let item = pop.addItem(withTitle: "", action: #selector(showApps(_:)), keyEquivalent: "")
                item.target = self
                item.tag = index
                entries.append(item)
            }
            trafficMenu.append(entries)
        }
        updateMenu(latest)
        pop.addItem(.separator())
        addPause(pop, "")
        pop.addItem(.separator())
        pop.addItem(withTitle: "退出" + name, action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = pop
        updateStatus(nil, nil, paused: false)
    }
    private func updateStatus(_ down: Double?, _ up: Double?, paused: Bool) {
        guard let button = statusItem.button else { return }
        if defaults.bool(forKey: "menuSpeeds") && !paused {
            button.image = nil
            button.title = "↓ " + rate(down) + "  ↑ " + rate(up)
        } else {
            button.title = ""
            button.image = NSImage(systemSymbolName: paused ? "pause.circle" : "waveform.path.ecg", accessibilityDescription: name)
        }
        button.toolTip = paused ? "监控已暂停" : "下载 " + rate(down) + "   上传 " + rate(up)
    }
    private func rate(_ v: Double?) -> String {
        guard let v else { return "—" }
        let bits = defaults.string(forKey: "unit") == "bits"
        var value = v * (bits ? 8 : 1), index = 0
        while value >= 1000 && index < 3 { index += 1; value /= 1000 }
        let symbol = (bits ? ["b/s","Kb/s","Mb/s","Gb/s"] : ["B/s","KB/s","MB/s","GB/s"])[index]
        return String(format: value < 10 && index > 0 ? "%.1f%@" : "%.0f%@", value, symbol)
    }

    private func updateMenu(_ live: TrafficResult) {
        for (direction, items) in trafficMenu.enumerated() {
            let up = direction == 1, top = live.top(up)
            for (index, item) in items.enumerated() {
                item.isHidden = index >= top.count && index > 0
                if index < top.count {
                    let row = top[index]
                    let tool = row.leading(up)?.tool ?? ""
                    let extra = ["curl","wget","aria2c","rsync","scp","yt-dlp"].contains(tool) ? " · " + tool : ""
                    let label = String(row.name.prefix(28)) + extra
                    item.title = label + "    " + rate(up ? row.speed.up : row.speed.down)
                } else if index == 0 {
                    switch live.state {
                    case "starting": item.title = "正在采样…"
                    case "unavailable": item.title = "应用统计暂不可用，正在重试"
                    case "paused": item.title = "监控已暂停"
                    default: item.title = up ? "暂无应用上传" : "暂无应用下载"
                    }
                }
            }
        }
    }

    private func icon(_ app: NSRunningApplication) -> String? {
        guard let image = app.icon?.copy() as? NSImage,
              let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 64,
                  bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                  colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        image.draw(in: NSRect(x: 0, y: 0, width: 64, height: 64), from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        return bitmap.representation(using: .png, properties: [:])?.base64EncodedString()
    }

    private func dismissDownload() {
        guard let token = openToken else { return }
        inspector.close(token: token)
        openToken = nil
        post(["type": "dismissDownload", "token": token])
    }

    private func inspectDownload(_ body: [String: Any]) {
        guard ready, showing, appsVisible, !paused,
              let token = body["token"] as? Int, token > 0,
              let raw = body["pid"] as? Int, let pid = Int32(exactly: raw), pid > 0,
              let stamp = body["born"] as? String, let born = UInt64(stamp), born > 0 else { return }
        dismissDownload()
        // A web message is not an authority to inspect an arbitrary process.
        // Require the exact curl instance in a recent, displayed ranking.
        for row in latest.rows where !row.relay {
            if let entry = row.processes.first(where: {
                $0.key.pid == pid && $0.key.tool == "curl" && $0.key.born == born
            }) {
                openToken = token
                inspector.open(pid: pid, born: born, token: token,
                               codex: row.name == "ChatGPT / Codex", rate: entry.value.down)
                return
            }
        }
        post(["type":"download", "token":token, "pid":Int(pid), "state":"unavailable"])
    }

    private func sendTraffic() {
        guard ready, showing, appsVisible else { return }
        var icons = [String: String]()
        if iconIDs.count > 384 { iconIDs.removeAll() }
        // Ask Launch Services for registered icons only. No file reads via
        // process-provided paths. Unknown apps keep the built-in letter badge.
        let pending = latest.rows.filter { $0.path != nil && !iconIDs.contains($0.id) }
        if !pending.isEmpty {
            let running = NSWorkspace.shared.runningApplications
            for app in pending {
                if let match = running.first(where: { $0.bundleURL?.path == app.path }),
                   let png = icon(match) {
                    icons[app.id] = png
                    iconIDs.insert(app.id)
                }
            }
        }
        post(["type": "traffic", "window": period, "span": latest.span, "state": latest.state,
              "rows": latest.rows.map(\.packet), "icons": icons])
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
            iconIDs.removeAll()
            post(["type": "settings", "menuSpeeds": defaults.bool(forKey: "menuSpeeds"),
                  "unit": defaults.string(forKey: "unit") ?? "auto"])
            monitor.setVisible(showing)
            if appsVisible {
                post(["type": "view", "apps": true, "sort": requestedSort, "window": period])
                sendTraffic()
            }
        case "download": inspectDownload(body)
        case "closeDownload":
            if let token = body["token"] as? Int, token == openToken { dismissDownload() }
        case "lookupDownloadTask":
            if let token = body["token"] as? Int, token == openToken, showing, appsVisible, !paused {
                inspector.lookupTask(token: token)
            }
        case "queryDownloadSize":
            if let token = body["token"] as? Int, token == openToken, showing, appsVisible, !paused {
                inspector.querySize(token: token)
            }
        case "traffic":
            if let visible = body["visible"] as? Bool { appsVisible = visible; if !visible { dismissDownload() } }
            if let sort = body["sort"] as? String, ["down","up"].contains(sort) { requestedSort = sort }
            if let seconds = body["window"] as? Int, [1, 10, 60].contains(seconds), seconds != period {
                period = seconds
                latest = TrafficResult(state: "starting")
                traffic.choose(seconds)
            } else { sendTraffic() }
        case "day":
            if let key = body["key"] as? String { monitor.choose(key) }
        case "pause": pauseToggle()
        case "setting":
            if let unit = body["unit"] as? String, ["auto","bits","mb"].contains(unit) {
                defaults.set(unit, forKey: "unit")
            }
            if let value = body["menuSpeeds"] as? Bool { defaults.set(value, forKey: "menuSpeeds") }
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
        panel.nameFieldStringValue = "网速行情-" + key + ".csv"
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
