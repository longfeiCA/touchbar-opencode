import AppKit
import QuartzCore
import Shim

// MARK: - 颜色

private enum Palette {
    static let teal = NSColor(srgbRed: 0.20, green: 0.84, blue: 0.78, alpha: 1)
    static let orange = NSColor(srgbRed: 1.00, green: 0.64, blue: 0.24, alpha: 1)
    static let idle = NSColor(srgbRed: 0.62, green: 0.64, blue: 0.68, alpha: 1)
    static let text = NSColor.white.withAlphaComponent(0.94)
    static let muted = NSColor.white.withAlphaComponent(0.52)

    static func accent(_ status: SessionStatus) -> NSColor {
        switch status {
        case .working: return teal
        case .unread: return orange
        case .idle: return idle
        }
    }
}

// MARK: - 尺寸

enum DashboardMetrics {
    static let height: CGFloat = 30
    /// 整条物理 Touch Bar 的应用区宽度
    static let fullWidth: CGFloat = 1004
    /// 保留右侧 Control Strip 时的可用宽度
    static let narrowWidth: CGFloat = 684

    static func width(fullWidth: Bool) -> CGFloat {
        fullWidth ? Self.fullWidth : narrowWidth
    }

    static func capacity(fullWidth: Bool, maxRequested: Int) -> Int {
        min(maxRequested, fullWidth ? 10 : 8)
    }
}

// MARK: - 单个会话格子

final class SessionTileView: NSView {
    static let tileHeight: CGFloat = 26

    private let background = CALayer()
    private let halo = CAShapeLayer()
    private let ring = CAShapeLayer()
    private let dot = CAShapeLayer()
    private let titleLayer = CATextLayer()
    private let subtitleLayer = CATextLayer()
    private let activeDot = CALayer()

    private(set) var item: SessionStatusItem
    private(set) var status: SessionStatus
    private var sizeClass: TileSizeClass = .compact
    private var animating = true
    private var lastTitle: String = ""
    private var lastSubtitle: String = ""

    var onTap: ((SessionStatusItem) -> Void)?

    enum TileSizeClass {
        case large, medium, compact

        static func resolve(width: CGFloat) -> TileSizeClass {
            if width >= 150 { return .large }
            if width >= 104 { return .medium }
            return .compact
        }

        var disc: CGFloat {
            switch self {
            case .large: return 18
            case .medium: return 15
            case .compact: return 12
            }
        }

        var leading: CGFloat {
            switch self {
            case .large: return 11
            case .medium: return 9
            case .compact: return 7
            }
        }

        var textGap: CGFloat {
            switch self {
            case .large: return 9
            case .medium: return 7
            case .compact: return 5
            }
        }

        var titleFont: CGFloat {
            switch self {
            case .large: return 10.5
            case .medium: return 9.5
            case .compact: return 9
            }
        }

        var subtitleFont: CGFloat {
            switch self {
            case .large: return 8
            case .medium: return 7.5
            case .compact: return 7.5
            }
        }

        var trailing: CGFloat {
            switch self {
            case .large: return 11
            case .medium: return 8
            case .compact: return 7
            }
        }
    }

