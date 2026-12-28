import AppKit
import ApplicationServices
import Foundation
import MagicMouseCore

/// Unobtrusive macOS Menu Bar controller (`LSUIElement`) providing zero-config activation,
/// live Accessibility permission auto-recovery, and real-time Magic Mouse & Secondary Click status.
@MainActor
final class StatusBarController: NSObject, NSMenuDelegate {
    private static let enabledDefaultsKey = "tapToClickEnabled"

    private static let hiddenDefaultsKey = "hideMenuBarIcon"
    private var statusItem: NSStatusItem?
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
    private let retentionMenu = NSMenu()
    private let loggingMenuItem = NSMenuItem(
        title: "터치 로그 기록 (앱 이름 포함)",
        action: #selector(toggleLogging),
        keyEquivalent: ""
    )
    private let showIconMenuItem = NSMenuItem(
        title: "메뉴 막대에 아이콘 표시",
        action: #selector(toggleMenuBarIcon),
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
    private lazy var tuning = TuningWindow(bridge: bridge)

    @objc private func openTuning() {
        tuning.show()
    }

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
            loggingMenuItem,
            showIconMenuItem,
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
            menu.addItem(showIconMenuItem)
        }
        menu.addItem(openMouseSettingsMenuItem)
        menu.addItem(.separator())
        menu.addItem(withTitle: "탭 인식 설정 및 로그 기반 AI 최적화…", action: #selector(openTuning), keyEquivalent: "").target = self
        menu.addItem(loggingMenuItem)
        for days in TouchLog.retentionChoices {
            let duration = days == 1 ? "24시간" : "\(days)일"
            let title = duration + (days == TouchLog.defaultRetentionDays ? " (기본값)" : "")
            let item = retentionMenu.addItem(withTitle: title, action: #selector(changeRetention(_:)), keyEquivalent: "")
            item.target = self
            item.tag = days
        }
        menu.addItem(withTitle: "로그 보관 및 분석 기간", action: nil, keyEquivalent: "").submenu = retentionMenu
        menu.addItem(withTitle: "터치 로그 열기…", action: #selector(openTouchLogs), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(quitMenuItem)

        if !LaunchAtLoginManager.isRunningFromAppBundle || !UserDefaults.standard.bool(forKey: Self.hiddenDefaultsKey) {
            showStatusItem()
        }
    }

    private func showStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.menu = menu
        statusItem = item
    }

    func showMenuIfHidden() {
        guard statusItem == nil else { return }
        NSApp.activate()
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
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

        // Update Menu Bar Icon (Custom vector template matching the center mouse shape of AppIcon #4)
        if let button = statusItem?.button {
            let isActive = isTrusted && enabled && deviceCount > 0
            button.image = Self.makeCenterMouseMenuBarIcon(active: isActive, needsPermission: !isTrusted)
            button.title = ""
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
        for item in retentionMenu.items {
            item.state = item.tag == TouchLog.shared.retentionDays ? .on : .off
        }
        loggingMenuItem.state = TouchLog.shared.isEnabled ? .on : .off
        showIconMenuItem.state = statusItem == nil ? .off : .on
        launchAtLoginMenuItem.state = LaunchAtLoginManager.isEnabled ? .on : .off
    }

    // MARK: - Actions

    @objc private func toggleMenuBarIcon() {
        if let item = statusItem {
            let alert = NSAlert()
            alert.messageText = "메뉴 막대에서 아이콘을 숨길까요?"
            alert.informativeText = "앱은 계속 실행됩니다. 설정 메뉴를 다시 열려면 Spotlight나 Finder에서 MagicMouseSilenceClick을 다시 여세요."
            alert.addButton(withTitle: "숨기기")
            alert.addButton(withTitle: "취소").keyEquivalent = "\u{1b}"
            NSApp.activate()
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            item.menu = nil
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        } else {
            showStatusItem()
        }
        UserDefaults.standard.set(statusItem == nil, forKey: Self.hiddenDefaultsKey)
        refreshUI()
    }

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

    @objc private func changeRetention(_ sender: NSMenuItem) {
        if sender.tag < TouchLog.shared.retentionDays {
            let alert = NSAlert()
            alert.messageText = "로그 보관 기간을 줄이시겠습니까?"
            alert.informativeText = "최근 \(sender.tag)일보다 오래된 터치 로그는 삭제되며 복구할 수 없습니다."
            alert.addButton(withTitle: "취소")
            alert.addButton(withTitle: "기간 줄이기")
            guard alert.runModal() == .alertSecondButtonReturn else { return }
        }
        TouchLog.shared.retentionDays = sender.tag
        refreshUI()
    }

    @objc private func toggleLogging() {
        TouchLog.shared.isEnabled.toggle()
        refreshUI()
    }

    @objc private func openTouchLogs() {
        let directory = TouchLog.shared.directory
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            NSWorkspace.shared.open(directory)
        } catch {
            NSApp.presentError(error)
        }
    }

    @objc private func quitApp() {
        bridge.stop()
        eventMonitor.stop()
        NSApplication.shared.terminate(nil)
    }

    /// Draws the signature center mouse shape (stadium capsule + upper circular touch well + center tap dot)
    /// as a Retina-sharp macOS template image (`isTemplate = true`) that adapts automatically to Light and Dark menu bars.
    private static func makeCenterMouseMenuBarIcon(active: Bool, needsPermission: Bool) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }

