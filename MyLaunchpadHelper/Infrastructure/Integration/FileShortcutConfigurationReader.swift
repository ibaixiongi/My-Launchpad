import Foundation
import SharedCore

struct FileShortcutConfigurationReader {
    let sourceURL: URL

    func read() throws -> ShortcutRegistrationRequest {
        try JSONDecoder().decode(ShortcutRegistrationRequest.self, from: Data(contentsOf: sourceURL))
    }
}