    init(item: SessionStatusItem) {
        self.item = item
        self.status = item.status
        super.init(frame: NSRect(x: 0, y: 0, width: 120, height: Self.tileHeight))
        wantsLayer = true
        layer?.masksToBounds = false

        background.cornerRadius = 9
        background.borderWidth = 1
        layer?.addSublayer(background)

        halo.fillColor = NSColor.clear.cgColor
        halo.opacity = 0
        layer?.addSublayer(halo)

        ring.fillColor = NSColor.clear.cgColor
        ring.lineWidth = 2
        ring.lineCap = .round
        layer?.addSublayer(ring)

        dot.fillColor = NSColor.clear.cgColor
        layer?.addSublayer(dot)

        for text in [titleLayer, subtitleLayer] {
            text.contentsScale = 2
            text.alignmentMode = .left
            text.truncationMode = .end
            text.isWrapped = false
            layer?.addSublayer(text)
        }

        activeDot.bounds = CGRect(x: 0, y: 0, width: 4, height: 4)
        activeDot.cornerRadius = 2
        activeDot.backgroundColor = NSColor.white.withAlphaComponent(0.9).cgColor
        activeDot.shadowColor = NSColor.white.cgColor
        activeDot.shadowRadius = 3
        activeDot.shadowOpacity = 0.5
        activeDot.shadowOffset = .zero
        activeDot.isHidden = !item.isActive
        layer?.addSublayer(activeDot)

        needsLayout = true
        apply(status: item.status, force: true)

        let tap = NSClickGestureRecognizer(target: self, action: #selector(handleTapGesture))
        tap.allowedTouchTypes = .direct
        addGestureRecognizer(tap)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { false }

    func configure(item newItem: SessionStatusItem) {
        item = newItem
        needsLayout = true
        activeDot.isHidden = !newItem.isActive
        // 先切状态，再刷新文字：副标题颜色取自 status，顺序反了会继续用旧颜色
        apply(status: newItem.status)
        updateTexts(force: true)
    }

    func setAnimating(_ on: Bool) {
        guard animating != on else { return }
        animating = on
        apply(status: status, force: true)
    }

    func refreshLanguage() {
        updateTexts(force: true)
    }

    // MARK: 布局

    override func layout() {
        super.layout()
        sizeClass = TileSizeClass.resolve(width: bounds.width)
        background.frame = bounds
        background.cornerRadius = 9

        let d = sizeClass.disc
        let center = CGPoint(x: sizeClass.leading + d / 2, y: bounds.midY)

        halo.bounds = CGRect(x: 0, y: 0, width: d + 5, height: d + 5)
        halo.position = center
        halo.path = CGPath(ellipseIn: halo.bounds, transform: nil)

        // bounds 必须是 (0,0,d,d)，位置只由 position 决定；否则圆环会相对圆点偏移
        ring.bounds = CGRect(x: 0, y: 0, width: d, height: d)
        ring.position = center
        ring.path = CGPath(ellipseIn: CGRect(x: 0, y: 0, width: d, height: d).insetBy(dx: 1, dy: 1),
                           transform: nil)

        let dotSide = max(4, d * 0.48)
        dot.bounds = CGRect(x: 0, y: 0, width: dotSide, height: dotSide)
        dot.position = center
        dot.path = CGPath(ellipseIn: dot.bounds, transform: nil)

        let textX = center.x + d / 2 + sizeClass.textGap
        let textW = max(10, bounds.width - textX - sizeClass.trailing)
        let titleH = ceil(sizeClass.titleFont * 1.28)
        let subtitleH = ceil(sizeClass.subtitleFont * 1.35)
        let gap: CGFloat = 0.5
        let totalH = titleH + subtitleH + gap
        let top = (bounds.height + totalH) / 2
        titleLayer.frame = CGRect(x: textX, y: top - titleH, width: textW, height: titleH)
        subtitleLayer.frame = CGRect(x: textX, y: top - titleH - gap - subtitleH,
                                     width: textW, height: subtitleH)
        activeDot.position = CGPoint(x: bounds.width - 9, y: bounds.height - 8)

        updateTexts()
        apply(status: status, force: false)
    }

    private func updateTexts(force: Bool = false) {
        let title = item.displayName
        let subtitle: String
        switch sizeClass {
        case .large, .medium:
            let age = item.ageText()
            subtitle = item.subtitle + (age.isEmpty ? "" : " · " + age)
        case .compact:
            // 状态放在最前面，窄格子截断时也不会把「工作中/未读/待命」吃掉
            subtitle = L10n.statusWord(item.status, compact: true) + " · " + item.projectName
                + (item.ordinal > 1 ? "#\(item.ordinal)" : "")
        }

        let titleFont = Self.font(sizeClass.titleFont, weight: .medium)
        let subtitleFont = Self.font(sizeClass.subtitleFont, weight: .regular)
        let titleWidth = max(10, titleLayer.frame.width)
        let subtitleWidth = max(10, subtitleLayer.frame.width)

        let fittedTitle = Self.fit(title, font: titleFont, width: titleWidth)
        let fittedSubtitle = Self.fit(subtitle, font: subtitleFont, width: subtitleWidth)

        if force || fittedTitle != lastTitle || titleLayer.string == nil {
            titleLayer.string = NSAttributedString(string: fittedTitle, attributes: [
                .font: titleFont,
                .foregroundColor: Palette.text,
            ])
            lastTitle = fittedTitle
        }
        if force || fittedSubtitle != lastSubtitle || subtitleLayer.string == nil {
            subtitleLayer.string = NSAttributedString(string: fittedSubtitle, attributes: [
                .font: subtitleFont,
                .foregroundColor: Palette.accent(status).withAlphaComponent(0.86),
            ])
            lastSubtitle = fittedSubtitle
        }
    }

    private static func font(_ size: CGFloat, weight: NSFont.Weight) -> NSFont {
        NSFont.systemFont(ofSize: size, weight: weight)
    }

    /// CATextLayer 对「带属性的长文本 + truncation」在部分系统上会整行不画，
    /// 所以自己按像素宽度截断，保证第一行一定可见。
    static func fit(_ text: String, font: NSFont, width: CGFloat) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, width > 8 else { return "" }
        let attributes: [NSAttributedString.Key: Any] = [.font: font]
        if (trimmed as NSString).size(withAttributes: attributes).width <= width {
            return trimmed
        }
        var low = 0
        var high = trimmed.count
        while low < high {
            let mid = (low + high + 1) / 2
            let candidate = String(trimmed.prefix(mid)) + "…"
            let candidateWidth = (candidate as NSString).size(withAttributes: attributes).width
            if candidateWidth <= width {
                low = mid
            } else {
                high = mid - 1
            }
        }
        if low <= 0 { return "" }
        return String(trimmed.prefix(low)) + "…"
    }

    // MARK: 状态外观

    func apply(status newStatus: SessionStatus, force: Bool = false) {
        if !force, newStatus == status {
            return
        }
        status = newStatus
        ring.removeAllAnimations()
        dot.removeAllAnimations()
        halo.removeAllAnimations()
        ring.strokeEnd = 1
        ring.opacity = 1
        dot.opacity = 1
        halo.opacity = 0

        let accent = Palette.accent(newStatus)

        switch newStatus {
        case .working:
            background.backgroundColor = accent.withAlphaComponent(0.11).cgColor
            background.borderColor = accent.withAlphaComponent(0.34).cgColor
            background.borderWidth = 1
            ring.strokeColor = accent.cgColor
            ring.opacity = 0.95
            ring.strokeEnd = 0.3
            dot.fillColor = accent.withAlphaComponent(0.85).cgColor
            halo.fillColor = accent.withAlphaComponent(0.16).cgColor
            halo.opacity = 0.7

            if animating {
                let spin = CABasicAnimation(keyPath: "transform.rotation.z")
                spin.fromValue = 0
                spin.toValue = Double.pi * 2
                spin.duration = 1.05
                spin.repeatCount = .infinity
                spin.isRemovedOnCompletion = false
                ring.add(spin, forKey: "spin")

                let haloPulse = CABasicAnimation(keyPath: "opacity")
                haloPulse.fromValue = 0.35
                haloPulse.toValue = 0.85
                haloPulse.duration = 1.35
                haloPulse.autoreverses = true
                haloPulse.repeatCount = .infinity
                haloPulse.isRemovedOnCompletion = false
                halo.add(haloPulse, forKey: "halo")
            }

        case .unread:
            background.backgroundColor = accent.withAlphaComponent(0.13).cgColor
            background.borderColor = accent.withAlphaComponent(0.46).cgColor
            background.borderWidth = 1
            ring.strokeColor = accent.withAlphaComponent(0.55).cgColor
            ring.opacity = 0.75
            dot.fillColor = accent.cgColor
            halo.fillColor = accent.withAlphaComponent(0.22).cgColor
            halo.opacity = 0.55

            if animating {
                let dotPulse = CABasicAnimation(keyPath: "opacity")
                dotPulse.fromValue = 1
                dotPulse.toValue = 0.45
                dotPulse.duration = 1.0
                dotPulse.autoreverses = true
                dotPulse.repeatCount = .infinity
                dotPulse.isRemovedOnCompletion = false
                dot.add(dotPulse, forKey: "dot")

                let haloPulse = CABasicAnimation(keyPath: "opacity")
                haloPulse.fromValue = 0.15
                haloPulse.toValue = 0.8
                haloPulse.duration = 1.0
                haloPulse.autoreverses = true
                haloPulse.repeatCount = .infinity
                haloPulse.isRemovedOnCompletion = false
                halo.add(haloPulse, forKey: "halo")
            }

        case .idle:
            background.backgroundColor = NSColor.white.withAlphaComponent(0.055).cgColor
            background.borderColor = NSColor.white.withAlphaComponent(0.11).cgColor
            background.borderWidth = 1
            ring.strokeColor = NSColor.white.withAlphaComponent(0.34).cgColor
            ring.opacity = 0.85
            dot.fillColor = Palette.idle.withAlphaComponent(0.32).cgColor
            halo.opacity = 0
        }
    }

    // MARK: 点击

    override func mouseDown(with event: NSEvent) {
        fireTap()
    }

    @objc private func handleTapGesture() {
        fireTap()
    }

    private func fireTap() {
        flash()
        let tappedItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self] in
            self?.onTap?(tappedItem)
        }
    }

    private func flash() {
        let flash = CABasicAnimation(keyPath: "opacity")
        flash.fromValue = 1
        flash.toValue = 0.55
        flash.duration = 0.06
        flash.autoreverses = true
        layer?.add(flash, forKey: "flash")
    }

    // MARK: 诊断 / 预览

    var debugSummary: String {
        "\(item.projectName)#\(item.ordinal)/\(status.rawValue)/\(Int(bounds.width))"
    }

}

