import AppKit

MainActor.assumeIsolated {
    if CommandLine.arguments.contains("--preview") {
        if CommandLine.arguments.contains("--zh") { Text.language = .chinese }
        if CommandLine.arguments.contains("--en") { Text.language = .english }
        _ = NSApplication.shared
        var state = SystemControls.snapshot()
        if CommandLine.arguments.contains("--muted") {
            state.muted = true
            state.volume = 0
        }
        if CommandLine.arguments.contains("--full") {
            state.brightness = 0.8
            state.volume = 0.8
            state.keyboardBrightness = 0.9
        }
        ChromeBarPreview.export(state: state)
        exit(0)
    }

    // 开机自启 + 手动打开可能同时拉起两份；只让第一份继续运行。
    guard SingleInstance.acquire() else {
        Log.write("检测到已有实例在运行，退出重复启动")
        exit(0)
    }

    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
