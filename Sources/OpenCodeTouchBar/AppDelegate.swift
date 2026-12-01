import AppKit
import Carbon.HIToolbox
import Darwin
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
    private var hotKeyRef: EventHotKeyRef?
    private var hotKeyHandlerRef: EventHandlerRef?

    private var maxSessions = UserDefaults.standard.object(forKey: "maxSessionsV2") as? Int ?? 10
    private var fullWidth = UserDefaults.standard.object(forKey: "fullWidth") as? Bool ?? true

    private let openCodeBundleID = "ai.opencode.desktop"

    func applicationDidFinishLaunching(_ notification: Notification) {
        Log.write("===== 启动 v1.0.0 =====")
        Log.write("service.json: \(ServiceLocator.locate()?.url ?? "未找到")")
        Log.write("辅助功能: \(Jump.isTrusted ? "已授权" : "未授权")")
        upgradeLaunchAgentIfNeeded()

        setupMenuBarIcon()
        registerSettingsHotKey()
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
            let entry = NSMenuItem(title: L10n.t("\(n) 个", "\(n) tabs"),
                                   action: #selector(setMaxSessions(_:)), keyEquivalent: "")
            entry.tag = n
            entry.state = n == maxSessions ? .on : .off
            entry.target = self
            countMenu.addItem(entry)
        }
        let countItem = NSMenuItem(title: L10n.t("最多显示会话", "Max tabs"),
                                   action: nil, keyEquivalent: "")
        countItem.submenu = countMenu
        menu.addItem(countItem)

        let widthItem = NSMenuItem(title: L10n.t("全宽模式（临时隐藏 Control Strip）",
                                                 "Full width (hide Control Strip)"),
                                   action: #selector(toggleFullWidth), keyEquivalent: "")
        widthItem.state = fullWidth ? .on : .off
        menu.addItem(widthItem)

        let languageMenu = NSMenu()
        for language in AppLanguage.allCases {
            let title: String
            switch language {
            case .system: title = L10n.t("跟随系统", "System")
            case .chinese: title = "中文"
            case .english: title = "English"
            }
            let entry = NSMenuItem(title: title, action: #selector(setLanguage(_:)), keyEquivalent: "")
            entry.representedObject = language.rawValue
            entry.state = L10n.language == language ? .on : .off
            entry.target = self
            languageMenu.addItem(entry)
        }
        let languageItem = NSMenuItem(title: L10n.t("语言", "Language"), action: nil, keyEquivalent: "")
        languageItem.submenu = languageMenu
        menu.addItem(languageItem)
        menu.addItem(NSMenuItem(title: L10n.t("设置…（⌃⌥O）", "Settings… (⌃⌥O)"),
                                action: #selector(showSettings), keyEquivalent: ""))

        let axTitle = Jump.isTrusted
            ? L10n.t("点击跳转：已启用", "Click to switch: enabled")
            : L10n.t("启用点击跳转（辅助功能权限）…", "Enable click-to-switch (Accessibility)…")
        let axItem = NSMenuItem(title: axTitle, action: #selector(handleAccessibility), keyEquivalent: "")
        accessibilityItem = axItem
        menu.addItem(axItem)

        menu.addItem(NSMenuItem(title: L10n.t("打开 OpenCode 首页", "Open OpenCode home"),
                                action: #selector(openHome), keyEquivalent: "h"))
        menu.addItem(NSMenuItem(title: L10n.t("导出 Touch Bar 预览 PNG", "Export Touch Bar preview PNG"),
                                action: #selector(exportPreviews), keyEquivalent: "e"))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: launchAtLoginEnabled
                                    ? L10n.t("取消开机自启", "Disable launch at login")
                                    : L10n.t("开机自启", "Launch at login"),
                                action: #selector(toggleLaunchAtLogin), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: L10n.t("重新连接", "Reconnect"),
                                action: #selector(reconnect), keyEquivalent: "r"))
        menu.addItem(NSMenuItem(title: L10n.t("打开日志", "Open log"),
                                action: #selector(openLog), keyEquivalent: "l"))
        menu.addItem(NSMenuItem(title: L10n.t("输出诊断信息", "Write diagnostics"),
                                action: #selector(dumpDiagnostics), keyEquivalent: "d"))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: L10n.t("退出", "Quit"),
                                action: #selector(quit), keyEquivalent: "q"))
        menu.items.forEach { $0.target = self }
    }

    private func updateAccessibilityTitle() {
        accessibilityItem?.title = Jump.isTrusted
            ? L10n.t("点击跳转：已启用", "Click to switch: enabled")
            : L10n.t("启用点击跳转（辅助功能权限）…", "Enable click-to-switch (Accessibility)…")
    }

    @objc private func setLanguage(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let language = AppLanguage(rawValue: raw) else { return }
        applyLanguage(language)
    }

    private func applyLanguage(_ language: AppLanguage) {
        L10n.language = language
        lastSummary = ""
        rebuildMenu()
        dashboard.refreshLanguage()
        apply(snapshot)
        SettingsWindow.shared.language = language
        SettingsWindow.shared.refresh()
    }

    @objc private func setMaxSessions(_ sender: NSMenuItem) {
        applyMaxSessions(sender.tag)
    }

    private func applyMaxSessions(_ value: Int) {
        maxSessions = value
        UserDefaults.standard.set(value, forKey: "maxSessionsV2")
        rebuildMenu()
        pollSoon()
        SettingsWindow.shared.maxTabs = value
        SettingsWindow.shared.refresh()
    }

    @objc private func toggleFullWidth() {
        applyFullWidth(!fullWidth)
    }

    private func applyFullWidth(_ enabled: Bool) {
        guard fullWidth != enabled else { return }
        fullWidth = enabled
        UserDefaults.standard.set(enabled, forKey: "fullWidth")
        dashboard.setFullWidth(enabled)
        rebuildMenu()
        pollSoon()
        SettingsWindow.shared.fullWidth = enabled
        SettingsWindow.shared.refresh()
    }

    @objc private func showSettings() {
        let controller = SettingsWindow.shared
        controller.language = L10n.language
        controller.maxTabs = maxSessions
        controller.fullWidth = fullWidth
        controller.onLanguage = { [weak self] language in self?.applyLanguage(language) }
        controller.onMaxTabs = { [weak self] value in self?.applyMaxSessions(value) }
        controller.onFullWidth = { [weak self] enabled in self?.applyFullWidth(enabled) }
        controller.onAccessibility = { [weak self] in self?.openAccessibilityPane() }
        controller.present()
    }

    private func openAccessibilityPane() {
        if !Jump.isTrusted {
            Jump.requestAccessibilityPermission()
        }
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    @objc private func handleAccessibility() {
        if Jump.isTrusted {
            openAccessibilityPane()
        } else {
            Jump.requestAccessibilityPermission()
            let alert = NSAlert()
            alert.messageText = L10n.t("需要辅助功能权限来切换会话",
                                       "Accessibility permission required")
            alert.informativeText = L10n.t(
                """
                在「系统设置 → 隐私与安全性 → 辅助功能」里勾选 OpenCode Touch Bar。
                授权后点 Touch Bar 上的格子会直接切到对应 tab；没有权限时，点击只会把 OpenCode 切到前台。
                """,
                """
                Enable OpenCode Touch Bar in System Settings → Privacy & Security → Accessibility.
                Once enabled, tapping a tile switches to that OpenCode tab. Without it, tapping only brings OpenCode to the front.
                """
            )
            alert.addButton(withTitle: L10n.t("打开系统设置", "Open System Settings"))
            alert.addButton(withTitle: L10n.t("稍后", "Later"))
            if alert.runModal() == .alertFirstButtonReturn {
                openAccessibilityPane()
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
        URL(fileURLWithPath: ("~/Library/LaunchAgents/\(launchAgentLabel).plist" as NSString).expandingTildeInPath)
    }

    private let launchAgentLabel = "com.longfei.opencode-touchbar"

    private var launchAtLoginEnabled: Bool {
        FileManager.default.fileExists(atPath: launchAgentURL.path)
    }

    private var launchAgentPlist: String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key><string>\(launchAgentLabel)</string>
            <key>ProgramArguments</key>
            <array><string>\(Bundle.main.bundlePath)/Contents/MacOS/OpenCodeTouchBar</string></array>
            <key>RunAtLoad</key><true/>
            <key>KeepAlive</key>
            <dict><key>SuccessfulExit</key><false/></dict>
        </dict>
        </plist>
        """
    }

    /// 旧版本写的是 KeepAlive=true：正常「退出」也会被 launchd 立刻拉起来。
    /// 启动时把已有 plist 升级成新模板，下次登录生效。
    private func upgradeLaunchAgentIfNeeded() {
        guard FileManager.default.fileExists(atPath: launchAgentURL.path) else { return }
        let current = (try? String(contentsOf: launchAgentURL, encoding: .utf8)) ?? ""
        guard current != launchAgentPlist else { return }
        try? launchAgentPlist.data(using: .utf8)?.write(to: launchAgentURL)
        Log.write("已升级 LaunchAgent 配置: \(launchAgentURL.path)")
    }

    @objc private func toggleLaunchAtLogin() {
        let fm = FileManager.default
        if launchAtLoginEnabled {
            try? fm.removeItem(at: launchAgentURL)
            // 清掉已加载 job 的 KeepAlive，否则 App 退出后会被它再拉起来。
            LaunchAgent.disable(launchAgentLabel)
            Log.write("已取消开机自启")
        } else {
            try? fm.createDirectory(at: launchAgentURL.deletingLastPathComponent(),
                                    withIntermediateDirectories: true)
            try? launchAgentPlist.data(using: .utf8)?.write(to: launchAgentURL)
            LaunchAgent.enable(launchAgentLabel)
            // 这里故意不调用 launchctl load：load 会立刻再启动一份 App，
            // 正是菜单栏图标变成两个的来源。LaunchAgent 会在下次登录时自动加载。
            Log.write("已安装开机自启（下次登录生效）: \(launchAgentURL.path)")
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
        // 旧版 LaunchAgent 是 KeepAlive=true，直接退出会被 launchd 立刻拉回来。
        // 退出前先把 job 从 launchd 摘掉；plist 还在，下次登录仍会自动启动。
        if launchAtLoginEnabled {
            LaunchAgent.bootout(launchAgentLabel)
        }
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
                lastSummary = L10n.t("未连接 OpenCode", "OpenCode not connected")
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

        let summary = L10n.t(
            "打开 \(snapshot.totalCount) · 工作中 \(snapshot.workingCount) · 未读 \(snapshot.unreadCount)",
            "\(snapshot.totalCount) tabs · \(snapshot.workingCount) working · \(snapshot.unreadCount) unread"
        )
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


    // MARK: - 设置窗口快捷键

    private func registerSettingsHotKey() {
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                      eventKind: UInt32(kEventHotKeyPressed))
        let handlerStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, userData -> OSStatus in
                guard let userData else { return noErr }
                let delegate = Unmanaged<AppDelegate>.fromOpaque(userData).takeUnretainedValue()
                Task { @MainActor in delegate.showSettings() }
                return noErr
            },
            1,
            &eventType,
            Unmanaged.passUnretained(self).toOpaque(),
            &hotKeyHandlerRef
        )
        let hotKeyID = EventHotKeyID(signature: OSType(0x4F435442), id: 1)
        let registerStatus = RegisterEventHotKey(
            UInt32(kVK_ANSI_O),
            UInt32(controlKey | optionKey),
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
        Log.write("settings hotkey ⌃⌥O handler=\(handlerStatus) register=\(registerStatus)")
    }

}

extension AppDelegate: NSMenuDelegate {
    func menuWillOpen(_ menu: NSMenu) {
        updateAccessibilityTitle()
    }
}

enum LaunchAgent {
    static func enable(_ label: String) {
        run(["launchctl", "enable", "gui/\(getuid())/\(label)"])
    }

    static func disable(_ label: String) {
        run(["launchctl", "disable", "gui/\(getuid())/\(label)"])
    }

    static func bootout(_ label: String) {
        run(["launchctl", "bootout", "gui/\(getuid())/\(label)"])
    }

    private static func run(_ args: [String]) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = Array(args.dropFirst())
        try? process.run()
        process.waitUntilExit()
    }
}
