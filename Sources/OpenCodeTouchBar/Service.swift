import Foundation

// MARK: - OpenCode 服务定位

/// opencode 后台服务把监听地址和密码写在 service.json 里
struct ServiceInfo: Decodable {
    let url: String
    let password: String
}

enum ServiceLocator {
    static let candidates = [
        "~/.local/state/opencode/service.json",
        "~/.config/opencode/service.json",
    ]

    static func locate() -> ServiceInfo? {
        for path in candidates {
            let full = (path as NSString).expandingTildeInPath
            guard let data = FileManager.default.contents(atPath: full) else { continue }
            if let info = try? JSONDecoder().decode(ServiceInfo.self, from: data),
               let _ = URL(string: info.url) {
                return info
            }
        }
        return nil
    }
}

// MARK: - API 模型

struct SessionInfo: Decodable {
    struct TimeInfo: Decodable {
        let updated: Double
        let busy: Double?
        let idle: Double?
        let viewed: Double?
        let archived: Double?
    }

    struct LocationInfo: Decodable {
        let directory: String?
    }

    let id: String
    let parentID: String?
    let title: String?
    let time: TimeInfo
    let location: LocationInfo?
}

struct SessionsPage: Decodable {
    let data: [SessionInfo]
}

struct SessionResponse: Decodable {
    let data: SessionInfo
}

struct ActiveEntry: Decodable {
    let type: String
}

struct ActivePage: Decodable {
    let data: [String: ActiveEntry]
}

struct MessagePage: Decodable {
    struct Message: Decodable {
        struct Metadata: Decodable {
            let displayText: String?
        }

        let text: String?
        let metadata: Metadata?
    }

    let data: [Message]
}

// MARK: - 状态推导

enum SessionStatus: String {
    case working
    case unread
    case idle

    var word: String {
        switch self {
        case .working: return "工作中"
        case .unread: return "未读"
        case .idle: return "待命"
        }
    }

}

struct SessionStatusItem: Identifiable {
    let id: String
    let projectName: String
    let directory: String
    /// 当前窗口 tab 顺序里，同一个项目的第几个（从 1 开始）
    let ordinal: Int
    let status: SessionStatus
    let updated: Double
    let idle: Double?
    let busy: Double?
    let alias: String
    /// 当前窗口正在看的那个 tab
    let isActive: Bool

    /// Touch Bar 上第一行显示的文字
    var displayName: String {
        let trimmed = alias.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return projectName + (ordinal > 1 ? " #\(ordinal)" : "")
    }

    /// 第二行：项目名 + 状态
    var subtitle: String {
        projectName + (ordinal > 1 ? "#\(ordinal)" : "") + " · " + status.word
    }

    /// 距今多久（用于宽格子的第二行）
    func ageText(now: Double = Date().timeIntervalSince1970 * 1000) -> String {
        guard updated > 0 else { return "" }
        let stamp: Double
        switch status {
        case .working:
            stamp = busy ?? updated
        case .unread:
            stamp = idle ?? updated
        case .idle:
            stamp = updated
        }
        let seconds = max(0, now - stamp) / 1000
        switch seconds {
        case ..<60: return "刚刚"
        case ..<3600: return "\(Int(seconds / 60)) 分钟"
        case ..<86400: return "\(Int(seconds / 3600)) 小时"
        default: return "\(Int(seconds / 86400)) 天"
        }
    }
}

struct DashboardSnapshot {
    let items: [SessionStatusItem]
    /// 打开的 tab 超过显示上限时，没画出来的数量
    let overflow: Int
    let totalCount: Int
    let workingCount: Int
    let unreadCount: Int

    static let empty = DashboardSnapshot(items: [], overflow: 0, totalCount: 0,
                                        workingCount: 0, unreadCount: 0)

    /// 点 Touch Bar 后先把白点移过去，不等下一轮 SQLite/API 轮询
    func withActive(_ sessionID: String) -> DashboardSnapshot {
        let updated = items.map { item in
            item.copy(isActive: item.id == sessionID)
        }
        return DashboardSnapshot(items: updated,
                                 overflow: overflow,
                                 totalCount: totalCount,
                                 workingCount: workingCount,
                                 unreadCount: unreadCount)
    }

    /// 点击时乐观地把目标 tab 标成当前 + 已读（如果原来是未读）
    func optimisticTap(_ sessionID: String) -> DashboardSnapshot {
        let updated = items.map { item -> SessionStatusItem in
            let active = item.id == sessionID
            let status: SessionStatus = active && item.status == .unread ? .idle : item.status
            return item.copy(isActive: active, status: status)
        }
        return DashboardSnapshot(items: updated,
                                 overflow: overflow,
                                 totalCount: totalCount,
                                 workingCount: updated.filter { $0.status == .working }.count,
                                 unreadCount: updated.filter { $0.status == .unread }.count)
    }
}