// MARK: - 溢出格子

final class OverflowTileView: NSView {
    private let background = CALayer()
    private let border = CAShapeLayer()
    private let title = CATextLayer()
    private let subtitle = CATextLayer()
    let count: Int
    var onTap: (() -> Void)?

    init(count: Int) {
        self.count = count
        super.init(frame: NSRect(x: 0, y: 0, width: 70, height: SessionTileView.tileHeight))
        wantsLayer = true

        background.backgroundColor = NSColor.white.withAlphaComponent(0.045).cgColor
        background.cornerRadius = 9
        layer?.addSublayer(background)

        border.fillColor = NSColor.clear.cgColor
        border.strokeColor = NSColor.white.withAlphaComponent(0.25).cgColor
        border.lineWidth = 1
        border.lineDashPattern = [3, 3]
        layer?.addSublayer(border)

        for text in [title, subtitle] {
            text.contentsScale = 2
            text.alignmentMode = .center
            text.truncationMode = .end
            layer?.addSublayer(text)
        }
        title.fontSize = 11
        title.string = "+\(count)"
        title.foregroundColor = NSColor.white.withAlphaComponent(0.85).cgColor
        subtitle.fontSize = 7
        subtitle.string = L10n.more
        subtitle.foregroundColor = Palette.muted.cgColor

        let tap = NSClickGestureRecognizer(target: self, action: #selector(handleTapGesture))
        tap.allowedTouchTypes = .direct
        addGestureRecognizer(tap)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        background.frame = bounds
        let path = CGPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
                          cornerWidth: 9, cornerHeight: 9, transform: nil)
        border.frame = bounds
        border.path = path
        title.frame = CGRect(x: 4, y: bounds.midY - 1, width: bounds.width - 8, height: 13)
        subtitle.frame = CGRect(x: 4, y: 3, width: bounds.width - 8, height: 9)
    }

