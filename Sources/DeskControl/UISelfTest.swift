import AppKit
import DeskCore

@MainActor
private final class UISelfTestRecorder {
    enum Event: Equatable {
        case slot(Int)
        case save
        case stop
        case holdBegan(MoveDirection)
        case holdEnded
        case quit
    }

    var events: [Event] = []

    func reset() {
        events.removeAll()
    }
}

@MainActor
enum UISelfTest {
    static func run() -> Int32 {
        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)

        let recorder = UISelfTestRecorder()
        let snapshot = PanelSnapshot(
            link: .ready,
            heightCM: 84,
            isLive: true,
            movement: nil,
            activity: .idle,
            message: nil,
            presets: [1: 75, 2: 97, 3: 110, 4: 84]
        )
        let model = PanelModel(
            snapshot: snapshot,
            preset: { recorder.events.append(.slot($0)) },
            save: { _ in
                recorder.events.append(.save)
                return true
            },
            holdBegan: { direction in
                recorder.events.append(.holdBegan(direction))
            },
            holdEnded: { recorder.events.append(.holdEnded) },
            stop: { recorder.events.append(.stop) },
            quit: { recorder.events.append(.quit) }
        )
        model.panelDidOpen()

        let view = PanelView(model: model)
        let size = NSSize(width: 500, height: 120)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.frame = NSRect(origin: .zero, size: size)
        window.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
        window.makeKeyAndOrderFront(nil)
        application.activate(ignoringOtherApps: true)
        window.makeKey()
        pump(0.2)

        var failures = 0

        for slot in 1...4 {
            failures += checkFlat(
                key: .slot(slot),
                label: "flat key \(slot)",
                expected: .slot(slot),
                view: view,
                window: window,
                recorder: recorder
            )
        }
        failures += checkSaveKey(
            view: view,
            window: window,
            model: model
        )
        failures += checkFlat(
            key: .stop,
            label: "flat key stop",
            expected: .stop,
            view: view,
            window: window,
            recorder: recorder
        )

        failures += checkHold(
            key: .up,
            direction: .up,
            label: "raised key up",
            view: view,
            window: window,
            recorder: recorder
        )
        failures += checkHold(
            key: .down,
            direction: .down,
            label: "raised key down",
            view: view,
            window: window,
            recorder: recorder
        )
        failures += checkForcedHold(
            key: .up,
            direction: .up,
            view: view,
            window: window,
            recorder: recorder,
            model: model
        )
        failures += checkForcedBeforeThreeTimes(
            key: .up,
            direction: .up,
            view: view,
            window: window,
            recorder: recorder,
            model: model
        )
        failures += checkForcedAfterMouseUp(
            key: .down,
            direction: .down,
            view: view,
            window: window,
            recorder: recorder,
            model: model
        )
        failures += checkRemovedMidHold(
            key: .up,
            direction: .up,
            view: view,
            window: window,
            recorder: recorder,
            model: model
        )
        failures += checkClosedPanel(
            key: .up,
            direction: .up,
            view: view,
            window: window,
            recorder: recorder,
            model: model
        )

