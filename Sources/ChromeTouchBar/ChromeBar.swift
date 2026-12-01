import AppKit
import QuartzCore
import Shim

// MARK: - 颜色与尺寸

private enum BarPalette {
    static let panel = NSColor(srgbRed: 0.035, green: 0.037, blue: 0.041, alpha: 1)
    static let deck = NSColor.white.withAlphaComponent(0.035)
    static let tile = NSColor.white.withAlphaComponent(0.055)
    static let tileBorder = NSColor.white.withAlphaComponent(0.11)
    static let track = NSColor.white.withAlphaComponent(0.10)

    static let brightness = NSColor(srgbRed: 1.00, green: 0.78, blue: 0.32, alpha: 1)
    static let volume = NSColor(srgbRed: 0.36, green: 0.78, blue: 1.00, alpha: 1)
    static let backlight = NSColor(srgbRed: 0.72, green: 0.64, blue: 1.00, alpha: 1)
    static let media = NSColor(srgbRed: 0.86, green: 0.88, blue: 0.93, alpha: 1)
    static let danger = NSColor(srgbRed: 1.00, green: 0.42, blue: 0.38, alpha: 1)

    static let text = NSColor.white.withAlphaComponent(0.93)
}

enum ChromeBarMetrics {
    static let height: CGFloat = 30
    static let fullWidth: CGFloat = 1004
    static let tileHeight: CGFloat = 26
    static let sidePadding: CGFloat = 12
    static let gap: CGFloat = 6
}

// MARK: - 动作

enum ControlAction {
    case brightnessDown
    case brightnessUp
    case volumeDown
    case volumeUp
    case mute
    case backlightDown
    case backlightUp
    case previous
    case playPause
    case next
}

enum ControlGroup {
    case brightness
    case volume
    case backlight
    case media

    var accent: NSColor {
        switch self {
        case .brightness: return BarPalette.brightness
        case .volume: return BarPalette.volume
        case .backlight: return BarPalette.backlight
        case .media: return BarPalette.media
        }
    }
}

struct ControlSpec {
    let action: ControlAction
    let titleZh: String
    let titleEn: String
    let symbol: String
    let group: ControlGroup
    let showsLevel: Bool

    var title: String { Text.t(titleZh, titleEn) }

    static func makeAll() -> [ControlSpec] {
        [
            ControlSpec(action: .brightnessDown,
                        titleZh: "亮度 −", titleEn: "Brightness −",
                        symbol: "sun.min", group: .brightness, showsLevel: true),
            ControlSpec(action: .brightnessUp,
                        titleZh: "亮度 +", titleEn: "Brightness +",
                        symbol: "sun.max.fill", group: .brightness, showsLevel: true),
            ControlSpec(action: .volumeDown,
                        titleZh: "音量 −", titleEn: "Volume −",
                        symbol: "speaker.wave.1.fill", group: .volume, showsLevel: true),
            ControlSpec(action: .volumeUp,
                        titleZh: "音量 +", titleEn: "Volume +",
                        symbol: "speaker.wave.3.fill", group: .volume, showsLevel: true),
            ControlSpec(action: .mute,
                        titleZh: "静音", titleEn: "Mute",
                        symbol: "speaker.slash", group: .volume, showsLevel: true),
            ControlSpec(action: .backlightDown,
                        titleZh: "背光 −", titleEn: "Backlight −",
                        symbol: "keyboard", group: .backlight, showsLevel: true),
            ControlSpec(action: .backlightUp,
                        titleZh: "背光 +", titleEn: "Backlight +",
                        symbol: "keyboard.fill", group: .backlight, showsLevel: true),
            ControlSpec(action: .previous,
                        titleZh: "上一首", titleEn: "Previous",
                        symbol: "backward.fill", group: .media, showsLevel: false),
            ControlSpec(action: .playPause,
                        titleZh: "播放/暂停", titleEn: "Play/Pause",
                        symbol: "playpause.fill", group: .media, showsLevel: false),
            ControlSpec(action: .next,
                        titleZh: "下一首", titleEn: "Next",
                        symbol: "forward.fill", group: .media, showsLevel: false),
        ]
    }
}

// MARK: - 单个按键

final class ControlTileView: NSView {
    let spec: ControlSpec
    var onTap: ((ControlAction) -> Void)?

