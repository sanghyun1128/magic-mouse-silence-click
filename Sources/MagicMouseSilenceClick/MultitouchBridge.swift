import AppKit
import Combine
import CoreFoundation
import Darwin
import Foundation
import IOKit
import MagicMouseCore

/// Dynamically bridges `MultitouchSupport.framework` and IOKit hotplug notifications to observe ONLY
/// Apple Magic Mouse devices (never built-in MacBook trackpads or external Magic Trackpads),
/// automatically reconnecting across Bluetooth idle sleep/wake and macOS sleep/wake cycles.
final class MultitouchBridge: @unchecked Sendable {
    typealias MTDeviceRef = CFTypeRef
    typealias MTContactFrameRefconCallback = @convention(c) (
        UnsafeMutableRawPointer?,
        UnsafeRawPointer?,
        Int32,
        Double,
        Int32,
        UnsafeMutableRawPointer?
    ) -> Int32

    private typealias MTDeviceCreateListFn = @convention(c) () -> Unmanaged<CFArray>?
    private typealias MTDeviceCreateFromServiceFn = @convention(c) (io_service_t) -> Unmanaged<CFTypeRef>?
    private typealias MTDeviceGetServiceFn = @convention(c) (MTDeviceRef) -> io_service_t
    private typealias MTDeviceIsBuiltInFn = @convention(c) (MTDeviceRef) -> Bool
    private typealias MTDeviceGetFamilyIDFn = @convention(c) (MTDeviceRef, UnsafeMutablePointer<Int32>) -> Int32
    private typealias MTDeviceGetSensorSurfaceDimensionsFn = @convention(c) (
        MTDeviceRef,
        UnsafeMutablePointer<Int32>,
        UnsafeMutablePointer<Int32>
    ) -> Int32
    private typealias MTRegisterContactFrameCallbackWithRefconFn = @convention(c) (
        MTDeviceRef,
        MTContactFrameRefconCallback,
        UnsafeMutableRawPointer?
    ) -> Bool
    private typealias MTUnregisterContactFrameCallbackFn = @convention(c) (
        MTDeviceRef,
        MTContactFrameRefconCallback
    ) -> Bool
    private typealias MTDeviceStartFn = @convention(c) (MTDeviceRef, Int32) -> Void
    private typealias MTDeviceStopFn = @convention(c) (MTDeviceRef) -> Void

    private struct Functions {
        let createList: MTDeviceCreateListFn
        let createFromService: MTDeviceCreateFromServiceFn?
        let getService: MTDeviceGetServiceFn?
        let isBuiltIn: MTDeviceIsBuiltInFn
        let getFamilyID: MTDeviceGetFamilyIDFn?
        let getSurfaceDimensions: MTDeviceGetSensorSurfaceDimensionsFn?
        let registerCallback: MTRegisterContactFrameCallbackWithRefconFn
        let unregisterCallback: MTUnregisterContactFrameCallbackFn?
        let startDevice: MTDeviceStartFn
        let stopDevice: MTDeviceStopFn
    }

    fileprivate final class DeviceContext {
        weak var bridge: MultitouchBridge?
        let registryEntryID: UInt64
        let device: MTDeviceRef
        let recognizer: TapRecognizer
        // Filled synchronously by processFrame and consumed on the same serial queue.
        var pendingClick: TapRecognizer.ContactReport?
        var isStopped: Bool = false

        init(
            bridge: MultitouchBridge,
            registryEntryID: UInt64,
            device: MTDeviceRef,
            dimensions: SensorDimensions
        ) {
            self.bridge = bridge
            self.registryEntryID = registryEntryID
            self.device = device
            self.recognizer = TapRecognizer(config: bridge.tapConfig, dimensions: dimensions)
            self.recognizer.onContactEnded = { [weak self] report in
                guard TouchLog.shared.isEnabled else { return }
                if report.isClick {
                    self?.pendingClick = report
                } else {
                    TouchLog.shared.record(report)
                }
            }
        }
    }

    private let processingQueue = DispatchQueue(
        label: "io.github.sanghyun1128.magic-mouse-silence-click.touch-processing",
        qos: .userInteractive
    )

    private var dylibHandle: UnsafeMutableRawPointer?
    private var functions: Functions?
    private var activeDevices: [UInt64: DeviceContext] = [:]

