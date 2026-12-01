enum WorkspaceVisibility {
    case unmanaged, minimizing, hidden, restoring

    enum Change: Equatable {
        case minimize, restore
    }

    var ownsMinimization: Bool { self != .unmanaged }
    var inTransition: Bool { self == .minimizing || self == .restoring }

    // Observe the result on a later pass, since the Accessibility request can
    // return before the window has finished its minimize or restore animation.
    mutating func update(visible: Bool, minimized: Bool?) -> Change? {
        if visible {
            switch self {
            case .unmanaged:
                return nil
            case .restoring:
                if minimized == false {
                    self = .unmanaged
                    return nil
                }
            case .minimizing, .hidden:
                self = .restoring
            }
            return .restore
        }

        switch (self, minimized) {
        case (.unmanaged, .some(false)):
            self = .minimizing
            return .minimize
        case (.unmanaged, _):
            return nil
        case (_, .some(true)):
            self = .hidden
            return nil
        case (_, .some(false)):
            self = .minimizing
            return .minimize
        case (_, .none):
            self = .minimizing
            return .minimize
        }
    }
}
