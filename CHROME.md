# Chrome Touch Bar

While **Google Chrome is frontmost**, this helper replaces Chrome's Touch Bar with a full-width
system control bar: brightness, volume, mute, keyboard backlight, and media keys — all in one row.

![Chrome Touch Bar](docs/chrome-touchbar-zh.png)

![Chrome Touch Bar (English)](docs/chrome-touchbar-en.png)

---

## 中文

### 功能

Chrome 在前台时，整条 Touch Bar 变成 10 个控制键：

| 按键 | 作用 |
| --- | --- |
| 亮度 − / 亮度 + | 以 1/16 档调整内置屏幕亮度 |
| 音量 − / 音量 + | 以 1/16 档调整当前输出设备音量 |
| 静音 | 切换系统静音；静音时按键变红并显示带斜杠的扬声器 |
| 背光 − / 背光 + | 以 1/16 档调整键盘背光 |
| 上一首 / 播放·暂停 / 下一首 | 系统媒体键，控制 Chrome 里的视频、Music 等当前播放器 |

- 每个亮度、音量、背光按键底部有一条实时电平条，显示当前档位。
- 切到其他 App 会立即收起，恢复系统原来的 Touch Bar；切回 Chrome 会自动出现。
- 可以和 `OpenCodeTouchBar.app` 同时运行：各自只在自己负责的 App 前台时接管。
- 亮度、音量、静音、键盘背光**不需要辅助功能权限**。
- 上一首 / 播放·暂停 / 下一首通过系统媒体键实现，需要辅助功能权限。菜单里的
  **「启用媒体键（辅助功能权限）…」** 可以打开授权；不授权时前七个系统控制键仍然可用。

### 构建与运行

```sh
./build-chrome.sh
open build/ChromeTouchBar.app
```

`build-chrome.sh` 会编译 Swift Package、组装 `build/ChromeTouchBar.app` 并做 ad-hoc 签名。
不需要开发者证书，也不需要关闭 SIP。

菜单栏会出现一个地球图标，常用操作都在里面：预览 8 秒、语言（跟随系统 / 中文 / English）、
检查 Touch Bar 显示模式、启用媒体键、导出预览 PNG、开机自启（下次登录生效）、打开日志、
输出诊断、退出。

### 环境要求

1. macOS 14 或更高，带真实 Touch Bar 的 MacBook Pro。
2. **Touch Bar 显示模式**：系统设置 → 键盘 → **触摸栏显示** →
   **App 控件 + Control Strip**（或 **App 控件**）。
   「展开的 Control Strip」和「F1、F2 功能键」模式下第三方内容不会显示。
3. 菜单里的「检查 Touch Bar 显示模式…」会读出当前模式并给出提示。

### 预览

不切到 Chrome 也能看效果：

```sh
# 菜单栏图标 →「预览 8 秒」
# 或直接生成 PNG：
build/ChromeTouchBar.app/Contents/MacOS/ChromeTouchBar --preview --zh --full
open ~/Library/Logs/chrome-touchbar-preview.png
```

`--zh` / `--en` 切换预览语言，`--full` 把三条电平条拉满，`--muted` 预览静音态。

### 实现方式

- 用 `NSTouchBar.presentSystemModalTouchBar(placement: 1)` 占满 1004 pt，并临时隐藏右侧
  Control Strip；离开 Chrome 时 `minimizeSystemModalTouchBar` 收起。
- 亮度：私有 `DisplayServices` 的 `DisplayServicesGetBrightness` / `SetBrightness`。
- 键盘背光：私有 `CoreBrightness` 的 `KeyboardBrightnessClient`。
- 音量 / 静音：CoreAudio，按当前默认输出设备读写；没有硬件 mute 属性的设备会退回软件静音。
- 媒体键：发送 `NX_SYSDEFINED` 事件，由系统决定当前播放器，不直接控制某个 App。
  发事件需要辅助功能权限；授权只影响媒体键，不影响其他控制。
- 连续快速点按时，命令发出后 0.8 秒内用命令值作为 UI 状态，避免硬件回读滞后导致
  「点了两下只动一档」。

### 排障

- **什么都不显示**：先确认 Touch Bar 显示模式；看 `~/Library/Logs/ChromeTouchBar.log`
  是否有 `present ok=true`。用 `CGWindowList` 应该能看到 owner 为 `Chrome Touch Bar` 的
  `1004x30`、layer 1000 面板。
- **切走 Chrome 后还在**：确认前台 App 的 bundle id 是 `com.google.Chrome`
  （Beta / Dev / Canary 也已支持）；日志里有 `dismiss frontmost=...`。
- **键盘背光没变化**：如果系统开着自动键盘背光，可能会覆盖手动值；日志开头的
  `keyboardBacklight=true` 表示私有 API 可用。
