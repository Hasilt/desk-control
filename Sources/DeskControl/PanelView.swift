import AppKit
import DeskCore

struct PanelSnapshot: Equatable {
    var link: LinkState
    var heightCM: Int?
    var isLive: Bool
    var movement: MoveDirection?
    var activity: Activity
    var message: String?
    var presets: [Int: Int]
    var saveArmed: Bool
    var displayVisible: Bool
    var holdGeneration: Int

    init(
        link: LinkState,
        heightCM: Int?,
        isLive: Bool,
        movement: MoveDirection?,
        activity: Activity,
        message: String?,
        presets: [Int: Int],
        saveArmed: Bool = false,
        displayVisible: Bool = true,
        holdGeneration: Int = 0
    ) {
        self.link = link
        self.heightCM = heightCM
        self.isLive = isLive
        self.movement = movement
        self.activity = activity
        self.message = message
        self.presets = presets
        self.saveArmed = saveArmed
        self.displayVisible = displayVisible
        self.holdGeneration = holdGeneration
    }

    init(
        desk: DeskSnapshot,
        saveArmed: Bool = false,
        displayVisible: Bool = true,
        holdGeneration: Int = 0
    ) {
        self.init(
            link: desk.link,
            heightCM: desk.heightCM,
            isLive: desk.isLive,
            movement: desk.movement,
            activity: desk.activity,
            message: desk.message,
            presets: desk.presets,
            saveArmed: saveArmed,
            displayVisible: displayVisible,
            holdGeneration: holdGeneration
        )
    }

    var canSave: Bool {
        isLive && movement == nil && activity == .idle
    }
}

struct PanelActions {
    var activateSlot: (Int) -> Void = { _ in }
    var toggleSave: () -> Void = {}
    var holdBegan: (MoveDirection) -> Bool = { _ in false }
    var holdEnded: () -> Void = {}
    var forceEndHold: () -> Void = {}
    var stop: () -> Void = {}
    var quit: () -> Void = {}
}

enum PanelKeyID: Hashable {
    case slot(Int)
    case save
    case stop
    case up
    case down
}

@MainActor
final class PanelModel {
    private(set) var snapshot: PanelSnapshot
    private(set) var actions = PanelActions()
    var onChange: ((PanelSnapshot, PanelSnapshot) -> Void)?

    private let presetAction: (Int) -> Void
    private let saveAction: (Int) -> Bool
    private let holdBeganAction: (MoveDirection) -> Void
    private let holdEndedAction: () -> Void
    private let stopAction: () -> Void
    private let quitAction: () -> Void

    private var saveTimer: Timer?
    private var blinkTimer: Timer?
    private var blinkSteps = 0
    private var panelIsOpen = false
    private var isHolding = false

    init(
        snapshot: PanelSnapshot,
        preset: @escaping (Int) -> Void,
        save: @escaping (Int) -> Bool,
        holdBegan: @escaping (MoveDirection) -> Void,
        holdEnded: @escaping () -> Void,
        stop: @escaping () -> Void,
        quit: @escaping () -> Void
    ) {
        self.snapshot = snapshot
        self.presetAction = preset
        self.saveAction = save
        self.holdBeganAction = holdBegan
        self.holdEndedAction = holdEnded
        self.stopAction = stop
        self.quitAction = quit

        actions.activateSlot = { [weak self] slot in
            self?.activateSlot(slot)
        }
        actions.toggleSave = { [weak self] in
            self?.toggleSave()
        }
        actions.holdBegan = { [weak self] direction in
            guard let self, self.panelIsOpen else { return false }
            self.isHolding = true
            self.holdBeganAction(direction)
            return true
        }
        actions.holdEnded = { [weak self] in
            self?.endHoldFromGesture()
        }
        actions.forceEndHold = { [weak self] in
            self?.endHold()
        }
        actions.stop = { [weak self] in
            self?.stopAction()
        }
        actions.quit = { [weak self] in
            self?.quitAction()
        }
    }

    func update(from desk: DeskSnapshot) {
        var next = PanelSnapshot(
            desk: desk,
            saveArmed: snapshot.saveArmed,
            displayVisible: snapshot.displayVisible,
            holdGeneration: snapshot.holdGeneration
        )
        if next.saveArmed && !next.canSave {
            next.saveArmed = false
            saveTimer?.invalidate()
            saveTimer = nil
        }
        publish(next)
    }

