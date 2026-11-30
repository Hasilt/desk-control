import AppKit
import Foundation

let arguments = CommandLine.arguments

// UI self-test is handled before any link, panel or app delegate is created.
if arguments.contains("--ui-selftest") {
    MainActor.assumeIsolated {
        exit(UISelfTest.run())
    }
}

// Screenshot rendering is handled before any link, panel or app delegate is
// created, so it can never touch Bluetooth.
if let flagIndex = arguments.firstIndex(of: "--render-screenshots") {
    let directory = flagIndex + 1 < arguments.count
        ? arguments[flagIndex + 1]
        : "docs/screenshots"
    MainActor.assumeIsolated {
        Screenshots.render(to: directory)
    }
    exit(0)
}

// A short-lived visual preview: a real status item and the real panel with
// fixed data and inert actions, before any link or app delegate exists.
if let flagIndex = arguments.firstIndex(of: "--ui-preview") {
    let rawSeconds = flagIndex + 1 < arguments.count
        ? Double(arguments[flagIndex + 1])
        : nil
    let seconds = min(max(rawSeconds ?? 3, 0), 30)
    MainActor.assumeIsolated {
        UIPreview.run(seconds: seconds)
    }
    exit(0)
}

// A second launch must not create a second controller or Bluetooth scan.
if let bundleIdentifier = Bundle.main.bundleIdentifier {
    let others = NSRunningApplication
        .runningApplications(withBundleIdentifier: bundleIdentifier)
        .filter { $0.processIdentifier != getpid() }
    if !others.isEmpty {
        exit(0)
    }
}

let application = NSApplication.shared
MainActor.assumeIsolated {
    let delegate = AppDelegate()
    application.delegate = delegate
    application.setActivationPolicy(.accessory)
    application.run()
}
