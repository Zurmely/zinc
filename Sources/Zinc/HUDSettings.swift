import Foundation

enum HUDCorner: String, CaseIterable, Identifiable {
    case bottomCenter
    case bottomLeft
    case bottomRight
    case topCenter
    case topLeft
    case topRight

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .bottomCenter: return "Bottom Center"
        case .bottomLeft: return "Bottom Left"
        case .bottomRight: return "Bottom Right"
        case .topCenter: return "Top Center"
        case .topLeft: return "Top Left"
        case .topRight: return "Top Right"
        }
    }
}

/// User preferences for the save confirmation HUD and its sound.
final class HUDSettings: ObservableObject {
    static let shared = HUDSettings()

    private enum Keys {
        static let soundEnabled = "zinc.hud.soundEnabled"
        static let hudEnabled = "zinc.hud.enabled"
        static let corner = "zinc.hud.corner"
        static let durationSeconds = "zinc.hud.durationSeconds"
    }

    static let minDuration: Double = 1.0
    static let maxDuration: Double = 5.0
    static let defaultDuration: Double = 2.4

    @Published var soundEnabled: Bool {
        didSet { UserDefaults.standard.set(soundEnabled, forKey: Keys.soundEnabled) }
    }

    @Published var hudEnabled: Bool {
        didSet { UserDefaults.standard.set(hudEnabled, forKey: Keys.hudEnabled) }
    }

    @Published var corner: HUDCorner {
        didSet { UserDefaults.standard.set(corner.rawValue, forKey: Keys.corner) }
    }

    /// How long an expanded save HUD stays visible (seconds).
    @Published var durationSeconds: Double {
        didSet {
            let clamped = min(Self.maxDuration, max(Self.minDuration, durationSeconds))
            if clamped != durationSeconds {
                durationSeconds = clamped
                return
            }
            UserDefaults.standard.set(durationSeconds, forKey: Keys.durationSeconds)
        }
    }

    private init() {
        let defaults = UserDefaults.standard

        if defaults.object(forKey: Keys.soundEnabled) == nil {
            soundEnabled = true
        } else {
            soundEnabled = defaults.bool(forKey: Keys.soundEnabled)
        }

        if defaults.object(forKey: Keys.hudEnabled) == nil {
            hudEnabled = true
        } else {
            hudEnabled = defaults.bool(forKey: Keys.hudEnabled)
        }

        if let raw = defaults.string(forKey: Keys.corner), let value = HUDCorner(rawValue: raw) {
            corner = value
        } else {
            corner = .bottomCenter
        }

        let storedDuration = defaults.double(forKey: Keys.durationSeconds)
        if defaults.object(forKey: Keys.durationSeconds) == nil || storedDuration <= 0 {
            durationSeconds = Self.defaultDuration
        } else {
            durationSeconds = min(Self.maxDuration, max(Self.minDuration, storedDuration))
        }
    }
}