    func panelDidOpen() {
        panelIsOpen = true
        isHolding = false
    }

    func panelWillClose() {
        panelIsOpen = false
    }

    /// Forced end: panel close or a mouse-up seen by the app's monitors.
    func endHold() {
        let wasHolding = isHolding
        isHolding = false
        if wasHolding {
            holdEndedAction()
        }
        // Copy after the action, which may itself have updated the snapshot.
        var next = snapshot
        next.holdGeneration &+= 1
        publish(next)
    }

    private func endHoldFromGesture() {
        guard isHolding else { return }
        isHolding = false
        holdEndedAction()
    }

    private func activateSlot(_ slot: Int) {
        if snapshot.saveArmed {
            if saveAction(slot) {
                blinkTwice()
            }
            disarmSave()
        } else {
            presetAction(slot)
        }
    }

    private func toggleSave() {
        guard snapshot.canSave else { return }
        if snapshot.saveArmed {
            disarmSave()
        } else {
            var next = snapshot
            next.saveArmed = true
            publish(next)
            saveTimer?.invalidate()
            let timer = Timer(timeInterval: 5, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.disarmSave()
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            saveTimer = timer
        }
    }

    private func disarmSave() {
        saveTimer?.invalidate()
        saveTimer = nil
        guard snapshot.saveArmed else { return }
        var next = snapshot
        next.saveArmed = false
        publish(next)
    }

    private func blinkTwice() {
        blinkTimer?.invalidate()
        blinkSteps = 4
        let timer = Timer(timeInterval: 0.12, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else {
                    timer.invalidate()
                    return
                }
                var next = self.snapshot
                next.displayVisible.toggle()
                self.blinkSteps -= 1
                if self.blinkSteps <= 0 {
                    timer.invalidate()
                    self.blinkTimer = nil
                    next.displayVisible = true
                }
                self.publish(next)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        blinkTimer = timer
    }

    private func publish(_ next: PanelSnapshot) {
        guard next != snapshot else { return }
        let previous = snapshot
        snapshot = next
        onChange?(previous, next)
    }
}

// MARK: - Panel

@MainActor
final class PanelView: NSView {
    static let rootSize = NSSize(width: 500, height: 120)
    static let panelWidth: CGFloat = 482.5
    static let panelHeight: CGFloat = 90
    static let panelOrigin = NSPoint(
        x: (rootSize.width - panelWidth) / 2,
        y: 15
    )

    private let model: PanelModel
    private let renderForSnapshot: Bool

    private let backgroundView = PanelBackgroundView()
    private let heightDisplay: HeightDisplayView

    private var flatKeys: [PanelKeyID: PanelKeyView] = [:]
    private var slotKeys: [Int: FlatKeyView] = [:]
    private var saveKey: FlatKeyView!
    private var stopKey: FlatKeyView!
    private let upKey: RaisedKeyView
    private let downKey: RaisedKeyView
    private let ellipsis: EllipsisView

    override var isFlipped: Bool { true }

    init(model: PanelModel, renderForSnapshot: Bool = false) {
        self.model = model
        self.renderForSnapshot = renderForSnapshot
        self.heightDisplay = HeightDisplayView(snapshot: model.snapshot)
        self.upKey = RaisedKeyView(direction: .up, actions: model.actions)
        self.downKey = RaisedKeyView(direction: .down, actions: model.actions)
        self.ellipsis = EllipsisView(
            linkDescription: Self.linkDescription(model.snapshot.link),
            quit: model.actions.quit,
            renderForSnapshot: renderForSnapshot
        )

        super.init(frame: NSRect(origin: .zero, size: Self.rootSize))
        buildViews()
        refreshAll()
        model.onChange = { [weak self] previous, next in
            self?.apply(previous, next)
        }
    }

    required init?(coder: NSCoder) {
        nil
    }

    func prepareForOpen() {
        upKey.releaseHold()
        downKey.releaseHold()
    }

    func windowPoint(for key: PanelKeyID) -> NSPoint? {
        guard let view = keyView(for: key) else { return nil }
        let rect: NSRect
        if let raised = view as? RaisedKeyView {
            rect = raised.visualRect
        } else {
            rect = view.bounds
        }
        let center = NSPoint(x: rect.midX, y: rect.midY)
        return view.convert(center, to: nil)
    }

    private func keyView(for key: PanelKeyID) -> NSView? {
        if let view = flatKeys[key] { return view }
        switch key {
        case .up: return upKey
        case .down: return downKey
        default: return nil
        }
    }

    private func buildViews() {
        backgroundView.frame = NSRect(
            x: Self.panelOrigin.x,
            y: Self.panelOrigin.y,
            width: Self.panelWidth,
            height: Self.panelHeight
        )
        addSubview(backgroundView)

        let panelX = Self.panelOrigin.x
        let panelY = Self.panelOrigin.y
        var x = panelX + 38

        for slot in 1...4 {
            let key = FlatKeyView(
                keyID: .slot(slot),
                label: "\(slot)",
                accessibilityLabel: "Preset \(slot)",
                action: { [weak model] in model?.actions.activateSlot(slot) }
            )
            key.frame = NSRect(x: x, y: panelY + 27, width: 27, height: 44)
            addSubview(key)
            flatKeys[.slot(slot)] = key
            slotKeys[slot] = key
            x += 27

            addDivider(at: x, y: panelY + 39.5)
            x += 0.5
        }

        saveKey = FlatKeyView(
            keyID: .save,
            label: "S",
            accessibilityLabel: "Save",
            action: { [weak model] in model?.actions.toggleSave() }
        )
        saveKey.frame = NSRect(x: x, y: panelY + 27, width: 27, height: 44)
        addSubview(saveKey)
        flatKeys[.save] = saveKey
        x += 27

        addDivider(at: x, y: panelY + 39.5)
        x += 0.5

        stopKey = FlatKeyView(
            keyID: .stop,
            label: "■",
            accessibilityLabel: "Stop",
            action: { [weak model] in model?.actions.stop() }
        )
        stopKey.frame = NSRect(x: x, y: panelY + 27, width: 27, height: 44)
        addSubview(stopKey)
        flatKeys[.stop] = stopKey

        upKey.frame = NSRect(x: panelX + 210.5, y: panelY + 19, width: 62, height: 60)
        downKey.frame = NSRect(x: panelX + 274.5, y: panelY + 19, width: 62, height: 60)
        addSubview(upKey)
        addSubview(downKey)
        flatKeys[.up] = upKey
        flatKeys[.down] = downKey

        heightDisplay.frame = NSRect(
            x: panelX + 344.5,
            y: panelY + 14,
            width: 108,
            height: 70
        )
        addSubview(heightDisplay)

        ellipsis.frame = NSRect(
            x: panelX + Self.panelWidth - 46,
            y: panelY + 11,
            width: 30,
            height: 22
        )
        addSubview(ellipsis)
    }

    private func addDivider(at x: CGFloat, y: CGFloat) {
        let divider = DividerView()
        divider.frame = NSRect(x: x, y: y, width: 0.5, height: 19)
        addSubview(divider)
    }

    private func refreshAll() {
        let snapshot = model.snapshot
        updatePresetTooltips(snapshot)
        saveKey.update(highlighted: snapshot.saveArmed, enabled: snapshot.canSave)
        stopKey.update(brightness: snapshot.activity == .idle ? 0.38 : 0.95)
        heightDisplay.update(snapshot)
        ellipsis.update(linkDescription: Self.linkDescription(snapshot.link))
    }

    private func apply(_ previous: PanelSnapshot, _ next: PanelSnapshot) {
        if next.holdGeneration != previous.holdGeneration {
            upKey.releaseHold()
            downKey.releaseHold()
        }
        if next.presets != previous.presets {
            updatePresetTooltips(next)
        }
        if next.saveArmed != previous.saveArmed || next.canSave != previous.canSave {
            saveKey.update(highlighted: next.saveArmed, enabled: next.canSave)
        }
        if next.activity != previous.activity {
            stopKey.update(brightness: next.activity == .idle ? 0.38 : 0.95)
        }
        if Self.displayChanged(previous, next) {
            heightDisplay.update(next)
        }
        if next.link != previous.link {
            ellipsis.update(linkDescription: Self.linkDescription(next.link))
        }
    }

    private static func displayChanged(_ a: PanelSnapshot, _ b: PanelSnapshot) -> Bool {
        a.link != b.link
            || a.heightCM != b.heightCM
            || a.isLive != b.isLive
            || a.movement != b.movement
            || a.activity != b.activity
            || a.message != b.message
            || a.displayVisible != b.displayVisible
    }

    private func updatePresetTooltips(_ snapshot: PanelSnapshot) {
        for slot in 1...4 {
            let height = snapshot.presets[slot]
            slotKeys[slot]?.toolTip = height.map { "Preset \(slot): \($0) cm" }
                ?? "Preset \(slot): empty"
        }
    }

    private static func linkDescription(_ link: LinkState) -> String {
        switch link {
        case .ready: return "Desk connected"
        case .searching: return "Searching for desk"
        case .connecting: return "Connecting"
        case .bluetoothOff: return "Bluetooth off"
        case .unauthorized: return "Bluetooth permission denied"
        }
    }
}

// MARK: - Background

@MainActor
private final class PanelBackgroundView: NSView {
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let path = TrapezoidPath.make(in: bounds)

        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.45)
        shadow.shadowBlurRadius = 18
        shadow.shadowOffset = NSSize(width: 0, height: 7)
        shadow.set()

        NSColor(srgbRed: 0.19, green: 0.19, blue: 0.20, alpha: 1).setFill()
        path.fill()
        NSGraphicsContext.restoreGraphicsState()

        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        let base = NSGradient(
            starting: NSColor(srgbRed: 0.19, green: 0.19, blue: 0.20, alpha: 1),
            ending: NSColor(srgbRed: 0.045, green: 0.045, blue: 0.05, alpha: 1)
        )
        base?.draw(
            from: NSPoint(x: bounds.midX, y: bounds.minY),
            to: NSPoint(x: bounds.midX, y: bounds.maxY),
            options: []
        )
        NSGraphicsContext.restoreGraphicsState()

        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        let overlay = NSGradient(colorsAndLocations:
            (NSColor.white.withAlphaComponent(0.16), 0),
            (NSColor.white.withAlphaComponent(0.015), 0.25),
            (NSColor.clear, 0.5),
            (NSColor.clear, 1)
        )
        overlay?.draw(
            from: NSPoint(x: bounds.midX, y: bounds.minY),
            to: NSPoint(x: bounds.midX, y: bounds.maxY),
            options: []
        )
        NSGraphicsContext.restoreGraphicsState()

        NSColor.white.withAlphaComponent(0.10).setStroke()
        path.lineWidth = 0.75
        path.stroke()
    }
}