            let capsuleRect = CGRect(x: 3.7, y: 1.0, width: 10.6, height: 16.0)
            let capsuleRadius: CGFloat = 5.3
            let tapCenter = CGPoint(x: 9.0, y: 11.45)
            let outerWellR: CGFloat = 3.15
            let innerDotR: CGFloat = 1.48

            if active {
                // 1. Filled stadium mouse body with upper circular touch well cut out cleanly
                ctx.saveGState()
                let bodyWithHole = CGMutablePath()
                bodyWithHole.addRoundedRect(in: capsuleRect, cornerWidth: capsuleRadius, cornerHeight: capsuleRadius)
                bodyWithHole.addEllipse(in: CGRect(
                    x: tapCenter.x - outerWellR,
                    y: tapCenter.y - outerWellR,
                    width: outerWellR * 2,
                    height: outerWellR * 2
                ))
                ctx.addPath(bodyWithHole)
                ctx.setFillColor(NSColor.black.withAlphaComponent(0.92).cgColor)
                ctx.drawPath(using: .eoFill)
                ctx.restoreGState()

                // 2. Subtle frosted glass tint inside the circular touch well
                ctx.saveGState()
                ctx.setFillColor(NSColor.black.withAlphaComponent(0.16).cgColor)
                ctx.fillEllipse(in: CGRect(
                    x: tapCenter.x - outerWellR,
                    y: tapCenter.y - outerWellR,
                    width: outerWellR * 2,
                    height: outerWellR * 2
                ))
                ctx.restoreGState()

                // 3. Crisp solid center tap dot
                ctx.saveGState()
                ctx.setFillColor(NSColor.black.cgColor)
                ctx.fillEllipse(in: CGRect(
                    x: tapCenter.x - innerDotR,
                    y: tapCenter.y - innerDotR,
                    width: innerDotR * 2,
                    height: innerDotR * 2
                ))
                ctx.restoreGState()
            } else {
                // Outlined stadium mouse + circular touch ring & center tap dot for standby/paused state
                let strokeRect = capsuleRect.insetBy(dx: 0.7, dy: 0.7)
                let strokeRadius = strokeRect.width * 0.5
                ctx.saveGState()
                let outline = CGPath(
                    roundedRect: strokeRect,
                    cornerWidth: strokeRadius,
                    cornerHeight: strokeRadius,
                    transform: nil
                )
                ctx.addPath(outline)
                ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.88).cgColor)
                ctx.setLineWidth(1.4)
                ctx.strokePath()

                let ringR: CGFloat = 2.65
                ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.55).cgColor)
                ctx.setLineWidth(1.0)
                ctx.strokeEllipse(in: CGRect(
                    x: tapCenter.x - ringR,
                    y: tapCenter.y - ringR,
                    width: ringR * 2,
                    height: ringR * 2
                ))

                let dotR: CGFloat = 1.25
                ctx.setFillColor(NSColor.black.withAlphaComponent(0.90).cgColor)
                ctx.fillEllipse(in: CGRect(
                    x: tapCenter.x - dotR,
                    y: tapCenter.y - dotR,
                    width: dotR * 2,
                    height: dotR * 2
                ))

                if needsPermission {
                    // Small badge dot at bottom-right corner when permission is still pending
                    ctx.setBlendMode(.clear)
                    ctx.fillEllipse(in: CGRect(x: 12.2, y: 0.4, width: 4.8, height: 4.8))
                    ctx.setBlendMode(.normal)
                    ctx.setFillColor(NSColor.black.cgColor)
                    ctx.fillEllipse(in: CGRect(x: 13.1, y: 1.3, width: 3.0, height: 3.0))
                }
                ctx.restoreGState()
            }

            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Magic Mouse Silence Click"
        return image
    }
}