    override func mouseDown(with event: NSEvent) {
        onTap?()
    }

    @objc private func handleTapGesture() {
        onTap?()
    }

    func refreshLanguage() {
        subtitle.string = L10n.more
    }
}

// MARK: - 整条仪表盘

final class DashboardView: NSView {
    var onTap: ((SessionStatusItem) -> Void)?
    var onOverflowTap: (() -> Void)?

    private var tiles: [SessionTileView] = []
    private var overflowTile: OverflowTileView?
    private var emptyLabel: CATextLayer?
    private var animating = true
    private let deck = CALayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        deck.cornerRadius = 11
        deck.backgroundColor = NSColor.white.withAlphaComponent(0.035).cgColor
        deck.borderColor = NSColor.white.withAlphaComponent(0.055).cgColor
        deck.borderWidth = 1
        layer?.addSublayer(deck)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// 失败时返回 nil
    convenience init?(width: CGFloat) {
        self.init(frame: NSRect(x: 0, y: 0, width: width, height: DashboardMetrics.height))
        update(items: [], overflow: 0)
    }

    func update(snapshot: DashboardSnapshot) {
        update(items: snapshot.items, overflow: snapshot.overflow)
    }

    func update(items: [SessionStatusItem], overflow: Int) {
        var existing: [String: SessionTileView] = [:]
        for tile in tiles { existing[tile.item.id] = tile }

        var nextTiles: [SessionTileView] = []
        for item in items {
            if let tile = existing.removeValue(forKey: item.id) {
                tile.configure(item: item)
                nextTiles.append(tile)
            } else {
                let tile = SessionTileView(item: item)
                tile.onTap = { [weak self] tapped in self?.onTap?(tapped) }
                addSubview(tile)
                nextTiles.append(tile)
            }
        }
        for leftover in existing.values {
            leftover.removeFromSuperview()
        }
        tiles = nextTiles

        if overflow > 0 {
            if let tile = overflowTile, tile.count != overflow {
                tile.removeFromSuperview()
                overflowTile = nil
            }
            if overflowTile == nil {
                let tile = OverflowTileView(count: overflow)
                tile.onTap = { [weak self] in self?.onOverflowTap?() }
                addSubview(tile)
                overflowTile = tile
            }
        } else if let tile = overflowTile {
            tile.removeFromSuperview()
            overflowTile = nil
        }

        if items.isEmpty && overflow == 0 {
            showEmptyLabel()
        } else {
            emptyLabel?.removeFromSuperlayer()
            emptyLabel = nil
        }

        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    func setAnimating(_ on: Bool) {
        animating = on
        for tile in tiles { tile.setAnimating(on) }
    }

    func refreshLanguage() {
        emptyLabel?.string = L10n.emptyState
        overflowTile?.refreshLanguage()
        for tile in tiles { tile.refreshLanguage() }
    }

    private func showEmptyLabel() {
        guard emptyLabel == nil else { return }
        let layer = CATextLayer()
        layer.contentsScale = 2
        layer.alignmentMode = .center
        layer.fontSize = 11
        layer.string = L10n.emptyState
        layer.foregroundColor = NSColor.white.withAlphaComponent(0.38).cgColor
        layer.frame = CGRect(x: 0, y: (bounds.height - 14) / 2, width: bounds.width, height: 14)
        layer.contentsScale = 2
        self.layer?.addSublayer(layer)
        emptyLabel = layer
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        deck.frame = bounds.insetBy(dx: 3, dy: 1)
        deck.cornerRadius = 11

        let total = CGFloat(tiles.count + (overflowTile == nil ? 0 : 1))
        guard total > 0 else {
            emptyLabel?.frame = CGRect(x: 0, y: (bounds.height - 14) / 2, width: width, height: 14)
            return
        }

        let sidePadding: CGFloat = 10
        let gap: CGFloat = total >= 9 ? 4 : (total >= 6 ? 6 : 8)
        let usable = width - sidePadding * 2 - gap * (total - 1)
        var tileWidth = floor(usable / total)

        let maxWidth: CGFloat
        switch total {
        case ...3: maxWidth = 252
        case 4...6: maxWidth = 172
        default: maxWidth = 116
        }
        tileWidth = min(tileWidth, maxWidth)
        if total >= 9 { tileWidth = max(tileWidth, 62) }
        if total >= 6 { tileWidth = min(tileWidth, 150) }

        let minWidth: CGFloat = total >= 9 ? 58 : 72
        tileWidth = max(tileWidth, minWidth)

        var totalWidth = tileWidth * total + gap * (total - 1)
        if totalWidth > width - 4 {
            tileWidth = floor((width - 4 - gap * (total - 1)) / total)
            tileWidth = max(tileWidth, 40)
            totalWidth = tileWidth * total + gap * (total - 1)
        }

        var x = (width - totalWidth) / 2
        let y: CGFloat = (bounds.height - SessionTileView.tileHeight) / 2
        for tile in tiles {
            tile.frame = NSRect(x: x, y: y, width: tileWidth, height: SessionTileView.tileHeight)
            x += tileWidth + gap
        }
        if let overflowTile {
            overflowTile.frame = NSRect(x: x, y: y, width: tileWidth, height: SessionTileView.tileHeight)
        }
    }

    var debugSummary: String {
        let list = tiles.map(\.debugSummary).joined(separator: " ")
        return "tiles=\(tiles.count) overflow=\(overflowTile?.count ?? 0) width=\(Int(bounds.width)) \(list)"
    }
}

// MARK: - Control Strip 入口

final class EntryButtonView: NSView {
    private let label = CATextLayer()
    var onTap: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.white.withAlphaComponent(0.07).cgColor
        layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor
        layer?.borderWidth = 1
        layer?.cornerRadius = 9

