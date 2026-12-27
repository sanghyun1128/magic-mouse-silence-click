import AppKit
import ApplicationServices
import Foundation
import MagicMouseCore

/// Unobtrusive macOS Menu Bar controller (`LSUIElement`) providing zero-config activation,
/// live Accessibility permission auto-recovery, and real-time Magic Mouse & Secondary Click status.
@MainActor
final class StatusBarController: NSObject, NSMenuDelegate {
    private static let enabledDefaultsKey = "tapToClickEnabled"

    private let statusItem: NSStatusItem
    private let menu = NSMenu()

    private let statusMenuItem = NSMenuItem(title: "상태 확인 중...", action: nil, keyEquivalent: "")
    private let secondaryModeMenuItem = NSMenuItem(title: "보조 클릭: 확인 중...", action: nil, keyEquivalent: "")
    private let permissionMenuItem = NSMenuItem(
        title: "⚠️ 손쉬운 사용 권한 허용하기...",
        action: #selector(requestOrOpenAccessibilitySettings),
        keyEquivalent: ""
    )
    private let toggleEnabledMenuItem = NSMenuItem(
        title: "터치하여 클릭 활성화",
        action: #selector(toggleTapToClick),
        keyEquivalent: ""
    )
    private let launchAtLoginMenuItem = NSMenuItem(
        title: "로그인 시 자동 실행",
        action: #selector(toggleLaunchAtLogin),
        keyEquivalent: ""
    )
    private let openMouseSettingsMenuItem = NSMenuItem(
        title: "시스템 마우스 설정 열기...",
        action: #selector(openSystemMouseSettings),
        keyEquivalent: ""
    )
    private let quitMenuItem = NSMenuItem(
        title: "종료",
        action: #selector(quitApp),
        keyEquivalent: "q"
    )

    private let settings: SystemMouseSettings
    private let eventMonitor: SystemEventMonitor
    private let bridge: MultitouchBridge

    private var permissionPollTimer: Timer?
    private var isTrusted: Bool = AXIsProcessTrusted()

    init(
        settings: SystemMouseSettings,
        eventMonitor: SystemEventMonitor,
        bridge: MultitouchBridge
    ) {
        self.settings = settings
        self.eventMonitor = eventMonitor
        self.bridge = bridge
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()

        let defaults = UserDefaults.standard
        if defaults.object(forKey: Self.enabledDefaultsKey) == nil {
            defaults.set(true, forKey: Self.enabledDefaultsKey)
        }
        bridge.isEnabled = defaults.bool(forKey: Self.enabledDefaultsKey)

        LaunchAtLoginManager.configureDefaultOnFirstLaunchIfNeeded()
        configureStatusBarUI()

        bridge.onDeviceCountChanged = { [weak self] _ in
            Task { @MainActor in
                self?.refreshUI()
            }
        }

        checkAccessibilityPermission(promptIfNeeded: true)
        startPermissionWatcherIfNeeded()
        refreshUI()
    }

    private func configureStatusBarUI() {
        menu.delegate = self
        menu.autoenablesItems = false

        statusMenuItem.isEnabled = false
        secondaryModeMenuItem.isEnabled = false

        for item in [
            permissionMenuItem,
            toggleEnabledMenuItem,
            launchAtLoginMenuItem,
            openMouseSettingsMenuItem,
            quitMenuItem
        ] {
            item.target = self
        }

        menu.addItem(statusMenuItem)
        menu.addItem(secondaryModeMenuItem)
        menu.addItem(permissionMenuItem)
        menu.addItem(.separator())
        menu.addItem(toggleEnabledMenuItem)
        if LaunchAtLoginManager.isRunningFromAppBundle {
            menu.addItem(launchAtLoginMenuItem)
        }
        menu.addItem(openMouseSettingsMenuItem)
        menu.addItem(.separator())
        menu.addItem(quitMenuItem)

        statusItem.menu = menu
    }

    func menuWillOpen(_ menu: NSMenu) {
        isTrusted = AXIsProcessTrusted()
        if isTrusted {
            eventMonitor.ensureStarted()
            bridge.rescanDevices()
        }
        _ = settings.currentSecondaryClickMode(forceRefresh: true)
        refreshUI()
    }

    private func checkAccessibilityPermission(promptIfNeeded: Bool) {
        if promptIfNeeded && !AXIsProcessTrusted() {
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            isTrusted = AXIsProcessTrustedWithOptions(options)
        } else {
            isTrusted = AXIsProcessTrusted()
        }

        if isTrusted {
            eventMonitor.ensureStarted()
        }
    }

    private func startPermissionWatcherIfNeeded() {
        guard !isTrusted, permissionPollTimer == nil else { return }
        permissionPollTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] timer in
            guard let self else {
                timer.invalidate()
                return
            }
            Task { @MainActor in
                if AXIsProcessTrusted() {
                    self.isTrusted = true
                    self.permissionPollTimer?.invalidate()
                    self.permissionPollTimer = nil
                    self.eventMonitor.ensureStarted()
                    self.bridge.rescanDevices()
                    self.refreshUI()
                }
            }
        }
    }

    private func refreshUI() {
        let deviceCount = bridge.connectedDeviceCount
        let enabled = bridge.isEnabled
        let mode = settings.currentSecondaryClickMode()

        // Update Menu Bar Icon
        if let button = statusItem.button {
            let symbolName: String
            if !isTrusted {
                symbolName = "exclamationmark.triangle"
            } else if enabled && deviceCount > 0 {
                symbolName = "computermouse.fill"
            } else {
                symbolName = "computermouse"
            }

            if let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "Magic Mouse Silence Click") {
                image.isTemplate = true
                button.image = image
                button.title = ""
            } else {
                button.title = enabled ? "🖱️" : "🖱"
            }
            button.appearsDisabled = !enabled || !isTrusted
            button.toolTip = "Magic Mouse Silence Click (터치하여 클릭)"
        }

        // Update Menu Labels
        permissionMenuItem.isHidden = isTrusted

        if !isTrusted {
            statusMenuItem.title = "⚠️ 손쉬운 사용 권한이 필요합니다"
        } else if !enabled {
            statusMenuItem.title = "⏸ 일시 정지됨"
        } else if deviceCount > 0 {
            statusMenuItem.title = deviceCount == 1
                ? "● 매직마우스 연결됨 (터치 클릭 활성)"
                : "● 매직마우스 \(deviceCount)대 연결됨 (터치 클릭 활성)"
        } else {
            statusMenuItem.title = "○ 매직마우스 연결 대기 중..."
        }

        secondaryModeMenuItem.title = "보조 클릭: \(mode.displayDescription)"
        toggleEnabledMenuItem.state = enabled ? .on : .off
        launchAtLoginMenuItem.state = LaunchAtLoginManager.isEnabled ? .on : .off
    }

    // MARK: - Actions

    @objc private func toggleTapToClick() {
        bridge.isEnabled.toggle()
        UserDefaults.standard.set(bridge.isEnabled, forKey: Self.enabledDefaultsKey)
        refreshUI()
    }

    @objc private func toggleLaunchAtLogin() {
        let target = !LaunchAtLoginManager.isEnabled
        _ = LaunchAtLoginManager.setEnabled(target)
        refreshUI()
    }

    @objc private func requestOrOpenAccessibilitySettings() {
        checkAccessibilityPermission(promptIfNeeded: true)
        startPermissionWatcherIfNeeded()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
        refreshUI()
    }

    @objc private func openSystemMouseSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Mouse-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func quitApp() {
        bridge.stop()
        eventMonitor.stop()
        NSApplication.shared.terminate(nil)
    }
}