    private let background = CALayer()
    private let iconLayer = CALayer()
    private let titleLayer = CATextLayer()
    private let levelTrack = CALayer()
    private let levelFill = CALayer()

    private var state: ControlState = .empty
    private var lastSymbol: String = ""
    private var lastAccent: NSColor = .clear
    private var lastTapAt = Date.distantPast

    init(spec: ControlSpec) {
        self.spec = spec
        super.init(frame: NSRect(x: 0, y: 0, width: 92, height: ChromeBarMetrics.tileHeight))
        wantsLayer = true
        layer?.masksToBounds = false

        background.cornerRadius = 8
        background.borderWidth = 1
        layer?.addSublayer(background)

        levelTrack.backgroundColor = BarPalette.track.cgColor
        levelTrack.cornerRadius = 1
        layer?.addSublayer(levelTrack)

        levelFill.cornerRadius = 1
        layer?.addSublayer(levelFill)

        iconLayer.contentsGravity = .resizeAspect
        iconLayer.contentsScale = 2
        iconLayer.magnificationFilter = .linear
        layer?.addSublayer(iconLayer)

        titleLayer.contentsScale = 2
        titleLayer.alignmentMode = .center
        titleLayer.truncationMode = .end
        titleLayer.isWrapped = false
        titleLayer.font = NSFont.systemFont(ofSize: 8.5, weight: .medium)
        titleLayer.fontSize = 8.5
        titleLayer.string = spec.title
        layer?.addSublayer(titleLayer)

        let tap = NSClickGestureRecognizer(target: self, action: #selector(handleTapGesture))
        tap.allowedTouchTypes = .direct
        addGestureRecognizer(tap)

        update(state: .empty, force: true)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { false }

    func update(state newState: ControlState, force: Bool = false) {
        let changed = newState != state
        state = newState
        guard force || changed else { return }

        let isMutedTile = spec.action == .mute && newState.muted
        let accent = isMutedTile ? BarPalette.danger : spec.group.accent

        background.backgroundColor = (isMutedTile
            ? BarPalette.danger.withAlphaComponent(0.16)
            : BarPalette.tile).cgColor
        background.borderColor = (isMutedTile
            ? BarPalette.danger.withAlphaComponent(0.55)
            : BarPalette.tileBorder).cgColor
        levelFill.backgroundColor = accent.cgColor
        titleLayer.string = currentTitle
        titleLayer.foregroundColor = (isMutedTile ? BarPalette.danger : BarPalette.text).cgColor

        let symbolName = currentSymbol
        if force || symbolName != lastSymbol || accent != lastAccent {
            lastSymbol = symbolName
            lastAccent = accent
            updateIcon(symbolName: symbolName, color: accent)
        }

        needsLayout = true
    }

    private var currentSymbol: String {
        if spec.action == .mute, state.muted {
            return "speaker.slash.fill"
        }
        return spec.symbol
    }

    private var currentTitle: String {
        if spec.action == .mute, state.muted {
            return Text.t("已静音", "Muted")
        }
        return spec.title
    }

    private var displayedLevel: Float {
        switch spec.group {
        case .brightness:
            return state.brightness
        case .volume:
            return state.muted ? 0 : state.volume
        case .backlight:
            return state.keyboardBrightness
        case .media:
            return 0
        }
    }

    private func updateIcon(symbolName: String, color: NSColor) {
        guard let base = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil) else {
            return
        }
        let config = NSImage.SymbolConfiguration(pointSize: 12.5, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        guard let image = base.withSymbolConfiguration(config) else { return }
        var rect = CGRect(origin: .zero, size: image.size)
        iconLayer.contents = image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }

    // MARK: 布局

    override func layout() {
        super.layout()
        background.frame = bounds
        background.cornerRadius = 8

        let iconSide: CGFloat = 12.5
        iconLayer.frame = CGRect(x: (bounds.width - iconSide) / 2,
                                 y: bounds.height - iconSide - 1,
                                 width: iconSide,
                                 height: iconSide)

        titleLayer.frame = CGRect(x: 3, y: 2.5, width: max(10, bounds.width - 6), height: 10)

        let barInset: CGFloat = 9
        let trackHeight: CGFloat = 1.8
        let trackWidth = max(0, bounds.width - barInset * 2)
        levelTrack.frame = CGRect(x: barInset, y: 0.9, width: trackWidth, height: trackHeight)
        levelTrack.isHidden = !spec.showsLevel
        levelFill.isHidden = !spec.showsLevel
        levelFill.frame = CGRect(x: barInset, y: 0.9,
                                 width: trackWidth * CGFloat(min(1, max(0, displayedLevel))),
                                 height: trackHeight)
    }

    func refreshLanguage() {
        titleLayer.string = currentTitle
        needsLayout = true
    }

    // MARK: 点击

    override func mouseDown(with event: NSEvent) {
        fireTap()
    }

    @objc private func handleTapGesture() {
        fireTap()
    }

    private func fireTap() {
        let now = Date()
        // Touch Bar 可能同时走 mouseDown 和手势，80ms 去重避免一次触摸调两档。
        guard now.timeIntervalSince(lastTapAt) > 0.08 else { return }
        lastTapAt = now

        let flash = CABasicAnimation(keyPath: "opacity")
        flash.fromValue = 1.0
        flash.toValue = 0.55
        flash.duration = 0.07
        flash.autoreverses = true
        layer?.add(flash, forKey: "press")

        let action = spec.action
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [weak self] in
            self?.onTap?(action)
        }
    }

    var debugSummary: String {
        "\(spec.action)/\(Int(bounds.width))"
    }
}

// MARK: - 整条控制条

final class ChromeBarView: NSView {
    var onAction: ((ControlAction) -> Void)?

