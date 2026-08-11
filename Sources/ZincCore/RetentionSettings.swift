import Foundation

/// UserDefaults-backed retention limits for the clip index.
public final class RetentionSettings: ObservableObject {
    public static let shared = RetentionSettings()

    public static let minClipCount = 0
    public static let maxClipCountLimit = 50_000
    public static let defaultMaxClipCount = 2_000

    public static let minAgeDays = 0
    public static let maxAgeDaysLimit = 3_650
    public static let defaultMaxAgeDays = 0

    private enum Keys {
        static let maxClipCount = "zinc.retention.maxClipCount"
        static let maxAgeDays = "zinc.retention.maxAgeDays"
    }

    private let defaults: UserDefaults

    /// Maximum clips kept in the index. `0` means unlimited.
    @Published public var maxClipCount: Int {
        didSet {
            let clamped = Self.clampCount(maxClipCount)
            if clamped != maxClipCount {
                maxClipCount = clamped
                return
            }
            defaults.set(clamped, forKey: Keys.maxClipCount)
        }
    }

    /// Maximum age in days. `0` means unlimited.
    @Published public var maxAgeDays: Int {
        didSet {
            let clamped = Self.clampAge(maxAgeDays)
            if clamped != maxAgeDays {
                maxAgeDays = clamped
                return
            }
            defaults.set(clamped, forKey: Keys.maxAgeDays)
        }
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if defaults.object(forKey: Keys.maxClipCount) == nil {
            maxClipCount = Self.defaultMaxClipCount
        } else {
            maxClipCount = Self.clampCount(defaults.integer(forKey: Keys.maxClipCount))
        }
        if defaults.object(forKey: Keys.maxAgeDays) == nil {
            maxAgeDays = Self.defaultMaxAgeDays
        } else {
            maxAgeDays = Self.clampAge(defaults.integer(forKey: Keys.maxAgeDays))
        }
    }

    public static func clampCount(_ value: Int) -> Int {
        min(max(value, minClipCount), maxClipCountLimit)
    }

    public static func clampAge(_ value: Int) -> Int {
        min(max(value, minAgeDays), maxAgeDaysLimit)
    }
}
