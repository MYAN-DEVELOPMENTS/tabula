import CoreGraphics

enum WindowParking {
    static func isOutside(_ window: CGRect, screens: [CGRect]) -> Bool {
        !screens.contains { screen in
            let overlap = screen.intersection(window)
            return !overlap.isNull && overlap.width > 2 && overlap.height > 2
        }
    }

    static func positions(for window: CGRect, screens: [CGRect]) -> [CGPoint] {
        // Leave a point at the side of an output so macOS can still associate
        // the window with a display. Reject corners occupied by another output.
        let sortedScreens = screens.sorted { first, second in
            overlapArea(first.intersection(window)) > overlapArea(second.intersection(window))
        }
        return sortedScreens.flatMap { screen -> [CGPoint] in
            let y = screen.maxY - 32
            return [CGPoint(x: screen.maxX - 1, y: y),
                    CGPoint(x: screen.minX - window.width + 1, y: y)]
        }.filter { origin in
            isOutside(CGRect(origin: origin, size: window.size), screens: screens)
        }
    }

    static func restoreOrigin(for original: CGRect, screens: [CGRect], primary: CGRect?) -> CGPoint {
        if isOutside(original, screens: screens), let primary {
            return primary.origin
        }
        return original.origin
    }

    private static func overlapArea(_ rect: CGRect) -> CGFloat {
        rect.isNull ? 0 : rect.width * rect.height
    }
}
