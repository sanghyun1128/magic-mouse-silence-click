import AppKit
import ApplicationServices
import Foundation
import IOKit
import MagicMouseCore

enum AppVersion {
    static let current = "0.3.0"
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let headless: Bool
    private let debugLogging: Bool

    private var settings: SystemMouseSettings?
    private var eventMonitor: SystemEventMonitor?
    private var clickSynthesizer: ClickSynthesizer?
    private var bridge: MultitouchBridge?
    private var statusBarController: StatusBarController?
    private var headlessPermissionTimer: Timer?

    init(headless: Bool, debugLogging: Bool) {
        self.headless = headless
        self.debugLogging = debugLogging
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let settings = SystemMouseSettings()
        let eventMonitor = SystemEventMonitor()
        let clickSynthesizer = ClickSynthesizer(debugLogging: debugLogging)
        let bridge = MultitouchBridge(
            settings: settings,
            eventMonitor: eventMonitor,
            clickSynthesizer: clickSynthesizer,
            debugLogging: debugLogging
        )

        eventMonitor.start()
        _ = bridge.start()

        self.settings = settings
        self.eventMonitor = eventMonitor
        self.clickSynthesizer = clickSynthesizer
        self.bridge = bridge

        if headless {
            if !AXIsProcessTrusted() {
                let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
                _ = AXIsProcessTrustedWithOptions(options)
                print("[MagicMouseSilenceClick] Accessibility permission is required to synthesize clicks.")
                headlessPermissionTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] timer in
                    if AXIsProcessTrusted() {
                        timer.invalidate()
                        Task { @MainActor in
                            self?.headlessPermissionTimer = nil
                            self?.eventMonitor?.ensureStarted()
                            self?.bridge?.rescanDevices()
                            print("[MagicMouseSilenceClick] Accessibility permission granted. Active!")
                        }
                    }
                }
            }
            if debugLogging {
                let mode = settings.currentSecondaryClickMode(forceRefresh: true)
                print("[MagicMouseSilenceClick] Running headless (Secondary click: \(mode.rawValue)).")
            }
        } else {
            statusBarController = StatusBarController(
                settings: settings,
                eventMonitor: eventMonitor,
                bridge: bridge
            )
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        statusBarController?.showMenuIfHidden()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        headlessPermissionTimer?.invalidate()
        bridge?.stop()
        eventMonitor?.stop()
    }
}

private func countConnectedMagicMiceInIORegistry() -> Int {
    var iterator: io_iterator_t = 0
    guard IOServiceGetMatchingServices(
        kIOMainPortDefault,
        IOServiceMatching("AppleMultitouchDevice"),
        &iterator
    ) == KERN_SUCCESS else {
        return 0
    }
    defer { IOObjectRelease(iterator) }

    var count = 0
    var service = IOIteratorNext(iterator)
    while service != 0 {
        if MultitouchBridge.isMagicMouseIOService(service) {
            count += 1
        }
        IOObjectRelease(service)
        service = IOIteratorNext(iterator)
    }
    return count
}

private func printHelp() {
    print(
        """
        magic-mouse-silence-click \(AppVersion.current)
        Tap-to-click for Apple Magic Mouse on macOS (respecting Secondary Click, scrolling, and native gestures).

        USAGE:
          magic-mouse-silence-click [OPTIONS]

        OPTIONS:
          --headless    Run in background daemon mode without a Menu Bar icon
          --debug       Print live touch detection and click synthesis logs to stdout
          --status      Print Accessibility permission, Magic Mouse connection, and Secondary Click setting
          --version     Print version and exit
          -h, --help    Show this help message
        """
    )
}

// MARK: - Entrypoint

let args = Set(CommandLine.arguments.dropFirst())

if args.contains("-h") || args.contains("--help") {
    printHelp()
    exit(0)
}

if args.contains("--version") {
    print(AppVersion.current)
    exit(0)
}

if args.contains("--status") {
    let trusted = AXIsProcessTrusted()
    let miceCount = countConnectedMagicMiceInIORegistry()
    let mode = SystemMouseSettings.resolveSecondaryClickMode()
    print("Version: \(AppVersion.current)")
    print("Accessibility Trusted: \(trusted ? "yes" : "no")")
    print("Connected Magic Mice: \(miceCount)")
    print("Secondary Click Mode: \(mode.rawValue) (\(mode.displayDescription))")
    exit(0)
}

// Prevent duplicate background instances for the same user unless running `--debug`
let debugMode = args.contains("--debug")
let headlessMode = args.contains("--headless")

if !debugMode,
   let bundleID = Bundle.main.bundleIdentifier {
    let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
    let currentPID = ProcessInfo.processInfo.processIdentifier
    if running.contains(where: { $0.processIdentifier != currentPID }) {
        // Another instance of MagicMouseSilenceClick.app is already active in the Menu Bar
        exit(0)
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let delegate = AppDelegate(headless: headlessMode, debugLogging: debugMode)
    app.delegate = delegate
    withExtendedLifetime(delegate) {
        app.run()
    }
}
