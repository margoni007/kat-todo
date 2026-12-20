import Foundation

/// Pure Foundation cat animation specification shared with `shared/moves.json`.
struct MoveSpec: Codable, Equatable, Hashable, Sendable {
    let frames: [Int]
    let fps: Double
    let duration: Double
    let weight: Int
    let label: String?

    enum CodingKeys: String, CodingKey {
        case frames, fps, duration, weight, label
    }

    init(frames: [Int], fps: Double, duration: Double, weight: Int, label: String? = nil) {
        self.frames = frames.isEmpty ? [0] : frames
        self.fps = fps > 0 ? fps : 1
        self.duration = max(0, duration)
        self.weight = max(0, weight)
        self.label = label
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedFrames = try c.decode([Int].self, forKey: .frames)
        frames = decodedFrames.isEmpty ? [0] : decodedFrames
        let decodedFPS = try c.decode(Double.self, forKey: .fps)
        fps = decodedFPS > 0 ? decodedFPS : 1
        duration = max(0, try c.decode(Double.self, forKey: .duration))
        weight = max(0, try c.decode(Int.self, forKey: .weight))
        label = try c.decodeIfPresent(String.self, forKey: .label)
    }

    func frame(at t: Double) -> Int {
        guard !frames.isEmpty else { return 0 }
        let safeT = t.isFinite ? max(0, t) : 0
        let idx = Int(safeT * max(0.001, fps)) % frames.count
        return frames[idx]
    }
}

struct IdleLoopSpec: Codable, Equatable, Sendable {
    let frames: [Int]
    let intervalMs: Int

    var intervalSeconds: Double {
        max(0.05, Double(intervalMs) / 1000.0)
    }

    func frame(at referenceTime: Double) -> Int {
        guard !frames.isEmpty else { return 9 }
        let safeT = referenceTime.isFinite ? max(0, referenceTime) : 0
        return frames[Int(safeT / intervalSeconds) % frames.count]
    }
}

struct MovesCatalog: Codable, Equatable, Sendable {
    let walk: MoveSpec
    let dash: MoveSpec
    let celebrate: MoveSpec
    let pet: MoveSpec
    let idleLoop: IdleLoopSpec
    let idles: [MoveSpec]
}

enum MovesCore {
    static let embeddedCatalog = MovesCatalog(
        walk: MoveSpec(frames: [1, 2, 3, 4], fps: 8, duration: 0, weight: 0),
        dash: MoveSpec(frames: [5, 6, 7, 8], fps: 9, duration: 0, weight: 0),
        celebrate: MoveSpec(frames: [21, 9, 21, 10], fps: 5, duration: 1.6, weight: 0),
        pet: MoveSpec(frames: [10, 11, 12, 10], fps: 4, duration: 1.2, weight: 0),
        idleLoop: IdleLoopSpec(frames: [9, 9, 9, 9, 11, 12, 11, 12, 9, 9, 10, 10, 10, 9], intervalMs: 450),
        idles: [
            MoveSpec(frames: [0], fps: 1, duration: 1.0, weight: 3, label: "stands"),
            MoveSpec(frames: [9], fps: 1, duration: 2.2, weight: 3, label: "sits"),
            MoveSpec(frames: [10], fps: 1, duration: 1.8, weight: 2, label: "sits facing you"),
            MoveSpec(frames: [14], fps: 1, duration: 2.5, weight: 2, label: "loafs"),
            MoveSpec(frames: [15], fps: 1, duration: 3.5, weight: 1, label: "naps"),
            MoveSpec(frames: [16, 14], fps: 1.5, duration: 2.0, weight: 1, label: "rolls over"),
            MoveSpec(frames: [11, 12], fps: 3, duration: 2.2, weight: 2, label: "licks a paw"),
            MoveSpec(frames: [13, 9], fps: 2.5, duration: 2.2, weight: 2, label: "grooms"),
            MoveSpec(frames: [17], fps: 1, duration: 1.2, weight: 2, label: "arches its back"),
            MoveSpec(frames: [19], fps: 1, duration: 1.2, weight: 1, label: "stands up tall"),
            MoveSpec(frames: [20], fps: 1, duration: 1.8, weight: 1, label: "turns its back"),
            MoveSpec(frames: [21, 0], fps: 3, duration: 1.0, weight: 2, label: "hops"),
            MoveSpec(frames: [22, 23], fps: 2, duration: 1.6, weight: 2, label: "sniffs around"),
            MoveSpec(frames: [18], fps: 1, duration: 1.0, weight: 1, label: "hisses"),
        ]
    )

    static let catalog: MovesCatalog = loadCatalog(bundle: .main)
    static var walk: MoveSpec { catalog.walk }
    static var dash: MoveSpec { catalog.dash }
    static var celebrate: MoveSpec { catalog.celebrate }
    static var pet: MoveSpec { catalog.pet }
    static var idleLoop: IdleLoopSpec { catalog.idleLoop }
    static var idles: [MoveSpec] { catalog.idles }

    static func loadCatalog(from data: Data) -> MovesCatalog? {
        guard let decoded = try? JSONDecoder().decode(MovesCatalog.self, from: data),
              !decoded.idles.isEmpty,
              !decoded.idleLoop.frames.isEmpty else {
            return nil
        }
        return decoded
    }

    static func loadCatalog(bundle: Bundle = .main) -> MovesCatalog {
        if let url = bundle.url(forResource: "moves", withExtension: "json"),
           let data = try? Data(contentsOf: url),
           let loaded = loadCatalog(from: data) {
            return loaded
        }
        return embeddedCatalog
    }

    static func totalWeight(of moves: [MoveSpec]) -> Int {
        moves.reduce(0) { $0 + max(0, $1.weight) }
    }

    static func selectIdle(from moves: [MoveSpec] = idles, roll: Int) -> MoveSpec {
        guard let first = moves.first else {
            return embeddedCatalog.idles[0]
        }
        let total = totalWeight(of: moves)
        guard total > 0 else { return first }
        var remaining = ((roll % total) + total) % total
        for move in moves {
            let w = max(0, move.weight)
            if remaining < w { return move }
            remaining -= w
        }
        return first
    }

    static func randomIdle(from moves: [MoveSpec] = idles) -> MoveSpec {
        let total = totalWeight(of: moves)
        guard total > 0 else { return moves.first ?? embeddedCatalog.idles[0] }
        return selectIdle(from: moves, roll: Int.random(in: 0..<total))
    }
}