        label.string = "OC"
        label.fontSize = 10
        label.alignmentMode = .center
        label.foregroundColor = Palette.teal.withAlphaComponent(0.95).cgColor
        label.contentsScale = 2
        layer?.addSublayer(label)

        let tap = NSClickGestureRecognizer(target: self, action: #selector(handleTapGesture))
        tap.allowedTouchTypes = .direct
        addGestureRecognizer(tap)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        layer?.cornerRadius = 9
        label.frame = CGRect(x: 0, y: (bounds.height - 12) / 2, width: bounds.width, height: 12)
    }

    override func mouseDown(with event: NSEvent) {
        onTap?()
    }

    @objc private func handleTapGesture() {
        onTap?()
    }
}

// MARK: - 控制器

let dashboardItemIdentifier = NSTouchBarItem.Identifier("com.longfei.opencode.dashboard")
let dashboardEntryIdentifier = NSTouchBarItem.Identifier("com.longfei.opencode.dashboard.entry")

@MainActor
final class DashboardController: NSObject, NSTouchBarDelegate {
    private let bar = NSTouchBar()
    private let item = NSCustomTouchBarItem(identifier: dashboardItemIdentifier)
    private let view = DashboardView(width: DashboardMetrics.fullWidth)!
    private var entryItem: NSCustomTouchBarItem?
    private var snapshot: DashboardSnapshot = .empty
    private(set) var isPresented = false
    private(set) var fullWidth = true

