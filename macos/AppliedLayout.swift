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

struct FrameRetry {
    private var attemptsLeft = 3

    static func needsUpdate(_ actual: CGRect, _ target: CGRect) -> Bool {
        abs(actual.minX - target.minX) > 1 || abs(actual.minY - target.minY) > 1 ||
        abs(actual.width - target.width) > 1 || abs(actual.height - target.height) > 1
    }

    mutating func shouldRetry(actual: CGRect?, target: CGRect) -> Bool {
        guard attemptsLeft > 0, actual.map({ Self.needsUpdate($0, target) }) != false else { return false }
        attemptsLeft -= 1
        return true
    }
}
