import Combine
import DeskCore
import SwiftUI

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
    var holdBegan: (MoveDirection) -> Void = { _ in }
    var holdEnded: () -> Void = {}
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

struct PanelKeyFramesKey: PreferenceKey {
    static var defaultValue: [PanelKeyID: CGRect] = [:]

    static func reduce(value: inout [PanelKeyID: CGRect], nextValue: () -> [PanelKeyID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
}

@MainActor
final class PanelModel: ObservableObject {
    @Published private(set) var snapshot: PanelSnapshot
    private(set) var actions = PanelActions()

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
    private var ignoreHoldUntilEnd = false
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
            guard let self, self.panelIsOpen, !self.ignoreHoldUntilEnd else { return }
            self.isHolding = true
            self.holdBeganAction(direction)
        }
        actions.holdEnded = { [weak self] in
            self?.endHoldFromGesture()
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
        if next != snapshot {
            snapshot = next
        }
    }

    func panelDidOpen() {
        panelIsOpen = true
        ignoreHoldUntilEnd = false
        isHolding = false
    }

    func panelWillClose() {
        panelIsOpen = false
    }

    func endHold() {
        let wasHolding = isHolding
        if wasHolding {
            ignoreHoldUntilEnd = true
        }
        isHolding = false
        var next = snapshot
        next.holdGeneration &+= 1
        snapshot = next
        if wasHolding {
            holdEndedAction()
        }
    }

    private func endHoldFromGesture() {
        if ignoreHoldUntilEnd {
            ignoreHoldUntilEnd = false
            isHolding = false
            return
        }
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
            snapshot = next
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
        snapshot = next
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
                self.snapshot = next
                self.blinkSteps -= 1
                if self.blinkSteps <= 0 {
                    timer.invalidate()
                    self.blinkTimer = nil
                    var restored = self.snapshot
                    restored.displayVisible = true
                    self.snapshot = restored
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        blinkTimer = timer
    }
}

struct PanelHostView: View {
    @ObservedObject var model: PanelModel

    var body: some View {
        PanelView(snapshot: model.snapshot, actions: model.actions)
    }
}

struct PanelView: View {
    let snapshot: PanelSnapshot
    let actions: PanelActions
    var renderForSnapshot = false
    var onKeyFrames: (([PanelKeyID: CGRect]) -> Void)? = nil

    @State private var pressedDirection: MoveDirection?

    private let panelWidth: CGFloat = 470
    private let panelHeight: CGFloat = 90
    private let shadowMargin: CGFloat = 15

    var body: some View {
        ZStack {
            panelBackground
            panelContent
        }
        .frame(width: panelWidth, height: panelHeight)
        .padding(shadowMargin)
        .frame(width: panelWidth + shadowMargin * 2, height: panelHeight + shadowMargin * 2)
        .coordinateSpace(name: "panel")
        .onPreferenceChange(PanelKeyFramesKey.self) { frames in
            onKeyFrames?(frames)
        }
        .onChange(of: snapshot.holdGeneration) { _, _ in
            if pressedDirection != nil {
                pressedDirection = nil
            }
        }
        .onDisappear {
            if pressedDirection != nil {
                pressedDirection = nil
                actions.holdEnded()
            }
        }
    }

    private var panelBackground: some View {
        TrapezoidShape()
            .fill(
                LinearGradient(
                    colors: [
                        Color(red: 0.19, green: 0.19, blue: 0.20),
                        Color(red: 0.045, green: 0.045, blue: 0.05),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .overlay {
                TrapezoidShape()
                    .fill(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.16),
                                Color.white.opacity(0.015),
                                Color.clear,
                            ],
                            startPoint: .top,
                            endPoint: .center
                        )
                    )
            }
            .overlay {
                TrapezoidShape()
                    .stroke(Color.white.opacity(0.10), lineWidth: 0.75)
            }
            .shadow(color: .black.opacity(0.45), radius: 12, x: 0, y: 7)
    }

    private var panelContent: some View {
        HStack(spacing: 0) {
            flatKeys
            Spacer(minLength: 12)
            raisedKeys
            Spacer(minLength: 12)
            HeightDisplay(snapshot: snapshot)
                .frame(width: 108)
        }
        .padding(.leading, 38)
        .padding(.trailing, 30)
        .padding(.top, 14)
        .padding(.bottom, 6)
        .overlay(alignment: .topTrailing) {
            if renderForSnapshot {
                ellipsisText
                    .padding(.trailing, 16)
                    .padding(.top, 2)
            } else {
                Menu {
                    Text(linkDescription)
                    Divider()
                    Button("Quit") { actions.quit() }
                } label: {
                    ellipsisText
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .padding(.trailing, 16)
                .padding(.top, 2)
            }
        }
    }

    private var ellipsisText: some View {
        Text("⋯")
            .font(.system(size: 17, weight: .regular))
            .foregroundStyle(Color.white.opacity(0.72))
            .frame(width: 30, height: 22)
            .contentShape(Rectangle())
    }

    private var flatKeys: some View {
        HStack(spacing: 0) {
            ForEach(1...4, id: \.self) { slot in
                flatKey("\(slot)", key: .slot(slot)) {
                    actions.activateSlot(slot)
                }
                .help(presetHelp(slot))
                divider
            }
            flatKey("S", key: .save, highlighted: snapshot.saveArmed, enabled: snapshot.canSave) {
                actions.toggleSave()
            }
            divider
            flatKey(
                "■",
                key: .stop,
                enabled: true,
                brightness: snapshot.activity == .idle ? 0.38 : 0.95
            ) {
                actions.stop()
            }
        }
    }

    private func flatKey(
        _ label: String,
        key: PanelKeyID,
        highlighted: Bool = false,
        enabled: Bool = true,
        brightness: Double = 0.9,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: label == "■" ? 13 : 17, weight: .thin))
                .foregroundStyle(
                    highlighted
                        ? Color.white
                        : Color.white.opacity(enabled ? brightness : 0.25)
                )
                .frame(width: 27, height: 44)
                .background {
                    if highlighted {
                        RoundedRectangle(cornerRadius: 5)
                            .fill(Color.white.opacity(0.13))
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled && label == "S")
        .background(frameReporter(key))
    }

    private func frameReporter(_ key: PanelKeyID) -> some View {
        GeometryReader { proxy in
            Color.clear.preference(
                key: PanelKeyFramesKey.self,
                value: [key: proxy.frame(in: .named("panel"))]
            )
        }
    }

    private var divider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.16))
            .frame(width: 0.5, height: 19)
    }

    private var raisedKeys: some View {
        HStack(spacing: 10) {
            raisedKey(.up)
            raisedKey(.down)
        }
    }

    private func raisedKey(_ direction: MoveDirection) -> some View {
        let pressed = pressedDirection == direction
        let key: PanelKeyID = direction == .up ? .up : .down
        return ZStack {
            RoundedRectangle(cornerRadius: 8)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.34, green: 0.34, blue: 0.36),
                            Color(red: 0.14, green: 0.14, blue: 0.15),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color.white.opacity(pressed ? 0.42 : 0.18), lineWidth: 0.75)
                }
            Text(direction == .up ? "▲" : "▼")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.92))
        }
        .frame(width: 54, height: 52)
        .shadow(
            color: pressed ? Color.white.opacity(0.28) : Color.black.opacity(0.6),
            radius: pressed ? 7 : 4,
            x: 0,
            y: pressed ? 0 : 2
        )
        .offset(y: pressed ? 1.5 : 0)
        .scaleEffect(pressed ? 0.96 : 1)
        .animation(.easeOut(duration: 0.08), value: pressed)
        .contentShape(RoundedRectangle(cornerRadius: 8))
        .background(frameReporter(key))
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    guard pressedDirection != direction else { return }
                    pressedDirection = direction
                    actions.holdBegan(direction)
                }
                .onEnded { _ in
                    guard pressedDirection == direction else { return }
                    pressedDirection = nil
                    actions.holdEnded()
                }
        )
    }

    private var linkDescription: String {
        switch snapshot.link {
        case .ready: return "Desk connected"
        case .searching: return "Searching for desk"
        case .connecting: return "Connecting"
        case .bluetoothOff: return "Bluetooth off"
        case .unauthorized: return "Bluetooth permission denied"
        }
    }

    private func presetHelp(_ slot: Int) -> String {
        if let height = snapshot.presets[slot] {
            return "Preset \(slot): \(height) cm"
        }
        return "Preset \(slot): empty"
    }
}

