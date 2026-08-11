import Foundation
import ZincCore

/// Parses `zinc://` deep links used by the URL scheme and Spotlight.
enum ZincDeepLink: Equatable {
    case openClip(UUID)

    /// Accepts `zinc://clip/<uuid>` (host `clip`, path `/<uuid>`).
    static func parse(_ url: URL) -> ZincDeepLink? {
        guard let scheme = url.scheme?.lowercased(), scheme == "zinc" else { return nil }

        let host = (url.host ?? "").lowercased()
        let pathID = url.path
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            .split(separator: "/")
            .first
            .map(String.init)

        if host == "clip", let pathID, let id = UUID(uuidString: pathID) {
            return .openClip(id)
        }

        // Fallback: `zinc:///clip/<uuid>` (empty host, path starts with clip)
        let components = url.path
            .split(separator: "/")
            .map(String.init)
        if components.count >= 2, components[0].lowercased() == "clip",
           let id = UUID(uuidString: components[1])
        {
            return .openClip(id)
        }

        return nil
    }

    static func clipURL(id: UUID) -> URL {
        URL(string: "zinc://clip/\(id.uuidString)")!
    }
}