extension SessionStatusItem {
    func copy(isActive: Bool? = nil, status: SessionStatus? = nil) -> SessionStatusItem {
        SessionStatusItem(
            id: id,
            projectName: projectName,
            directory: directory,
            ordinal: ordinal,
            status: status ?? self.status,
            updated: updated,
            idle: idle,
            busy: busy,
            alias: alias,
            isActive: isActive ?? self.isActive
        )
    }
}

// MARK: - 打开的 tab（来自 OpenCode 的本地 state 数据库）

struct OpenTab {
    let sessionID: String
    let directory: String?
    let prompted: Bool
}

struct OpenTabsSnapshot {
    let tabs: [OpenTab]
    let activeSessionID: String?
    /// OpenCode 自己「Mark as unread」的本地状态（notification.manual-unread）
    let manuallyUnread: Set<String>
}

// MARK: - HTTP 客户端

enum ClientError: Error {
    case noService
    case badResponse(Int)
}

final class ServiceClient {
    private struct CachedSession {
        let info: SessionInfo
        let at: Date
    }

    private var info: ServiceInfo?
    private let session: URLSession
    private var aliasCache: [String: String] = [:]
    private var sessionCache: [String: CachedSession] = [:]

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 2
        config.timeoutIntervalForResource = 3
        config.httpMaximumConnectionsPerHost = 4
        session = URLSession(configuration: config)
    }

    func reloadEndpoint() -> Bool {
        guard let latest = ServiceLocator.locate() else { return false }
        info = latest
        return true
    }

    private var authHeader: String? {
        guard let info else { return nil }
        return "Basic " + Data("opencode:\(info.password)".utf8).base64EncodedString()
    }

    private func get<T: Decodable>(_ path: String, as type: T.Type) async throws -> T {
        guard let info, let url = URL(string: info.url + path), let authHeader else {
            throw ClientError.noService
        }
        var request = URLRequest(url: url)
        request.setValue(authHeader, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw ClientError.noService }
        guard http.statusCode == 200 else { throw ClientError.badResponse(http.statusCode) }
        return try JSONDecoder().decode(T.self, from: data)
    }

    // MARK: 快照

    /// 只读取当前窗口打开的 tab，按 tab 顺序拼出仪表盘。
    func loadDashboard(tabs: [OpenTab],
                       activeSessionID: String?,
                       maxVisible: Int,
                       manuallyUnread: Set<String> = [],
                       suppressedManualUnread: Set<String> = []) async throws -> DashboardSnapshot {
        if info == nil, !reloadEndpoint() { throw ClientError.noService }

        async let sessionsTask = get("/api/session", as: SessionsPage.self)
        async let activeTask = get("/api/session/active", as: ActivePage.self)
        let (page, active) = try await (sessionsTask, activeTask)

        var sessionsByID: [String: SessionInfo] = [:]
        for session in page.data { sessionsByID[session.id] = session }

        // tab 可能是很久以前打开的，不在最近 50 条里；按 id 单独补
        for tab in tabs where sessionsByID[tab.sessionID] == nil {
            if let cached = sessionCache[tab.sessionID], Date().timeIntervalSince(cached.at) < 15 {
                sessionsByID[tab.sessionID] = cached.info
                continue
            }
            if let fetched = await fetchSession(tab.sessionID) {
                sessionsByID[tab.sessionID] = fetched
                sessionCache[tab.sessionID] = CachedSession(info: fetched, at: Date())
            }
        }

        let now = Date().timeIntervalSince1970 * 1000
        var projectCounts: [String: Int] = [:]
        var base: [SessionStatusItem] = []

        for tab in tabs {
            let session = sessionsByID[tab.sessionID]
            let directory = tab.directory ?? session?.location?.directory ?? ""
            let project = Self.projectName(for: directory)
            projectCounts[project, default: 0] += 1
            let ordinal = projectCounts[project] ?? 1
            let running = active.data[tab.sessionID]?.type == "running"
            var status = session.map { Self.status(for: $0, running: running, now: now) } ?? .idle
            // OpenCode 自己的「Mark as unread」优先；用户点了 Touch Bar 上的格子后本地确认掉
            if manuallyUnread.contains(tab.sessionID),
               !suppressedManualUnread.contains(tab.sessionID),
               status != .working {
                status = .unread
            }

            let title = Self.usableTitle(session?.title)
            if let title { aliasCache[tab.sessionID] = title }
            var alias = aliasCache[tab.sessionID] ?? ""
            if alias.isEmpty, !tab.prompted {
                alias = "新会话"
            }

            base.append(SessionStatusItem(
                id: tab.sessionID,
                projectName: project,
                directory: directory,
                ordinal: ordinal,
                status: status,
                updated: session?.time.updated ?? 0,
                idle: session?.time.idle,
                busy: session?.time.busy,
                alias: alias,
                isActive: tab.sessionID == activeSessionID
            ))
        }

        let capacity = max(1, min(10, maxVisible))
        var visible = base
        var overflow = 0
        if base.count > capacity {
            let shown = max(0, capacity - 1)
            visible = Array(base.prefix(shown))
            overflow = base.count - shown
        }

        // 首次看到某个 tab 时补一条「首条用户消息」做标签，之后走缓存
        let started = Date()
        for item in visible where aliasCache[item.id] == nil && item.alias != "新会话" {
            if Date().timeIntervalSince(started) > 1.5 { break }
            if let alias = await fetchAlias(item.id), !alias.isEmpty {
                aliasCache[item.id] = alias
            }
        }
        visible = visible.map { item in
            guard let cached = aliasCache[item.id], !cached.isEmpty else { return item }
            return SessionStatusItem(
                id: item.id,
                projectName: item.projectName,
                directory: item.directory,
                ordinal: item.ordinal,
                status: item.status,
                updated: item.updated,
                idle: item.idle,
                busy: item.busy,
                alias: cached,
                isActive: item.isActive
            )
        }

        return DashboardSnapshot(
            items: visible,
            overflow: overflow,
            totalCount: base.count,
            workingCount: base.filter { $0.status == .working }.count,
            unreadCount: base.filter { $0.status == .unread }.count
        )
    }

    private func fetchSession(_ sessionID: String) async -> SessionInfo? {
        try? await get("/api/session/\(sessionID)", as: SessionResponse.self).data
    }

    // MARK: 首条用户消息 → 短标签

    private func fetchAlias(_ sessionID: String) async -> String? {
        guard let info,
              var components = URLComponents(string: info.url + "/api/session/\(sessionID)/message") else {
            return nil
        }
        components.queryItems = [
            URLQueryItem(name: "type", value: "user"),
            URLQueryItem(name: "order", value: "asc"),
            URLQueryItem(name: "limit", value: "1"),
        ]
        guard let url = components.url, let authHeader else { return nil }
        var request = URLRequest(url: url)
        request.setValue(authHeader, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse, http.statusCode == 200,
              let page = try? JSONDecoder().decode(MessagePage.self, from: data),
              let message = page.data.first else {
            return nil
        }
        let raw = message.metadata?.displayText ?? message.text ?? ""
        let alias = Self.cleanAlias(raw)
        return alias.isEmpty ? nil : alias
    }

    static func cleanAlias(_ raw: String) -> String {
        var text = raw.replacingOccurrences(of: "\r", with: "\n")
        if let firstLine = text.split(separator: "\n", omittingEmptySubsequences: true).first {
            text = String(firstLine)
        }
        text = text.replacingOccurrences(of: "`", with: "")
        text = text.replacingOccurrences(of: "**", with: "")
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while let first = text.first, "-*•·>#".contains(first) {
            text.removeFirst()
            text = text.trimmingCharacters(in: .whitespaces)
        }

        let prefixes = [
            "请帮我", "可以帮我", "能不能", "可不可以", "麻烦你", "麻烦", "帮我", "请", "我想", "我想要", "需要你",
            "please help me", "could you", "can you", "would you", "please", "help me", "i'd like to", "i want to",
        ].sorted { $0.count > $1.count }
        for prefix in prefixes {
            if text.lowercased().hasPrefix(prefix.lowercased()) {
                let rest = String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
                if rest.count >= 6 {
                    text = rest
                    break
                }
            }
        }

        text = text.replacingOccurrences(of: "  ", with: " ")
        if text.count > 36 { text = String(text.prefix(36)) }
        return text
    }

    static func usableTitle(_ title: String?) -> String? {
        guard let title = title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else {
            return nil
        }
        if title.lowercased().hasPrefix("new session") { return nil }
        return title
    }

    static func projectName(for directory: String) -> String {
        var dir = directory
        while dir.count > 1, dir.hasSuffix("/") { dir.removeLast() }
        guard !dir.isEmpty else { return "—" }
        let name = (dir as NSString).lastPathComponent
        return name.isEmpty ? dir : name
    }

    static func status(for s: SessionInfo, running: Bool, now: Double) -> SessionStatus {
        if running { return .working }
        // OpenCode 的已读是按「idle 转换」记的：看完一次运行后 viewed 会等于 idle。
        // updated 会因为元数据/草稿变化而更新，不能拿它判断未读。
        guard let idle = s.time.idle else { return .idle }
        // 太旧的未读不再占用注意力
        guard now - idle < 24 * 3600 * 1000 else { return .idle }
        if let viewed = s.time.viewed {
            return idle > viewed + 500 ? .unread : .idle
        }
        return .unread
    }

    // MARK: 标记已读（备用）

    func markViewed(_ item: SessionStatusItem) async {
        guard let info, let url = URL(string: info.url + "/api/session/\(item.id)/view") else { return }
        var request = URLRequest(url: url)
        guard let authHeader else { return }
        request.httpMethod = "POST"
        request.setValue(authHeader, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let idle = item.idle ?? (Date().timeIntervalSince1970 * 1000)
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["idle": idle])
        _ = try? await session.data(for: request)
    }
}
