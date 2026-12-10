import AppKit
import ApplicationServices

final class Manager: NSObject, NSApplicationDelegate {
    private let core: Core
    private let promptForAccess: Bool
    private let readConfiguration: () throws -> Configuration
    private var configuration: Configuration
    private static let screenLocked = Notification.Name("com.apple.screenIsLocked")
    private static let screenUnlocked = Notification.Name("com.apple.screenIsUnlocked")

    private var desktop = DesktopSession()
    private var outputNames = [Display]()
    private var windows: [String: Window] = [:]
    private var elements: [AXUIElement: String] = [:]
    private var windowNumbers: [String: CGWindowID] = [:]
    private var recoverWindowsUntil: Double = 0
    private var applications: [pid_t: AXUIElement] = [:]
    private var visibility: [String: WorkspaceVisibility] = [:]
    private var parkedFrames: [String: CGRect] = [:]
    private var pendingVisibility = Set<String>()
    private var frameRetries: [String: FrameRetry] = [:]
    private var presence: [String: WindowPresence] = [:]
    private var pendingRaise: (id: String, deadline: Date)?
    private var inspectedInitialWindows = false
    private var workspaceRows: [(String, String)] = []
    private var workspaceFrames: [String: CGRect] = [:]
    private var appliedLayout = AppliedLayout()
    private var populatedOutputs = Set<String>()
    private var display = ""
    private var workspace = ""
    private var serial = 0
    private var lastFocus = ""
    private var lastMouse: CGPoint?
    private var ignoreFocusUntil = Date.distantPast
    private var ignoreNativeFocusUntil = Date.distantPast
    private var timer: Timer?
    private var eventTap: CFMachPort?
    private var tapSource: CFRunLoopSource?
    private var keysDown = Set<CGKeyCode>()
    private var statusItem: NSStatusItem?
    private var signals: [DispatchSourceSignal] = []
    private var restoring = false
    private let systemAX = AXUIElementCreateSystemWide()
    private(set) var failed = false

    init(core: Core, configuration: Configuration, promptForAccess: Bool,
         readConfiguration: @escaping () throws -> Configuration) {
        self.core = core
        self.promptForAccess = promptForAccess
        self.configuration = configuration
        self.readConfiguration = readConfiguration
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification,
                     NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification,
                     NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification] {
            workspace.addObserver(self, selector: #selector(desktopChanged(_:)), name: name, object: nil)
        }
        let distributed = DistributedNotificationCenter.default()
        for name in [Self.screenLocked, Self.screenUnlocked] {
            distributed.addObserver(self, selector: #selector(desktopChanged(_:)), name: name,
                                    object: nil, suspensionBehavior: .deliverImmediately)
        }
    }

    @objc private func desktopChanged(_ notification: Notification) {
        let name = notification.name
        let update = { [weak self] in self?.updateDesktop(for: name) }
        if Thread.isMainThread {
            update()
        } else {
            DispatchQueue.main.async { update() }
        }
    }

    private func updateDesktop(for name: Notification.Name) {
        guard !restoring else { return }
        let change: (DesktopSession.Interruption, Bool)
        switch name {
        case Self.screenLocked: change = (.lock, true)
        case Self.screenUnlocked: change = (.lock, false)
        case NSWorkspace.sessionDidResignActiveNotification: change = (.inactive, true)
        case NSWorkspace.sessionDidBecomeActiveNotification: change = (.inactive, false)
        case NSWorkspace.willSleepNotification: change = (.sleeping, true)
        case NSWorkspace.didWakeNotification: change = (.sleeping, false)
        case NSWorkspace.screensDidSleepNotification: change = (.displaysAsleep, true)
        case NSWorkspace.screensDidWakeNotification: change = (.displaysAsleep, false)
        default: return
        }
        desktop.set(change.0, active: change.1, now: ProcessInfo.processInfo.systemUptime)
        if change.1 {
            keysDown.removeAll()
            pendingRaise = nil
            lastMouse = nil
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            guard AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": promptForAccess] as CFDictionary) else {
                throw TabulaError("Allow Tabula in System Settings → Privacy & Security → Accessibility, then reopen it.")
            }
            AXUIElementSetMessagingTimeout(systemAX, 0.15)
            try installTap()
            for number in [SIGINT, SIGTERM] {
                signal(number, SIG_IGN)
                let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
                source.setEventHandler { NSApp.terminate(nil) }
                source.resume()
                signals.append(source)
            }

            statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            try applyOptions()
            try poll()
            timer = Timer.scheduledTimer(withTimeInterval: 0.30, repeats: true) { [weak self] _ in
                self?.perform { try self?.poll() }
            }
        } catch {
            fail(error)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        restore()
    }

