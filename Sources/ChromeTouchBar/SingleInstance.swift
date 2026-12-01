import Darwin
import Foundation

/// 同一 Bundle ID 只允许一个进程。
///
/// 开机自启（launchd）和手动打开可能同时拉起 App，以前会出现两份进程：
/// 每份都会加一个菜单栏图标、注册一套 Touch Bar item，看起来就是图标出现两个。
/// 这里用一个进程级文件锁把后来的那份挡掉；进程退出时锁由内核自动释放，不会留下死锁。
enum SingleInstance {
    /// 必须一直持有，关掉 fd 就等于释放锁。
    private static var lockDescriptor: Int32 = -1

    /// 返回 false 表示已有实例在运行，调用方应直接退出。
    @discardableResult
    static func acquire() -> Bool {
        let bundleID = Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName
        let directory = ("~/Library/Application Support" as NSString).expandingTildeInPath
            + "/" + bundleID
        let lockPath = directory + "/instance.lock"

        try? FileManager.default.createDirectory(atPath: directory,
                                                 withIntermediateDirectories: true)

        // 锁文件建不出来时不要阻止正常启动，宁可回到以前的行为。
        let fd = Darwin.open(lockPath, O_CREAT | O_RDWR, 0o644)
        guard fd >= 0 else { return true }

        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            close(fd)
            return false
        }

        // 不要把锁继承给 launchctl 等子进程。
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        ftruncate(fd, 0)
        let pid = "\(getpid())\n"
        _ = pid.withCString { write(fd, $0, strlen($0)) }
        lockDescriptor = fd
        return true
    }
}
