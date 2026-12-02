import SwiftUI

/// Reader typography preferences, persisted in UserDefaults via @AppStorage keys.
enum ReaderTheme: String, CaseIterable, Identifiable {
    case dark, sepia, light, auto
    var id: String { rawValue }
    var label: String {
        switch self {
        case .dark: "Dark"
        case .sepia: "Sepia"
        case .light: "Light"
        case .auto: "Auto"
        }
    }
    /// Matches `--bg` in reader.css, to avoid a flash before the page paints.
    var background: UIColor {
        switch self {
        case .dark: UIColor(red: 15 / 255, green: 20 / 255, blue: 25 / 255, alpha: 1)
        case .sepia: UIColor(red: 243 / 255, green: 235 / 255, blue: 218 / 255, alpha: 1)
        case .light: UIColor(red: 251 / 255, green: 251 / 255, blue: 249 / 255, alpha: 1)
        case .auto: UIColor { $0.userInterfaceStyle == .dark
            ? UIColor(red: 15 / 255, green: 20 / 255, blue: 25 / 255, alpha: 1)
            : UIColor(red: 251 / 255, green: 251 / 255, blue: 249 / 255, alpha: 1) }
        }
    }
    var colorScheme: ColorScheme? {
        switch self {
        case .dark: .dark
        case .sepia, .light: .light
        case .auto: nil
        }
    }
}

enum ReaderFont: String, CaseIterable, Identifiable {
    case serif, sans
    var id: String { rawValue }
    var label: String { self == .serif ? "Serif" : "Sans" }
}

struct ReaderSettings: Equatable {
    var theme: ReaderTheme = .dark
    var font: ReaderFont = .serif
    var fontSize: Double = 19
    var lineHeight: Double = 1.62
    var measure: Double = 34

    var jsObject: [String: Any] {
        ["theme": theme.rawValue, "font": font.rawValue, "fontSize": fontSize,
         "lineHeight": lineHeight, "measure": measure]
    }

    enum Key {
        static let theme = "reader.theme"
        static let font = "reader.font"
        static let fontSize = "reader.fontSize"
        static let lineHeight = "reader.lineHeight"
        static let measure = "reader.measure"
    }
}

/// Property wrapper bundle so any view can read and write the same settings.
struct ReaderSettingsStorage: DynamicProperty {
    @AppStorage(ReaderSettings.Key.theme) var theme: ReaderTheme = .dark
    @AppStorage(ReaderSettings.Key.font) var font: ReaderFont = .serif
    @AppStorage(ReaderSettings.Key.fontSize) var fontSize: Double = 19
    @AppStorage(ReaderSettings.Key.lineHeight) var lineHeight: Double = 1.62
    @AppStorage(ReaderSettings.Key.measure) var measure: Double = 34

    var value: ReaderSettings {
        ReaderSettings(theme: theme, font: font, fontSize: fontSize, lineHeight: lineHeight, measure: measure)
    }
}
