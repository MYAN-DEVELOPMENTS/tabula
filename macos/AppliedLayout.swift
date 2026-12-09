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
    private var constrainedFrame: CGRect?

    var isPending: Bool { constrainedFrame == nil }

    static func needsUpdate(_ actual: CGRect, _ target: CGRect) -> Bool {
        abs(actual.minX - target.minX) > 1 || abs(actual.minY - target.minY) > 1 ||
        abs(actual.width - target.width) > 1 || abs(actual.height - target.height) > 1
    }

    mutating func shouldRetry(actual: CGRect?, target: CGRect) -> Bool {
        if let actual, !Self.needsUpdate(actual, target) {
            self = Self()
            return false
        }
        if let constrainedFrame {
            guard let actual, Self.needsUpdate(actual, constrainedFrame) else { return false }
            self = Self()
        }
        guard attemptsLeft > 0 else {
            // Leave an app-constrained frame alone until its geometry changes again.
            constrainedFrame = actual
            return false
        }
        attemptsLeft -= 1
        return true
    }
}
