import SwiftUI
import AppKit

/// AppKit / SwiftUI bridge over pure-Foundation `CoatSpec` and `CoatCore`.
typealias Coat = CoatSpec

extension CoatSpec {
    static var base: CoatSpec { CoatCore.base }
    static var presets: [CoatSpec] { CoatCore.presets }

    static func custom(fur: UInt32, chest: UInt32) -> CoatSpec {
        CoatCore.custom(fur: fur, chest: chest)
    }

    static func rgb(_ v: UInt32) -> (Double, Double, Double) { CoatCore.rgb(v) }
    static func pack(_ r: Double, _ g: Double, _ b: Double) -> UInt32 { CoatCore.pack(r, g, b) }
    static func hex(_ v: UInt32) -> String { CoatCore.hex(v) }
    static func parse(_ s: String?) -> UInt32? { CoatCore.parse(s) }

    static func color(_ v: UInt32) -> Color { Color(hex: hex(v)) }

    static func value(of color: Color) -> UInt32 {
        guard let c = NSColor(color).usingColorSpace(.sRGB) else { return 0 }
        return pack(
            Double(c.redComponent) * 255.0,
            Double(c.greenComponent) * 255.0,
            Double(c.blueComponent) * 255.0
        )
    }

    /// Repaints a ginger-coat sprite sheet CGImage into this coat. Safe to run off the main actor.
    func paint(_ cg: CGImage) -> CGImage? {
        if self == CoatCore.base { return cg }
        let w = cg.width
        let h = cg.height
        guard w > 0, h > 0,
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                data: nil,
                width: w,
                height: h,
                bitsPerComponent: 8,
                bytesPerRow: w * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let px = ctx.data?.bindMemory(to: UInt8.self, capacity: w * h * 4) else { return nil }
        CoatCore.remapRGBABuffer(px, byteCount: w * h * 4, from: CoatCore.base, to: self)
        return ctx.makeImage()
    }
}
