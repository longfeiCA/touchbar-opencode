import AppKit
import ApplicationServices
import Darwin

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private let bar = ChromeBarController()
    private var timer: Timer?
    private var workspaceObserver: NSObjectProtocol?
    private var terminateObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?

    private var lastSummary = ""
    private var previewUntil = Date.distantPast
    private var nextPresentAttempt = Date.distantPast
    private var lastPresentResult: Bool?
    private var didRequestAccessibility = false
    private var accessibilityItem: NSMenuItem?

    /// Chrome 的稳定版 / Beta / Dev / Canary 都算 Chrome。
    private let chromeBundleIDs: Set<String> = [
        "com.google.Chrome",
        "com.google.Chrome.beta",
        "com.google.Chrome.dev",
        "com.google.Chrome.canary",
    ]

    func applicationDidFinishLaunching(_ notification: Notification) {
        Log.write("===== 启动 Chrome Touch Bar v1.0.0 =====")
        Log.write("frontmost=\(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "nil") "
            + "touchBarMode=\(touchBarMode ?? "nil") "
            + "accessibility=\(AXIsProcessTrusted()) "
            + "eventPostAccess=\(CGPreflightPostEventAccess())")

        upgradeLaunchAgentIfNeeded()
        setupMenuBarIcon()

        bar.onAction = { [weak self] action in self?.perform(action) }
        bar.setup()

        let initial = SystemControls.snapshot()
        Log.write("state brightness=\(initial.brightness) volume=\(initial.volume) "
            + "muted=\(initial.muted) keyboard=\(initial.keyboardBrightness)")

        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.syncPresentation() }
        }

        terminateObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.syncPresentation() }
        }

        // 睡眠/唤醒后 system modal bar 可能被系统收走，先收起再按前台状态重开。
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.bar.dismiss()
                self?.syncPresentation()
            }
        }

        if let mode = touchBarMode, mode != "appWithControlStrip", mode != "app" {
            Log.write("warning: Touch Bar mode \(mode) 不支持第三方内容，请在系统设置里改成 App 控件 + Control Strip")
        }

        refreshLevels()
        syncPresentation()

        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.syncPresentation()
                if self?.bar.isPresented == true {
                    self?.refreshLevels()
                }
            }
        }
        if let timer { RunLoop.main.add(timer, forMode: .common) }
    }

    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate()
        if let workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver)
        }
        if let terminateObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(terminateObserver)
        }
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
        bar.shutdown()
    }

    // MARK: - 显示逻辑

    private var isChromeFrontmost: Bool {
        guard let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier else { return false }
        return chromeBundleIDs.contains(id)
    }

    private func syncPresentation() {
        let previewing = Date() < previewUntil
        let shouldShow = isChromeFrontmost || previewing

        if shouldShow {
            guard !bar.isPresented, Date() >= nextPresentAttempt else {
                updateSummary()
                return
            }
            refreshLevels()
            let ok = bar.present()
            nextPresentAttempt = Date().addingTimeInterval(ok ? 0 : 2)
            if lastPresentResult != ok {
                lastPresentResult = ok
                let reason = isChromeFrontmost ? "chrome" : "preview"
                Log.write("present reason=\(reason) ok=\(ok)")
            }
        } else if bar.isPresented {
            bar.dismiss()
            lastPresentResult = nil
            Log.write("dismiss frontmost=\(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "nil")")
        }
        updateSummary()
    }

    private func refreshLevels() {
        bar.update(state: SystemControls.snapshot())
    }

    private func refreshLevelsSoon() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            self?.refreshLevels()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
            self?.refreshLevels()
        }
    }

    private func perform(_ action: ControlAction) {
        switch action {
        case .brightnessDown: SystemControls.adjustBrightness(up: false)
        case .brightnessUp: SystemControls.adjustBrightness(up: true)
        case .volumeDown: SystemControls.adjustVolume(up: false)
        case .volumeUp: SystemControls.adjustVolume(up: true)
        case .mute: SystemControls.toggleMute()
        case .backlightDown: SystemControls.adjustKeyboardBrightness(up: false)
        case .backlightUp: SystemControls.adjustKeyboardBrightness(up: true)
        case .previous: performMedia(.previous)
        case .playPause: performMedia(.playPause)
        case .next: performMedia(.next)
        }
        Log.write("action \(action)")
        refreshLevelsSoon()
    }

    /// 媒体键通过 CGEvent/NX_SYSDEFINED 发给系统，需要辅助功能权限；
    /// 亮度 / 音量 / 背光走私有框架和 CoreAudio，不需要权限。
    private func performMedia(_ key: MediaKey) {
        guard AXIsProcessTrusted() else {
            requestAccessibilityPermission()
            Log.write("media key \(key) skipped: accessibility not granted")
            return
        }
        SystemControls.media(key)
        Log.write("media key \(key) posted (down+up)")
    }

    private func requestAccessibilityPermission() {
        guard !didRequestAccessibility else { return }
        didRequestAccessibility = true
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        Log.write("requested accessibility for media keys")
    }

    // MARK: - 菜单栏

    private func setupMenuBarIcon() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: "globe",
                                     accessibilityDescription: "Chrome Touch Bar")
        item.button?.image?.isTemplate = true
        statusItem = item
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        rebuildMenu()
    }

    private func updateSummary() {
        let summary: String
        if Date() < previewUntil {
            summary = Text.t("预览中（8 秒）", "Preview (8 s)")
        } else if bar.isPresented {
            summary = Text.t("Chrome 前台 · 控制条显示中", "Chrome frontmost · bar shown")
        } else {
            summary = Text.t("等待 Chrome 位于前台", "Waiting for Chrome")
        }
        if summary != lastSummary {
            lastSummary = summary
            rebuildMenu()
        }
    }

    private func rebuildMenu() {
        guard let menu = statusItem?.menu else { return }
        menu.removeAllItems()

        let status = NSMenuItem(title: lastSummary, action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)

        menu.addItem(NSMenuItem(title: Text.t("预览 8 秒（不必切到 Chrome）", "Preview for 8 seconds"),
                                action: #selector(preview), keyEquivalent: "p"))

        let languageMenu = NSMenu()
        for language in AppLanguage.allCases {
            let title: String
            switch language {
            case .system: title = Text.t("跟随系统", "System")
            case .chinese: title = "中文"
            case .english: title = "English"
            }
            let entry = NSMenuItem(title: title, action: #selector(setLanguage(_:)), keyEquivalent: "")
            entry.representedObject = language.rawValue
            entry.state = Text.language == language ? .on : .off
            entry.target = self
            languageMenu.addItem(entry)
        }
        let languageItem = NSMenuItem(title: Text.t("语言", "Language"), action: nil, keyEquivalent: "")
        languageItem.submenu = languageMenu
        menu.addItem(languageItem)
        menu.addItem(.separator())

        menu.addItem(NSMenuItem(title: Text.t("检查 Touch Bar 显示模式…", "Check Touch Bar mode…"),
                                action: #selector(checkTouchBarMode), keyEquivalent: ""))

        let axItem = NSMenuItem(title: accessibilityTitle,
                                action: #selector(handleAccessibility), keyEquivalent: "")
        accessibilityItem = axItem
        menu.addItem(axItem)

        menu.addItem(NSMenuItem(title: Text.t("导出 Touch Bar 预览 PNG", "Export Touch Bar preview PNG"),
                                action: #selector(exportPreview), keyEquivalent: "e"))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: launchAtLoginEnabled
                                    ? Text.t("取消开机自启", "Disable launch at login")
                                    : Text.t("开机自启", "Launch at login"),
                                action: #selector(toggleLaunchAtLogin), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: Text.t("打开日志", "Open log"),
                                action: #selector(openLog), keyEquivalent: "l"))
        menu.addItem(NSMenuItem(title: Text.t("输出诊断信息", "Write diagnostics"),
                                action: #selector(dumpDiagnostics), keyEquivalent: "d"))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: Text.t("退出", "Quit"),
                                action: #selector(quit), keyEquivalent: "q"))
        menu.items.forEach { $0.target = self }
    }

    @objc private func setLanguage(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let language = AppLanguage(rawValue: raw) else { return }
        Text.language = language
        bar.refreshLanguage()
        lastSummary = ""
        updateSummary()
        Log.write("language -> \(language.rawValue)")
    }

    @objc private func preview() {
        previewUntil = Date().addingTimeInterval(8)
        refreshLevels()
        _ = bar.present(force: true)
        Log.write("preview 8s")
        updateSummary()
    }

    @objc private func checkTouchBarMode() {
        let mode = touchBarMode ?? "unknown"
        let ok = mode == "appWithControlStrip" || mode == "app"
        let alert = NSAlert()
        alert.messageText = ok
            ? Text.t("Touch Bar 显示模式正常", "Touch Bar display mode is OK")
            : Text.t("Touch Bar 显示模式需要调整", "Touch Bar display mode needs changing")
        alert.informativeText = Text.t(
            """
            当前模式：\(mode)
            需要：App 控件 + Control Strip（或 App 控件）

            系统设置 → 键盘 → 触摸栏显示。
            「展开的 Control Strip」和「F1、F2 功能键」模式下，第三方内容不会显示。
            """,
            """
            Current mode: \(mode)
            Required: App Controls With Control Strip (or App Controls)

            System Settings → Keyboard → Touch Bar Shows.
            Third-party items are not displayed in "Expanded Control Strip" or "F1, F2, …" modes.
            """
        )
        alert.addButton(withTitle: Text.t("好", "OK"))
        if !ok {
            alert.addButton(withTitle: Text.t("打开键盘设置", "Open Keyboard Settings"))
        }
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertSecondButtonReturn {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")!)
        }
    }

    private var accessibilityTitle: String {
        AXIsProcessTrusted()
            ? Text.t("媒体键：已启用", "Media keys: enabled")
            : Text.t("启用媒体键（辅助功能权限）…", "Enable media keys (Accessibility)…")
    }

    private func updateAccessibilityTitle() {
        accessibilityItem?.title = accessibilityTitle
    }

    @objc private func handleAccessibility() {
        if AXIsProcessTrusted() {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
            return
        }

        let alert = NSAlert()
        alert.messageText = Text.t("媒体键需要辅助功能权限", "Accessibility is required for media keys")
        alert.informativeText = Text.t(
            """
            亮度、音量、静音和键盘背光不需要任何权限。
            「上一首 / 播放·暂停 / 下一首」需要把媒体键发给系统的权限。
            macOS 27：打开「系统设置 → 隐私与安全性 → 系统与应用保护覆盖」，
            点列表下方的 +，添加 ChromeTouchBar.app；如果列表里已有旧条目，
            先移除再重新添加。旧版 macOS：在「辅助功能」里勾选 ChromeTouchBar。
            授权后如果仍无效，请重新启动 ChromeTouchBar。
            """,
            """
            Brightness, volume, mute, and keyboard backlight need no permission.
            Previous / Play-Pause / Next need permission to post media keys.
            macOS 27: open System Settings → Privacy & Security → System & App Protection Override,
            click + below the list, and add ChromeTouchBar.app. If an old entry is already listed,
            remove it and add it again. Older macOS: enable ChromeTouchBar under Accessibility.
            If they still do not work after granting, restart ChromeTouchBar.
            """
        )
        alert.addButton(withTitle: Text.t("打开系统设置", "Open System Settings"))
        alert.addButton(withTitle: Text.t("稍后", "Later"))
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            requestAccessibilityPermission()
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
        }
    }

    @objc private func exportPreview() {
        ChromeBarPreview.exportCurrent()
    }

    private var touchBarMode: String? {
        guard let value = CFPreferencesCopyAppValue("PresentationModeGlobal" as CFString,
                                                    "com.apple.touchbar.agent" as CFString) else {
            return nil
        }
        return (value as? NSString) as String?
    }

    private var launchAgentURL: URL {
        URL(fileURLWithPath: ("~/Library/LaunchAgents/\(launchAgentLabel).plist" as NSString).expandingTildeInPath)
    }

    private let launchAgentLabel = "com.longfei.chrome-touchbar"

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
            <array><string>\(Bundle.main.bundlePath)/Contents/MacOS/ChromeTouchBar</string></array>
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

    @objc private func openLog() {
        NSWorkspace.shared.open(Log.url)
    }

    @objc private func dumpDiagnostics() {
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "nil"
        let lines = [
            "frontmost=\(front)",
            "touchBarMode=\(touchBarMode ?? "nil")",
            "displayBrightness=\(SystemControls.hasDisplayBrightnessAPI)",
            "keyboardBacklight=\(SystemControls.hasKeyboardBrightnessAPI)",
            bar.debugReport,
        ]
        Log.write(lines.joined(separator: " | "))
    }

    @objc private func quit() {
        // 旧版 LaunchAgent 是 KeepAlive=true，直接退出会被 launchd 立刻拉回来。
        // 退出前先把 job 从 launchd 摘掉；plist 还在，下次登录仍会自动启动。
        if launchAtLoginEnabled {
            LaunchAgent.bootout(launchAgentLabel)
        }
        NSApp.terminate(nil)
    }
}

extension AppDelegate: NSMenuDelegate {
    func menuWillOpen(_ menu: NSMenu) {
        updateSummary()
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
