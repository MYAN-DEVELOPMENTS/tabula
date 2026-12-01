import CoreGraphics

@main
struct WindowPresenceTest {
    static func main() {
        var tracked = WindowPresence()
        precondition(!tracked.observe(unavailable: true))
        precondition(!tracked.observe(unavailable: false))
        precondition(!tracked.suspended)

        precondition(!tracked.observe(unavailable: true))
        precondition(tracked.observe(unavailable: true))
        precondition(tracked.suspended)
        precondition(!tracked.observe(unavailable: nil))
        precondition(!tracked.observe(unavailable: true))
        precondition(tracked.suspended)
        precondition(tracked.observe(unavailable: false))
        precondition(!tracked.suspended)

        let rect = CGRect(x: 1280, y: 0, width: 960, height: 1059)
        let offscreen = WindowServerEntry(bounds: rect, onScreen: false)
        let onscreen = WindowServerEntry(bounds: rect, onScreen: true)
        precondition(WindowServerEntry.onScreen(rect, in: [offscreen]) == false)
        precondition(WindowServerEntry.onScreen(rect, in: [offscreen, onscreen]) == true)
        precondition(WindowServerEntry.onScreen(rect.offsetBy(dx: 800, dy: 0), in: [offscreen]) == nil)
        print("Window presence tests passed")
    }
}