private struct HeightDisplay: View {
    let snapshot: PanelSnapshot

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

    var body: some View {
        VStack(spacing: 2) {
            HStack(alignment: .bottom, spacing: 3) {
                SevenSegmentDisplay(text: digits, isDimmed: !snapshot.isLive || problemText != nil)
                    .opacity(snapshot.displayVisible ? 1 : 0)
                if showCM {
                    Text("cm")
                        .font(.system(size: 8, weight: .regular))
                        .foregroundStyle(Color.white.opacity(snapshot.isLive ? 0.6 : 0.28))
                        .padding(.bottom, 3)
                }
                if problemText == nil, let movement = snapshot.movement {
                    Text(movement == .up ? "▲" : "▼")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.85))
                        .padding(.bottom, 5)
                }
            }
            if let problemText {
                Text(problemText)
                    .font(.system(size: 8, weight: .regular))
                    .foregroundStyle(Color.white.opacity(0.72))
                    .lineLimit(1)
                    .minimumScaleFactor(0.55)
                    .frame(maxWidth: 110)
            } else if snapshot.activity == .waking && snapshot.heightCM == nil {
                Text("Waking…")
                    .font(.system(size: 8, weight: .regular))
                    .foregroundStyle(Color.white.opacity(0.55))
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

private struct TrapezoidShape: Shape {
    func path(in rect: CGRect) -> Path {
        let topWidth = rect.width
        let bottomWidth = rect.width - 50
        let inset = (topWidth - bottomWidth) / 2
        let radius: CGFloat = 10
        let height = rect.height

        var path = Path()
        path.move(to: CGPoint(x: 0, y: 0))
        path.addLine(to: CGPoint(x: topWidth, y: 0))
        path.addLine(to: CGPoint(x: topWidth - inset, y: height - radius))
        path.addQuadCurve(
            to: CGPoint(x: topWidth - inset - radius, y: height),
            control: CGPoint(x: topWidth - inset, y: height)
        )
        path.addLine(to: CGPoint(x: inset + radius, y: height))
        path.addQuadCurve(
            to: CGPoint(x: inset, y: height - radius),
            control: CGPoint(x: inset, y: height)
        )
        path.closeSubpath()
        return path
    }
}
