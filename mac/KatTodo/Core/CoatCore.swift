import Foundation

/// Pure Foundation coat definition shared with `shared/coats.json`.
struct CoatSpec: Codable, Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let name: String
    let fur: UInt32
    let stripe: UInt32
    let chest: UInt32
    let outline: UInt32
    let eye: UInt32

    enum CodingKeys: String, CodingKey {
        case id, name, fur, stripe, chest, outline, eye
    }

    init(id: String, name: String, fur: UInt32, stripe: UInt32, chest: UInt32, outline: UInt32, eye: UInt32) {
        self.id = id
        self.name = name
        self.fur = fur & 0xffffff
        self.stripe = stripe & 0xffffff
        self.chest = chest & 0xffffff
        self.outline = outline & 0xffffff
        self.eye = eye & 0xffffff
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        func decodeColor(_ key: CodingKeys) throws -> UInt32 {
            let s = try c.decode(String.self, forKey: key)
            guard let parsed = CoatCore.parse(s) else {
                throw DecodingError.dataCorruptedError(forKey: key, in: c, debugDescription: "Invalid hex color: \(s)")
            }
            return parsed
        }
        fur = try decodeColor(.fur)
        stripe = try decodeColor(.stripe)
        chest = try decodeColor(.chest)
        outline = try decodeColor(.outline)
        eye = try decodeColor(.eye)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(CoatCore.hex(fur), forKey: .fur)
        try c.encode(CoatCore.hex(stripe), forKey: .stripe)
        try c.encode(CoatCore.hex(chest), forKey: .chest)
        try c.encode(CoatCore.hex(outline), forKey: .outline)
        try c.encode(CoatCore.hex(eye), forKey: .eye)
    }
}

struct CoatCatalog: Codable, Equatable, Sendable {
    let base: CoatSpec
    let presets: [CoatSpec]
}

enum CoatCore {
    static let minOutlineR: Double = Double(0x12)
    static let minOutlineG: Double = Double(0x12)
    static let minOutlineB: Double = Double(0x14)

    static let embeddedBase = CoatSpec(
        id: "ginger", name: "Ginger",
        fur: 0xe88c3e, stripe: 0xc46626, chest: 0xffeccd, outline: 0x2e180e, eye: 0x22140c
    )

    static let embeddedCatalog = CoatCatalog(
        base: embeddedBase,
        presets: [
            embeddedBase,
            CoatSpec(id: "golden", name: "Golden", fur: 0xf2b43c, stripe: 0xd8952a, chest: 0xfff0c8, outline: 0x3a2410, eye: 0x22140c),
            CoatSpec(id: "cream", name: "Cream", fur: 0xf3d9b1, stripe: 0xe0be8f, chest: 0xfff6e8, outline: 0x4a3420, eye: 0x22140c),
            CoatSpec(id: "white", name: "White", fur: 0xf7f6f2, stripe: 0xe2e0da, chest: 0xffffff, outline: 0x3a3a40, eye: 0x22140c),
            CoatSpec(id: "grey", name: "Grey tabby", fur: 0x9a9aa2, stripe: 0x76767e, chest: 0xe6e6ea, outline: 0x2a2a30, eye: 0x22140c),
            CoatSpec(id: "blue", name: "Blue grey", fur: 0x7d8aa3, stripe: 0x65718a, chest: 0xb4bed0, outline: 0x22283a, eye: 0x22140c),
            CoatSpec(id: "lilac", name: "Lilac", fur: 0xa99ab8, stripe: 0x8b7ba0, chest: 0xece5f3, outline: 0x2e2438, eye: 0x22140c),
            CoatSpec(id: "black", name: "Black", fur: 0x3c3c43, stripe: 0x2c2c32, chest: 0x55555e, outline: 0x0f0f12, eye: 0xf2d65c),
            CoatSpec(id: "tuxedo", name: "Tuxedo", fur: 0x34343a, stripe: 0x26262b, chest: 0xf4f4f0, outline: 0x0e0e10, eye: 0xf2d65c),
            CoatSpec(id: "chocolate", name: "Chocolate", fur: 0x7a4a32, stripe: 0x5e3726, chest: 0xc9a189, outline: 0x26140c, eye: 0xf2d65c),
            CoatSpec(id: "peach", name: "Peach", fur: 0xf6b08a, stripe: 0xe08f68, chest: 0xfff1e6, outline: 0x3e2016, eye: 0x22140c),
            CoatSpec(id: "sakura", name: "Sakura", fur: 0xf6c3d6, stripe: 0xe3a0bc, chest: 0xfff0f6, outline: 0x4a2434, eye: 0x22140c),
        ]
    )

