struct DesktopSession {
    enum Interruption: Hashable { case lock, inactive, sleeping, displaysAsleep }
    enum Poll { case wait, normal, restore }

    private var interruptions: Set<Interruption> = []
    private var resumeTime: Double?
    private var candidate: Set<String> = []
    private var candidateSince: Double = 0

    var isInterrupted: Bool { !interruptions.isEmpty }
    var acceptsInput: Bool { !isInterrupted && resumeTime == nil }

    mutating func set(_ interruption: Interruption, active: Bool, now: Double) {
        if active {
            interruptions.insert(interruption)
            return
        }
        guard interruptions.remove(interruption) != nil, interruptions.isEmpty else { return }
        resumeTime = now
        candidate = []
    }

    mutating func poll(displays: Set<String>, previous: Set<String>, now: Double) -> Poll {
        guard !isInterrupted else { return .wait }
        guard !displays.isEmpty else {
            candidate = []
            return .wait
        }
        guard let resumeTime else { return .normal }

        if candidate != displays {
            candidate = displays
            candidateSince = now
        }

        // A waking external display can disappear briefly even after unlock.
        guard now - resumeTime >= 1.2, now - candidateSince >= 0.3,
              previous.isSubset(of: displays) || now - resumeTime >= 4 else { return .wait }
        self.resumeTime = nil
        return .restore
    }
}
