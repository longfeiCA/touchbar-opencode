import AppKit

// 顶层代码不是 MainActor 隔离的，但 main.swift 实际就跑在主线程上
MainActor.assumeIsolated {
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
