# OpenCode Touch Bar

A Touch Bar dashboard for [OpenCode](https://opencode.ai) on macOS. It shows every session
currently open in the front OpenCode window, with a live status and one-tap tab switching.

Only active while **OpenCode is frontmost**; switching to another app restores the normal Touch Bar.

```
┌────────────────────────────────────────────────────────────────────┐
│  ◔  重构 session 缓存层        ●  整理下周排课表      ○  检查构建   │
│     工作中 · my-app · 刚刚        未读 · notes · 6 分钟   待命 · ci  │
└────────────────────────────────────────────────────────────────────┘
```

## Features

- Shows the **tabs of the current OpenCode window**, in exactly the same left-to-right order.
  It does not show historical sessions.
- The active tab has a small white dot in the top-right corner.
- Three states:
  - **Working** — teal spinning arc + glow
  - **Unread** — orange filled dot + breathing glow (includes OpenCode's manual *Mark as unread*)
  - **Idle** — grey hollow ring (read, or a message waiting to be sent)
- Labels come from the first user message of each session; the project name is shown underneath.
- Multiple tabs from the same project get `#2`, `#3`, … by tab order.
- Click a tile to switch directly to that tab (`AXPress` on the tab's accessibility link).
- Clicking a tab marks it read (the active tab is also auto-marked read while you stay on it).
- Up to 10 tiles in full-width mode, 8 when keeping the Control Strip; extra tabs become `+N`.
- Optional customisation from the menu bar: max tabs, full width, launch at login, preview export.

## Requirements

- macOS 14 or later
- A MacBook Pro with a Touch Bar
- OpenCode desktop **2.4.x** (reads the local `drafts.sqlite` state)
- Swift 6 toolchain (Xcode Command Line Tools are enough)

## Build and run

```sh
git clone https://github.com/longfeiCA/touchbar-opencode.git
cd touchbar-opencode
./build.sh
open build/OpenCodeTouchBar.app
```

`build.sh` compiles the Swift package, assembles `build/OpenCodeTouchBar.app`, and ad-hoc signs it.
No developer certificate or disabled SIP is required.

## System settings

1. **Touch Bar display mode**
   System Settings → Keyboard → **Touch Bar Shows** → **App Controls With Control Strip** (or
   **App Controls**). The expanded Control Strip and function-key modes have no place for
   third-party content.

2. **Accessibility permission** (only needed for clicking)
   System Settings → Privacy & Security → Accessibility → enable `OpenCodeTouchBar`.
   Without it the dashboard still displays every tab and its status; clicking only brings OpenCode
   to the front. The app asks for permission on first launch and offers a menu item to open the
   settings page.

After rebuilding, the ad-hoc signature changes; macOS may require re-enabling the app in
Accessibility.

## Usage

The menu-bar terminal icon has:

| Item | Description |
| --- | --- |
| Live summary | `3 tabs · 1 working · 2 unread` |
| Max tabs | 6 / 8 / 10 (default 10) |
| Full width | Take the whole 1004 pt Touch Bar and temporarily hide the Control Strip. Off = keep the Control Strip and use 684 pt (max 8 tabs) |
| Enable click-to-switch | Accessibility status / open System Settings |
| Open OpenCode home | Focus OpenCode and show its home page |
| Export preview PNG | Render the current dashboard to `~/Library/Logs/oc-touchbar-preview.png` |
| Launch at login | Install/remove a LaunchAgent |
| Reconnect | Re-read `service.json` after OpenCode restarts |
| Open log | `~/Library/Logs/OpenCodeTouchBar.log` |
| Diagnostics | Log host window/frame info |
| Quit | Quit the helper |

## How it works

1. **Open tabs** are read read-only from OpenCode's local state database:

   `~/Library/Application Support/ai.opencode.desktop/drafts.sqlite`

   The `state` table contains `opencode.window.<uuid>.dat` / `tabs` (tab order),
   `tabs.info` (directory + `prompted`) and `tabs.recent` (active tab). This works without
   Accessibility permission and follows the most recently active OpenCode window.
2. **Session status** comes from the local OpenCode server (`~/.local/state/opencode/service.json`,
   Basic Auth against `/api/session` and `/api/session/active`). Unread is based on
   `time.idle > time.viewed`; OpenCode's client-side `notification.manual-unread` set is also
   merged in.
3. **Labels** are fetched once per tab from
   `GET /api/session/{id}/message?type=user&order=asc&limit=1`.
4. **Drawing** uses `NSTouchBar.presentSystemModalTouchBar` with a custom `NSTouchBarItem`
   containing a layer-backed dashboard. `placement: 1` spans the full 1004 pt and hides the
   Control Strip; leaving OpenCode calls `minimizeSystemModalTouchBar`.
5. **Clicking** finds the tab's accessibility link (`AXURL = oc://…/session/<id>`) and performs
   `AXPress`. This switches the real tab, not a guessed session.
6. **Active marker latency**: OpenCode writes `tabs.recent` about 0.5 s after a tab switch. The app
   uses a 200 ms read-only watcher for the white dot and updates optimistically on Touch Bar taps.
   The regular 1 s API poll never overrides the active marker, so the dot cannot bounce between tabs.

Everything stays on the machine: the only network request is to the local OpenCode server.

## Troubleshooting

- **Nothing appears**: confirm the Touch Bar display mode above. Check
  `~/Library/Logs/OpenCodeTouchBar.log` for `present ... ok=true`.
- **Clicking does nothing**: enable `OpenCodeTouchBar` in Accessibility. The display does not
  depend on this permission.
- **After a rebuild the click permission stopped working**: macOS treats the new ad-hoc signature
  as a new app; toggle the entry off/on in Accessibility.
- **No tabs / stale tabs**: make sure OpenCode desktop is running and has at least one tab open.
  If OpenCode changes its `drafts.sqlite` schema in a future major release, the log shows a
  `TabStore:` error.

## Limitations

- Only the current OpenCode window's tabs are shown; historical sessions are out of scope.
- The tab database schema is specific to OpenCode desktop 2.4.x.
- The Touch Bar cannot be wider than 1004 pt, so at most 10 tabs are shown; the rest are represented
  by `+N`.
- The remaining ~0.5 s white-dot latency for in-app switches is OpenCode's own persistence delay.

## License

MIT — see [LICENSE](LICENSE).

This project is not affiliated with OpenCode.