    private let deck = CALayer()
    private let tiles: [ControlTileView]

    init(width: CGFloat) {
        tiles = ControlSpec.makeAll().map { ControlTileView(spec: $0) }
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: ChromeBarMetrics.height))
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        deck.cornerRadius = 11
        deck.backgroundColor = BarPalette.deck.cgColor
        deck.borderColor = NSColor.white.withAlphaComponent(0.055).cgColor
        deck.borderWidth = 1
        layer?.addSublayer(deck)

        for tile in tiles {
            tile.onTap = { [weak self] action in self?.onAction?(action) }
            addSubview(tile)
        }

        needsLayout = true
    }

    required init?(coder: NSCoder) { fatalError() }

    func update(state: ControlState) {
        for tile in tiles {
            tile.update(state: state)
        }
    }

    func refreshLanguage() {
        for tile in tiles {
            tile.refreshLanguage()
        }
    }

    override func layout() {
        super.layout()
        deck.frame = bounds.insetBy(dx: 3, dy: 1)
        deck.cornerRadius = 11

        let total = CGFloat(tiles.count)
        guard total > 0 else { return }
        let gap = ChromeBarMetrics.gap
        let usable = bounds.width - ChromeBarMetrics.sidePadding * 2 - gap * (total - 1)
        var tileWidth = floor(usable / total)
        tileWidth = min(tileWidth, 110)
        let totalWidth = tileWidth * total + gap * (total - 1)
        var x = (bounds.width - totalWidth) / 2
        let y = (bounds.height - ChromeBarMetrics.tileHeight) / 2

        for tile in tiles {
            tile.frame = NSRect(x: x, y: y, width: tileWidth, height: ChromeBarMetrics.tileHeight)
            tile.needsLayout = true
            x += tileWidth + gap
        }
    }

    var debugSummary: String {
        let list = tiles.map(\.debugSummary).joined(separator: " ")
        return "tiles=\(tiles.count) width=\(Int(bounds.width)) \(list)"
    }
}

// MARK: - Control Strip 入口

final class ChromeEntryView: NSView {
    private let label = CATextLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.white.withAlphaComponent(0.07).cgColor
        layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor
        layer?.borderWidth = 1
        layer?.cornerRadius = 9

        label.string = "CH"
        label.font = NSFont.systemFont(ofSize: 9.5, weight: .semibold)
        label.fontSize = 9.5
        label.alignmentMode = .center
        label.foregroundColor = BarPalette.brightness.withAlphaComponent(0.95).cgColor
        label.contentsScale = 2
        layer?.addSublayer(label)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        layer?.cornerRadius = 9
        label.frame = CGRect(x: 0, y: (bounds.height - 12) / 2, width: bounds.width, height: 12)
    }
}

// MARK: - 控制器

let chromeBarItemIdentifier = NSTouchBarItem.Identifier("com.longfei.chrome.touchbar")
let chromeEntryIdentifier = NSTouchBarItem.Identifier("com.longfei.chrome.touchbar.entry")

