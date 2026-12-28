import CoreGraphics
import Foundation
import IOKit

/// External dimensions from https://support.apple.com/en-us/121931.
/// SensorDimensions describes a different area and must not be used to size the shell.
package enum MagicMouseBody {
    package static let widthMM: CGFloat = 57.1
    package static let lengthMM: CGFloat = 113.5
    package static let aspectRatio = widthMM / lengthMM

    // Fit the squared span to horizontal slices of Apple's MXK63_AV1 top view.
    // One continuous curve for the shell, exclusion zones and contact markers.
    package static func point(x: CGFloat, y: CGFloat, in size: CGSize) -> CGPoint {
        let v = min(1, max(0, 1 - y))
        let axial = 2 * v - 1
        let squared = axial * axial
        let sixth = squared * squared * squared
        let width = sqrt(max(0, 1 - (0.07 * squared + 0.70 * sixth + 0.23 * pow(sixth, 4))))
        return CGPoint(x: size.width * (0.5 + (x - 0.5) * width), y: size.height * v)
    }
}

package enum MouseFinish: String, Sendable {
    case white, black

    // Only recognize known Magic Mouse products. Trackpads and keyboards may
    // publish the same ColorID on neighboring management services.
    private static let products = [0x0269, 0x030D, 0x0323]

    package static func resolve(vendor: Int, product: Int, colorID: Int?, name: String?) -> MouseFinish? {
        guard vendor == 0x004C || vendor == 0x05AC, products.contains(product) else { return nil }
        // macOS CoreBluetoothUI AssetPaths and AssetPaths-A165 use these
        // black variants for the Magic Mouse and a white default image.
        switch colorID {
        case 0x05, 0x09, 0x22: return .black
        case 0x21: return .white
        default: break
        }
        let tokens = Set((name ?? "").lowercased().components(separatedBy: .alphanumerics.inverted))
        let white = !tokens.isDisjoint(with: ["white", "화이트", "흰색"])
        let black = !tokens.isDisjoint(with: ["black", "블랙", "검정", "검정색", "검은색"])
        guard white != black else { return nil }
        return white ? .white : .black
    }

    package static func connected() -> MouseFinish? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault,
                IOServiceMatching("AppleDeviceManagementHIDEventService"), &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        var detected: MouseFinish?
        while true {
            let service = IOIteratorNext(iterator)
            guard service != 0 else { break }
            defer { IOObjectRelease(service) }
            func property(_ key: String) -> Any? {
                IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
            }
            guard let product = property("ProductID") as? Int, products.contains(product),
                  let vendor = property("VendorID") as? Int, vendor == 0x004C || vendor == 0x05AC else { continue }
            let code = property("ColorID") as? Int
            let finish = resolve(vendor: vendor, product: product, colorID: code, name: nil)
                ?? resolve(vendor: vendor, product: product, colorID: nil, name: property("Product") as? String)
            guard let finish, detected == nil || detected == finish else { return nil }
            detected = finish
        }
        return detected
    }
}