    private var notificationPort: IONotificationPortRef?
    private var matchedIterator: io_iterator_t = 0
    private var terminatedIterator: io_iterator_t = 0
    private var activationObserver: NSObjectProtocol?
    private var frontAppName = "unknown" // Accessed on processingQueue
    private var wakeObserver: NSObjectProtocol?

    private let settings: SystemMouseSettings
    private let eventMonitor: SystemEventMonitor
    private let clickSynthesizer: ClickSynthesizer
    private let debugLogging: Bool

    private var tapConfig = TapPreferences.profile.config

    func apply(_ profile: TapProfile) {
        processingQueue.async { [weak self] in
            guard let self else { return }
            self.tapConfig = profile.config
            for context in self.activeDevices.values {
                context.recognizer.apply(self.tapConfig)
            }
        }
    }

    var isEnabled: Bool = true {
        didSet {
            let enabled = isEnabled
            processingQueue.async { [weak self] in
                guard let self, !enabled else { return }
                for ctx in self.activeDevices.values {
                    ctx.recognizer.reset()
                }
            }
        }
    }

    var onDeviceCountChanged: ((Int) -> Void)?

    @Published private(set) var connectedDeviceCount: Int = 0

    init(
        settings: SystemMouseSettings,
        eventMonitor: SystemEventMonitor,
        clickSynthesizer: ClickSynthesizer,
        debugLogging: Bool = false
    ) {
        self.settings = settings
        self.eventMonitor = eventMonitor
        self.clickSynthesizer = clickSynthesizer
        self.debugLogging = debugLogging
        loadFramework()
    }

    deinit {
        stop()
        if let handle = dylibHandle {
            dlclose(handle)
        }
    }

