import AppKit

// 顶层代码不是 MainActor 隔离的，但 main.swift 实际就跑在主线程上
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
