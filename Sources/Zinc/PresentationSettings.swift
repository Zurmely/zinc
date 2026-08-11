import Foundation

enum ZincPresentationMode: String, CaseIterable, Identifiable {
    case overlay
    case window

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .overlay: return "Overlay"
        case .window: return "Window"
        }
    }
}

/// User preference for how the main clip surface is presented.
final class PresentationSettings: ObservableObject {
    static let shared = PresentationSettings()

    private enum Keys {
        static let mode = "zinc.presentationMode"
    }

    @Published var mode: ZincPresentationMode {
        didSet {
            guard mode != oldValue else { return }
            UserDefaults.standard.set(mode.rawValue, forKey: Keys.mode)
            NotificationCenter.default.post(name: .zincPresentationModeDidChange, object: nil)
        }
    }

    private init() {
        if let raw = UserDefaults.standard.string(forKey: Keys.mode),
           let stored = ZincPresentationMode(rawValue: raw) {
            mode = stored
        } else {
            mode = .overlay
        }
    }
}

extension Notification.Name {
    static let zincPresentationModeDidChange = Notification.Name("ZincPresentationModeDidChange")
}
