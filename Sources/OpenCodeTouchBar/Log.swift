import Foundation

/// 日志写文件，方便在完全看不到 Touch Bar 的时候排查。
enum Log {
    static let url = URL(fileURLWithPath: ("~/Library/Logs/OpenCodeTouchBar.log" as NSString).expandingTildeInPath)
    private static let queue = DispatchQueue(label: "com.longfei.opencode-touchbar.log")
    private static let formatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    static func write(_ message: String) {
        let stamp = formatter.string(from: Date())
        let line = "[\(stamp)] \(message)\n"
        queue.async {
            let fm = FileManager.default
            try? fm.createDirectory(at: url.deletingLastPathComponent(),
                                    withIntermediateDirectories: true)
            if let handle = try? FileHandle(forWritingTo: url) {
                handle.seekToEndOfFile()
                handle.write(Data(line.utf8))
                try? handle.close()
            } else {
                try? Data(line.utf8).write(to: url)
            }
        }
    }
}
