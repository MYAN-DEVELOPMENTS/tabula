@main
struct DesktopSessionTest {
    static func main() {
        let both: [String] = ["primary", "external"]
        let one: [String] = ["primary"]
        var session = DesktopSession()

        precondition(session.poll(displays: both, previous: both, now: 0) == .normal)
        session.set(.lock, active: true, now: 1)
        session.set(.displaysAsleep, active: true, now: 2)
        precondition(!session.acceptsInput)
        session.set(.displaysAsleep, active: false, now: 4)
        precondition(session.poll(displays: both, previous: both, now: 5) == .wait)
        session.set(.lock, active: false, now: 6)
        precondition(session.poll(displays: [], previous: both, now: 6.2) == .wait)
        precondition(session.poll(displays: one, previous: both, now: 6.5) == .wait)
        precondition(session.poll(displays: one, previous: both, now: 8) == .wait)
        precondition(session.poll(displays: ["external", "primary"], previous: both, now: 8.05) == .wait)
        precondition(session.poll(displays: both, previous: both, now: 8.1) == .wait)
        precondition(session.poll(displays: [], previous: both, now: 8.3) == .wait)
        precondition(session.poll(displays: both, previous: both, now: 8.5) == .wait)
        precondition(session.poll(displays: both, previous: both, now: 8.9) == .restore)
        precondition(session.acceptsInput)
        precondition(session.poll(displays: both, previous: both, now: 9.1) == .normal)

        session.set(.sleeping, active: true, now: 10)
        session.set(.inactive, active: true, now: 10)
        session.set(.inactive, active: false, now: 20)
        precondition(session.poll(displays: one, previous: both, now: 20.5) == .wait)
        session.set(.sleeping, active: false, now: 21)
        precondition(session.poll(displays: one, previous: both, now: 23) == .wait)
        precondition(session.poll(displays: one, previous: both, now: 25) == .restore)
        print("Lock, wake, and display recovery tests passed")
    }
}
