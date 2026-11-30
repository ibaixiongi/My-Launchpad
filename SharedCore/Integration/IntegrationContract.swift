import Foundation

public enum IntegrationContract {
    public static let protocolVersion = 1
    public static let shortcutConfigurationFileName = "shortcut-configuration.json"
    public static let shortcutConfigurationDidChange = Notification.Name(
        "org.mylaunchpad.MyLaunchpad.shortcutConfigurationDidChange"
    )
}


/// The v1 shortcut fields stay at the top level for compatibility with older helpers.
public struct ShortcutRegistrationRequest: Codable {
    public let requestID: UUID?
    public let configuration: ShortcutConfiguration

    private enum CodingKeys: String, CodingKey { case requestID }

    public init(configuration: ShortcutConfiguration, requestID: UUID = UUID()) {
        self.configuration = configuration
        self.requestID = requestID
    }

    public init(from decoder: Decoder) throws {
        configuration = try ShortcutConfiguration(from: decoder)
        try configuration.validateCompatibility()
        guard configuration.keyCode < 128, (1...15).contains(configuration.modifiers.rawValue) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Invalid shortcut"))
        }
        requestID = try decoder.container(keyedBy: CodingKeys.self).decodeIfPresent(UUID.self, forKey: .requestID)
    }

    public func encode(to encoder: Encoder) throws {
        try configuration.encode(to: encoder)
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encodeIfPresent(requestID, forKey: .requestID)
    }
}

public struct ShortcutRegistrationReceipt: Codable {
    public static let filename = "shortcut-registration.json"
    public let requestID: UUID
    public let status: Int32

    public init(requestID: UUID, status: Int32) {
        self.requestID = requestID
        self.status = status
    }
}
