import CoreGraphics

struct AppliedLayout {
    private var frames: [String: CGRect] = [:]

    mutating func update(_ next: [String: CGRect]) -> Set<String> {
        let ids = Set(frames.keys).union(next.keys)
        let changed = ids.filter { frames[$0] != next[$0] }
        frames = next
        return changed
    }
}