enum TrapezoidPath {
    static func make(in rect: NSRect) -> NSBezierPath {
        let topWidth = rect.width
        let inset: CGFloat = 25
        let radius: CGFloat = 10
        let path = NSBezierPath()

        path.move(to: NSPoint(x: rect.minX, y: rect.minY))
        path.line(to: NSPoint(x: rect.minX + topWidth, y: rect.minY))
        path.line(to: NSPoint(x: rect.maxX - inset, y: rect.maxY - radius))
        addQuadratic(
            to: NSPoint(x: rect.maxX - inset - radius, y: rect.maxY),
            control: NSPoint(x: rect.maxX - inset, y: rect.maxY),
            from: NSPoint(x: rect.maxX - inset, y: rect.maxY - radius),
            to: path
        )
        path.line(to: NSPoint(x: rect.minX + inset + radius, y: rect.maxY))
        addQuadratic(
            to: NSPoint(x: rect.minX + inset, y: rect.maxY - radius),
            control: NSPoint(x: rect.minX + inset, y: rect.maxY),
            from: NSPoint(x: rect.minX + inset + radius, y: rect.maxY),
            to: path
        )
        path.close()
        return path
    }

    private static func addQuadratic(
        to end: NSPoint,
        control: NSPoint,
        from start: NSPoint,
        to path: NSBezierPath
    ) {
        let c1 = NSPoint(
            x: start.x + (control.x - start.x) * 2 / 3,
            y: start.y + (control.y - start.y) * 2 / 3
        )
        let c2 = NSPoint(
            x: end.x + (control.x - end.x) * 2 / 3,
            y: end.y + (control.y - end.y) * 2 / 3
        )
        path.curve(to: end, controlPoint1: c1, controlPoint2: c2)
    }
}

