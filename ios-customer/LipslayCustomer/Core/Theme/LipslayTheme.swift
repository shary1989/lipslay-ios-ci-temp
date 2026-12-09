import SwiftUI
import Combine
import UIKit

/// Manual theme preference (parity with `ThemePrefs.kt` + `ThemeToggleButton.kt`).
/// Supports system, forced-light and forced-dark — the same Sun/Moon toggle contract
/// as the Android app.
enum LipslayThemeMode: String {
    case system
    case light
    case dark

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    var uiInterfaceStyle: UIUserInterfaceStyle {
        switch self {
        case .system: return .unspecified
        case .light: return .light
        case .dark: return .dark
        }
    }
}

final class ThemeManager: ObservableObject {
    static let shared = ThemeManager()

    @Published var mode: LipslayThemeMode {
        didSet {
            UserDefaults.standard.set(mode.rawValue, forKey: key)
            DispatchQueue.main.async { [weak self] in
                self?.applyInterfaceStyle()
            }
        }
    }

    private let key = "lipslay_theme_mode"

    init() {
        let raw = UserDefaults.standard.string(forKey: key) ?? LipslayThemeMode.system.rawValue
        mode = LipslayThemeMode(rawValue: raw) ?? .system
        DispatchQueue.main.async { [weak self] in
            self?.applyInterfaceStyle()
        }
    }

    private var activeSystemIsDark: Bool {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        if let screen = (scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first)?.screen {
            return screen.traitCollection.userInterfaceStyle == .dark
        }
        return false
    }

    var isDark: Bool {
        switch mode {
        case .system: return activeSystemIsDark
        case .light: return false
        case .dark: return true
        }
    }

    func toggle() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        switch mode {
        case .system: mode = activeSystemIsDark ? .light : .dark
        case .light: mode = .dark
        case .dark: mode = .light
        }
    }

    @MainActor
    func applyInterfaceStyle() {
        let style = mode.uiInterfaceStyle
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for window in scene.windows {
                window.overrideUserInterfaceStyle = style
            }
        }
    }
}

/// Convenience modifier that applies the manual theme to a SwiftUI view.
struct LipslayThemeModifier: ViewModifier {
    @ObservedObject var manager = ThemeManager.shared

    func body(content: Content) -> some View {
        content
            .preferredColorScheme(manager.mode.colorScheme)
            .environmentObject(manager)
            .onAppear {
                manager.applyInterfaceStyle()
            }
    }
}

extension View {
    func lipslayTheme() -> some View {
        modifier(LipslayThemeModifier())
    }
}
