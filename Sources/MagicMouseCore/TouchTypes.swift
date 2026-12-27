import CoreGraphics
import Foundation

// MARK: - Raw MultitouchSupport.framework C ABI Types (96 bytes on 64-bit macOS)

public struct MTPoint: Equatable, Sendable {
    public var x: Float
    public var y: Float

    public init(x: Float, y: Float) {
        self.x = x
        self.y = y
    }
}

public struct MTVector: Equatable, Sendable {
    public var position: MTPoint
    public var velocity: MTPoint

    public init(position: MTPoint, velocity: MTPoint = MTPoint(x: 0, y: 0)) {
        self.position = position
        self.velocity = velocity
    }
}

public enum MTTouchState: Int32, Sendable {
    case notTracking = 0
    case startInRange = 1
    case hoverInRange = 2
    case makeTouch = 3
    case touching = 4
    case breakTouch = 5
    case lingerInRange = 6
    case outOfRange = 7

    /// True only when the finger is physically in contact with the capacitive surface.
    /// Hovering states (1, 2, 6, 7) and release transition (5) are excluded.
    public var isActiveContact: Bool {
        self == .makeTouch || self == .touching
    }
}

/// Exact 96-byte C struct layout emitted by MultitouchSupport.framework on 64-bit macOS.
public struct MTTouch: Sendable {
    public var frame: Int32
    public var timestamp: Double
    public var pathIndex: Int32
    public var state: Int32
    public var fingerID: Int32
    public var handID: Int32
    public var normalizedVector: MTVector
    public var zTotal: Float
    public var field9: Int32
    public var angle: Float
    public var majorAxis: Float
    public var minorAxis: Float
    public var absoluteVector: MTVector
    public var field14: Int32
    public var field15: Int32
    public var zDensity: Float
}

// MARK: - Normalized Domain Types

public struct TouchSample: Equatable, Sendable {
    public var fingerID: Int32
    public var state: MTTouchState
    public var position: MTPoint
    public var velocity: MTPoint
    public var zTotal: Float
    public var majorAxis: Float
    public var minorAxis: Float

    public init(
        fingerID: Int32,
        state: MTTouchState,
        position: MTPoint,
        velocity: MTPoint = MTPoint(x: 0, y: 0),
        zTotal: Float = 0.5,
        majorAxis: Float = 9.0,
        minorAxis: Float = 7.0
    ) {
        self.fingerID = fingerID
        self.state = state
        self.position = position
        self.velocity = velocity
        self.zTotal = zTotal
        self.majorAxis = majorAxis
        self.minorAxis = minorAxis
    }

    public init(mtTouch: MTTouch) {
        self.fingerID = mtTouch.fingerID
        self.state = MTTouchState(rawValue: mtTouch.state) ?? .notTracking
        self.position = mtTouch.normalizedVector.position
        self.velocity = mtTouch.normalizedVector.velocity
        self.zTotal = mtTouch.zTotal
        self.majorAxis = mtTouch.majorAxis
        self.minorAxis = mtTouch.minorAxis
    }
}

/// Physical touch sensor dimensions of Magic Mouse (default: 51.52 mm wide x 90.56 mm tall).
public struct SensorDimensions: Equatable, Sendable {
    public static let defaultMagicMouse = SensorDimensions(widthMM: 51.52, heightMM: 90.56)

    public var widthMM: Float
    public var heightMM: Float

    public init(widthMM: Float, heightMM: Float) {
        self.widthMM = widthMM
        self.heightMM = heightMM
    }

    /// Converts raw `MTDeviceGetSensorSurfaceDimensions` integers (in 0.01 mm units) safely.
    public static func fromRawSurfaceDimensions(width: Int32, height: Int32) -> SensorDimensions {
        guard width > 1000, height > 1000 else {
            return .defaultMagicMouse
        }
        let wMM = Float(min(width, height)) / 100.0
        let hMM = Float(max(width, height)) / 100.0
        guard wMM >= 30.0, wMM <= 120.0, hMM >= 50.0, hMM <= 180.0 else {
            return .defaultMagicMouse
        }
        return SensorDimensions(widthMM: wMM, heightMM: hMM)
    }

    public func distanceMM(from a: MTPoint, to b: MTPoint) -> Float {
        let dx = (b.x - a.x) * widthMM
        let dy = (b.y - a.y) * heightMM
        return hypot(dx, dy)
    }

    public func speedMMPerSecond(_ velocity: MTPoint) -> Float {
        hypot(velocity.x * widthMM, velocity.y * heightMM)
    }
}

public enum SecondaryClickMode: String, Equatable, Sendable {
    /// Secondary click disabled (`OneButton` / `kIOHIDButtonMode_BothLeftClicks = 0`)
    case off
    /// Secondary click on right side (`TwoButton` / `kIOHIDButtonMode_EnableRightClick = 2`)
    case rightSide
    /// Secondary click on left side (`TwoButtonSwapped` / `kIOHIDButtonMode_ReverseLeftRightClicks = 1`)
    case leftSide

    public var displayDescription: String {
        switch self {
        case .off:
            return "끔 (단일 왼쪽 클릭)"
        case .rightSide:
            return "오른쪽 클릭 (우측 탭 = 보조 클릭)"
        case .leftSide:
            return "왼쪽 클릭 (좌측 탭 = 보조 클릭)"
        }
    }
}

public enum ClickButton: String, Equatable, Sendable {
    case left
    case right
}

public struct TapClickAction: Equatable, Sendable {
    public let button: ClickButton
    public let clickCount: Int
    public let normalizedX: Float
    public let normalizedY: Float

    public init(button: ClickButton, clickCount: Int, normalizedX: Float, normalizedY: Float) {
        self.button = button
        self.clickCount = clickCount
        self.normalizedX = normalizedX
        self.normalizedY = normalizedY
    }
}

/// Snapshot of current cursor, scroll, and physical mouse button state at a given monotonic timestamp.
public struct SystemActivitySnapshot: Equatable, Sendable {
    public var cursorPosition: CGPoint
    public var isPhysicalButtonPressed: Bool
    public var lastPhysicalClickTimestamp: TimeInterval
    public var isMomentumScrollActive: Bool
    public var lastActiveScrollTimestamp: TimeInterval
    public var doubleClickInterval: TimeInterval

    public init(
        cursorPosition: CGPoint = .zero,
        isPhysicalButtonPressed: Bool = false,
        lastPhysicalClickTimestamp: TimeInterval = -1000,
        isMomentumScrollActive: Bool = false,
        lastActiveScrollTimestamp: TimeInterval = -1000,
        doubleClickInterval: TimeInterval = 0.5
    ) {
        self.cursorPosition = cursorPosition
        self.isPhysicalButtonPressed = isPhysicalButtonPressed
        self.lastPhysicalClickTimestamp = lastPhysicalClickTimestamp
        self.isMomentumScrollActive = isMomentumScrollActive
        self.lastActiveScrollTimestamp = lastActiveScrollTimestamp
        self.doubleClickInterval = doubleClickInterval
    }
}
