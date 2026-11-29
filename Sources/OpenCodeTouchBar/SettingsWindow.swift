import AppKit

/// 菜单栏图标被系统挤掉时的备用入口：⌃⌥O 打开这个设置窗口。
@MainActor
final class SettingsWindow: NSObject {
    static let shared = SettingsWindow()

    private var window: NSWindow?
    private var languagePopup: NSPopUpButton?
    private var maxPopup: NSPopUpButton?
    private var widthCheck: NSButton?
    private var accessibilityLabel: NSTextField?

    var language: AppLanguage = .system
    var maxTabs = 10
    var fullWidth = true

    var onLanguage: ((AppLanguage) -> Void)?
    var onMaxTabs: ((Int) -> Void)?
    var onFullWidth: ((Bool) -> Void)?
    var onAccessibility: (() -> Void)?

    override init() {
        super.init()
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func present() {
        if window == nil { build() }
        refresh()
        NSRunningApplication.current.activate(options: [.activateAllWindows])
        window?.center()
        window?.makeKeyAndOrderFront(nil)
    }

    func refresh() {
        languagePopup?.selectItem(at: AppLanguage.allCases.firstIndex(of: language) ?? 0)
        maxPopup?.selectItem(withTitle: "\(maxTabs)")
        widthCheck?.state = fullWidth ? .on : .off
        accessibilityLabel?.stringValue = Jump.isTrusted
            ? "Accessibility: enabled / 辅助功能：已启用"
            : "Accessibility: disabled / 辅助功能：未启用"
    }

    // MARK: - UI

    private func build() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 320),
                              styleMask: [.titled, .closable],
                              backing: .buffered,
                              defer: false)
        window.title = "OpenCode Touch Bar — Settings / 设置"
        window.isReleasedWhenClosed = false
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 460, height: 320))
        window.contentView = content
        self.window = window

        func label(_ text: String, x: CGFloat, y: CGFloat, width: CGFloat) {
            let field = NSTextField(labelWithString: text)
            field.frame = NSRect(x: x, y: y, width: width, height: 20)
            field.font = .systemFont(ofSize: 12)
            content.addSubview(field)
        }

        label("Language / 语言", x: 20, y: 265, width: 140)
        let languagePopup = NSPopUpButton(frame: NSRect(x: 180, y: 260, width: 260, height: 26),
                                          pullsDown: false)
        languagePopup.addItems(withTitles: ["Follow System / 跟随系统", "Chinese / 中文", "English / 英文"])
        languagePopup.target = self
        languagePopup.action = #selector(languageChanged)
        content.addSubview(languagePopup)
        self.languagePopup = languagePopup

        label("Max tabs / 最多显示", x: 20, y: 225, width: 140)
        let maxPopup = NSPopUpButton(frame: NSRect(x: 180, y: 220, width: 100, height: 26),
                                     pullsDown: false)
        maxPopup.addItems(withTitles: ["6", "8", "10"])
        maxPopup.target = self
        maxPopup.action = #selector(maxChanged)
        content.addSubview(maxPopup)
        self.maxPopup = maxPopup

        let widthCheck = NSButton(checkboxWithTitle: "Full width (hide Control Strip) / 全宽模式",
                                  target: self,
                                  action: #selector(widthChanged))
        widthCheck.frame = NSRect(x: 18, y: 180, width: 420, height: 24)
        content.addSubview(widthCheck)
        self.widthCheck = widthCheck

        let accessibilityLabel = NSTextField(labelWithString: "")
        accessibilityLabel.frame = NSRect(x: 20, y: 140, width: 420, height: 20)
        accessibilityLabel.font = .systemFont(ofSize: 12)
        content.addSubview(accessibilityLabel)
        self.accessibilityLabel = accessibilityLabel

        let axButton = NSButton(title: "Accessibility settings / 辅助功能设置",
                                target: self,
                                action: #selector(openAccessibility))
        axButton.frame = NSRect(x: 20, y: 105, width: 300, height: 28)
        content.addSubview(axButton)

        label("Hotkey ⌃⌥O opens this window / 快捷键 ⌃⌥O 打开这个窗口", x: 20, y: 65, width: 420)
        label("Menu bar icon: terminal circle / 菜单栏图标：终端圆圈", x: 20, y: 43, width: 420)

        let close = NSButton(title: "Close / 关闭", target: self, action: #selector(closeWindow))
        close.frame = NSRect(x: 320, y: 14, width: 120, height: 28)
        close.keyEquivalent = "\r"
        content.addSubview(close)
    }

    @objc private func languageChanged() {
        let index = languagePopup?.indexOfSelectedItem ?? 0
        let safeIndex = max(0, min(index, AppLanguage.allCases.count - 1))
        onLanguage?(AppLanguage.allCases[safeIndex])
    }

    @objc private func maxChanged() {
        guard let title = maxPopup?.titleOfSelectedItem, let value = Int(title) else { return }
        onMaxTabs?(value)
    }

    @objc private func widthChanged() {
        onFullWidth?(widthCheck?.state == .on)
    }

    @objc private func openAccessibility() {
        onAccessibility?()
    }

    @objc private func closeWindow() {
        window?.close()
    }
}
