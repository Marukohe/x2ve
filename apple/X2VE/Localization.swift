import SwiftUI
import X2VEKit

enum Language: String, CaseIterable {
    case system
    case simplified = "zh-Hans"
    case traditional = "zh-Hant"
    case english = "en"

    /// Each language is named in itself, so it can be found from any interface language.
    var title: String {
        switch self {
        case .system: tr("System")
        case .simplified: "简体中文"
        case .traditional: "繁體中文"
        case .english: "English"
        }
    }

    /// The best supported match; English if none of the languages is supported.
    static func match(_ identifiers: [String]) -> Language {
        for identifier in identifiers {
            let language = Locale.Language(identifier: Locale.Language(identifier: identifier).maximalIdentifier)
            switch language.languageCode?.identifier {
            case "zh": return language.script?.identifier == "Hant" ? .traditional : .simplified
            case "en": return .english
            default: continue
            }
        }
        return .english
    }
}

/// The interface language. Views that call tr() update as soon as it changes.
/// The choice is stored in AppleLanguages, the same place iOS Settings keeps the per-app language, so the two always agree.
@Observable
final class Localization: @unchecked Sendable {  // Written only on the main thread
    static let shared = Localization()
    private static let key = "AppleLanguages"
    private static let bundles: [Language: Bundle] = Language.allCases.reduce(into: [:]) { result, language in
        result[language] = Bundle.main.path(forResource: language.rawValue, ofType: "lproj").flatMap(Bundle.init(path:))
    }

    @MainActor var choice: Language {
        get { chosen }
        set {
            chosen = newValue
            if newValue == .system { UserDefaults.standard.removeObject(forKey: Self.key) }
            else { UserDefaults.standard.set([newValue.rawValue], forKey: Self.key) }
            active = Self.resolve(newValue)
        }
    }
    private var chosen: Language
    /// The language in use, never .system.
    private(set) var active: Language

    private init() {
        // Only the app's own value is a choice; the system list shows up in UserDefaults.standard too.
        let own = Bundle.main.bundleIdentifier.flatMap { UserDefaults.standard.persistentDomain(forName: $0)?[Self.key] as? [String] }
        let choice = own.map(Language.match) ?? .system
        chosen = choice
        active = Self.resolve(choice)
    }

    private static func resolve(_ choice: Language) -> Language {
        choice == .system ? Language.match(UserDefaults.standard.stringArray(forKey: key) ?? Locale.preferredLanguages) : choice
    }

    fileprivate func string(_ value: String.LocalizationValue) -> String {
        String(localized: value, bundle: Self.bundles[active] ?? .main, locale: Locale(identifier: active.rawValue))
    }
}

/// Looks up interface text in Localizable.xcstrings. Keys are the English text.
func tr(_ value: String.LocalizationValue) -> String { Localization.shared.string(value) }

extension HomeTab {
    var title: String {
        switch self {
        case .hot: tr("Hot")
        case .all: tr("All")
        case .tech: tr("Tech")
        case .creative: tr("Creative")
        case .play: tr("Play")
        case .apple: "Apple"
        case .jobs: tr("Jobs")
        case .deals: tr("Deals")
        case .city: tr("City")
        case .qna: tr("Q&A")
        case .r2: "R2"
        }
    }
}

extension Feed {
    var title: String {
        switch self {
        case .tab(let tab): tab.title
        case .node(let node): node.title
        case .favorites: tr("Favorites")
        case .member(let name): name
        }
    }
}

extension V2EXError: @retroactive LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .offline: tr("Cannot reach V2EX. Check your network")
        case .loginRequired: tr("Log in to view this")
        case .notFound: tr("This does not exist or you do not have access")
        case .rateLimited: tr("Too many requests. Try again later")
        case .server(let code): tr("V2EX has a problem right now (\(code))")
        case .challenged: tr("V2EX wants to check that you are human, which cannot be done here. Try again later or use the browser")
        case .hidden: tr("This user keeps their topics hidden")
        case .rejected(let message): message.isEmpty ? tr("V2EX refused this. Try again later") : message
        case .uncertain: tr("The connection broke, so this may already have gone through. Refresh and check before trying again")
        case .unreadable: tr("The page layout changed and cannot be read for now")
        }
    }
}