// MARK: - Keys

@MainActor
private class PanelKeyView: NSView {
    let keyID: PanelKeyID
    var label: String
    let accessibilityName: String

    override var isFlipped: Bool { true }

    init(keyID: PanelKeyID, label: String, accessibilityLabel: String) {
        self.keyID = keyID
        self.label = label
        self.accessibilityName = accessibilityLabel
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(accessibilityLabel)
        setAccessibilityEnabled(true)
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }
}

@MainActor
private final class FlatKeyView: PanelKeyView {
    private let action: () -> Void
    private var highlighted = false
    private var enabled = true
    private var brightness: CGFloat = 0.9

    init(
        keyID: PanelKeyID,
        label: String,
        accessibilityLabel: String,
        action: @escaping () -> Void
    ) {
        self.action = action
        super.init(keyID: keyID, label: label, accessibilityLabel: accessibilityLabel)
    }

    required init?(coder: NSCoder) {
        nil
    }

    func update(
        highlighted: Bool? = nil,
        enabled: Bool? = nil,
        brightness: CGFloat? = nil
    ) {
        var changed = false
        if let highlighted, highlighted != self.highlighted {
            self.highlighted = highlighted
            changed = true
        }
        if let enabled, enabled != self.enabled {
            self.enabled = enabled
            setAccessibilityEnabled(enabled)
            changed = true
        }
        if let brightness, brightness != self.brightness {
            self.brightness = brightness
            changed = true
        }
        if changed {
            needsDisplay = true
        }
    }