    var onTap: ((SessionStatusItem) -> Void)?
    var onOverflowTap: (() -> Void)?

    func setup() {
        bar.delegate = self
        bar.defaultItemIdentifiers = [dashboardItemIdentifier]
        item.view = view
        item.visibilityPriority = .high

        view.onTap = { [weak self] item in self?.onTap?(item) }
        view.onOverflowTap = { [weak self] in self?.onOverflowTap?() }

        let entry = NSCustomTouchBarItem(identifier: dashboardEntryIdentifier)
        let entryView = EntryButtonView(frame: NSRect(x: 0, y: 0, width: 46, height: 30))
        entryView.onTap = { [weak self] in
            if let app = NSRunningApplication.runningApplications(withBundleIdentifier: Jump.bundleID).first {
                app.activate(options: [.activateAllWindows])
            }
            self?.present(force: true)
        }
        entry.view = entryView
        entry.visibilityPriority = .high
        _ = OCTBAddSystemTrayItem(entry)
        _ = OCTBSetControlStripPresence(dashboardEntryIdentifier.rawValue, false)
        entryItem = entry

        _ = OCTBSetSystemModalCloseBox(false)
        applyWidth()
        Log.write("Dashboard setup: tray API=\(OCTBHasSystemTrayAPI()) width=\(Int(view.bounds.width))")
    }

    func update(_ snapshot: DashboardSnapshot) {
        self.snapshot = snapshot
        view.update(snapshot: snapshot)
    }

    func refreshLanguage() {
        view.update(snapshot: snapshot)
        view.refreshLanguage()
    }

    /// 点 Touch Bar 后立即更新白点和已读色，不等 SQLite/API
    func optimisticTap(sessionID: String) {
        snapshot = snapshot.optimisticTap(sessionID)
        view.update(snapshot: snapshot)
    }

    /// 200ms watcher 读到 tabs.recent 变化后立即移动白点
    func setActive(sessionID: String) {
        guard snapshot.items.contains(where: { $0.id == sessionID }) else { return }
        snapshot = snapshot.withActive(sessionID)
        view.update(snapshot: snapshot)
    }

