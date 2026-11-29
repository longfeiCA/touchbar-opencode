import AppKit
import ApplicationServices

/// 点击 Touch Bar 后切到 OpenCode 里对应的 tab。
///
/// OpenCode 每个 tab 的可访问性链接带 `AXURL = oc://renderer/server/.../session/<sessionID>`，
/// 直接对这个链接 `AXPress` 就能切 tab；不需要命令面板、不会跳错会话。
@MainActor
enum Jump {
    static let bundleID = "ai.opencode.desktop"

    static var isTrusted: Bool { AXIsProcessTrusted() }

    static func requestAccessibilityPermission() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        let trusted = AXIsProcessTrustedWithOptions(options)
        Log.write("请求辅助功能权限 -> \(trusted)")
    }

    private static var jumping = false

    static func open(_ item: SessionStatusItem) {
        guard !jumping else { return }
        jumping = true
        Task { @MainActor in
            defer { jumping = false }
            guard let app = runningApp() else {
                Log.write("跳转失败: OpenCode 没有运行")
                return
            }
            guard await activate(app) else {
                Log.write("跳转失败: 无法把 OpenCode 激活到前台")
                return
            }
            guard isTrusted else {
                Log.write("跳转: 未授权辅助功能，只能激活 OpenCode")
                return
            }

            let axApp = AXUIElementCreateApplication(app.processIdentifier)
            _ = raiseMainWindow(axApp)
            guard let link = findTabLink(axApp, sessionID: item.id) else {
                Log.write("跳转: 找不到 tab \(item.id)")
                return
            }
            let result = AXUIElementPerformAction(link, kAXPressAction as CFString)
            Log.write("跳转 tab \(item.projectName)/\(item.id) -> \(result.rawValue)")
        }
    }

    static func openHome() {
        Task { @MainActor in
            guard let app = runningApp(), await activate(app) else { return }
            guard isTrusted else { return }
            let axApp = AXUIElementCreateApplication(app.processIdentifier)
            if let home = findElement(axApp, role: "AXCheckBox", description: "Home") {
                let result = AXUIElementPerformAction(home, kAXPressAction as CFString)
                Log.write("打开 Home -> \(result.rawValue)")
            } else {
                Log.write("打开 Home: 找不到按钮")
            }
        }
    }

    // MARK: - OpenCode 激活

    private static func runningApp() -> NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first
    }

    private static func activate(_ app: NSRunningApplication) async -> Bool {
        app.activate(options: [.activateAllWindows])
        for _ in 0..<25 {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier {
                return true
            }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return false
    }

    private static func raiseMainWindow(_ axApp: AXUIElement) -> AXError {
        guard let windows = attr(axApp, kAXWindowsAttribute) as? [AXUIElement], let window = windows.first else {
            return .noValue
        }
        return AXUIElementPerformAction(window, kAXRaiseAction as CFString)
    }

    private static func findTabLink(_ axApp: AXUIElement, sessionID: String) -> AXUIElement? {
        var budget = 8000
        let needle = "/session/\(sessionID)"
        func walk(_ element: AXUIElement, _ depth: Int) -> AXUIElement? {
            if depth > 60 || budget <= 0 { return nil }
            budget -= 1
            if string(element, kAXRoleAttribute) == "AXLink",
               let url = attr(element, "AXURL") as? NSURL,
               let text = url.absoluteString,
               text.contains(needle) {
                return element
            }
            for child in children(element) {
                if let found = walk(child, depth + 1) { return found }
            }
            return nil
        }
        return walk(axApp, 0)
    }

    // MARK: - AX 工具

    private static func attr(_ element: AXUIElement, _ name: String) -> Any? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else {
            return nil
        }
        return value
    }

    private static func string(_ element: AXUIElement, _ name: String) -> String {
        (attr(element, name) as? String) ?? ""
    }

    private static func children(_ element: AXUIElement) -> [AXUIElement] {
        (attr(element, kAXChildrenAttribute) as? [AXUIElement]) ?? []
    }

    private static func findElement(_ root: AXUIElement,
                                    role: String,
                                    description: String,
                                    maxDepth: Int = 60) -> AXUIElement? {
        var budget = 8000
        func walk(_ element: AXUIElement, _ depth: Int) -> AXUIElement? {
            if depth > maxDepth || budget <= 0 { return nil }
            budget -= 1
            if string(element, kAXRoleAttribute) == role,
               string(element, kAXDescriptionAttribute) == description {
                return element
            }
            for child in children(element) {
                if let found = walk(child, depth + 1) { return found }
            }
            return nil
        }
        return walk(root, 0)
    }
}