    override func mouseDown(with event: NSEvent) {
        // Flat keys act on mouse up inside the key.
    }

    override func mouseUp(with event: NSEvent) {
        guard enabled else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard bounds.contains(point) else { return }
        action()
    }

    override func accessibilityPerformPress() -> Bool {
        guard enabled else { return false }
        action()
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        if highlighted {
            NSColor.white.withAlphaComponent(0.13).setFill()
            NSBezierPath(
                roundedRect: bounds,
                xRadius: 5,
                yRadius: 5
            ).fill()
        }

        let font = NSFont.systemFont(ofSize: label == "■" ? 13 : 17, weight: .thin)
        let opacity: CGFloat = highlighted ? 1 : (enabled ? brightness : 0.25)
        let color = NSColor.white.withAlphaComponent(opacity)
        drawCentered(label, font: font, color: color, in: bounds)
    }
}

@MainActor
private final class RaisedKeyView: PanelKeyView {
    let direction: MoveDirection
    private let actions: PanelActions
    private var pressed = false
    private var gestureActive = false

    var visualRect: NSRect {
        bounds.insetBy(dx: 4, dy: 4)
    }

    init(direction: MoveDirection, actions: PanelActions) {
        self.direction = direction
        self.actions = actions
        super.init(
            keyID: direction == .up ? .up : .down,
            label: direction == .up ? "▲" : "▼",
            accessibilityLabel: direction == .up ? "Up" : "Down"
        )
    }

    required init?(coder: NSCoder) {
        nil
    }

    /// The hold was ended elsewhere: forget this press, so that the next mouse
    /// down works even if this one never receives its mouse up.
    func releaseHold() {
        gestureActive = false
        setPressed(false)
    }

    override func mouseDown(with event: NSEvent) {
        guard !gestureActive else { return }
        guard actions.holdBegan(direction) else { return }
        gestureActive = true
        setPressed(true)
    }

    override func mouseUp(with event: NSEvent) {
        guard gestureActive else { return }
        gestureActive = false
        setPressed(false)
        actions.holdEnded()
    }

    override func mouseDragged(with event: NSEvent) {
        // A drag never begins or restarts a hold.
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil, gestureActive {
            gestureActive = false
            setPressed(false)
            actions.forceEndHold()
            actions.holdEnded()
        }
        super.viewWillMove(toWindow: newWindow)
    }

    private func setPressed(_ newValue: Bool) {
        guard pressed != newValue else { return }
        pressed = newValue
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        var rect = visualRect
        if pressed {
            rect = rect.insetBy(dx: rect.width * 0.02, dy: rect.height * 0.02)
            rect.origin.y += 1.5
        }

        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        if pressed {
            shadow.shadowColor = NSColor.white.withAlphaComponent(0.28)
            shadow.shadowBlurRadius = 7
            shadow.shadowOffset = .zero
        } else {
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.6)
            shadow.shadowBlurRadius = 4
            shadow.shadowOffset = NSSize(width: 0, height: 2)
        }
        shadow.set()

