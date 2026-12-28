import Foundation
import Testing
@testable import MagicMouseCore

struct MouseAppearanceTests {
    @Test func hardwareColorTakesPrecedenceOverNames() {
        #expect(MouseFinish.resolve(vendor: 76, product: 803, colorID: 33, name: "Black") == .white)
        for product in [0x0269, 0x030D, 0x0323] {
            for code in [0x05, 0x09, 0x22] {
                #expect(MouseFinish.resolve(vendor: 76, product: product, colorID: code, name: "White") == .black)
            }
        }
        #expect(MouseFinish.resolve(vendor: 76, product: 804, colorID: 33, name: "Trackpad") == nil)
        #expect(MouseFinish.resolve(vendor: 1, product: 803, colorID: 33, name: "Mouse") == nil)
    }

    @Test func missingColorNeedsUnambiguousName() {
        func detect(_ name: String) -> MouseFinish? {
            MouseFinish.resolve(vendor: 0x05AC, product: 803, colorID: nil, name: name)
        }
        #expect(detect("Magic Mouse (화이트)") == .white)
        #expect(detect("Magic Mouse - BLACK") == .black)
        #expect(detect("매직 마우스 블랙") == .black)
        #expect(detect("Magic Mouse") == nil)
        #expect(detect("Blackbird") == nil)
        #expect(detect("White & Black") == nil)
    }

    @Test func bodyKeepsPhysicalProportionsWithoutChangingSensorGeometry() {
        let size = CGSize(width: 243 * MagicMouseBody.aspectRatio, height: 243)
        let left = MagicMouseBody.point(x: 0, y: 0.5, in: size)
        let right = MagicMouseBody.point(x: 1, y: 0.5, in: size)
        #expect(abs((right.x - left.x) / size.height - 57.1 / 113.5) < 0.00001)
        #expect(MagicMouseBody.point(x: 0.5, y: 1, in: size).y == 0)
        #expect(MagicMouseBody.point(x: 0.5, y: 0, in: size).y == size.height)
        for row in 0...100 {
            let y = CGFloat(row) / 100
            let l = MagicMouseBody.point(x: 0, y: y, in: size)
            let r = MagicMouseBody.point(x: 1, y: y, in: size)
            #expect(l.x >= 0 && l.x <= r.x && r.x <= size.width)
            #expect(abs(l.x + r.x - size.width) < 0.00001)
        }
    }

    @Test func shellMatchesTopViewAtBothEnds() {
        let size = CGSize(width: 1, height: 1)
        // Approximate spans measured in the 460 px wide product photo.
        let samples: [(CGFloat, CGFloat)] = [
            (0, 0), (0.05, 340), (0.10, 404), (0.16, 436), (0.25, 452), (0.5, 460)
        ]
        for (depth, pixels) in samples {
            for y in [depth, 1 - depth] {
                let left = MagicMouseBody.point(x: 0, y: y, in: size)
                let right = MagicMouseBody.point(x: 1, y: y, in: size)
                #expect(abs((right.x - left.x) * 460 - pixels) < 5)
            }
        }
    }
}
