import CoreGraphics

struct WindowPresence {
    private var unavailablePolls = 0
    private(set) var suspended = false

    mutating func observe(unavailable: Bool?, recovering: Bool = false) -> Bool {
        guard let unavailable else { return false }
        if recovering, unavailable {
            // Incomplete Accessibility and WindowServer samples are normal while waking.
            if !suspended { unavailablePolls = 0 }
            return false
        }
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
    let number: CGWindowID

    init(bounds: CGRect, onScreen: Bool, number: CGWindowID = kCGNullWindowID) {
        self.bounds = bounds
        self.onScreen = onScreen
        self.number = number
    }

    func isVisible(on screens: [CGRect]) -> Bool {
        onScreen && !WindowParking.isOutside(bounds, screens: screens)
    }

    private func matches(_ frame: CGRect) -> Bool {
        abs(bounds.minX - frame.minX) < 3 && abs(bounds.minY - frame.minY) < 3 &&
        abs(bounds.width - frame.width) < 3 && abs(bounds.height - frame.height) < 3
    }

    static func onScreen(_ bounds: CGRect, in entries: [Self]) -> Bool? {
        let matches = entries.filter { $0.matches(bounds) }
        return matches.isEmpty ? nil : matches.contains(where: \.onScreen)
    }

    // Window numbers survive replacement of an app's Accessibility objects.
    // Discard ambiguous matches rather than swapping two overlapping windows.
    static func numbers(for frames: [CGRect?], in entries: [Self]) -> [CGWindowID?] {
        let proposals = frames.map { frame -> CGWindowID? in
            guard let frame else { return nil }
            let matching = entries.filter { $0.number != kCGNullWindowID && $0.matches(frame) }
            return matching.count == 1 ? matching.first?.number : nil
        }
        var counts: [CGWindowID: Int] = [:]
        for number in proposals.compactMap({ $0 }) { counts[number, default: 0] += 1 }
        return proposals.map { number in
            guard let number, counts[number] == 1 else { return nil }
            return number
        }
    }

    static func read() -> [pid_t: [Self]] {
        guard let windows = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return [:] }
        var result: [pid_t: [Self]] = [:]
        for window in windows {
            guard window[kCGWindowLayer as String] as? Int == 0,
                  let pid = window[kCGWindowOwnerPID as String] as? pid_t,
                  let number = window[kCGWindowNumber as String] as? CGWindowID,
                  let attributes = window[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: attributes as CFDictionary) else { continue }
            let visible = window[kCGWindowIsOnscreen as String] as? Bool == true
            result[pid, default: []].append(Self(bounds: rect, onScreen: visible, number: number))
        }
        return result
    }
}
