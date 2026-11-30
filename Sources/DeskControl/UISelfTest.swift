import AppKit
import DeskCore
import SwiftUI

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
        let actions = PanelActions(
            activateSlot: { recorder.events.append(.slot($0)) },
            toggleSave: { recorder.events.append(.save) },
            holdBegan: { recorder.events.append(.holdBegan($0)) },
            holdEnded: { recorder.events.append(.holdEnded) },
            stop: { recorder.events.append(.stop) },
            quit: { recorder.events.append(.quit) }
        )

        var frames: [PanelKeyID: CGRect] = [:]
        let snapshot = PanelSnapshot(
            link: .ready,
            heightCM: 84,
            isLive: true,
            movement: nil,
            activity: .idle,
            message: nil,
            presets: [1: 75, 2: 97, 3: 110, 4: 84]
        )
        let view = PanelView(
            snapshot: snapshot,
            actions: actions,
            onKeyFrames: { frames = $0 }
        )

        let size = NSSize(width: 500, height: 120)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
        window.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
        window.makeKeyAndOrderFront(nil)
        application.activate(ignoringOtherApps: true)
        window.makeKey()
        pump(0.2)

        let deadline = Date().addingTimeInterval(2)
        while frames.count < 8 && Date() < deadline {
            pump(0.02)
        }

        var failures = 0

        for slot in 1...4 {
            failures += checkFlat(
                key: .slot(slot),
                label: "flat key \(slot)",
                expected: .slot(slot),
                frames: frames,
                window: window,
                recorder: recorder
            )
        }
        failures += checkFlat(
            key: .save,
            label: "flat key S",
            expected: .save,
            frames: frames,
            window: window,
            recorder: recorder
        )
        failures += checkFlat(
            key: .stop,
            label: "flat key stop",
            expected: .stop,
            frames: frames,
            window: window,
            recorder: recorder
        )

        failures += checkHold(
            key: .up,
            direction: .up,
            label: "raised key up",
            frames: frames,
            window: window,
            recorder: recorder
        )
        failures += checkHold(
            key: .down,
            direction: .down,
            label: "raised key down",
            frames: frames,
            window: window,
            recorder: recorder
        )

        window.orderOut(nil)
        return failures == 0 ? 0 : 1
    }

    private static func checkFlat(
        key: PanelKeyID,
        label: String,
        expected: UISelfTestRecorder.Event,
        frames: [PanelKeyID: CGRect],
        window: NSWindow,
        recorder: UISelfTestRecorder
    ) -> Int {
        recorder.reset()
        guard let frame = frames[key] else {
            print("FAIL \(label): no frame reported")
            return 1
        }
        let point = windowPoint(for: frame)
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

    private static func checkHold(
        key: PanelKeyID,
        direction: MoveDirection,
        label: String,
        frames: [PanelKeyID: CGRect],
        window: NSWindow,
        recorder: UISelfTestRecorder
    ) -> Int {
        guard let frame = frames[key] else {
            print("FAIL \(label): no frame reported")
            return 1
        }
        let point = windowPoint(for: frame)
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

    private static func windowPoint(for frame: CGRect) -> NSPoint {
        NSPoint(x: frame.midX, y: 120 - frame.midY)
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
