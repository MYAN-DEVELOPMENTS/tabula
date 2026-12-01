@main
struct VisibilityTest {
    static func main() {
        var first = WorkspaceVisibility.unmanaged
        var second = WorkspaceVisibility.unmanaged

        // Workspace I is showing. II is empty until it gets another window.
        precondition(first.update(visible: true, minimized: false) == nil)
        precondition(first.update(visible: false, minimized: false) == .minimize)
        precondition(first.update(visible: false, minimized: true) == nil)
        precondition(first == .hidden)

        // A slow or failed first restore must retain the window and retry.
        precondition(first.update(visible: true, minimized: true) == .restore)
        precondition(first.update(visible: true, minimized: nil) == .restore)
        precondition(first.inTransition && first.ownsMinimization)
        precondition(first.update(visible: true, minimized: true) == .restore)
        precondition(first.update(visible: true, minimized: false) == nil)
        precondition(!first.ownsMinimization)

        // With windows on both workspaces, each key switches their visibility.
        precondition(second.update(visible: false, minimized: false) == .minimize)
        precondition(second.update(visible: false, minimized: true) == nil)
        precondition(second.update(visible: true, minimized: true) == .restore)
        precondition(first.update(visible: false, minimized: false) == .minimize)
        precondition(second.update(visible: true, minimized: false) == nil)
        precondition(first.update(visible: false, minimized: true) == nil)

        // Rapidly switching back still issues a restore while a hide is pending.
        precondition(second.update(visible: false, minimized: false) == .minimize)
        precondition(second.update(visible: true, minimized: false) == .restore)
        precondition(second.update(visible: true, minimized: true) == .restore)
        precondition(second.update(visible: true, minimized: false) == nil)

        var userMinimized = WorkspaceVisibility.unmanaged
        precondition(userMinimized.update(visible: false, minimized: true) == nil)
        precondition(userMinimized.update(visible: true, minimized: true) == nil)
        precondition(!userMinimized.ownsMinimization)
        print("Workspace visibility tests passed")
    }
}
