import AppKit
import Shim

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private let client = ServiceClient()
    private let dashboard = DashboardController()
    private var timer: Timer?
    private var tabWatchTimer: Timer?
    private var tabWatching = false
    private var polling = false
    private var lastSummary = "—"
    private var lastDashboardLog = ""
    private var snapshot: DashboardSnapshot = .empty
    private var workspaceObserver: NSObjectProtocol?
    private var accessibilityItem: NSMenuItem?

    private var maxSessions = UserDefaults.standard.object(forKey: "maxSessionsV2") as? Int ?? 10
    private var fullWidth = UserDefaults.standard.object(forKey: "fullWidth") as? Bool ?? true

    private let openCodeBundleID = "ai.opencode.desktop"

    func applicationDidFinishLaunching(_ notification: Notification) {
        Log.write("===== 启动 v1.0.0 =====")
        Log.write("service.json: \(ServiceLocator.locate()?.url ?? "未找到")")
        Log.write("辅助功能: \(Jump.isTrusted ? "已授权" : "未授权")")

        setupMenuBarIcon()
        dashboard.setup()
        dashboard.onTap = { [weak self] item in self?.handleTap(item) }
        dashboard.onOverflowTap = { Jump.openHome() }

        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.syncPresentation()
                self?.pollSoon()
            }
        }

        // 用户第一次启动时提示授权（只提示一次；菜单里可以再申请）
        if !Jump.isTrusted && !UserDefaults.standard.bool(forKey: "didRequestAccessibility") {
            UserDefaults.standard.set(true, forKey: "didRequestAccessibility")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                Jump.requestAccessibilityPermission()
            }
        }

        poll()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.poll() }
        }
        if let timer { RunLoop.main.add(timer, forMode: .common) }

        // tabs.recent 由 OpenCode 在切换后 ~0.5s 才写回 SQLite；
        // 用 200ms 的轻量 watcher 只读 tab 状态，把白点延迟压到 0.5-0.7s。
        tabWatchTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.watchTabs() }
        }
        if let tabWatchTimer { RunLoop.main.add(tabWatchTimer, forMode: .common) }
    }

    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate()
        tabWatchTimer?.invalidate()
        if let workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver)
        }
        dashboard.shutdown()
    }

    // MARK: - 显示逻辑

    private var isOpenCodeFrontmost: Bool {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier == openCodeBundleID
    }

    private func syncPresentation() {
        if isOpenCodeFrontmost {
            dashboard.present()
        } else {
            dashboard.dismiss()
        }
    }

    private var didPromptAccessibilityOnTap = false
    private var lastAutoViewedID: String?
    private var lastAutoViewedAt = Date.distantPast
    private var currentManuallyUnread: Set<String> = []
    private var pendingActiveID: String?
    private var pendingActiveAt = Date.distantPast
    /// 白点的唯一权威来源：200ms watcher / 点击乐观更新。全量轮询只负责状态，不改白点。
    private var currentActiveID: String?

    private func handleTap(_ item: SessionStatusItem) {
        Log.write("点击 \(item.projectName)#\(item.ordinal) status=\(item.status.rawValue) name=\(item.displayName)")
        // 先本地更新白点/未读色，不等 OpenCode 写回 SQLite。
        // 没有辅助功能权限时跳转不会发生，不能给假反馈。
        if Jump.isTrusted {
            pendingActiveID = item.id
            pendingActiveAt = Date()
            dashboard.optimisticTap(sessionID: item.id)
        }
        if currentManuallyUnread.contains(item.id) {
            ManualUnreadAck.shared.acknowledge(item.id)
            pollSoon()
        }
        if !Jump.isTrusted, !didPromptAccessibilityOnTap {
            didPromptAccessibilityOnTap = true
            Jump.requestAccessibilityPermission()
        }
        Jump.open(item)
    }

    // MARK: - 菜单栏

    private func setupMenuBarIcon() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: "terminal.circle", accessibilityDescription: "OpenCode Touch Bar")
        item.button?.image?.isTemplate = true
        statusItem = item
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        rebuildMenu()
    }

    private func rebuildMenu() {
        guard let menu = statusItem?.menu else { return }
        menu.removeAllItems()

        let status = NSMenuItem(title: lastSummary, action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)
        menu.addItem(.separator())

        let countMenu = NSMenu()
        for n in [6, 8, 10] {
            let entry = NSMenuItem(title: "\(n) 个", action: #selector(setMaxSessions(_:)), keyEquivalent: "")
            entry.tag = n
            entry.state = n == maxSessions ? .on : .off
            entry.target = self
            countMenu.addItem(entry)
        }
        let countItem = NSMenuItem(title: "最多显示会话", action: nil, keyEquivalent: "")
        countItem.submenu = countMenu
        menu.addItem(countItem)

        let widthItem = NSMenuItem(title: "全宽模式（临时隐藏 Control Strip）",
                                   action: #selector(toggleFullWidth), keyEquivalent: "")
        widthItem.state = fullWidth ? .on : .off
        menu.addItem(widthItem)

        let axTitle: String
        if Jump.isTrusted {
            axTitle = "点击跳转：已启用"
        } else {
            axTitle = "启用点击跳转（辅助功能权限）…"
        }
        let axItem = NSMenuItem(title: axTitle, action: #selector(handleAccessibility), keyEquivalent: "")
        accessibilityItem = axItem
        menu.addItem(axItem)

        menu.addItem(NSMenuItem(title: "打开 OpenCode 首页", action: #selector(openHome), keyEquivalent: "h"))
        menu.addItem(NSMenuItem(title: "导出 Touch Bar 预览 PNG", action: #selector(exportPreviews), keyEquivalent: "e"))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: launchAtLoginEnabled ? "取消开机自启" : "开机自启",
                                action: #selector(toggleLaunchAtLogin), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "重新连接", action: #selector(reconnect), keyEquivalent: "r"))
        menu.addItem(NSMenuItem(title: "打开日志", action: #selector(openLog), keyEquivalent: "l"))
        menu.addItem(NSMenuItem(title: "输出诊断信息", action: #selector(dumpDiagnostics), keyEquivalent: "d"))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "退出", action: #selector(quit), keyEquivalent: "q"))
        menu.items.forEach { $0.target = self }
    }

    private func updateAccessibilityTitle() {
        accessibilityItem?.title = Jump.isTrusted ? "点击跳转：已启用" : "启用点击跳转（辅助功能权限）…"
    }

    @objc private func setMaxSessions(_ sender: NSMenuItem) {
        maxSessions = sender.tag
        UserDefaults.standard.set(maxSessions, forKey: "maxSessionsV2")
        rebuildMenu()
        pollSoon()
    }

    @objc private func toggleFullWidth() {
        fullWidth.toggle()
        UserDefaults.standard.set(fullWidth, forKey: "fullWidth")
        dashboard.setFullWidth(fullWidth)
        rebuildMenu()
        pollSoon()
    }

    @objc private func handleAccessibility() {
        if Jump.isTrusted {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
        } else {
            Jump.requestAccessibilityPermission()
            let alert = NSAlert()
            alert.messageText = "需要辅助功能权限来跳转会话"
            alert.informativeText = """
            在「系统设置 → 隐私与安全性 → 辅助功能」里勾选 OpenCode Touch Bar。
            授权后点 Touch Bar 上的会话格子，会打开 OpenCode 的会话搜索面板并定位到对应会话。
            没有权限时，点击只会把 OpenCode 切到前台。
            """
            alert.addButton(withTitle: "打开系统设置")
            alert.addButton(withTitle: "稍后")
            if alert.runModal() == .alertFirstButtonReturn {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
            }
        }
        updateAccessibilityTitle()
    }

    @objc private func openHome() {
        Jump.openHome()
    }

    @objc private func exportPreviews() {
        DashboardPreview.exportCurrent(items: snapshot.items,
                                       overflow: snapshot.overflow,
                                       fullWidth: fullWidth)
    }

    private var launchAgentURL: URL {
        URL(fileURLWithPath: ("~/Library/LaunchAgents/com.longfei.opencode-touchbar.plist" as NSString).expandingTildeInPath)
    }

    private var launchAtLoginEnabled: Bool {
        FileManager.default.fileExists(atPath: launchAgentURL.path)
    }

    @objc private func toggleLaunchAtLogin() {
        let fm = FileManager.default
        if launchAtLoginEnabled {
            try? fm.removeItem(at: launchAgentURL)
            LaunchAgent.unload(launchAgentURL)
            Log.write("已取消开机自启")
        } else {
            let plist = """
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
            <plist version="1.0">
            <dict>
                <key>Label</key><string>com.longfei.opencode-touchbar</string>
                <key>ProgramArguments</key>
                <array><string>\(Bundle.main.bundlePath)/Contents/MacOS/OpenCodeTouchBar</string></array>
                <key>RunAtLoad</key><true/>
                <key>KeepAlive</key><true/>
            </dict>
            </plist>
            """
            try? fm.createDirectory(at: launchAgentURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? plist.data(using: .utf8)?.write(to: launchAgentURL)
            LaunchAgent.load(launchAgentURL)
            Log.write("已安装开机自启: \(launchAgentURL.path)")
        }
        rebuildMenu()
    }

    @objc private func reconnect() {
        _ = client.reloadEndpoint()
        pollSoon()
    }

    @objc private func openLog() {
        NSWorkspace.shared.open(Log.url)
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    @objc private func dumpDiagnostics() {
        var lines: [String] = []
        lines.append("frontmost=\(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "nil")")
        lines.append("axTrusted=\(Jump.isTrusted)")
        lines.append(dashboard.debugReport)
        lines.append(dashboard.hostDescription)
        Log.write(lines.joined(separator: " | "))
    }

    // MARK: - 轮询

    private func watchTabs() {
        guard isOpenCodeFrontmost, !polling, !tabWatching else { return }
        tabWatching = true
        defer { tabWatching = false }
        guard let openTabs = TabStore.load() else { return }

        let previousManual = currentManuallyUnread
        ManualUnreadAck.shared.apply(openTabs.manuallyUnread)
        currentManuallyUnread = openTabs.manuallyUnread
        if previousManual != openTabs.manuallyUnread {
            pollSoon()
            return
        }

        let currentIDs = snapshot.items.map(\.id)
        let newIDs = openTabs.tabs.map(\.sessionID)
        if currentIDs != newIDs || snapshot.totalCount != openTabs.tabs.count {
            pollSoon()
            return
        }

        guard let active = openTabs.activeSessionID else { return }
        if let pending = pendingActiveID {
            // 等 OpenCode 把 tabs.recent 写回；在此期间保持乐观白点，不回退
            if active == pending {
                pendingActiveID = nil
                currentActiveID = active
                Log.write("watcher: 白点 -> \(active)（乐观目标已写回）")
                dashboard.setActive(sessionID: active)
                snapshot = snapshot.withActive(active)
            }
        } else if currentActiveID != active {
            currentActiveID = active
            Log.write("watcher: 白点 -> \(active)")
            dashboard.setActive(sessionID: active)
            snapshot = snapshot.withActive(active)
        }
    }

    private func pollSoon() {
        Task { @MainActor in self.poll() }
    }

    private func poll() {
        guard !polling else { return }
        polling = true
        Task { @MainActor in
            defer { polling = false }
            _ = client.reloadEndpoint()
            guard let openTabs = TabStore.load() else {
                // 数据库暂时读不到（正在写入/被锁）时保留上一帧，不要把 Touch Bar 清空
                return
            }
            ManualUnreadAck.shared.apply(openTabs.manuallyUnread)
            currentManuallyUnread = openTabs.manuallyUnread
            let suppressed = ManualUnreadAck.shared.suppressed(in: openTabs.manuallyUnread)
            let capacity = DashboardMetrics.capacity(fullWidth: fullWidth, maxRequested: maxSessions)
            do {
                let snapshot = try await client.loadDashboard(tabs: openTabs.tabs,
                                                              activeSessionID: openTabs.activeSessionID,
                                                              maxVisible: capacity,
                                                              manuallyUnread: openTabs.manuallyUnread,
                                                              suppressedManualUnread: suppressed)
                apply(snapshot)
            } catch {
                lastSummary = "未连接 OpenCode"
                apply(.empty)
            }
        }
    }

    private func autoMarkViewed(_ item: SessionStatusItem) {
        let now = Date()
        if lastAutoViewedID == item.id, now.timeIntervalSince(lastAutoViewedAt) < 2 { return }
        lastAutoViewedID = item.id
        lastAutoViewedAt = now
        Log.write("自动标记已读: \(item.projectName)/\(item.id)")
        Task { await client.markViewed(item) }
    }

    private func apply(_ incoming: DashboardSnapshot) {
        var snapshot = incoming

        if let pending = pendingActiveID {
            let dbActive = incoming.items.first(where: { $0.isActive })?.id
            if dbActive == pending || Date().timeIntervalSince(pendingActiveAt) > 1.5 {
                pendingActiveID = nil
                currentActiveID = dbActive ?? pending
            } else {
                // SQLite 还没写回：保持用户刚点的 tab，别被旧轮询按回去
                snapshot = incoming.optimisticTap(pending)
            }
        }

        if pendingActiveID == nil {
            if let current = currentActiveID,
               snapshot.items.contains(where: { $0.id == current }) {
                // 白点只认 watcher 的结果；完整轮询里可能是旧的 tabs.recent
                snapshot = snapshot.withActive(current)
            } else if let incomingActive = snapshot.items.first(where: { $0.isActive })?.id {
                currentActiveID = incomingActive
            }
        }

        self.snapshot = snapshot
        dashboard.update(snapshot)
        syncPresentation()

        // 当前 tab 就是用户正在看的 tab：如果是「已完成未读」，替用户标记已读。
        // 不在前台时不标记，避免把没看的后台 tab 误标成已读。
        if isOpenCodeFrontmost,
           let active = snapshot.items.first(where: { $0.isActive }),
           active.status == .unread,
           !currentManuallyUnread.contains(active.id) {
            autoMarkViewed(active)
        }

        let summary = "打开 \(snapshot.totalCount) · 工作中 \(snapshot.workingCount) · 未读 \(snapshot.unreadCount)"
        if summary != lastSummary {
            lastSummary = summary
            rebuildMenu()
        }

        let signature = snapshot.items
            .map { "\($0.id):\($0.status.rawValue):\($0.isActive ? "A" : "-")" }
            .joined(separator: ",")
            + "|overflow=\(snapshot.overflow)"
        if signature != lastDashboardLog {
            lastDashboardLog = signature
            let text = snapshot.items
                .map { "\($0.isActive ? "▶" : " ")\($0.projectName)#\($0.ordinal)/\($0.status.rawValue)/\($0.displayName.prefix(14))" }
                .joined(separator: "  ")
            Log.write("打开的 tab: \(text.isEmpty ? "（空）" : text) overflow=\(snapshot.overflow)")
        }
    }

}

extension AppDelegate: NSMenuDelegate {
    func menuWillOpen(_ menu: NSMenu) {
        updateAccessibilityTitle()
    }
}

enum LaunchAgent {
    static func load(_ url: URL) {
        run(["launchctl", "load", "-w", url.path])
    }

    static func unload(_ url: URL) {
        run(["launchctl", "unload", "-w", url.path])
    }

    private static func run(_ args: [String]) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = Array(args.dropFirst())
        try? process.run()
        process.waitUntilExit()
    }
}