@MainActor
final class ChromeBarController: NSObject, NSTouchBarDelegate {
    private let bar = NSTouchBar()
    private let item = NSCustomTouchBarItem(identifier: chromeBarItemIdentifier)
    private let view = ChromeBarView(width: ChromeBarMetrics.fullWidth)
    private var entryItem: NSCustomTouchBarItem?
    private(set) var isPresented = false

    var onAction: ((ControlAction) -> Void)?

    func setup() {
        bar.delegate = self
        bar.defaultItemIdentifiers = [chromeBarItemIdentifier]
        item.view = view
        item.visibilityPriority = .high

        view.onAction = { [weak self] action in self?.onAction?(action) }

        let entry = NSCustomTouchBarItem(identifier: chromeEntryIdentifier)
        let entryView = ChromeEntryView(frame: NSRect(x: 0, y: 0, width: 46, height: 30))
        entry.view = entryView
        entry.visibilityPriority = .high
        _ = OCTBAddSystemTrayItem(entry)
        _ = OCTBSetControlStripPresence(chromeEntryIdentifier.rawValue, false)
        entryItem = entry

        _ = OCTBSetSystemModalCloseBox(false)
        Log.write("Chrome bar setup: trayAPI=\(OCTBHasSystemTrayAPI()) "
            + "displayBrightness=\(SystemControls.hasDisplayBrightnessAPI) "
            + "keyboardBacklight=\(SystemControls.hasKeyboardBrightnessAPI)")
    }

    func update(state: ControlState) {
        view.update(state: state)
    }

    func refreshLanguage() {
        view.refreshLanguage()
    }

    @discardableResult
    func present(force: Bool = false) -> Bool {
        if isPresented && !force { return true }
        if isPresented && force { dismiss() }
        guard entryItem != nil else { return false }

        _ = OCTBSetControlStripPresence(chromeEntryIdentifier.rawValue, true)
        let ok = OCTBPresentSystemModalTouchBar(bar, 1, chromeEntryIdentifier.rawValue)
        isPresented = ok
        Log.write("present ok=\(ok) width=\(Int(view.bounds.width))")
        return ok
    }

    func dismiss() {
        guard isPresented else { return }
        _ = OCTBMinimizeSystemModalTouchBar(bar)
        isPresented = false
        _ = OCTBSetControlStripPresence(chromeEntryIdentifier.rawValue, false)
        Log.write("dismiss")
    }

    func shutdown() {
        dismiss()
        if let entryItem {
            _ = OCTBRemoveSystemTrayItem(entryItem)
        }
        Log.write("Chrome bar shutdown")
    }

    var debugReport: String {
        "presented=\(isPresented) \(view.debugSummary)"
    }

    nonisolated func touchBar(_ touchBar: NSTouchBar,
                              makeItemForIdentifier identifier: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        MainActor.assumeIsolated {
            guard identifier == chromeBarItemIdentifier else { return nil }
            return item
        }
    }
}

// MARK: - 离屏预览

@MainActor
enum ChromeBarPreview {
    static func exportCurrent() {
        export(state: SystemControls.snapshot())
    }

    static func export(state: ControlState) {
        let width = ChromeBarMetrics.fullWidth
        let container = NSView(frame: NSRect(x: 0, y: 0, width: width, height: ChromeBarMetrics.height))
        container.wantsLayer = true
        container.layer?.backgroundColor = BarPalette.panel.cgColor

        let bar = ChromeBarView(width: width)
        bar.update(state: state)
        bar.frame = container.bounds
        container.addSubview(bar)
        container.layoutSubtreeIfNeeded()
        bar.layoutSubtreeIfNeeded()

        guard let rep = container.bitmapImageRepForCachingDisplay(in: container.bounds) else {
            Log.write("预览导出失败：无法创建位图")
            return
        }
        container.cacheDisplay(in: container.bounds, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else {
            Log.write("预览导出失败：PNG 编码失败")
            return
        }

        let url = URL(fileURLWithPath: ("~/Library/Logs" as NSString).expandingTildeInPath)
            .appendingPathComponent("chrome-touchbar-preview.png")
        do {
            try data.write(to: url)
            print(url.path)
            Log.write("预览: \(url.path)")
        } catch {
            Log.write("预览导出失败: \(error)")
        }
    }
}
