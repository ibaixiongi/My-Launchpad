import Foundation

public struct ShortcutModifiers: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: UInt32

    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }

    public static let control = ShortcutModifiers(rawValue: 1 << 0)
    public static let option = ShortcutModifiers(rawValue: 1 << 1)
    public static let shift = ShortcutModifiers(rawValue: 1 << 2)
    public static let command = ShortcutModifiers(rawValue: 1 << 3)
}

public struct ShortcutConfiguration: Codable, Equatable, Sendable {
    public let protocolVersion: Int
    public let keyCode: UInt32
    public let modifiers: ShortcutModifiers

    public init(
        protocolVersion: Int = IntegrationContract.protocolVersion,
        keyCode: UInt32,
        modifiers: ShortcutModifiers
    ) {
        self.protocolVersion = protocolVersion
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    public static let defaultShortcut = ShortcutConfiguration(
        keyCode: 49,
        modifiers: [.control, .option]
    )

    public func validateCompatibility() throws {
        guard protocolVersion == IntegrationContract.protocolVersion else {
            throw RecoverableAppError.incompatibleIntegrationVersion(
                expected: IntegrationContract.protocolVersion,
                actual: protocolVersion
            )
        }
    }
}

