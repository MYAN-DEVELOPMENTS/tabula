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

        // An absent or off-screen result around unlock must not free up the tile.
        precondition(!tracked.observe(unavailable: true))
        for _ in 0..<4 {
            precondition(!tracked.observe(unavailable: true, recovering: true))
        }
        precondition(!tracked.suspended)
        precondition(!tracked.observe(unavailable: true))
        precondition(tracked.observe(unavailable: true))
        precondition(!tracked.observe(unavailable: true, recovering: true))
        precondition(tracked.suspended)
        precondition(tracked.observe(unavailable: false))

        let rect = CGRect(x: 1280, y: 0, width: 960, height: 1059)
        let offscreen = WindowServerEntry(bounds: rect, onScreen: false)
        let onscreen = WindowServerEntry(bounds: rect, onScreen: true)
        let screen = CGRect(x: 0, y: 0, width: 2240, height: 1080)
        let parked = WindowServerEntry(bounds: rect.offsetBy(dx: 959, dy: 0), onScreen: true)
        precondition(!parked.isVisible(on: [screen]))
        precondition(!offscreen.isVisible(on: [screen]))
        precondition(onscreen.isVisible(on: [screen]))
        precondition(WindowServerEntry.onScreen(rect, in: [offscreen]) == false)
        precondition(WindowServerEntry.onScreen(rect, in: [offscreen, onscreen]) == true)
        precondition(WindowServerEntry.onScreen(rect.offsetBy(dx: 800, dy: 0), in: [offscreen]) == nil)
        // The same WindowServer windows can return with new AX objects and
        // slightly different geometry after unlocking.
        let primary = CGRect(x: 0, y: 31, width: 853, height: 1409)
        let secondary = CGRect(x: 2560, y: 34, width: 668, height: 948)
        let before = [WindowServerEntry(bounds: primary, onScreen: true, number: 3321),
                      WindowServerEntry(bounds: secondary, onScreen: true, number: 2132)]
        let after = [WindowServerEntry(bounds: secondary.offsetBy(dx: 1, dy: 0), onScreen: true, number: 2132),
                     WindowServerEntry(bounds: primary, onScreen: true, number: 3321)]
        let original = WindowServerEntry.numbers(for: [primary, secondary], in: before)
        precondition(original == [3321, 2132])
        precondition(WindowServerEntry.numbers(for: [secondary, primary], in: after) == [2132, 3321])
        precondition(WindowServerEntry.numbers(for: [primary, primary], in: before) == [nil, nil])
        let overlapping = before + [WindowServerEntry(bounds: secondary, onScreen: true, number: 9999)]
        precondition(WindowServerEntry.numbers(for: [primary, secondary], in: overlapping) == [3321, nil])
        precondition(WindowServerEntry.numbers(for: [nil, secondary], in: before) == [nil, 2132])
        print("Window presence and identity tests passed")
    }
}
