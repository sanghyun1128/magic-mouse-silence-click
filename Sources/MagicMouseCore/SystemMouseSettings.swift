import CoreFoundation
import Foundation
import IOKit
import IOKit.hidsystem

/// Reads and caches macOS Magic Mouse system settings (Secondary Click mode, gestures)
/// across CFPreferences (`ByHost` and `AnyHost`), IORegistry (`AppleMultitouchMouseHIDEventDriver`),
/// and `IOHIDEventSystemClient` so changes in System Settings > Mouse apply automatically.
public final class SystemMouseSettings: @unchecked Sendable {
    private let lock = NSLock()
    private var cachedMode: SecondaryClickMode = .rightSide
    private var lastFetchUptime: TimeInterval = -1000
    private let cacheTTL: TimeInterval

    private static let mousePreferenceDomains: [CFString] = [
        "com.apple.AppleMultitouchMouse" as CFString,
        "com.apple.driver.AppleBluetoothMultitouch.mouse" as CFString
    ]

    public init(cacheTTL: TimeInterval = 0.75) {
        self.cacheTTL = cacheTTL
    }

    public func currentSecondaryClickMode(forceRefresh: Bool = false) -> SecondaryClickMode {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        if !forceRefresh, (now - lastFetchUptime) < cacheTTL {
            let mode = cachedMode
            lock.unlock()
            return mode
        }
        lock.unlock()

        let resolved = Self.resolveSecondaryClickMode()

        lock.lock()
        cachedMode = resolved
        lastFetchUptime = now
        lock.unlock()
        return resolved
    }

    public static func resolveSecondaryClickMode() -> SecondaryClickMode {
        // 1. Live HID Event System service properties for Magic Mouse (reflects System Settings immediately)
        if let hidMode = readFromHIDEventSystem() {
            return hidMode
        }

        // 2. IORegistry AppleMultitouchMouseHIDEventDriver properties
        if let registryMode = readFromIORegistry() {
            return registryMode
        }

        // 3. CFPreferences (CurrentHost / ByHost first, then AnyHost)
        if let prefsMode = readFromCFPreferences() {
            return prefsMode
        }

        // Default fallback if macOS has never written an explicit override
        return .off
    }

    public static func parseButtonModeValue(_ value: Any) -> SecondaryClickMode? {
        if let str = value as? String {
            switch str {
            case "TwoButton":
                return .rightSide
            case "TwoButtonSwapped":
                return .leftSide
            case "OneButton":
                return .off
            default:
                break
            }
        }
        if let num = value as? NSNumber {
            // IOHIDButtonModes in <IOKit/hidsystem/IOHIDParameter.h>:
            // kIOHIDButtonMode_BothLeftClicks = 0
            // kIOHIDButtonMode_ReverseLeftRightClicks = 1
            // kIOHIDButtonMode_EnableRightClick = 2
            switch num.intValue {
            case 0:
                return .off
            case 1:
                return .leftSide
            case 2:
                return .rightSide
            default:
                break
            }
        }
        return nil
    }

    // MARK: - Layer 1: IOHIDEventSystemClient

    private static func readFromHIDEventSystem() -> SecondaryClickMode? {
        let client = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault)
        guard let services = IOHIDEventSystemClientCopyServices(client) as? [IOHIDServiceClient] else {
            return nil
        }

        // Generic Desktop (0x01), Mouse (0x02) or Pointer (0x01)
        var fallbackPointerMode: SecondaryClickMode?

        for service in services {
            guard IOHIDServiceClientConformsTo(service, 0x01, 0x02) != 0
                || IOHIDServiceClientConformsTo(service, 0x01, 0x01) != 0 else {
                continue
            }

            let product = (IOHIDServiceClientCopyProperty(service, "Product" as CFString) as? String) ?? ""
            let isAppleMultitouchMouse =
                product.localizedCaseInsensitiveContains("Mouse")
                || (IOHIDServiceClientCopyProperty(service, "MT Built-In" as CFString) != nil)
                || isRegistryIDMagicMouse(IOHIDServiceClientGetRegistryID(service))

            let mode =
                copyModeProperty(from: service, key: "MouseButtonMode" as CFString)
                ?? copyModeProperty(from: service, key: "HIDPointerButtonMode" as CFString)

            if let mode {
                if isAppleMultitouchMouse {
                    return mode
                }
                if fallbackPointerMode == nil {
                    fallbackPointerMode = mode
                }
            }
        }

        // Wait: Only return fallbackPointerMode if no explicit CFPreferences exist,
        // so an external non-Apple mouse doesn't shadow CFPreferences.
        if let prefsMode = readFromCFPreferences() {
            return prefsMode
        }

        if let globalProp = IOHIDEventSystemClientCopyProperty(client, "HIDPointerButtonMode" as CFString),
           let parsed = parseButtonModeValue(globalProp) {
            return parsed
        }

        return fallbackPointerMode
    }

    private static func copyModeProperty(from service: IOHIDServiceClient, key: CFString) -> SecondaryClickMode? {
        guard let raw = IOHIDServiceClientCopyProperty(service, key) else {
            return nil
        }
        return parseButtonModeValue(raw)
    }

    private static func isRegistryIDMagicMouse(_ regIDRef: CFTypeRef?) -> Bool {
        guard let num = regIDRef as? NSNumber else { return false }
        let regID = num.uint64Value
        guard let matching = IORegistryEntryIDMatching(regID) else { return false }
        let entry = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard entry != 0 else { return false }
        defer { IOObjectRelease(entry) }
        return IOObjectConformsTo(entry, "AppleMultitouchMouseHIDEventDriver") != 0
            || IOObjectConformsTo(entry, "BNBMouseDevice") != 0
    }

    // MARK: - Layer 2: IORegistry

    private static func readFromIORegistry() -> SecondaryClickMode? {
        for className in ["AppleMultitouchMouseHIDEventDriver", "BNBMouseDevice"] {
            var iterator: io_iterator_t = 0
            guard IOServiceGetMatchingServices(
                kIOMainPortDefault,
                IOServiceMatching(className),
                &iterator
            ) == KERN_SUCCESS else {
                continue
            }
            defer { IOObjectRelease(iterator) }

            var service = IOIteratorNext(iterator)
            while service != 0 {
                defer {
                    IOObjectRelease(service)
                    service = IOIteratorNext(iterator)
                }
                for key in ["MouseButtonMode", "HIDPointerButtonMode"] {
                    if let prop = IORegistryEntryCreateCFProperty(
                        service,
                        key as CFString,
                        kCFAllocatorDefault,
                        0
                    )?.takeRetainedValue(),
                       let mode = parseButtonModeValue(prop) {
                        return mode
                    }
                }
            }
        }
        return nil
    }

    // MARK: - Layer 3: CFPreferences (ByHost & AnyHost)

    private static func readFromCFPreferences() -> SecondaryClickMode? {
        let hosts: [CFString] = [kCFPreferencesCurrentHost, kCFPreferencesAnyHost]
        for host in hosts {
            for domain in mousePreferenceDomains {
                if let val = CFPreferencesCopyValue(
                    "MouseButtonMode" as CFString,
                    domain,
                    kCFPreferencesCurrentUser,
                    host
                ), let mode = parseButtonModeValue(val) {
                    return mode
                }
            }
        }
        return nil
    }
}
