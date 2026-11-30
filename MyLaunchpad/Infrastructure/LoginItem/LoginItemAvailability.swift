import ServiceManagement

enum LoginItemAvailability: Equatable {
    case unregistered, managed, awaitingApproval, unavailable

    init(status: SMAppService.Status, hasBundledExecutable: Bool) {
        guard hasBundledExecutable else { self = .unavailable; return }
        switch status {
        case .notRegistered, .notFound: self = .unregistered
        case .enabled: self = .managed
        case .requiresApproval: self = .awaitingApproval
        @unknown default: self = .unavailable
        }
    }
}