        let path = NSBezierPath(roundedRect: rect, xRadius: 8, yRadius: 8)
        NSColor(srgbRed: 0.34, green: 0.34, blue: 0.36, alpha: 1).setFill()
        path.fill()
        NSGraphicsContext.restoreGraphicsState()

        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        let fill = NSGradient(
            starting: NSColor(srgbRed: 0.34, green: 0.34, blue: 0.36, alpha: 1),
            ending: NSColor(srgbRed: 0.14, green: 0.14, blue: 0.15, alpha: 1)
        )
        fill?.draw(
            from: NSPoint(x: rect.midX, y: rect.minY),
            to: NSPoint(x: rect.midX, y: rect.maxY),
            options: []
        )
        NSGraphicsContext.restoreGraphicsState()

        NSColor.white.withAlphaComponent(pressed ? 0.42 : 0.18).setStroke()
        path.lineWidth = 0.75
        path.stroke()

        drawCentered(
            label,
            font: NSFont.systemFont(ofSize: 14, weight: .semibold),
            color: NSColor.white.withAlphaComponent(0.92),
            in: rect
        )
    }
}

@MainActor
private final class DividerView: NSView {
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.white.withAlphaComponent(0.16).setFill()
        bounds.fill()
    }
}

// MARK: - Ellipsis menu

@MainActor
private final class EllipsisView: NSView {
    private var linkDescription: String
    private let quit: () -> Void
    private let renderForSnapshot: Bool
    private var popupMenu: NSMenu?

    override var isFlipped: Bool { true }

