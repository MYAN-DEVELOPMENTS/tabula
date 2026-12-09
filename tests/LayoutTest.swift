import CoreGraphics

@main
struct LayoutTest {
    static func main() {
        var layout = AppliedLayout()
        let left = CGRect(x: 0, y: 0, width: 500, height: 700)
        let right = CGRect(x: 500, y: 0, width: 500, height: 700)
        let remote = CGRect(x: 1000, y: 0, width: 900, height: 700)
        let frames = ["Slack": left, "Browser": right, "Terminal": remote]

        precondition(layout.update(frames) == Set(frames.keys))
        precondition(layout.update(["Terminal": remote, "Browser": right, "Slack": left]).isEmpty)

        // Switching a workspace on one display only touches that display's windows.
        let switched = ["Editor": left, "Terminal": remote]
        precondition(layout.update(switched) == ["Slack", "Browser", "Editor"])
        precondition(layout.update(switched).isEmpty)

        // A real split change still applies the new geometry.
        let expanded = CGRect(x: 0, y: 0, width: 1000, height: 700)
        precondition(layout.update(["Editor": expanded, "Terminal": remote]) == ["Editor"])
        let partiallyMoved = CGRect(x: 100, y: 0, width: 650, height: 700)
        var retry = FrameRetry()
        precondition(retry.shouldRetry(actual: partiallyMoved, target: right))
        precondition(!retry.shouldRetry(actual: right.offsetBy(dx: 1, dy: 0), target: right))

        var appMinimumSize = FrameRetry()
        for _ in 0..<3 {
            precondition(appMinimumSize.shouldRetry(actual: partiallyMoved, target: right))
        }
        precondition(!appMinimumSize.shouldRetry(actual: partiallyMoved, target: right))
        precondition(!appMinimumSize.isPending)
        precondition(!appMinimumSize.shouldRetry(actual: nil, target: right))
        precondition(!appMinimumSize.shouldRetry(actual: partiallyMoved.offsetBy(dx: 1, dy: 0), target: right))

        // Font zoom can resize an already tiled terminal, including one that
        // previously settled at a size imposed by the app.
        let zoomedTerminal = CGRect(x: 100, y: 0, width: 720, height: 740)
        precondition(appMinimumSize.shouldRetry(actual: zoomedTerminal, target: right))
        precondition(appMinimumSize.isPending)
        precondition(!appMinimumSize.shouldRetry(actual: right, target: right))
        precondition(appMinimumSize.shouldRetry(actual: zoomedTerminal, target: right))

        var delayedAccessibility = FrameRetry()
        precondition(delayedAccessibility.shouldRetry(actual: nil, target: right))
        precondition(!delayedAccessibility.shouldRetry(actual: right, target: right))
        print("Layout and frame recovery tests passed")
    }
}
