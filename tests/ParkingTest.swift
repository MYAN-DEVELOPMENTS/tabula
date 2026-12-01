import CoreGraphics

@main
struct ParkingTest {
    static func main() {
        let left = CGRect(x: -1600, y: 50, width: 1600, height: 900)
        let main = CGRect(x: 0, y: 0, width: 1710, height: 1107)
        let below = CGRect(x: 500, y: 1107, width: 1200, height: 700)
        let original = CGRect(x: 150, y: 85, width: 850, height: 730)

        let single = WindowParking.positions(for: original, screens: [main])
        precondition(single.count == 2)
        precondition(single.allSatisfy { candidate in
            WindowParking.isOutside(CGRect(origin: candidate, size: original.size), screens: [main])
        })
        precondition(!WindowParking.isOutside(original, screens: [main]))

        let stacked = [left, main, below]
        let available = WindowParking.positions(for: original, screens: stacked)
        precondition(!available.isEmpty)
        precondition(available.allSatisfy { candidate in
            WindowParking.isOutside(CGRect(origin: candidate, size: original.size), screens: stacked)
        })
        // A wide lower monitor makes both bottom corners of the main screen unsafe.
        let wideBelow = CGRect(x: -1200, y: 1107, width: 4200, height: 700)
        let wideStack = WindowParking.positions(for: original, screens: [main, wideBelow])
        precondition(!wideStack.isEmpty)
        precondition(wideStack.allSatisfy { $0.y == wideBelow.maxY - 32 })

        precondition(WindowParking.restoreOrigin(for: original, screens: [main], primary: main) == original.origin)
        let disconnected = CGRect(x: -1500, y: 100, width: 400, height: 500)
        precondition(WindowParking.restoreOrigin(for: disconnected, screens: [main], primary: main) == main.origin)
        print("Window parking tests passed")
    }
}