    @discardableResult
    func start() -> Bool {
        guard functions != nil else {
            if debugLogging {
                print("[MultitouchBridge] Failed to load MultitouchSupport.framework symbols.")
            }
            return false
        }

        _ = TouchLog.shared
        let workspace = NSWorkspace.shared
        let initialApp = workspace.frontmostApplication?.localizedName ?? "unknown"
        processingQueue.async { [weak self] in self?.frontAppName = initialApp }
        activationObserver = workspace.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let name = app?.localizedName ?? "unknown"
            self?.processingQueue.async { [weak self] in self?.frontAppName = name }
        }
        setupIOKitNotifications()
        setupSleepWakeNotifications()
        rescanDevices()
        return true
    }

    func stop() {
        if let activationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(activationObserver)
            self.activationObserver = nil
        }
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        teardownIOKitNotifications()

        processingQueue.sync {
            for (_, context) in activeDevices {
                detachContext(context)
            }
            activeDevices.removeAll()
        }
        updateDeviceCount(0)
    }

    func rescanDevices() {
        processingQueue.async { [weak self] in
            self?.scanAndAttachDevicesOnQueue()
        }
    }

    // MARK: - Dynamic Symbol Loading

    private func loadFramework() {
        let path = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"
        guard let handle = dlopen(path, RTLD_NOW) else {
            return
        }
        dylibHandle = handle

        func sym<T>(_ name: String, as type: T.Type) -> T? {
            guard let ptr = dlsym(handle, name) else { return nil }
            return unsafeBitCast(ptr, to: type)
        }

        guard let createList = sym("MTDeviceCreateList", as: MTDeviceCreateListFn.self),
              let isBuiltIn = sym("MTDeviceIsBuiltIn", as: MTDeviceIsBuiltInFn.self),
              let registerCallback = sym(
                  "MTRegisterContactFrameCallbackWithRefcon",
                  as: MTRegisterContactFrameCallbackWithRefconFn.self
              ),
              let startDevice = sym("MTDeviceStart", as: MTDeviceStartFn.self),
              let stopDevice = sym("MTDeviceStop", as: MTDeviceStopFn.self) else {
            return
        }

        functions = Functions(
            createList: createList,
            createFromService: sym("MTDeviceCreateFromService", as: MTDeviceCreateFromServiceFn.self),
            getService: sym("MTDeviceGetService", as: MTDeviceGetServiceFn.self),
            isBuiltIn: isBuiltIn,
            getFamilyID: sym("MTDeviceGetFamilyID", as: MTDeviceGetFamilyIDFn.self),
            getSurfaceDimensions: sym(
                "MTDeviceGetSensorSurfaceDimensions",
                as: MTDeviceGetSensorSurfaceDimensionsFn.self
            ),
            registerCallback: registerCallback,
            unregisterCallback: sym(
                "MTUnregisterContactFrameCallback",
                as: MTUnregisterContactFrameCallbackFn.self
            ),
            startDevice: startDevice,
            stopDevice: stopDevice
        )
    }

    // MARK: - IOKit Hotplug & Sleep/Wake

    private func setupIOKitNotifications() {
        guard notificationPort == nil else { return }
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        notificationPort = port

        if let rlSource = IONotificationPortGetRunLoopSource(port)?.takeUnretainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), rlSource, .commonModes)
        }

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()

        let matchedCallback: IOServiceMatchingCallback = { refcon, iterator in
            guard let refcon else { return }
            let bridge = Unmanaged<MultitouchBridge>.fromOpaque(refcon).takeUnretainedValue()
            bridge.handleMatchedServices(iterator: iterator)
        }

        let terminatedCallback: IOServiceMatchingCallback = { refcon, iterator in
            guard let refcon else { return }
            let bridge = Unmanaged<MultitouchBridge>.fromOpaque(refcon).takeUnretainedValue()
            bridge.handleTerminatedServices(iterator: iterator)
        }

        if IOServiceAddMatchingNotification(
            port,
            kIOFirstMatchNotification,
            IOServiceMatching("AppleMultitouchDevice"),
            matchedCallback,
            selfPtr,
            &matchedIterator
        ) == KERN_SUCCESS {
            // Drain initial iterator to arm future notifications
            handleMatchedServices(iterator: matchedIterator)
        }

        if IOServiceAddMatchingNotification(
            port,
            kIOTerminatedNotification,
            IOServiceMatching("AppleMultitouchDevice"),
            terminatedCallback,
            selfPtr,
            &terminatedIterator
        ) == KERN_SUCCESS {
            drainTerminatedServices(iterator: terminatedIterator, notify: false)
        }
    }

    private func teardownIOKitNotifications() {
        if matchedIterator != 0 {
            IOObjectRelease(matchedIterator)
            matchedIterator = 0
        }
        if terminatedIterator != 0 {
            IOObjectRelease(terminatedIterator)
            terminatedIterator = 0
        }
        if let port = notificationPort {
            IONotificationPortDestroy(port)
            notificationPort = nil
        }
    }

    private func setupSleepWakeNotifications() {
        guard wakeObserver == nil else { return }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            // Re-scan shortly after wake and again once Bluetooth HID settles
            for delay in [0.6, 2.0] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                    self?.rescanDevices()
                }
            }
        }
    }

    private func handleMatchedServices(iterator: io_iterator_t) {
        var matchedMagicMouseServices: [(entryID: UInt64, service: io_service_t)] = []
        var service = IOIteratorNext(iterator)
        while service != 0 {
            if Self.isMagicMouseIOService(service) {
                var entryID: UInt64 = 0
                IORegistryEntryGetRegistryEntryID(service, &entryID)
                IOObjectRetain(service)
                matchedMagicMouseServices.append((entryID, service))
            }
            IOObjectRelease(service)
            service = IOIteratorNext(iterator)
        }

        guard !matchedMagicMouseServices.isEmpty else { return }

        processingQueue.async { [weak self] in
            guard let self else {
                for item in matchedMagicMouseServices {
                    IOObjectRelease(item.service)
                }
                return
            }
            for item in matchedMagicMouseServices {
                self.attachServiceOnQueue(service: item.service, entryID: item.entryID)
                IOObjectRelease(item.service)
            }
            self.publishCountOnMain()
        }
    }

    private func handleTerminatedServices(iterator: io_iterator_t) {
        drainTerminatedServices(iterator: iterator, notify: true)
    }

    private func drainTerminatedServices(iterator: io_iterator_t, notify: Bool) {
        var terminatedIDs: [UInt64] = []
        var service = IOIteratorNext(iterator)
        while service != 0 {
            var entryID: UInt64 = 0
            if IORegistryEntryGetRegistryEntryID(service, &entryID) == KERN_SUCCESS, entryID != 0 {
                terminatedIDs.append(entryID)
            }
            IOObjectRelease(service)
            service = IOIteratorNext(iterator)
        }

        guard notify, !terminatedIDs.isEmpty else { return }

        processingQueue.async { [weak self] in
            guard let self else { return }
            var removedAny = false
            for id in terminatedIDs {
                if let ctx = self.activeDevices.removeValue(forKey: id) {
                    self.detachContext(ctx)
                    removedAny = true
                    if self.debugLogging {
                        print(String(format: "[MultitouchBridge] Detached Magic Mouse (entryID=0x%llx).", id))
                    }
                }
            }
            if removedAny {
                self.publishCountOnMain()
            }
        }
    }

    // MARK: - Device Enumeration & Filtering

    private func scanAndAttachDevicesOnQueue() {
        guard let fns = functions else { return }

        if let rawList = fns.createList()?.takeRetainedValue() as? [MTDeviceRef] {
            for device in rawList {
                guard isMagicMouseMTDevice(device, functions: fns) else {
                    continue
                }
                let entryID = resolveDeviceKey(for: device, functions: fns)
                guard activeDevices[entryID] == nil else {
                    continue
                }
                attachMTDeviceOnQueue(device: device, entryID: entryID, functions: fns)
            }
        }

        publishCountOnMain()
    }

    private func attachServiceOnQueue(service: io_service_t, entryID: UInt64) {
        guard let fns = functions else { return }
        if activeDevices[entryID] != nil {
            return
        }

        if let createFromService = fns.createFromService,
           let device = createFromService(service)?.takeRetainedValue() {
            attachMTDeviceOnQueue(device: device, entryID: entryID, functions: fns)
        } else {
            // Fallback to full list scan if MTDeviceCreateFromService isn't ready yet
            scanAndAttachDevicesOnQueue()
        }
    }

    private func attachMTDeviceOnQueue(device: MTDeviceRef, entryID: UInt64, functions fns: Functions) {
        var rawW: Int32 = 0
        var rawH: Int32 = 0
        if let getDims = fns.getSurfaceDimensions {
            _ = getDims(device, &rawW, &rawH)
        }
        let dimensions = SensorDimensions.fromRawSurfaceDimensions(width: rawW, height: rawH)

        let context = DeviceContext(
            bridge: self,
            registryEntryID: entryID,
            device: device,
            dimensions: dimensions
        )
        // Retain context pointer explicitly until `detachContext` unregisters the C callback
        let refcon = Unmanaged.passRetained(context).toOpaque()
        let registered = fns.registerCallback(device, multitouchFrameCallback, refcon)
        guard registered else {
            Unmanaged<DeviceContext>.fromOpaque(refcon).release()
            if debugLogging {
                print(String(format: "[MultitouchBridge] Failed to register callback for 0x%llx.", entryID))
            }
            return
        }

        fns.startDevice(device, 0)
        activeDevices[entryID] = context

        if debugLogging {
            print(
                String(
                    format: "[MultitouchBridge] Attached Magic Mouse (id=0x%llx, surface=%.1fx%.1f mm).",
                    entryID,
                    dimensions.widthMM,
                    dimensions.heightMM
                )
            )
        }
    }

    private func detachContext(_ context: DeviceContext) {
        guard !context.isStopped else { return }
        context.isStopped = true
        if let fns = functions {
            _ = fns.unregisterCallback?(context.device, multitouchFrameCallback)
            fns.stopDevice(context.device)
        }
        // Release the balancing retain created when registering the C callback,
        // deferred slightly on `processingQueue` so any in-flight C frame callback has returned.
        let retained = Unmanaged.passUnretained(context)
        processingQueue.asyncAfter(deadline: .now() + 0.25) {
            retained.release()
        }
    }

    private func resolveDeviceKey(for device: MTDeviceRef, functions fns: Functions) -> UInt64 {
        if let getService = fns.getService {
            let service = getService(device)
            if service != 0 {
                var entryID: UInt64 = 0
                if IORegistryEntryGetRegistryEntryID(service, &entryID) == KERN_SUCCESS, entryID != 0 {
                    return entryID
                }
            }
        }
        return UInt64(bitPattern: Int64(Int(bitPattern: Unmanaged.passUnretained(device as AnyObject).toOpaque())))
    }

    private func isMagicMouseMTDevice(_ device: MTDeviceRef, functions fns: Functions) -> Bool {
        // Never attach to built-in chassis trackpads
        if fns.isBuiltIn(device) {
            return false
        }

        // Primary check: inspect the backing IOKit service hierarchy (`AppleMultitouchMouseHIDEventDriver` vs `AppleMultitouchTrackpadHIDEventDriver`)
        if let getService = fns.getService {
            let service = getService(device)
            if service != 0 {
                return Self.isMagicMouseIOService(service)
            }
        }

        // Secondary fallback if service handle is unavailable: Family ID 112/113 corresponds to Magic Mouse hardware
        if let getFamilyID = fns.getFamilyID {
            var familyID: Int32 = -1
            _ = getFamilyID(device, &familyID)
            return familyID == 112 || familyID == 113
        }

        return false
    }

    /// Walks the IOKit `IOService` parent chain of an `AppleMultitouchDevice` node to deterministically distinguish
    /// Magic Mouse (`AppleMultitouchMouseHIDEventDriver` / `BNBMouseDevice`) from both built-in trackpads and external Magic Trackpads.
    static func isMagicMouseIOService(_ service: io_service_t) -> Bool {
        guard service != 0 else { return false }
        var current: io_registry_entry_t = service
        IOObjectRetain(current)
        defer { IOObjectRelease(current) }

        for _ in 0..<6 {
            if IOObjectConformsTo(current, "AppleMultitouchTrackpadHIDEventDriver") != 0
                || IOObjectConformsTo(current, "AppleMultitouchTrackpadDriver") != 0 {
                return false
            }

            if IOObjectConformsTo(current, "AppleMultitouchMouseHIDEventDriver") != 0
                || IOObjectConformsTo(current, "BNBMouseDevice") != 0 {
                return true
            }

            var classNameBuf = [CChar](repeating: 0, count: 128)
            if IOObjectGetClass(current, &classNameBuf) == KERN_SUCCESS {
                let className = String(cString: classNameBuf)
                if className.contains("Trackpad") {
                    return false
                }
                if className.contains("MultitouchMouse") || className.contains("BNBMouse") {
                    return true
                }
            }

            var parent: io_registry_entry_t = 0
            guard IORegistryEntryGetParentEntry(current, kIOServicePlane, &parent) == KERN_SUCCESS,
                  parent != 0 else {
                break
            }
            IOObjectRelease(current)
            current = parent
        }
        return false
    }

    // MARK: - Frame Processing

    fileprivate func handleFrame(
        context: DeviceContext,
        touchesRawPtr: UnsafeRawPointer?,
        numTouches: Int32
    ) {
        guard isEnabled, !context.isStopped else { return }

        let now = ProcessInfo.processInfo.systemUptime
        // Malformed frames must not masquerade as an all-fingers-up report.
        guard (0...32).contains(numTouches), numTouches == 0 || touchesRawPtr != nil else {
            processingQueue.async { [weak context] in context?.recognizer.reset() }
            return
        }
        let count = Int(numTouches)
        var samples: [TouchSample] = []
        if count > 0, let touchesRawPtr {
            let touchesPtr = touchesRawPtr.assumingMemoryBound(to: MTTouch.self)
            samples.reserveCapacity(count)
            for idx in 0..<count {
                samples.append(TouchSample(mtTouch: touchesPtr[idx]))
            }
        }

        processingQueue.async { [weak self, weak context] in
            guard let self, let context, self.isEnabled, !context.isStopped else { return }
            let snapshot = self.eventMonitor.snapshot(at: now)
            let mode = self.settings.currentSecondaryClickMode()

            if let action = context.recognizer.processFrame(
                touches: samples,
                timestamp: now,
                secondaryClickMode: mode,
                snapshot: snapshot,
                appName: self.frontAppName
            ) {
                self.clickSynthesizer.emitClick(
                    action, at: snapshot.cursorPosition, timestamp: now,
                    maxDrift: min(8, context.recognizer.config.maxCursorTravelPx),
                    monitor: self.eventMonitor, report: context.pendingClick
                )
                context.pendingClick = nil
            }
        }
    }

    private func publishCountOnMain() {
        let count = activeDevices.count
        updateDeviceCount(count)
    }

    private func updateDeviceCount(_ count: Int) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if self.connectedDeviceCount != count {
                self.connectedDeviceCount = count
            }
            self.onDeviceCountChanged?(count)
        }
    }
}

private let multitouchFrameCallback: MultitouchBridge.MTContactFrameRefconCallback = {
    _, touchesRawPtr, numTouches, _, _, refcon in
    guard let refcon else { return 0 }
    let context = Unmanaged<MultitouchBridge.DeviceContext>.fromOpaque(refcon).takeUnretainedValue()
    context.bridge?.handleFrame(context: context, touchesRawPtr: touchesRawPtr, numTouches: numTouches)
    return 0
}
