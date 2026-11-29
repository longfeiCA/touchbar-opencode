import Foundation
import SQLite3

/// 从 OpenCode 桌面版自己的 state 数据库里读「当前窗口打开的 tab」。
///
/// 表结构（v2.4.2 实测）：
///   state(name, key, value, updated_at)
///   name = opencode.window.<windowUUID>.dat
///   key  = tabs / tabs.info / tabs.recent
/// `tabs` 是按 tab 栏顺序排列的 JSON 数组，`tabs.recent` 是当前激活的 tab。
/// 这条路径不需要辅助功能权限，也不依赖 OpenCode 的历史会话列表。
enum TabStore {
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    private static var lastErrorAt = Date.distantPast
    private static var lastErrorMessage = ""

    static let databaseCandidates = [
        "~/Library/Application Support/ai.opencode.desktop/drafts.sqlite",
        "~/Library/Application Support/OpenCode/drafts.sqlite",
        "~/Library/Application Support/opencode/drafts.sqlite",
    ]

    static func load() -> OpenTabsSnapshot? {
        guard let path = databaseCandidates
            .map({ ($0 as NSString).expandingTildeInPath })
            .first(where: { FileManager.default.fileExists(atPath: $0) }) else {
            logError("找不到 OpenCode 的 drafts.sqlite")
            return nil
        }

        var handle: OpaquePointer?
        guard sqlite3_open_v2(path, &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK,
              let db = handle else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "open failed"
            sqlite3_close(handle)
            logError("打开 drafts.sqlite 失败: \(message)")
            return nil
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 120)

        guard let recentRows = query(db, """
            SELECT name, value FROM state
            WHERE key = 'tabs.recent' AND name LIKE 'opencode.window.%'
            ORDER BY updated_at DESC LIMIT 1
            """),
            let recentRow = recentRows.first,
            let windowName = recentRow["name"] else {
            logError("state 表里没有 tabs.recent")
            return nil
        }

        guard let tabRows = query(db,
                                  "SELECT value FROM state WHERE name = ? AND key = 'tabs'",
                                  [windowName]),
              let tabsJSON = tabRows.first?["value"] else {
            logError("窗口 \(windowName) 没有 tabs")
            return nil
        }

        let infoRows = query(db,
                             "SELECT value FROM state WHERE name = ? AND key = 'tabs.info'",
                             [windowName]) ?? []
        let infoJSON = infoRows.first?["value"] ?? "{}"

        // tabs.recent 的 value 形如 {"key":"sidecar\n/server/xxx/session/ses_..."}
        var activeSessionID: String?
        if let data = recentRow["value"]?.data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let key = object["key"] as? String {
            activeSessionID = sessionID(fromStateKey: key)
        }

        let info = parseInfo(infoJSON)
        let tabs = parseTabs(tabsJSON, info: info)

        var manuallyUnread: Set<String> = []
        if let rows = query(db, """
            SELECT value FROM state
            WHERE name = 'opencode.global.dat' AND key = 'notification.manual-unread'
            LIMIT 1
            """),
           let value = rows.first?["value"],
           let data = value.data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let sessions = object["sessions"] as? [String] {
            manuallyUnread = Set(sessions)
        }

        return OpenTabsSnapshot(tabs: tabs,
                                activeSessionID: activeSessionID,
                                manuallyUnread: manuallyUnread)
    }

    // MARK: - 解析

    private struct TabInfo {
        let directory: String?
        let prompted: Bool
    }

    private static func parseTabs(_ json: String, info: [String: TabInfo]) -> [OpenTab] {
        guard let data = json.data(using: .utf8),
              let array = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return []
        }
        var seen = Set<String>()
        var result: [OpenTab] = []
        for object in array {
            guard let type = object["type"] as? String, type == "session",
                  let sessionID = object["sessionId"] as? String,
                  sessionID.hasPrefix("ses_"),
                  seen.insert(sessionID).inserted else {
                continue
            }
            let tabInfo = info[sessionID]
            result.append(OpenTab(
                sessionID: sessionID,
                directory: tabInfo?.directory,
                prompted: tabInfo?.prompted ?? true
            ))
        }
        return result
    }

    private static func parseInfo(_ json: String) -> [String: TabInfo] {
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: [String: Any]] else {
            return [:]
        }
        var result: [String: TabInfo] = [:]
        for (key, value) in object {
            guard let sessionID = sessionID(fromStateKey: key) else { continue }
            let directory = value["directory"] as? String
            let prompted: Bool
            if let flag = value["prompted"] as? Bool {
                prompted = flag
            } else if let flag = value["prompted"] as? Int {
                prompted = flag != 0
            } else {
                prompted = true
            }
            result[sessionID] = TabInfo(directory: directory, prompted: prompted)
        }
        return result
    }

    /// "sidecar\n/server/xxx/session/<sessionID>" -> "<sessionID>"
    private static func sessionID(fromStateKey key: String) -> String? {
        guard let range = key.range(of: "/session/", options: .backwards) else { return nil }
        let rest = key[range.upperBound...]
        let id = rest.split(separator: "/").first.map(String.init) ?? String(rest)
        return id.hasPrefix("ses_") ? id : nil
    }

    // MARK: - SQLite

    private static func query(_ db: OpaquePointer, _ sql: String, _ binds: [String] = []) -> [[String: String]]? {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            logError("SQL prepare 失败: \(String(cString: sqlite3_errmsg(db)))")
            return nil
        }
        defer { sqlite3_finalize(statement) }

        for (index, value) in binds.enumerated() {
            sqlite3_bind_text(statement, Int32(index + 1), value, -1, transient)
        }

        var rows: [[String: String]] = []
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_ROW {
                var row: [String: String] = [:]
                for column in 0..<sqlite3_column_count(statement) {
                    let name = String(cString: sqlite3_column_name(statement, column))
                    let value = sqlite3_column_text(statement, column).map { String(cString: $0) } ?? ""
                    row[name] = value
                }
                rows.append(row)
            } else if step == SQLITE_DONE {
                return rows
            } else {
                logError("SQL step 失败: \(String(cString: sqlite3_errmsg(db)))")
                return nil
            }
        }
    }

    private static func logError(_ message: String) {
        let now = Date()
        guard message != lastErrorMessage || now.timeIntervalSince(lastErrorAt) > 30 else { return }
        lastErrorMessage = message
        lastErrorAt = now
        Log.write("TabStore: \(message)")
    }
}
