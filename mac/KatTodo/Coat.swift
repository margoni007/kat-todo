import SwiftUI
import AppKit

/// A cat colour. cat.png is drawn in the ginger coat; every other coat swaps those exact colours.
struct Coat: Identifiable, Equatable {
    let id: String
    let name: String
    let fur: UInt32, stripe: UInt32, chest: UInt32, outline: UInt32, eye: UInt32

    static let base = Coat(id: "ginger", name: "Ginger", fur: 0xe88c3e, stripe: 0xc46626, chest: 0xffeccd, outline: 0x2e180e, eye: 0x22140c)

    static let presets: [Coat] = [
        base,
        Coat(id: "golden", name: "Golden", fur: 0xf2b43c, stripe: 0xd8952a, chest: 0xfff0c8, outline: 0x3a2410, eye: 0x22140c),
        Coat(id: "cream", name: "Cream", fur: 0xf3d9b1, stripe: 0xe0be8f, chest: 0xfff6e8, outline: 0x4a3420, eye: 0x22140c),
        Coat(id: "white", name: "White", fur: 0xf7f6f2, stripe: 0xe2e0da, chest: 0xffffff, outline: 0x3a3a40, eye: 0x22140c),
        Coat(id: "grey", name: "Grey tabby", fur: 0x9a9aa2, stripe: 0x76767e, chest: 0xe6e6ea, outline: 0x2a2a30, eye: 0x22140c),
        Coat(id: "blue", name: "Blue grey", fur: 0x7d8aa3, stripe: 0x65718a, chest: 0xb4bed0, outline: 0x22283a, eye: 0x22140c),
        Coat(id: "lilac", name: "Lilac", fur: 0xa99ab8, stripe: 0x8b7ba0, chest: 0xece5f3, outline: 0x2e2438, eye: 0x22140c),
        Coat(id: "black", name: "Black", fur: 0x3c3c43, stripe: 0x2c2c32, chest: 0x55555e, outline: 0x0f0f12, eye: 0xf2d65c),
        Coat(id: "tuxedo", name: "Tuxedo", fur: 0x34343a, stripe: 0x26262b, chest: 0xf4f4f0, outline: 0x0e0e10, eye: 0xf2d65c),
        Coat(id: "chocolate", name: "Chocolate", fur: 0x7a4a32, stripe: 0x5e3726, chest: 0xc9a189, outline: 0x26140c, eye: 0xf2d65c),
        Coat(id: "peach", name: "Peach", fur: 0xf6b08a, stripe: 0xe08f68, chest: 0xfff1e6, outline: 0x3e2016, eye: 0x22140c),
        Coat(id: "sakura", name: "Sakura", fur: 0xf6c3d6, stripe: 0xe3a0bc, chest: 0xfff0f6, outline: 0x4a2434, eye: 0x22140c),
    ]

    /// A coat made from two picked colours. Stripes, outline and eyes follow from the fur.
    static func custom(fur: UInt32, chest: UInt32) -> Coat {
        let (r, g, b) = Coat.rgb(fur)
        let lum = (0.299 * r + 0.587 * g + 0.114 * b) / 255
        return Coat(id: "custom", name: "Custom", fur: fur,
                    stripe: Coat.pack(r * 0.84, g * 0.84, b * 0.84),
                    chest: chest,
                    outline: Coat.pack(r * 0.2, g * 0.2, b * 0.2),
                    eye: lum < 0.35 ? 0xf2d65c : 0x22140c)
    }

    static func rgb(_ v: UInt32) -> (Double, Double, Double) {
        (Double((v >> 16) & 0xff), Double((v >> 8) & 0xff), Double(v & 0xff))
    }
    static func pack(_ r: Double, _ g: Double, _ b: Double) -> UInt32 {
        func c(_ x: Double) -> UInt32 { UInt32(max(0, min(255, x.rounded()))) }
        return (c(r) << 16) | (c(g) << 8) | c(b)
    }
    static func hex(_ v: UInt32) -> String { String(format: "%06x", v) }
    static func parse(_ s: String?) -> UInt32? { s.flatMap { UInt32($0, radix: 16) } }

    static func color(_ v: UInt32) -> Color { Color(hex: hex(v)) }
    static func value(of color: Color) -> UInt32 {
        guard let c = NSColor(color).usingColorSpace(.sRGB) else { return 0 }
        return pack(Double(c.redComponent) * 255, Double(c.greenComponent) * 255, Double(c.blueComponent) * 255)
    }

    /// Repaints a sprite sheet drawn in the ginger coat into this coat.
    func paint(_ cg: CGImage) -> CGImage? {
        if self == Coat.base { return cg }
        let w = cg.width, h = cg.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let px = ctx.data?.bindMemory(to: UInt8.self, capacity: w * h * 4) else { return nil }
        let b = Coat.base
        let map: [UInt32: UInt32] = [b.fur: fur, b.stripe: stripe, b.chest: chest, b.outline: outline, b.eye: eye]
        for i in stride(from: 0, to: w * h * 4, by: 4) where px[i + 3] == 255 {
            let v = (UInt32(px[i]) << 16) | (UInt32(px[i + 1]) << 8) | UInt32(px[i + 2])
            if let n = map[v] {
                px[i] = UInt8((n >> 16) & 0xff); px[i + 1] = UInt8((n >> 8) & 0xff); px[i + 2] = UInt8(n & 0xff)
            }
        }
        return ctx.makeImage()
    }
}
