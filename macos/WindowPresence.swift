import CoreGraphics

struct WindowPresence {
    private var unavailablePolls = 0
    private(set) var suspended = false

    mutating func observe(unavailable: Bool?) -> Bool {
        guard let unavailable else { return false }
        let previous = suspended
        if unavailable {
            if unavailablePolls < 2 { unavailablePolls += 1 }
            suspended = unavailablePolls == 2
        } else {
            unavailablePolls = 0
            suspended = false
        }
        return previous != suspended
    }
}

struct WindowServerEntry {
    let bounds: CGRect
    let onScreen: Bool

    static func onScreen(_ bounds: CGRect, in entries: [Self]) -> Bool? {
        let matches = entries.filter { entry in
            abs(entry.bounds.minX - bounds.minX) < 3 && abs(entry.bounds.minY - bounds.minY) < 3 &&
            abs(entry.bounds.width - bounds.width) < 3 && abs(entry.bounds.height - bounds.height) < 3
        }
        return matches.isEmpty ? nil : matches.contains(where: \.onScreen)
    }

    static func read() -> [pid_t: [Self]] {
        guard let windows = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return [:] }
        var result: [pid_t: [Self]] = [:]
        for window in windows {
            guard window[kCGWindowLayer as String] as? Int == 0,
                  let pid = window[kCGWindowOwnerPID as String] as? pid_t,
                  let attributes = window[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: attributes as CFDictionary) else { continue }
            let visible = window[kCGWindowIsOnscreen as String] as? Bool == true
            result[pid, default: []].append(Self(bounds: rect, onScreen: visible))
        }
        return result
    }
}
