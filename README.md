# OpenCode Touch Bar

[English](#english) · [中文](#中文)

A Touch Bar dashboard for [OpenCode](https://opencode.ai) on macOS. It shows every session
currently open in the front OpenCode window, with live status and one-tap tab switching.

> **Also in this repo:** [Chrome Touch Bar](CHROME.md) — a full-width system control bar
> (brightness, volume, mute, keyboard backlight, media keys) shown while Google Chrome is frontmost.

---

## English

Only active while **OpenCode is frontmost**; switching to another app restores the normal Touch Bar.
The app UI can be switched at runtime between **System / 中文 / English**.
If the menu-bar icon is hidden, press **control+option+O** to open the settings window.

```
┌──────────────────────────────────────────────────────────────────────┐
│  ◔  Refactor session cache        ●  Plan next week      ○  Check CI │
│     Working · my-app · just now      Unread · notes · 6 min   Idle · ci│
└──────────────────────────────────────────────────────────────────────┘
```

### Features

- Shows the **tabs of the current OpenCode window**, in exactly the same left-to-right order.
  Historical sessions are not shown.
- The active tab has a small white dot in the top-right corner.
- Three states:
  - **Working** — teal spinning arc + glow
  - **Unread** — orange filled dot + breathing glow (includes OpenCode's manual *Mark as unread*)
  - **Idle** — grey hollow ring (read, or a message waiting to be sent)
- Labels come from the first user message of each session; the project name is shown underneath.
- Multiple tabs from the same project get `#2`, `#3`, … by tab order.
- Click a tile to switch directly to that tab (`AXPress` on the tab's accessibility link).
- Clicking a tab marks it read; the active tab is also auto-marked read while you stay on it.
- Up to 10 tiles in full-width mode, 8 when keeping the Control Strip; extra tabs become `+N`.

### Switching language

No relaunch is needed:

1. Menu-bar icon → **Language** → **System / 中文 / English**, or
2. If the menu-bar icon is hidden, press **control+option+O** to open the settings window, then choose **Language**.

The choice applies immediately to the menu, Touch Bar status words, and alerts, and is remembered.

### Requirements

- macOS 14 or later
- A MacBook Pro with a Touch Bar
- OpenCode desktop **2.4.x** (reads the local `drafts.sqlite` state)
- Swift 6 toolchain (Xcode Command Line Tools are enough)

### Build and run

```sh
git clone https://github.com/longfeiCA/touchbar-opencode.git
cd touchbar-opencode
./build.sh
open build/OpenCodeTouchBar.app
```

`build.sh` compiles the Swift package, assembles `build/OpenCodeTouchBar.app`, and ad-hoc signs it.
No developer certificate or disabled SIP is required.

### System settings

1. **Touch Bar display mode**
   System Settings → Keyboard → **Touch Bar Shows** → **App Controls With Control Strip** (or
   **App Controls**). The expanded Control Strip and function-key modes have no place for
   third-party content.

2. **Accessibility permission** (only for clicking)
   System Settings → Privacy & Security → Accessibility → enable `OpenCodeTouchBar`.
   Without it the dashboard still displays every tab and its status; clicking only brings OpenCode
   to the front. The app asks once and offers a menu item to open the settings page.

After rebuilding, the ad-hoc signature changes; macOS may require re-enabling the app in
Accessibility.

### Menu

| Item | Description |
| --- | --- |
| Live summary | `3 tabs · 1 working · 2 unread` |
| Max tabs | 6 / 8 / 10 (default 10) |
| Full width | Use the whole 1004 pt Touch Bar and temporarily hide the Control Strip. Off = keep the Control Strip and use 684 pt (max 8 tabs) |
| Language | System / 中文 / English, applied immediately |
| Settings… (control+option+O) | Settings window: language, max tabs, full width, Accessibility |
| Enable click-to-switch | Accessibility status / open System Settings |
| Open OpenCode home | Focus OpenCode and show its home page |
| Export Touch Bar preview PNG | Render the current dashboard to `~/Library/Logs/oc-touchbar-preview.png` |
| Launch at login | Install/remove a LaunchAgent (takes effect at next login) |
| Reconnect | Re-read `service.json` after OpenCode restarts |
| Open log | `~/Library/Logs/OpenCodeTouchBar.log` |
| Write diagnostics | Log host window/frame info |
| Quit | Quit the helper |

### How it works

1. **Open tabs** are read read-only from OpenCode's local state database
   `~/Library/Application Support/ai.opencode.desktop/drafts.sqlite`
   (`opencode.window.<uuid>.dat` / `tabs`, `tabs.info`, `tabs.recent`).
   This needs no Accessibility permission and follows the most recently active window.
2. **Status** comes from the local OpenCode server (`~/.local/state/opencode/service.json`,
   Basic Auth against `/api/session` and `/api/session/active`). Unread is based on
   `time.idle > time.viewed`; the client-side `notification.manual-unread` set is also merged in.
3. **Labels** are fetched once per tab from
   `GET /api/session/{id}/message?type=user&order=asc&limit=1`.
4. **Drawing** uses `NSTouchBar.presentSystemModalTouchBar` with a custom `NSTouchBarItem`
   containing a layer-backed dashboard. `placement: 1` spans the full 1004 pt and hides the
   Control Strip; leaving OpenCode calls `minimizeSystemModalTouchBar`.
5. **Clicking** finds the tab's accessibility link (`AXURL = oc://…/session/<id>`) and performs
   `AXPress`, so it switches the real tab, not a guessed session.
6. **Active marker latency**: OpenCode writes `tabs.recent` about 0.5 s after a tab switch. A 200 ms
   read-only watcher moves the white dot, and Touch Bar taps update optimistically. The regular
   1 s API poll never overrides the active marker, so the dot cannot bounce between tabs.

Everything stays on the machine: the only network request is to the local OpenCode server.

### Troubleshooting

- **Nothing appears**: confirm the Touch Bar display mode above. Check
  `~/Library/Logs/OpenCodeTouchBar.log` for `present ... ok=true`.
- **Clicking does nothing**: enable `OpenCodeTouchBar` in Accessibility. Display does not depend
  on this permission.
- **After a rebuild the click permission stopped working**: macOS treats the new ad-hoc signature
  as a new app; toggle the entry off/on in Accessibility.
- **No tabs / stale tabs**: make sure OpenCode desktop is running with at least one tab open. If a
  future major release changes `drafts.sqlite`, the log shows a `TabStore:` error.
- **Two menu-bar icons after enabling Launch at Login**: older builds loaded the LaunchAgent
  immediately, which started a second copy. Current builds hold a per-bundle file lock and a
  duplicate launch exits on its own; quit any extra copy left over from an older build once.

### Limitations

- Only the current OpenCode window's tabs are shown; historical sessions are out of scope.
- The tab database schema is specific to OpenCode desktop 2.4.x.
- At most 10 tabs are shown; the rest are represented by `+N`.
- The remaining ~0.5 s white-dot latency for in-app switches is OpenCode's own persistence delay.

### License

MIT — see [LICENSE](LICENSE). This project is not affiliated with OpenCode.

---

## 中文

只有在 **OpenCode 位于前台** 时才接管 Touch Bar；切到别的 App 会立即恢复原样。
界面语言可在菜单里运行时切换：**跟随系统 / 中文 / English**。
如果菜单栏图标被系统隐藏，按 **control+option+O** 打开设置窗口。

```
┌──────────────────────────────────────────────────────────────────────┐
│  ◔  重构 session 缓存层         ●  整理下周排课表       ○  检查构建  │
│     工作中 · my-app · 刚刚          未读 · notes · 6 分钟   待命 · ci │
└──────────────────────────────────────────────────────────────────────┘
```

### 功能

- 显示 **当前 OpenCode 窗口里打开的 tab**，顺序与顶部 tab 栏从左到右完全一致；不显示历史会话。
- 当前正在看的 tab 右上角有一个小白点。
- 三种状态：
  - **工作中** — 青色旋转弧线 + 光晕
  - **未读** — 橙色实心圆点 + 呼吸光晕（包含 OpenCode 里手动 **Mark as unread**）
  - **待命** — 灰色空心圆环（已读，或消息未发送的待命状态）
- 第一行取该会话首条用户消息的短标签，第二行显示项目名。
- 同一项目开了多个 tab 时按 tab 顺序显示 `#2`、`#3`。
- 点击格子直接切到对应的 tab（对 tab 的可访问性链接执行 `AXPress`）。
- 点开 tab 会标记已读；停留在当前 tab 时，运行结束的未读也会自动标记已读。
- 全宽模式最多 10 格，保留 Control Strip 时最多 8 格；多出的用 `+N` 表示。

### 切换语言

不需要重启：

1. 菜单栏图标 → **语言 / Language** → **跟随系统 / 中文 / English**；或
2. 如果菜单栏图标被系统隐藏，按 **control+option+O** 打开设置窗口，再选择 **语言 / Language**。

选择会立即应用到菜单、Touch Bar 状态文字和提示框，并持久保存。

### 要求

- macOS 14 或更高
- 带 Touch Bar 的 MacBook Pro
- OpenCode 桌面版 **2.4.x**（读取本地 `drafts.sqlite` 状态）
- Swift 6 工具链（Xcode Command Line Tools 即可）

### 构建与运行

```sh
git clone https://github.com/longfeiCA/touchbar-opencode.git
cd touchbar-opencode
./build.sh
open build/OpenCodeTouchBar.app
```

`build.sh` 会编译 Swift Package、组装 `build/OpenCodeTouchBar.app` 并做 ad-hoc 签名。
不需要开发者证书，也不需要关闭 SIP。

### 系统设置

1. **Touch Bar 显示模式**
   系统设置 → 键盘 → **触摸栏显示** → **App 控件 + Control Strip**（或 **App 控件**）。
   「展开的 Control Strip」和「F1、F2 功能键」模式没有第三方内容的落脚点。

2. **辅助功能权限**（仅点击跳转需要）
   系统设置 → 隐私与安全性 → 辅助功能 → 勾选 `OpenCodeTouchBar`。
   没有权限时仍会正常显示所有 tab 和状态；点击只会把 OpenCode 切到前台。
   App 会在第一次启动时询问，并在菜单里提供打开设置页的入口。

重新编译后 ad-hoc 签名会变化，macOS 可能要求在辅助功能里重新勾选一次。

### 菜单

| 菜单项 | 说明 |
| --- | --- |
| 实时统计 | `打开 3 · 工作中 1 · 未读 2` |
| 最多显示会话 | 6 / 8 / 10（默认 10） |
| 全宽模式 | 占满 1004 pt 并临时隐藏 Control Strip；关闭后保留 Control Strip，使用 684 pt（最多 8 格） |
| 语言 / Language | 跟随系统 / 中文 / English，立即生效 |
| 设置…（control+option+O） | 设置窗口：语言、最多显示、全宽、辅助功能 |
| 启用点击跳转 | 显示辅助功能状态 / 打开系统设置 |
| 打开 OpenCode 首页 | 激活 OpenCode 并打开首页 |
| 导出 Touch Bar 预览 PNG | 把当前仪表盘渲染到 `~/Library/Logs/oc-touchbar-preview.png` |
| 开机自启 | 安装/移除 LaunchAgent（下次登录生效） |
| 重新连接 | OpenCode 重启后重新读取 `service.json` |
| 打开日志 | `~/Library/Logs/OpenCodeTouchBar.log` |
| 输出诊断信息 | 把宿主窗口/布局写进日志 |
| 退出 | 退出后台程序 |

### 实现方式

1. **打开的 tab** 以只读方式来自 OpenCode 的本地状态数据库
   `~/Library/Application Support/ai.opencode.desktop/drafts.sqlite`
   （`opencode.window.<uuid>.dat` / `tabs`、`tabs.info`、`tabs.recent`）。
   不需要辅助功能权限，并跟随最近使用的窗口。
2. **状态** 来自本地 OpenCode 服务（`~/.local/state/opencode/service.json`，Basic Auth 请求
   `/api/session` 和 `/api/session/active`）。未读按 `time.idle > time.viewed` 判断，
   并合并客户端状态 `notification.manual-unread`。
3. **标签** 每个 tab 只拉一次
   `GET /api/session/{id}/message?type=user&order=asc&limit=1`。
4. **绘制** 用 `NSTouchBar.presentSystemModalTouchBar` + 自定义 `NSTouchBarItem`，内部是
   `CALayer` 仪表盘。`placement: 1` 占满 1004 pt 并隐藏 Control Strip；离开 OpenCode 时调用
   `minimizeSystemModalTouchBar`。
5. **点击** 找到 tab 的可访问性链接（`AXURL = oc://…/session/<id>`）并执行 `AXPress`，
   直接切换真实 tab，不按标题或更新时间猜。
6. **白点延迟** OpenCode 切换 tab 后约 0.5 s 才把 `tabs.recent` 写回 SQLite。
   App 用 200ms 只读 watcher 移动白点，Touch Bar 点击时先乐观更新；1 秒的完整 API 轮询
   不会覆盖白点，因此不会在两个 tab 之间来回闪。

所有数据都留在本机：唯一的网络请求是连接本地 OpenCode 服务。

### 排障

- **什么都不显示**：确认上面的 Touch Bar 显示模式；看
  `~/Library/Logs/OpenCodeTouchBar.log` 里是否有 `present ... ok=true`。
- **点击没反应**：在辅助功能里勾选 `OpenCodeTouchBar`；显示本身不依赖该权限。
- **重新编译后点击失效**：新的 ad-hoc 签名会被 macOS 当成新 App，在辅助功能里关掉再打开一次。
- **没有 tab / tab 不更新**：确认 OpenCode 桌面版正在运行且至少打开了一个 tab。
  如果未来大版本改了 `drafts.sqlite` 表结构，日志里会出现 `TabStore:` 错误。
- **打开「开机自启」后菜单栏图标变成两个**：旧版本会立刻 `launchctl load`，把 App 再启动一份。
  现在 App 用按 Bundle ID 的文件锁保证单实例，重复启动会自己退出；如果旧版本已经留下了
  一份多余进程，退出它一次即可。

### 限制

- 只显示当前 OpenCode 窗口的 tab；历史会话不在范围内。
- tab 数据库结构针对 OpenCode 桌面版 2.4.x。
- 最多显示 10 个 tab，多出的用 `+N` 表示。
- App 内切换 tab 时约 0.5 秒的白点延迟来自 OpenCode 自己的状态落盘。

### 许可证

MIT，见 [LICENSE](LICENSE)。本项目与 OpenCode 官方无关。