- **媒体键没反应**：先看 `~/Library/Logs/ChromeTouchBar.log`。如果出现
  `media key ... skipped: accessibility not granted`，说明系统拒绝了权限检查。
  macOS 27 的权限位于「系统设置 → 隐私与安全性 → 系统与应用保护覆盖」：点列表下方
  的 **+** 添加 `ChromeTouchBar.app`；如果列表里已有旧条目，先移除再重新添加。
  旧版 macOS 在「辅助功能」里勾选 `ChromeTouchBar`。授权后重启 App。
  构建脚本已固定 designated requirement，之后重新编译不需要重复授权。
  亮度/音量/背光不需要这个权限。
- **打开「开机自启」后菜单栏出现两个地球图标**：旧版本会立刻 `launchctl load`，把 App 再
  启动一份。现在 App 用按 Bundle ID 的文件锁保证单实例，重复启动会自己退出；如果旧版本
  已经留下了一份多余进程，退出它一次即可。
- **构建时提示 Xcode 许可证**：脚本会自动退回 Command Line Tools；也可以手动
  `export DEVELOPER_DIR=/Library/Developer/CommandLineTools`。

### 限制

- 只控制内置屏幕亮度和内置键盘背光；外接显示器/外接键盘不在范围内。
- 部分 HDMI / 虚拟输出设备没有软件音量或静音，按键可能无效。
- 全宽模式会盖住 Chrome 自己的 Touch Bar 控件（后退、刷新等），这是有意为之。
- 依赖 macOS 私有框架；系统大版本升级后可能需要调整。

---

## English

While **Google Chrome is frontmost**, `ChromeTouchBar.app` presents a full-width system control bar:

- **Brightness − / +** (built-in display, 1/16 steps)
- **Volume − / +** (default output device, 1/16 steps)
- **Mute** (turns red with a slash icon when muted)
- **Keyboard backlight − / +** (built-in keyboard, 1/16 steps)
- **Previous / Play-Pause / Next** (system media keys)

Each brightness/volume/backlight key has a live level bar. Switching to another app dismisses the
bar immediately; switching back restores it. It can run alongside `OpenCodeTouchBar.app`; each helper
only takes over for its own app.

Brightness, volume, mute, and keyboard backlight need **no Accessibility permission**. Previous /
Play-Pause / Next are posted as system media keys and do require Accessibility; use
**Enable media keys (Accessibility)…** in the menu. The other seven keys keep working without it.

### Build and run

```sh
./build-chrome.sh
open build/ChromeTouchBar.app
```

The menu-bar globe contains: preview 8 seconds, language (System / 中文 / English), check Touch Bar
mode, enable media keys, export preview PNG, launch at login (takes effect at next login), open log,
diagnostics, quit.

### Touch Bar display mode

System Settings → Keyboard → **Touch Bar Shows** → **App Controls With Control Strip**
(or **App Controls**). Third-party content is not shown in the expanded Control Strip or
function-key modes.

### How it works

`NSTouchBar.presentSystemModalTouchBar` with `placement: 1` spans the full 1004 pt and temporarily
hides the Control Strip. Brightness uses the private `DisplayServices` framework, keyboard backlight
uses `CoreBrightness`'s `KeyboardBrightnessClient`, volume/mute use CoreAudio, and media keys are
posted as `NX_SYSDEFINED` events. A short 0.8 s command cache keeps rapid taps from reading a stale
hardware value.

### Troubleshooting

- Nothing appears: check the display mode and `~/Library/Logs/ChromeTouchBar.log` for
  `present ok=true`. `CGWindowList` should show a `1004x30` layer-1000 panel owned by
  `Chrome Touch Bar`.
- Bar stays after switching apps: the log should contain `dismiss frontmost=...`.
- Keyboard backlight does not move: automatic keyboard brightness may override it.
- Media keys do nothing: check `~/Library/Logs/ChromeTouchBar.log` for
  `media key ... skipped: accessibility not granted`. On macOS 27, open System Settings →
  Privacy & Security → System & App Protection Override, click **+** below the list, and add
  `ChromeTouchBar.app`; if an old entry is listed, remove it and add it again. On older macOS,
  enable `ChromeTouchBar` under Accessibility, then restart the app. The build script now pins
  the designated requirement, so future rebuilds keep the grant. Brightness/volume/backlight do
  not need this permission.
- Two menu-bar globes after enabling Launch at Login: older builds loaded the LaunchAgent
  immediately, starting a second copy. Current builds hold a per-bundle file lock and a duplicate
  launch exits on its own; quit any extra copy left over from an older build once.
- Xcode license error while building: the script falls back to Command Line Tools automatically.

MIT — see [LICENSE](LICENSE). Not affiliated with Google.