    static let catalog: CoatCatalog = loadCatalog(bundle: .main)
    static var base: CoatSpec { catalog.base }
    static var presets: [CoatSpec] { catalog.presets }

    static func loadCatalog(from data: Data) -> CoatCatalog? {
        guard let decoded = try? JSONDecoder().decode(CoatCatalog.self, from: data),
              !decoded.presets.isEmpty else {
            return nil
        }
        return decoded
    }

    static func loadCatalog(bundle: Bundle = .main) -> CoatCatalog {
        if let url = bundle.url(forResource: "coats", withExtension: "json"),
           let data = try? Data(contentsOf: url),
           let loaded = loadCatalog(from: data) {
            return loaded
        }
        return embeddedCatalog
    }

    static func preset(id: String) -> CoatSpec? {
        presets.first { $0.id == id }
    }

    /// Custom coat derived from fur & chest, with an outline floor >= 0x121214 so dark coats remain crisp.
    static func custom(fur: UInt32, chest: UInt32) -> CoatSpec {
        let (r, g, b) = rgb(fur)
        let lum = (0.299 * r + 0.587 * g + 0.114 * b) / 255.0
        return CoatSpec(
            id: "custom",
            name: "Custom",
            fur: fur,
            stripe: pack(r * 0.84, g * 0.84, b * 0.84),
            chest: chest,
            outline: pack(max(minOutlineR, r * 0.2), max(minOutlineG, g * 0.2), max(minOutlineB, b * 0.2)),
            eye: lum < 0.35 ? 0xf2d65c : 0x22140c
        )
    }

    static func resolve(coatID: String, customFur: UInt32, customChest: UInt32) -> CoatSpec {
        if coatID == "custom" {
            return custom(fur: customFur, chest: customChest)
        }
        return preset(id: coatID) ?? base
    }

    static func rgb(_ v: UInt32) -> (Double, Double, Double) {
        (Double((v >> 16) & 0xff), Double((v >> 8) & 0xff), Double(v & 0xff))
    }

    static func pack(_ r: Double, _ g: Double, _ b: Double) -> UInt32 {
        func clamp(_ x: Double) -> UInt32 { UInt32(max(0, min(255, x.rounded()))) }
        return (clamp(r) << 16) | (clamp(g) << 8) | clamp(b)
    }

    static func hex(_ v: UInt32) -> String {
        String(format: "%06x", v & 0xffffff)
    }

    static func parse(_ s: String?) -> UInt32? {
        guard var trimmed = s?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        if trimmed.hasPrefix("#") { trimmed.removeFirst() }
        guard trimmed.count == 6, let value = UInt32(trimmed, radix: 16) else { return nil }
        return value & 0xffffff
    }

    /// Remaps opaque RGBA8888 pixels in-place from `base` coat colors to `coat`.
    static func remapRGBA(
        _ pixels: inout [UInt8],
        width: Int,
        height: Int,
        from base: CoatSpec = CoatCore.base,
        to coat: CoatSpec
    ) {
        guard width > 0, height > 0, base != coat else { return }
        let byteCount = width * height * 4
        guard pixels.count >= byteCount else { return }
        pixels.withUnsafeMutableBufferPointer { buffer in
            guard let ptr = buffer.baseAddress else { return }
            remapRGBABuffer(ptr, byteCount: byteCount, from: base, to: coat)
        }
    }

    static func remapRGBABuffer(
        _ px: UnsafeMutablePointer<UInt8>,
        byteCount: Int,
        from base: CoatSpec = CoatCore.base,
        to coat: CoatSpec
    ) {
        guard base != coat, byteCount >= 4 else { return }
        let bFur = base.fur, bStripe = base.stripe, bChest = base.chest, bOutline = base.outline, bEye = base.eye
        let cFur = coat.fur, cStripe = coat.stripe, cChest = coat.chest, cOutline = coat.outline, cEye = coat.eye
        let limit = byteCount - (byteCount % 4)
        for i in stride(from: 0, to: limit, by: 4) where px[i + 3] == 255 {
            let v = (UInt32(px[i]) << 16) | (UInt32(px[i + 1]) << 8) | UInt32(px[i + 2])
            let next: UInt32
            if v == bFur {
                next = cFur
            } else if v == bStripe {
                next = cStripe
            } else if v == bChest {
                next = cChest
            } else if v == bOutline {
                next = cOutline
            } else if v == bEye {
                next = cEye
            } else {
                continue
            }
            px[i] = UInt8((next >> 16) & 0xff)
            px[i + 1] = UInt8((next >> 8) & 0xff)
            px[i + 2] = UInt8(next & 0xff)
        }
    }
}