    func setFullWidth(_ enabled: Bool) {
        guard enabled != fullWidth else { return }
        fullWidth = enabled
        applyWidth()
        let wasPresented = isPresented
        if wasPresented { dismiss() }
        view.update(snapshot: snapshot)
        if wasPresented { present(force: true) }
    }

    private func applyWidth() {
        let width = DashboardMetrics.width(fullWidth: fullWidth)
        view.frame = NSRect(x: 0, y: 0, width: width, height: DashboardMetrics.height)
        view.needsLayout = true
        view.layoutSubtreeIfNeeded()
    }

    func present(force: Bool = false) {
        if isPresented && !force { return }
        if isPresented && force { dismiss() }
        guard entryItem != nil else { return }
        applyWidth()
        view.setAnimating(true)
        _ = OCTBSetControlStripPresence(dashboardEntryIdentifier.rawValue, true)
        let ok = OCTBPresentSystemModalTouchBar(bar, fullWidth ? 1 : 0, dashboardEntryIdentifier.rawValue)
        isPresented = ok
        if !ok {
            view.setAnimating(false)
        }
        Log.write("present fullWidth=\(fullWidth) ok=\(ok) viewWidth=\(Int(view.bounds.width))")
    }

    func dismiss() {
        guard isPresented else { return }
        _ = OCTBMinimizeSystemModalTouchBar(bar)
        isPresented = false
        view.setAnimating(false)
        _ = OCTBSetControlStripPresence(dashboardEntryIdentifier.rawValue, false)
        Log.write("dismiss")
    }

    func shutdown() {
        dismiss()
        if let entryItem {
            _ = OCTBRemoveSystemTrayItem(entryItem)
        }
        Log.write("dashboard shutdown")
    }

    var debugReport: String {
        "presented=\(isPresented) fullWidth=\(fullWidth) \(view.debugSummary)"
    }

    var hostDescription: String {
        let windowText: String
        if let window = view.window {
            windowText = "host=\(type(of: window)) frame=\(window.frame) content=\(window.contentView?.frame ?? .zero)"
        } else {
            windowText = "host=nil"
        }
        let superText = view.superview.map { "super=\(type(of: $0)) \($0.frame)" } ?? "super=nil"
        let appWindows = NSApp.windows
            .filter { abs($0.frame.height - 30) < 1 || abs($0.frame.height - 32) < 1 }
            .map { "\(type(of: $0))\($0.frame) visible=\($0.isVisible)" }
            .joined(separator: " ; ")
        return "\(windowText) \(superText) view=\(view.frame) appBars=[\(appWindows)]"
    }

    nonisolated func touchBar(_ touchBar: NSTouchBar,
                              makeItemForIdentifier identifier: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        MainActor.assumeIsolated {
            guard identifier == dashboardItemIdentifier else { return nil }
            return item
        }
    }
}

// MARK: - 离屏预览

/// 把当前仪表盘离屏渲染成 PNG，菜单里的「导出预览」用。
@MainActor
enum DashboardPreview {
    static func exportCurrent(items: [SessionStatusItem], overflow: Int, fullWidth: Bool) {
        let width = DashboardMetrics.width(fullWidth: fullWidth)
        guard let url = render(width: width, items: items, overflow: overflow) else {
            Log.write("预览导出失败")
            return
        }
        Log.write("预览: \(url.path)")
    }

    private static func render(width: CGFloat, items: [SessionStatusItem], overflow: Int) -> URL? {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: width, height: DashboardMetrics.height))
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor(srgbRed: 0.075, green: 0.078, blue: 0.085, alpha: 1).cgColor

        let dashboard = DashboardView(width: width)!
        dashboard.update(items: items, overflow: overflow)
        dashboard.setAnimating(false)
        dashboard.frame = container.bounds
        container.addSubview(dashboard)
        container.layoutSubtreeIfNeeded()

        guard let rep = container.bitmapImageRepForCachingDisplay(in: container.bounds) else { return nil }
        container.cacheDisplay(in: container.bounds, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else { return nil }

        let url = URL(fileURLWithPath: ("~/Library/Logs" as NSString).expandingTildeInPath)
            .appendingPathComponent("oc-touchbar-preview.png")
        try? data.write(to: url)
        return url
    }
}