        window.orderOut(nil)
        return failures == 0 ? 0 : 1
    }

    private static func checkFlat(
        key: PanelKeyID,
        label: String,
        expected: UISelfTestRecorder.Event,
        view: PanelView,
        window: NSWindow,
        recorder: UISelfTestRecorder
    ) -> Int {
        recorder.reset()
        guard let point = view.windowPoint(for: key) else {
            print("FAIL \(label): no key frame")
            return 1
        }
        send(.leftMouseDown, at: point, pressure: 1, to: window)
        pump(0.12)
        send(.leftMouseUp, at: point, pressure: 0, to: window)
        pump(0.12)

        guard recorder.events == [expected] else {
            print("FAIL \(label): expected one \(expected), got \(recorder.events)")
            return 1
        }
        print("PASS \(label)")
        return 0
    }

    private static func checkSaveKey(
        view: PanelView,
        window: NSWindow,
        model: PanelModel
    ) -> Int {
        guard let point = view.windowPoint(for: .save) else {
            print("FAIL flat key S: no key frame")
            return 1
        }

        send(.leftMouseDown, at: point, pressure: 1, to: window)
        send(.leftMouseUp, at: point, pressure: 0, to: window)
        pump(0.12)
        let armed = model.snapshot.saveArmed

        send(.leftMouseDown, at: point, pressure: 1, to: window)
        send(.leftMouseUp, at: point, pressure: 0, to: window)
        pump(0.12)
        let disarmed = !model.snapshot.saveArmed

        guard armed && disarmed else {
            print("FAIL flat key S: armed \(armed), disarmed \(disarmed)")
            return 1
        }
        print("PASS flat key S (arm, disarm)")
        return 0
    }

    private static func checkHold(
        key: PanelKeyID,
        direction: MoveDirection,
        label: String,
        view: PanelView,
        window: NSWindow,
        recorder: UISelfTestRecorder
    ) -> Int {
        guard let point = view.windowPoint(for: key) else {
            print("FAIL \(label): no key frame")
            return 1
        }
        var failures = 0

        for press in 1...2 {
            recorder.reset()
            send(.leftMouseDown, at: point, pressure: 1, to: window)
            pump(0.15)
            let beganBeforeUp = recorder.events == [.holdBegan(direction)]

            send(.leftMouseUp, at: point, pressure: 0, to: window)
            pump(0.15)
            let endedAfterUp = recorder.events == [.holdBegan(direction), .holdEnded]

            if !beganBeforeUp || !endedAfterUp {
                print(
                    "FAIL \(label) press \(press): after down \(beganBeforeUp), "
                        + "after up \(endedAfterUp), events \(recorder.events)"
                )
                failures += 1
            }
        }

        if failures == 0 {
            print("PASS \(label) (press, release, press again)")
        }
        return failures
    }

    private static func checkForcedHold(
        key: PanelKeyID,
        direction: MoveDirection,
        view: PanelView,
        window: NSWindow,
        recorder: UISelfTestRecorder,
        model: PanelModel
    ) -> Int {
        guard let point = view.windowPoint(for: key) else {
            print("FAIL forced hold: no key frame")
            return 1
        }
        var failures = 0

        recorder.reset()
        send(.leftMouseDown, at: point, pressure: 1, to: window)
        pump(0.15)
        if recorder.events != [.holdBegan(direction)] {
            print("FAIL forced hold: first press gave \(recorder.events)")
            failures += 1
        }

        model.endHold()
        pump(0.15)
        recorder.reset()

        // The mouse is still down. A drag must not start a second hold.
        send(.leftMouseDragged, at: point, pressure: 1, to: window)
        pump(0.15)
        if recorder.events.contains(where: {
            if case .holdBegan = $0 { return true }
            return false
        }) {
            print("FAIL forced hold: drag restarted the hold, events \(recorder.events)")
            failures += 1
        }

        send(.leftMouseUp, at: point, pressure: 0, to: window)
        pump(0.15)
        recorder.reset()

        send(.leftMouseDown, at: point, pressure: 1, to: window)
        pump(0.15)
        let beganAgain = recorder.events == [.holdBegan(direction)]
        send(.leftMouseUp, at: point, pressure: 0, to: window)
        pump(0.15)
        let endedAgain = recorder.events == [.holdBegan(direction), .holdEnded]

        if !beganAgain || !endedAgain {
            print(
                "FAIL forced hold: press after release began \(beganAgain), "
                    + "ended \(endedAgain), events \(recorder.events)"
            )
            failures += 1
        }

        if failures == 0 {
            print("PASS forced hold (force end, drag, release, press again)")
        }
        return failures
    }

    private static func checkForcedBeforeThreeTimes(
        key: PanelKeyID,
        direction: MoveDirection,
        view: PanelView,
        window: NSWindow,
        recorder: UISelfTestRecorder,
        model: PanelModel
    ) -> Int {
        guard let point = view.windowPoint(for: key) else {
            print("FAIL forced before mouseUp: no key frame")
            return 1
        }
        var failures = 0

        for attempt in 1...3 {
            recorder.reset()
            send(.leftMouseDown, at: point, pressure: 1, to: window)
            pump(0.12)
            guard recorder.events == [.holdBegan(direction)] else {
                print(
                    "FAIL forced before mouseUp \(attempt): press gave \(recorder.events)"
                )
                failures += 1
                send(.leftMouseUp, at: point, pressure: 0, to: window)
                pump(0.12)
                continue
            }

            model.endHold()
            pump(0.12)
            recorder.reset()
            send(.leftMouseUp, at: point, pressure: 0, to: window)
            pump(0.12)
            if !recorder.events.isEmpty {
                print(
                    "FAIL forced before mouseUp \(attempt): release gave \(recorder.events)"
                )
                failures += 1
            }

            recorder.reset()
            send(.leftMouseDown, at: point, pressure: 1, to: window)
            pump(0.12)
            let began = recorder.events == [.holdBegan(direction)]
            send(.leftMouseUp, at: point, pressure: 0, to: window)
            pump(0.12)
            let ended = recorder.events == [.holdBegan(direction), .holdEnded]
            if !began || !ended {
                print(
                    "FAIL forced before mouseUp \(attempt): next press began \(began), "
                        + "ended \(ended), events \(recorder.events)"
                )
                failures += 1
            }
        }

        if failures == 0 {
            print("PASS forced end before mouseUp (three times, next press works)")
        }
        return failures
    }

    private static func checkForcedAfterMouseUp(
        key: PanelKeyID,
        direction: MoveDirection,
        view: PanelView,
        window: NSWindow,
        recorder: UISelfTestRecorder,
        model: PanelModel
    ) -> Int {
        guard let point = view.windowPoint(for: key) else {
            print("FAIL forced after mouseUp: no key frame")
            return 1
        }
        var failures = 0

        recorder.reset()
        send(.leftMouseDown, at: point, pressure: 1, to: window)
        pump(0.12)
        send(.leftMouseUp, at: point, pressure: 0, to: window)
        pump(0.12)
        if recorder.events != [.holdBegan(direction), .holdEnded] {
            print("FAIL forced after mouseUp: press gave \(recorder.events)")
            failures += 1
        }

        model.endHold()
        pump(0.12)
        recorder.reset()

        send(.leftMouseDown, at: point, pressure: 1, to: window)
        pump(0.12)
        let began = recorder.events == [.holdBegan(direction)]
        send(.leftMouseUp, at: point, pressure: 0, to: window)
        pump(0.12)
        let ended = recorder.events == [.holdBegan(direction), .holdEnded]
        if !began || !ended {
            print(
                "FAIL forced after mouseUp: next press began \(began), "
                    + "ended \(ended), events \(recorder.events)"
            )
            failures += 1
        }

        // The key never receives its mouseUp: the very next press must still work.
        recorder.reset()
        send(.leftMouseDown, at: point, pressure: 1, to: window)
        pump(0.12)
        model.endHold()
        pump(0.12)
        recorder.reset()
        send(.leftMouseDown, at: point, pressure: 1, to: window)
        pump(0.12)
        send(.leftMouseUp, at: point, pressure: 0, to: window)
        pump(0.12)
        if recorder.events != [.holdBegan(direction), .holdEnded] {
            print("FAIL lost mouseUp: next press gave \(recorder.events)")
            failures += 1
        }

        if failures == 0 {
            print("PASS forced end after mouseUp (next press works)")
        }
        return failures
    }

    private static func checkRemovedMidHold(
        key: PanelKeyID,
        direction: MoveDirection,
        view: PanelView,
        window: NSWindow,
        recorder: UISelfTestRecorder,
        model: PanelModel
    ) -> Int {
        guard let point = view.windowPoint(for: key) else {
            print("FAIL removed mid-hold: no key frame")
            return 1
        }
        var failures = 0

        recorder.reset()
        send(.leftMouseDown, at: point, pressure: 1, to: window)
        pump(0.12)
        if recorder.events != [.holdBegan(direction)] {
            print("FAIL removed mid-hold: press gave \(recorder.events)")
            failures += 1
        }

        window.contentView = nil
        pump(0.12)
        let endedOnRemoval = recorder.events == [.holdBegan(direction), .holdEnded]
        if !endedOnRemoval {
            print("FAIL removed mid-hold: removal gave \(recorder.events)")
            failures += 1
        }

        window.contentView = view
        view.frame = NSRect(origin: .zero, size: NSSize(width: 500, height: 120))
        model.panelDidOpen()
        window.makeKey()
        pump(0.12)

        recorder.reset()
        send(.leftMouseDown, at: point, pressure: 1, to: window)
        pump(0.12)
        let began = recorder.events == [.holdBegan(direction)]
        send(.leftMouseUp, at: point, pressure: 0, to: window)
        pump(0.12)
        let ended = recorder.events == [.holdBegan(direction), .holdEnded]
        if !began || !ended {
            print(
                "FAIL removed mid-hold: next press began \(began), "
                    + "ended \(ended), events \(recorder.events)"
            )
            failures += 1
        }

        if failures == 0 {
            print("PASS view removed mid-hold (hold ended, next press works)")
        }
        return failures
    }

    private static func checkClosedPanel(
        key: PanelKeyID,
        direction: MoveDirection,
        view: PanelView,
        window: NSWindow,
        recorder: UISelfTestRecorder,
        model: PanelModel
    ) -> Int {
        guard let point = view.windowPoint(for: key) else {
            print("FAIL closed panel: no key frame")
            return 1
        }
        var failures = 0

        model.panelWillClose()
        recorder.reset()
        send(.leftMouseDown, at: point, pressure: 1, to: window)
        pump(0.15)
        let beganWhileClosed = recorder.events.contains(where: {
            if case .holdBegan = $0 { return true }
            return false
        })
        send(.leftMouseUp, at: point, pressure: 0, to: window)
        pump(0.15)
        if beganWhileClosed {
            print("FAIL closed panel: press began a hold, events \(recorder.events)")
            failures += 1
        }

        model.panelDidOpen()
        recorder.reset()
        send(.leftMouseDown, at: point, pressure: 1, to: window)
        pump(0.15)
        let beganAfterOpen = recorder.events == [.holdBegan(direction)]
        send(.leftMouseUp, at: point, pressure: 0, to: window)
        pump(0.15)
        if !beganAfterOpen {
            print("FAIL closed panel: reopening did not restore the hold, events \(recorder.events)")
            failures += 1
        }

        if failures == 0 {
            print("PASS closed panel (ignored while closed, works after open)")
        }
        return failures
    }

    private static func send(
        _ type: NSEvent.EventType,
        at point: NSPoint,
        pressure: Float,
        to window: NSWindow
    ) {
        guard let event = NSEvent.mouseEvent(
            with: type,
            location: point,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: pressure
        ) else { return }
        window.sendEvent(event)
    }

    private static func pump(_ seconds: TimeInterval) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            RunLoop.main.run(until: min(deadline, Date().addingTimeInterval(0.01)))
        }
    }
}
