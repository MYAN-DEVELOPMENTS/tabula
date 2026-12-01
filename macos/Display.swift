import AppKit

struct Display: Equatable {
    let id: String
    let name: String
    let frame: CGRect
    let visible: CGRect
    let builtIn: Bool
    let primary: Bool

    static func connected() -> [Display] {
        NSScreen.screens.compactMap { screen in
            let key = NSDeviceDescriptionKey("NSScreenNumber")
            guard let displayID = (screen.deviceDescription[key] as? NSNumber)?.uint32Value else {
                return nil
            }
            let frame = CGDisplayBounds(displayID)
            let usable = screen.visibleFrame
            // AppKit's origin is bottom-left. AX and Quartz use top-left.
            let visible = CGRect(x: frame.minX + usable.minX - screen.frame.minX,
                                 y: frame.minY + screen.frame.maxY - usable.maxY,
                                 width: usable.width, height: usable.height)
            return Display(id: String(displayID), name: screen.localizedName, frame: frame, visible: visible,
                           builtIn: CGDisplayIsBuiltin(displayID) != 0, primary: CGDisplayIsMain(displayID) != 0)
        }.sorted {
            if $0.primary != $1.primary { return $0.primary }
            if $0.frame.minX != $1.frame.minX { return $0.frame.minX < $1.frame.minX }
            if $0.frame.minY != $1.frame.minY { return $0.frame.minY < $1.frame.minY }
            return $0.id < $1.id
        }
    }

    static func resolve(_ names: [String], from origin: String, in displays: [Display]) -> Display? {
        let index = displays.firstIndex { $0.id == origin } ?? 0
        guard displays.indices.contains(index) else { return nil }
        let source = displays[index]
        for name in names {
            let keyword = name.lowercased()
            switch keyword {
            case "next":
                return displays[(index + 1) % displays.count]
            case "prev", "previous":
                return displays[(index + displays.count - 1) % displays.count]
            case "current":
                return source
            case "primary":
                if let match = displays.first(where: \.primary) { return match }
            case "secondary":
                if let match = displays.first(where: { !$0.primary }) { return match }
            case "edp-1", "edp1", "lvds-1", "lvds1", "builtin":
                if let match = displays.first(where: \.builtIn) { return match }
            case "left", "right", "up", "down":
                let horizontal = keyword == "left" || keyword == "right"
                let sign: CGFloat = (keyword == "left" || keyword == "up") ? -1 : 1
                let candidates = displays.compactMap { other -> (Display, CGFloat)? in
                    let dx = other.frame.midX - source.frame.midX
                    let dy = other.frame.midY - source.frame.midY
                    let forward = sign * (horizontal ? dx : dy)
                    guard forward > 0 else { return nil }
                    return (other, forward + 3 * abs(horizontal ? dy : dx))
                }
                if let nearest = candidates.min(by: { $0.1 < $1.1 }) { return nearest.0 }
            default:
                if let match = displays.first(where: { $0.id == name || $0.name == name }) { return match }
            }
        }
        return nil
    }
}