    init(linkDescription: String, quit: @escaping () -> Void, renderForSnapshot: Bool) {
        self.linkDescription = linkDescription
        self.quit = quit
        self.renderForSnapshot = renderForSnapshot
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("Connection status and Quit")
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    func update(linkDescription: String) {
        guard linkDescription != self.linkDescription else { return }
        self.linkDescription = linkDescription
        if popupMenu != nil {
            popupMenu = nil
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        drawCentered(
            "⋯",
            font: NSFont.systemFont(ofSize: 17, weight: .regular),
            color: NSColor.white.withAlphaComponent(0.72),
            in: bounds
        )
    }

    override func mouseDown(with event: NSEvent) {
        guard !renderForSnapshot else { return }
        let menu = makeMenu()
        popupMenu = menu
        menu.popUp(
            positioning: nil,
            at: NSPoint(x: 0, y: bounds.height + 2),
            in: self
        )
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        let status = NSMenuItem(title: linkDescription, action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)
        menu.addItem(.separator())
        let quitItem = NSMenuItem(
            title: "Quit",
            action: #selector(quitSelected),
            keyEquivalent: ""
        )
        quitItem.target = self
        menu.addItem(quitItem)
        return menu
    }

    @objc private func quitSelected() {
        quit()
    }
}

// MARK: - Height display

@MainActor
private final class HeightDisplayView: NSView {
    private var snapshot: PanelSnapshot

    override var isFlipped: Bool { true }

    init(snapshot: PanelSnapshot) {
        self.snapshot = snapshot
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) {
        nil
    }

    func update(_ snapshot: PanelSnapshot) {
        self.snapshot = snapshot
        needsDisplay = true
    }

    private var problemText: String? {
        if let message = snapshot.message { return message }
        switch snapshot.link {
        case .ready: return nil
        case .bluetoothOff: return "Bluetooth off"
        case .unauthorized: return "Permission denied"
        case .searching: return "Searching…"
        case .connecting: return "Connecting…"
        }
    }

    private var digits: String {
        if problemText != nil { return "--" }
        if let height = snapshot.heightCM { return "\(height)" }
        return "--"
    }

    private var showCM: Bool {
        problemText == nil && snapshot.heightCM != nil
    }

    private var secondaryText: String? {
        if let problemText { return problemText }
        if snapshot.activity == .waking && snapshot.heightCM == nil {
            return "Waking…"
        }
        return nil
    }

    override func draw(_ dirtyRect: NSRect) {
        let problem = problemText
        let dimmed = !snapshot.isLive || problem != nil
        let secondary = secondaryText
        let secondaryHeight: CGFloat = secondary == nil ? 0 : 12
        let stackHeight = 40 + (secondary == nil ? 0 : 2 + secondaryHeight)
        let top = floor((bounds.height - stackHeight) / 2)
        let digitTop = top

        let digitOpacity: CGFloat = snapshot.displayVisible
            ? (dimmed ? 0.28 : 1)
            : 0
        let digitWidth = SevenSegment.width(for: digits)
        let cmText = "cm"
        let cmFont = NSFont.systemFont(ofSize: 8, weight: .regular)
        let cmWidth = (cmText as NSString).size(withAttributes: [.font: cmFont]).width
        let direction = problem == nil ? snapshot.movement : nil
        let directionFont = NSFont.systemFont(ofSize: 9, weight: .semibold)
        let directionWidth = direction == nil
            ? 0
            : ("▲" as NSString).size(withAttributes: [.font: directionFont]).width

        // Alone, the digit row is right-aligned. With a message, both are
        // centred in the display area, as in the reference renders.
        let secondaryFont = NSFont.systemFont(ofSize: 8, weight: .regular)
        let rowWidth = digitWidth
            + (showCM ? cmWidth + 3 : 0)
            + (direction == nil ? 0 : directionWidth + 3)
        let groupWidth = secondary == nil ? rowWidth : bounds.width

        var right = bounds.maxX - (groupWidth - rowWidth) / 2
        if let direction {
            let x = right - directionWidth
            drawCentered(
                direction == .up ? "▲" : "▼",
                font: directionFont,
                color: NSColor.white.withAlphaComponent(0.85),
                in: NSRect(x: x, y: digitTop + 23.5, width: directionWidth, height: 12)
            )
            right = x - 3
        }
        if showCM {
            let x = right - cmWidth
            drawCentered(
                cmText,
                font: cmFont,
                color: NSColor.white.withAlphaComponent(snapshot.isLive ? 0.6 : 0.28),
                in: NSRect(x: x, y: digitTop + 27, width: cmWidth, height: 10)
            )
            right = x - 3
        }

        let digitOrigin = NSPoint(x: right - digitWidth, y: digitTop)
        if digitOpacity > 0 {
            SevenSegment.draw(
                text: digits,
                origin: digitOrigin,
                litOpacity: digitOpacity,
                glow: !dimmed
            )
        }

        if let secondary {
            let color = NSColor.white.withAlphaComponent(problem == nil ? 0.55 : 0.72)
            drawFittedText(
                secondary,
                font: secondaryFont,
                color: color,
                in: NSRect(
                    x: bounds.maxX - groupWidth,
                    y: digitTop + 42,
                    width: groupWidth,
                    height: 11
                )
            )
        }
    }

    private func drawFittedText(
        _ text: String,
        font: NSFont,
        color: NSColor,
        in rect: NSRect
    ) {
        var size = (text as NSString).size(withAttributes: [.font: font])
        var useFont = font
        if size.width > rect.width {
            let scale = max(0.55, rect.width / size.width)
            useFont = NSFont.systemFont(ofSize: font.pointSize * scale, weight: .regular)
            size = (text as NSString).size(withAttributes: [.font: useFont])
        }
        let drawRect = NSRect(
            x: rect.minX + (rect.width - size.width) / 2,
            y: rect.minY + (rect.height - size.height) / 2,
            width: size.width,
            height: size.height
        )
        (text as NSString).draw(
            in: drawRect,
            withAttributes: [
                .font: useFont,
                .foregroundColor: color,
            ]
        )
    }
}

// MARK: - Text

@MainActor
func drawCentered(_ text: String, font: NSFont, color: NSColor, in rect: NSRect) {
    let size = (text as NSString).size(withAttributes: [.font: font])
    let drawRect = NSRect(
        x: rect.minX + (rect.width - size.width) / 2,
        y: rect.minY + (rect.height - size.height) / 2,
        width: size.width,
        height: size.height
    )
    (text as NSString).draw(
        in: drawRect,
        withAttributes: [
            .font: font,
            .foregroundColor: color,
        ]
    )
}