    func restore() {
        guard !restoring else { return }
        restoring = true
        timer?.invalidate()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
        if let eventTap { CGEvent.tapEnable(tap: eventTap, enable: false) }
        for (id, frame) in parkedFrames {
            putBack(id, frame: frame)
        }
        for (id, state) in visibility where state.ownsMinimization {
            windows[id]?.element.set(kAXMinimizedAttribute, kCFBooleanFalse)
        }
        core.close()
    }

    private func fail(_ error: Error) {
        failed = true
        fputs("Tabula: \(error.localizedDescription)\n", stderr)
        restore()
        NSApp.stop(nil)
        // Wake the AppKit event loop when failure comes from an event source.
        if let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [],
                                         timestamp: 0, windowNumber: 0, context: nil,
                                         subtype: 0, data1: 0, data2: 0) {
            NSApp.postEvent(event, atStart: true)
        }
    }

    private func perform(_ operation: () throws -> Void) {
        guard !restoring else { return }
        do {
            try operation()
        } catch {
            fail(error)
        }
    }

    private func installTap() throws {
        let events = [CGEventType.keyDown, .keyUp, .leftMouseDown, .rightMouseDown]
        let mask = events.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        let callback: CGEventTapCallBack = { _, type, event, userInfo in
            guard let userInfo else { return Unmanaged.passUnretained(event) }
            return Unmanaged<Manager>.fromOpaque(userInfo).takeUnretainedValue().receive(type, event)
        }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                         options: .defaultTap, eventsOfInterest: mask, callback: callback,
                                         userInfo: Unmanaged.passUnretained(self).toOpaque()) else {
            if promptForAccess && !CGPreflightListenEventAccess() { _ = CGRequestListenEventAccess() }
            throw TabulaError("Could not register global shortcuts. Check Accessibility and Input Monitoring permissions, then reopen Tabula.")
        }
        eventTap = tap
        tapSource = CFMachPortCreateRunLoopSource(nil, tap, 0)
        if let tapSource { CFRunLoopAddSource(CFRunLoopGetMain(), tapSource, .commonModes) }
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    private func receive(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            keysDown.removeAll()
            if let eventTap { CGEvent.tapEnable(tap: eventTap, enable: true) }
        } else if !desktop.acceptsInput {
            return Unmanaged.passUnretained(event)
        } else if type == .keyUp {
            if keysDown.remove(Shortcut(event: event).code) != nil { return nil }
        } else if type == .keyDown {
            let shortcut = Shortcut(event: event)
            if let commands = configuration.bindings[shortcut] {
                let repeatEvent = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
                keysDown.insert(shortcut.code)
                if !repeatEvent {
                    let point = cursorPosition()
                    DispatchQueue.main.async { [weak self] in
                        self?.perform { try self?.run(commands, at: point) }
                    }
                }
                return nil
            }
        } else if type == .leftMouseDown || type == .rightMouseDown {
            let point = event.location
            DispatchQueue.main.async { [weak self] in
                self?.perform { try self?.click(on: point) }
            }
        }
        return Unmanaged.passUnretained(event)
    }

    private func click(on point: CGPoint) throws {
        guard desktop.acceptsInput, let clicked = displayAt(point), clicked.id != display else { return }
        try core.send(["activate", clicked.id])
        try snapshot(apply: false)
    }

    private func applyOptions() throws {
        try core.send(["auto-back", configuration.autoBackAndForth ? "yes" : "no"])
        for name in configuration.workspaceNames where name.contains(":") {
            try core.send(["declare", name])
        }
    }

    private func refreshDisplays(_ attached: [Display]) throws {
        guard !attached.isEmpty, attached != outputNames else { return }
        outputNames = attached
        try applyPins()
        try core.send(["displays"] + attached.map(\.id))
    }

    private func applyPins() throws {
        try core.send(["clear-pins"])
        for (workspace, names) in configuration.pins {
            if let match = Display.resolve(names, from: outputNames.first?.id ?? "", in: outputNames) {
                try core.send(["pin", workspace, match.id])
            }
        }
    }

    private func displayAt(_ point: CGPoint) -> Display? {
        outputNames.first { $0.frame.contains(point) }
    }

    private func displayFor(_ frame: CGRect) -> Display? {
        let overlapping = outputNames.map { item -> (Display, CGFloat) in
            let overlap = item.frame.intersection(frame)
            return (item, overlap.isNull ? 0 : overlap.width * overlap.height)
        }
        if let (output, area) = overlapping.max(by: { $0.1 < $1.1 }), area > 0 { return output }
        return nil
    }

    private func axApplication(_ pid: pid_t) -> AXUIElement {
        if let existing = applications[pid] { return existing }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.15)
        applications[pid] = app
        return app
    }

    private func find(_ element: AXUIElement, pid: pid_t) -> String? {
        if let id = elements[element] { return id }
        // Some applications wrap the same window in a new AX element.
        return windows.first { _, window in
            window.application.processIdentifier == pid && CFEqual(window.element, element)
        }?.key
    }

    private func focusedWindow() -> String {
        guard let frontmost = NSWorkspace.shared.frontmostApplication,
              let focused = axApplication(frontmost.processIdentifier).element(kAXFocusedWindowAttribute) else { return "" }
        return find(focused, pid: frontmost.processIdentifier) ?? ""
    }

    private func hoveredWindow(at point: CGPoint) -> String {
        var hit: AXUIElement?
        if AXUIElementCopyElementAtPosition(systemAX, Float(point.x), Float(point.y), &hit) == .success,
           let hit {
            let candidates = [hit, hit.element(kAXWindowAttribute)].compactMap { $0 }
            for candidate in candidates {
                var pid: pid_t = 0
                if AXUIElementGetPid(candidate, &pid) == .success,
                   let id = find(candidate, pid: pid), !isHidden(id) {
                    return id
                }
            }
        }
        guard let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return "" }
        for row in rows {
            guard row[kCGWindowLayer as String] as? Int == 0,
                  let pid = row[kCGWindowOwnerPID as String] as? pid_t,
                  let bounds = row[kCGWindowBounds as String] as? [String: Any],
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  frame.contains(point) else { continue }
            let title = row[kCGWindowName as String] as? String
            let matches = windows.filter { id, window in
                guard window.application.processIdentifier == pid, !isHidden(id),
                      let actual = window.element.frame else { return false }
                return abs(actual.minX - frame.minX) < 3 && abs(actual.minY - frame.minY) < 3 &&
                    abs(actual.width - frame.width) < 3 && abs(actual.height - frame.height) < 3
            }
            if matches.count > 1, let title,
               let match = matches.first(where: { $0.value.element.attribute(kAXTitleAttribute) as? String == title }) {
                return match.key
            }
            if matches.count == 1 { return matches.first?.key ?? "" }
            let focus = focusedWindow()
            return matches[focus] == nil ? "" : focus
        }
        return ""
    }

    private func poll() throws {
        guard !desktop.isInterrupted else { return }
        let before = outputNames
        let attached = Display.connected()
        let now = ProcessInfo.processInfo.systemUptime
        let next = desktop.poll(displays: attached.map(\.id), previous: before.map(\.id), now: now)
        guard next != .wait else { return }

        try refreshDisplays(attached)
        if before.isEmpty, let point = cursorPosition(), let initial = displayAt(point) {
            try core.send(["activate", initial.id])
        }

        let restoringLayout = next == .restore
        if restoringLayout {
            recoverWindowsUntil = now + 5
            lastMouse = cursorPosition()
            ignoreNativeFocusUntil = Date().addingTimeInterval(0.55)
        }
        let recoveringWindows = now < recoverWindowsUntil
        let displaysChanged = before != outputNames
        var changed = displaysChanged
        var layoutChanged = displaysChanged
        if displaysChanged { try snapshot(apply: false) }
        var seen = Set<String>()
        var surveyed = Set<pid_t>()
        var sampledWindows: [pid_t: [WindowServerEntry]]?
        func serverWindows() -> [pid_t: [WindowServerEntry]] {
            if let sampledWindows { return sampledWindows }
            let sample = WindowServerEntry.read()
            sampledWindows = sample
            return sample
        }
        let running = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && !$0.isTerminated && $0.processIdentifier != getpid()
        }
        let pids = Set(running.map(\.processIdentifier))
        applications = applications.filter { pids.contains($0.key) }

        for app in running {
            let pid = app.processIdentifier
            guard let elements = axApplication(pid).attribute(kAXWindowsAttribute) as? [AXUIElement] else { continue }
            surveyed.insert(pid)
            let matches = elements.map { find($0, pid: pid) }
            // Reserve known AX matches before associating any replacement objects.
            seen.formUnion(matches.compactMap { $0 })
            guard matches.contains(where: { $0.flatMap { windowNumbers[$0] } == nil }) else { continue }
            let frames = elements.map(\.frame)
            let numbers = WindowServerEntry.numbers(for: frames, in: serverWindows()[pid] ?? [])
            for index in elements.indices {
                let number = numbers[index]
                if let id = matches[index] {
                    if windowNumbers[id] == nil { windowNumbers[id] = number }
                    continue
                }
                let element = elements[index]
                let window = Window(element: element, application: app)
                if let number, let id = windows.first(where: { id, existing in
                    existing.application.processIdentifier == pid && windowNumbers[id] == number
                })?.key {
                    guard !seen.contains(id), let previous = windows[id] else { continue }
                    self.elements.removeValue(forKey: previous.element)
                    self.elements[element] = id
                    windows[id] = window
                    frameRetries.removeValue(forKey: id)
                    pendingVisibility.insert(id)
                    seen.insert(id)
                    continue
                }
                guard window.manageable, let frame = frames[index] else { continue }
                // An unmatched AX object can still be a window we know.
                // Give an app with missing windows time to reattach them after wake.
                if recoveringWindows,
                   windows.contains(where: { id, existing in
                       existing.application.processIdentifier == pid && !seen.contains(id)
                   }) { continue }
                let physical = displayFor(frame)?.id ?? outputNames.first?.id ?? ""
                let useActiveDisplay = inspectedInitialWindows && !recoveringWindows &&
                    outputNames.contains { $0.id == display }
                let origin = useActiveDisplay ? display : physical
                guard !origin.isEmpty else { continue }
                serial += 1
                let id = "win:\(serial)"
                let properties = window.properties
                let assigned = configuration.rules.first { $0.matches(properties) }?.workspace ?? ""
                try core.send(["open", id, assigned, origin])
                windows[id] = window
                windowNumbers[id] = number
                self.elements[element] = id
                pendingVisibility.insert(id)
                seen.insert(id)
                layoutChanged = true
                changed = true
            }
        }
        for (id, window) in windows where !seen.contains(id) {
            if !window.application.isTerminated {
                guard !recoveringWindows, window.element.isInvalid else { continue }
                if let number = windowNumbers[id],
                   serverWindows()[window.application.processIdentifier]?.contains(where: { $0.number == number }) == true {
                    continue
                }
            }
            try core.send(["close", id])
            windows.removeValue(forKey: id)
            windowNumbers.removeValue(forKey: id)
            elements.removeValue(forKey: window.element)
            visibility.removeValue(forKey: id)
            parkedFrames.removeValue(forKey: id)
            pendingVisibility.remove(id)
            frameRetries.removeValue(forKey: id)
            presence.removeValue(forKey: id)
            layoutChanged = true
            changed = true
        }

        if restoringLayout {
            lastFocus = focusedWindow()
            try snapshot(forceLayout: true)
            return
        }

        let (presenceChanged, resumed, observedFrames) = try refreshWindowPresence(
            seen: seen, surveyed: surveyed, recovering: recoveringWindows, serverWindows: serverWindows)
        layoutChanged = layoutChanged || presenceChanged
        changed = changed || presenceChanged
        inspectedInitialWindows = true
        let actualFocus = focusedWindow()
        if let pendingRaise, Date() >= pendingRaise.deadline {
            self.pendingRaise = nil
        }
        if actualFocus != lastFocus {
            lastFocus = actualFocus
            if !actualFocus.isEmpty, pendingRaise == nil,
               Date() >= max(ignoreFocusUntil, ignoreNativeFocusUntil) {
                if !recoveringWindows,
                   resumed.contains(actualFocus) || parkedFrames[actualFocus] != nil ||
                    (visibility[actualFocus] == .hidden && windows[actualFocus]?.element.minimized == false) {
                    visibility.removeValue(forKey: actualFocus)
                    try core.send(["reveal", actualFocus])
                    layoutChanged = true
                    changed = true
                } else if !isHidden(actualFocus) {
                    try core.send(["focus", actualFocus])
                    changed = true
                }
            }
        }
        let mouse = cursorPosition()
        defer { lastMouse = mouse }
        if let mouse, let lastMouse, mouse != lastMouse, configuration.focusFollowsMouse,
           NSEvent.pressedMouseButtons == 0, Date() >= ignoreFocusUntil, pendingRaise == nil {
            let hovered = hoveredWindow(at: mouse)
            if workspaceFrames[hovered] != nil && !isHidden(hovered) && hovered != actualFocus {
                try core.send(["focus", hovered])
                raise(hovered)
                changed = true
            } else if let pointingAt = displayAt(mouse), pointingAt.id != display {
                try core.send(["activate", pointingAt.id])
                changed = true
            }
        }
        if !layoutChanged { verifyFrames(observed: observedFrames) }
        if changed {
            try snapshot(forceLayout: displaysChanged)
        } else if !pendingVisibility.isEmpty {
            render(only: pendingVisibility)
        }
    }

    private func run(_ commands: [[String]], at point: CGPoint?) throws {
        guard desktop.acceptsInput else { return }
        let hovered = point.map(hoveredWindow(at:)) ?? ""
        for command in commands {
            let verb = command[0]
            if verb == "exit" {
                NSApp.terminate(nil)
                return
            }
            if verb == "reload" {
                reload()
                continue
            }
            let focused = focusedWindow()
            if verb == "kill" {
                windows[focused]?.close()
                continue
            }
            let candidates: [String]
            if command.starts(with: ["move", "workspace", "to", "output"]) {
                candidates = Array(command.dropFirst(4))
            } else if command.starts(with: ["focus", "output"]) {
                candidates = Array(command.dropFirst(2))
            } else if ["focus", "move"].contains(verb), let direction = command.dropFirst().first {
                candidates = [direction]
            } else {
                candidates = []
            }
            let output = Display.resolve(candidates, from: display, in: outputNames)?.id ?? ""
            let rows = try core.send(["command", focused, hovered, output] + command)
            ignoreFocusUntil = Date().addingTimeInterval(0.55)
            pendingRaise = rows.first { $0.first == "raise" && $0.count == 2 }
                .map { ($0[1], Date().addingTimeInterval(2)) }
            try snapshot()
        }
    }

    private func snapshot(apply: Bool = true, forceLayout: Bool = false) throws {
        var updatedFrames: [String: CGRect] = [:]
        var updatedWorkspaces: [(String, String)] = []
        var updatedPopulatedOutputs = Set<String>()
        for row in try core.send(["snapshot"]) {
            switch row.first {
            case "active" where row.count == 3:
                display = row[1]
                workspace = row[2]
            case "screen" where row.count == 3:
                updatedWorkspaces.append((row[1], row[2]))
            case "frame" where row.count == 7:
                let values = row.dropFirst(3).compactMap(Double.init)
                guard values.count == 4, let output = outputNames.first(where: { $0.id == row[2] }) else { continue }
                let area = output.visible
                let x = area.minX + (values[0] * area.width / 100_000).rounded()
                let y = area.minY + (values[1] * area.height / 100_000).rounded()
                let right = area.minX + ((values[0] + values[2]) * area.width / 100_000).rounded()
                let bottom = area.minY + ((values[1] + values[3]) * area.height / 100_000).rounded()
                updatedFrames[row[1]] = CGRect(x: x, y: y, width: right - x, height: bottom - y)
                updatedPopulatedOutputs.insert(row[2])
            default:
                break
            }
        }
        workspaceRows = updatedWorkspaces
        workspaceFrames = updatedFrames
        populatedOutputs = updatedPopulatedOutputs
        if apply {
            let changed = appliedLayout.update(updatedFrames)
            let affected = forceLayout ? Set(windows.keys) : changed
            for id in affected { frameRetries.removeValue(forKey: id) }
            render(only: affected.union(pendingVisibility))
        }
        updateMenu()
    }

    private func render(only ids: Set<String>) {
        for id in ids where workspaceFrames[id] != nil {
            reconcile(id, frame: workspaceFrames[id])
        }
        for id in ids where workspaceFrames[id] == nil {
            reconcile(id, frame: nil)
        }
        if let id = pendingRaise?.id {
            guard workspaceFrames[id] != nil, let window = windows[id] else {
                pendingRaise = nil
                return
            }
            if !isHidden(id) {
                pendingRaise = nil
                if window.element.minimized == false {
                    ignoreFocusUntil = Date().addingTimeInterval(0.55)
                    raise(id)
                }
            }
        }
    }

    private func raise(_ id: String) {
        guard let window = windows[id] else { return }
        ignoreNativeFocusUntil = Date().addingTimeInterval(0.55)
        window.raise()
    }

    private func reconcile(_ id: String, frame: CGRect?) {
        pendingVisibility.remove(id)
        guard let window = windows[id], presence[id]?.suspended != true,
              !window.element.fullScreen else { return }

        var state = visibility[id] ?? .unmanaged
        let minimized = window.element.minimized
        if frame == nil, !state.ownsMinimization, minimized == false {
            if !configuration.animateWorkspaces, park(id, window: window) { return }
            if let original = parkedFrames[id] {
                putBack(id, frame: original)
            }
        }
        let change = state.update(visible: frame != nil, minimized: minimized)
        visibility[id] = state.ownsMinimization ? state : nil
        if let change {
            window.element.set(kAXMinimizedAttribute, change == .minimize ? kCFBooleanTrue : kCFBooleanFalse)
        }
        if state.inTransition || minimized == nil ||
            (frame != nil && (parkedFrames[id] != nil || minimized == true)) {
            pendingVisibility.insert(id)
        }
        guard let frame, minimized == false, !state.ownsMinimization else { return }
        guard let current = window.element.frame else {
            pendingVisibility.insert(id)
            return
        }
        if FrameRetry.needsUpdate(current, frame) {
            window.element.setFrame(frame, current: current)
            if frameRetries[id]?.isPending != true { frameRetries[id] = FrameRetry() }
        }
        if parkedFrames[id] != nil, let updated = window.element.frame,
           !WindowParking.isOutside(updated, screens: outputNames.map(\.frame)) {
            parkedFrames.removeValue(forKey: id)
            pendingVisibility.remove(id)
        }
    }

    private func verifyFrames(observed: [String: CGRect]) {
        guard NSEvent.pressedMouseButtons == 0 else { return }
        for (id, target) in workspaceFrames {
            guard let element = windows[id]?.element else { continue }
            var retry = frameRetries[id] ?? FrameRetry()
            let actual: CGRect?
            if let frame = observed[id] {
                // Reuse the presence poll's frame to detect resizes initiated by apps.
                actual = frame
            } else if frameRetries[id]?.isPending == true {
                guard !isHidden(id), !element.fullScreen, element.minimized == false else {
                    frameRetries.removeValue(forKey: id)
                    continue
                }
                actual = element.frame
            } else {
                continue
            }

            if retry.shouldRetry(actual: actual, target: target) {
                frameRetries[id] = retry
                if let actual { element.setFrame(target, current: actual) }
            } else {
                frameRetries[id] = retry.isPending ? nil : retry
            }
        }
    }

    private func isHidden(_ id: String) -> Bool {
        presence[id]?.suspended == true || hiddenByTabula(id)
    }

    private func hiddenByTabula(_ id: String) -> Bool {
        parkedFrames[id] != nil || visibility[id]?.ownsMinimization == true
    }

    private func refreshWindowPresence(
        seen: Set<String>, surveyed: Set<pid_t>, recovering: Bool,
        serverWindows: () -> [pid_t: [WindowServerEntry]]
    ) throws -> (changed: Bool, resumed: Set<String>, observedFrames: [String: CGRect]) {
        let screens = outputNames.map(\.frame)
        var changed = false
        var resumed = Set<String>()
        var observedFrames: [String: CGRect] = [:]
        for (id, window) in windows {
            var state = presence[id] ?? WindowPresence()
            let pid = window.application.processIdentifier
            let unavailable: Bool?
            if window.application.isHidden {
                unavailable = true
            } else if hiddenByTabula(id) {
                // macOS can bring a hidden window back on-screen after wake.
                // Keep the workspace assignment and reapply its desired visibility.
                unavailable = false
                if seen.contains(id), workspaceFrames[id] == nil,
                   hiddenWindowIsVisible(id, window: window, entries: serverWindows()[pid] ?? [], screens: screens) {
                    pendingVisibility.insert(id)
                }
            } else if !seen.contains(id) {
                unavailable = surveyed.contains(pid) ? true : nil
            } else if let minimized = window.element.minimized {
                if minimized || window.element.fullScreen {
                    unavailable = true
                } else if frameRetries[id]?.isPending != true,
                          workspaceFrames[id] != nil || pendingVisibility.contains(id) || state.suspended,
                          let bounds = window.element.frame {
                    let onScreen = WindowServerEntry.onScreen(bounds, in: serverWindows()[pid] ?? [])
                    unavailable = onScreen == false
                    if onScreen != false { observedFrames[id] = bounds }
                } else {
                    unavailable = false
                }
            } else {
                unavailable = nil
            }
            let updated = state.observe(unavailable: unavailable, recovering: recovering)
            presence[id] = state
            guard updated else { continue }
            try core.send([state.suspended ? "suspend" : "resume", id])
            if state.suspended {
                pendingVisibility.remove(id)
                frameRetries.removeValue(forKey: id)
            } else {
                resumed.insert(id)
                pendingVisibility.insert(id)
            }
            changed = true
        }
        return (changed, resumed, observedFrames)
    }

    private func hiddenWindowIsVisible(_ id: String, window: Window,
                                       entries: [WindowServerEntry], screens: [CGRect]) -> Bool {
        if let number = windowNumbers[id], let entry = entries.first(where: { $0.number == number }) {
            return entry.isVisible(on: screens)
        }
        guard window.element.minimized == false, let frame = window.element.frame,
              WindowServerEntry.onScreen(frame, in: entries) != false else { return false }
        return !WindowParking.isOutside(frame, screens: screens)
    }

    private func park(_ id: String, window: Window) -> Bool {
        guard let current = window.element.frame else {
            pendingVisibility.insert(id)
            return true
        }
        let screens = outputNames.map(\.frame)
        if parkedFrames[id] != nil && WindowParking.isOutside(current, screens: screens) {
            return true
        }
        let original = parkedFrames[id] ?? current
        let parkingFrame = CGRect(origin: original.origin, size: current.size)
        for position in WindowParking.positions(for: parkingFrame, screens: screens) {
            parkedFrames[id] = original
            window.element.move(to: position)
            guard let actual = window.element.frame else {
                pendingVisibility.insert(id)
                return true
            }
            if WindowParking.isOutside(actual, screens: screens) { return true }
        }
        return false
    }

    private func putBack(_ id: String, frame: CGRect) {
        let point = WindowParking.restoreOrigin(for: frame, screens: outputNames.map(\.frame),
                                                primary: outputNames.first?.visible)
        guard let element = windows[id]?.element else { return }
        element.move(to: point)
        if let actual = element.frame, !WindowParking.isOutside(actual, screens: outputNames.map(\.frame)) {
            parkedFrames.removeValue(forKey: id)
        }
    }

    private func workspaceLabel(_ name: String) -> String {
        let parts = name.split(separator: ":", maxSplits: 1)
        guard parts.count == 2, Int(parts[0]) != nil else { return name }
        let suffix = parts[1].trimmingCharacters(in: .whitespaces)
        guard !suffix.isEmpty, suffix.allSatisfy({ "IVXLCDM".contains($0) }) else { return name }
        return suffix
    }

    private func updateMenu() {
        let name = workspaceLabel(workspace)
        let isEmpty = !populatedOutputs.contains(display)
        let title = workspace.isEmpty ? "Tabula" : "Tabula \(name)" + (isEmpty ? " · Empty" : "")
        statusItem?.button?.title = title
        let menu = NSMenu()
        for (screen, workspace) in workspaceRows {
            let name = outputNames.first { $0.id == screen }?.name ?? screen
            let item = NSMenuItem(title: "\(workspaceLabel(workspace)) · \(name)", action: #selector(switchWorkspace(_:)), keyEquivalent: "")
            item.representedObject = workspace
            item.target = self
            item.state = screen == display ? .on : .off
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let reload = NSMenuItem(title: "Retabulate", action: #selector(reload), keyEquivalent: "")
        reload.target = self
        menu.addItem(reload)
        menu.addItem(NSMenuItem(title: "Quit Tabula", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem?.menu = menu
    }

    @objc private func switchWorkspace(_ item: NSMenuItem) {
        guard let name = item.representedObject as? String else { return }
        perform { try run([["workspace", name]], at: nil) }
    }

    @objc private func reload() {
        guard desktop.acceptsInput else { return }
        let updated: Configuration
        do {
            updated = try readConfiguration()
        } catch {
            fputs("Tabula: \(error.localizedDescription)\n", stderr)
            return
        }
        configuration = updated
        perform {
            try applyOptions()
            try applyPins()
            try core.send(["displays"] + outputNames.map(\.id))
            try snapshot(forceLayout: true)
        }
    }
}
