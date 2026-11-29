import Foundation

/// OpenCode 的「Mark as unread」是纯客户端状态（notification.manual-unread）。
/// 用户从 Touch Bar 点开一个手动标记未读的 tab 后，我们在本地记一笔确认，
/// 让它立刻变成已读；如果之后 OpenCode 里又重新标记未读，会自动重新显示橙色。
@MainActor
final class ManualUnreadAck {
    static let shared = ManualUnreadAck()

    private let defaults = UserDefaults.standard
    private let ackKey = "manualUnreadAcknowledged"
    private let seenKey = "manualUnreadLastSeen"
    private var acknowledged: Set<String>
    private var lastSeen: Set<String>

    private init() {
        acknowledged = Set(defaults.stringArray(forKey: ackKey) ?? [])
        lastSeen = Set(defaults.stringArray(forKey: seenKey) ?? [])
    }

    /// 每次读到 OpenCode 的 manual-unread 集合时调用
    func apply(_ current: Set<String>) {
        let beforeAck = acknowledged
        let beforeSeen = lastSeen
        let newlyAdded = current.subtracting(lastSeen)
        acknowledged.subtract(newlyAdded)
        // 已经从 manual-unread 里移除的会话，不需要保留确认记录
        acknowledged.formIntersection(current)
        lastSeen = current
        if acknowledged != beforeAck || lastSeen != beforeSeen {
            save()
        }
    }

    func suppressed(in current: Set<String>) -> Set<String> {
        acknowledged.intersection(current)
    }

    func acknowledge(_ sessionID: String) {
        acknowledged.insert(sessionID)
        save()
    }

    private func save() {
        defaults.set(Array(acknowledged), forKey: ackKey)
        defaults.set(Array(lastSeen), forKey: seenKey)
    }
}
