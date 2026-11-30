import Foundation

/// Read-only compatibility with the local wallpaper provider's observed file format.
struct AerialWallpaperStore: Sendable {
    struct Movie {
        let url: URL
        let stretchesToFill: Bool
    }

    let root: URL

    func movie(displayID: UUID?, dark: Bool, portrait: Bool) -> Movie? {
        typealias Dictionary = [String: Any]
        guard let indexData = try? Data(contentsOf: root.appendingPathComponent("Store/Index.plist")),
              let index = Self.dictionary(indexData),
              let spaces = index["Spaces"] as? Dictionary, spaces.isEmpty,
              let displays = index["Displays"] as? Dictionary,
              displays.isEmpty || displayID != nil else { return nil }

        // No public active Space ID. Guessing across Space overrides can show another desktop.
        let display = displays.first { displayID != nil && UUID(uuidString: $0.key) == displayID }
        guard let selection = (display?.value ?? index["AllSpacesAndDisplays"]) as? Dictionary,
              selection["Type"] as? String == "linked",
              let linked = selection["Linked"] as? Dictionary,
              let content = linked["Content"] as? Dictionary,
              content["Shuffle"] as? String == "$null",
              let choices = content["Choices"] as? [Dictionary], choices.count == 1,
              let choice = choices.first, choice["Provider"] as? String == "com.apple.wallpaper.choice.aerials",
              let configuration = choice["Configuration"] as? Data,
              let id = Self.dictionary(configuration)?["assetID"] as? String,
              let catalogData = try? Data(contentsOf: root.appendingPathComponent("aerials/manifest/entries.json")),
              let catalog = try? JSONDecoder().decode(Catalog.self, from: catalogData) else { return nil }

        let matches: [Catalog.Asset]
        if catalog.assets.contains(where: { $0.id == id }) {
            matches = catalog.assets.filter { $0.id == id && $0.variant == nil }
        } else {
            guard let data = content["EncodedOptionValues"] as? Data,
                  let options = Self.dictionary(data)?["values"] as? Dictionary,
                  let variant = options["aerialVariant"] as? Dictionary,
                  let picker = variant["picker"] as? Dictionary,
                  let value = picker["_0"] as? Dictionary,
                  let mode = value["id"] as? String,
                  ["automatic", "dark", "light"].contains(mode) else { return nil }
            let appearance = mode == "automatic" ? (dark ? "dark" : "light") : mode
            matches = catalog.assets.filter {
                $0.subcategories?.contains(id) == true &&
                    $0.variant?.appearance == appearance &&
                    $0.variant?.orientation == (portrait ? "portrait" : "landscape")
            }
        }

        guard matches.count == 1, let asset = matches.first,
              let uuid = UUID(uuidString: asset.id) else { return nil }
        let url = root.appendingPathComponent("aerials/videos").appendingPathComponent(uuid.uuidString + ".mov")
        guard FileManager.default.isReadableFile(atPath: url.path) else { return nil }
        return Movie(url: url, stretchesToFill: asset.videoGravity == "resize")
    }

    private static func dictionary(_ data: Data) -> [String: Any]? {
        (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
    }

    private struct Catalog: Decodable {
        struct Asset: Decodable {
            struct Variant: Decodable {
                let appearance: String?
                let orientation: String?
            }
            let id: String
            let subcategories: [String]?
            let variant: Variant?
            let videoGravity: String?
        }
        let assets: [Asset]
    }
}
