import SwiftUI

/// The languages the app can be shown in. English is the source language; the others are translated in
/// `Localizable.xcstrings`. Anything not yet translated shows in English, so a missing entry is never a blank.
enum AppLanguage: String, CaseIterable, Identifiable {
    case english = "en"
    case hindi = "hi"
    case kannada = "kn"

    var id: String { rawValue }

    /// The name in its own script, so someone who cannot read the current language can still find theirs.
    var nativeName: String {
        switch self {
        case .english: return "English"
        case .hindi: return "हिन्दी"
        case .kannada: return "ಕನ್ನಡ"
        }
    }

    /// The name in English, shown beside the native one.
    var englishName: String {
        switch self {
        case .english: return "English"
        case .hindi: return "Hindi"
        case .kannada: return "Kannada"
        }
    }

    /// The locale SwiftUI uses to pick translations. India's region keeps dates and amounts as they were.
    /// English leaves the device locale alone when it is already English, so nothing changes for
    /// someone who never touches this setting.
    var locale: Locale {
        switch self {
        case .english: return Locale.current.identifier.hasPrefix("en") ? Locale.current : Locale(identifier: "en_IN")
        case .hindi: return Locale(identifier: "hi_IN")
        case .kannada: return Locale(identifier: "kn_IN")
        }
    }

    static let storageKey = "app_language"

    /// The language chosen on this device; English until someone picks another.
    static var saved: AppLanguage {
        AppLanguage(rawValue: UserDefaults.standard.string(forKey: storageKey) ?? "") ?? .english
    }

    /// Remember the choice. `AppleLanguages` makes system-drawn text (permission prompts, share sheets)
    /// follow it from the next launch; English clears the override so the device setting applies again.
    func persist(to defaults: UserDefaults = .standard) {
        defaults.set(rawValue, forKey: AppLanguage.storageKey)
        if self == .english { defaults.removeObject(forKey: "AppleLanguages") } else { defaults.set([rawValue], forKey: "AppleLanguages") }
    }
}

/// Translation for text that reaches the screen as a `String` rather than as a literal.
///
/// SwiftUI translates `Text("Cancel")` by itself (the literal is a lookup key). It does not translate
/// `Text(title)` where `title` is a `String` — a label passed into a shared row, a tab name from a list,
/// an admin-renamed menu entry. Those go through `L10n.t`, which looks the English text up in the same
/// table and returns it unchanged when there is no entry, so names, notes and other data pass straight
/// through. The result is shown verbatim: no Markdown is read into it, exactly as before.
enum L10n {
    /// The language in use. Kept here (and not read off the app state) so a lookup never has to reach
    /// into an observable object from wherever a `Text` happens to be built.
    static var current: AppLanguage = AppLanguage.saved

    private static var cache: [AppLanguage: Bundle] = [:]

    static func bundle(for language: AppLanguage) -> Bundle? {
        if language == .english { return nil }
        if let hit = cache[language] { return hit }
        guard let path = Bundle.main.path(forResource: language.rawValue, ofType: "lproj"), let found = Bundle(path: path) else { return nil }
        cache[language] = found
        return found
    }

    static func t(_ text: String, language: AppLanguage = L10n.current) -> String {
        guard !text.isEmpty, let bundle = bundle(for: language) else { return text }
        return bundle.localizedString(forKey: text, value: text, table: nil)
    }
}

extension Text {
    /// `Text(someString)`: translated when the string is a known label, verbatim otherwise.
    ///
    /// Disfavoured on purpose. A literal — `Text("Cancel")` — still resolves to SwiftUI's own
    /// `LocalizedStringKey` initialiser, so Markdown and formatted interpolation in literals behave as they
    /// always did. Only a `String` value, which SwiftUI would otherwise show untranslated through its
    /// generic `StringProtocol` initialiser, lands here.
    @_disfavoredOverload
    init(_ content: String) {
        self.init(verbatim: L10n.t(content))
    }
}

// The same for the other places a `String` label reaches the screen. Each is disfavoured for the same
// reason as `Text` above: a literal keeps resolving to SwiftUI's own `LocalizedStringKey` version.

extension Label where Title == Text, Icon == Image {
    /// `Label(title, systemImage:)` with a `String` title.
    @_disfavoredOverload
    init(_ title: String, systemImage name: String) {
        self.init { Text(verbatim: L10n.t(title)) } icon: { Image(systemName: name) }
    }
}

extension Button where Label == Text {
    /// `Button(title) { … }` with a `String` title.
    @_disfavoredOverload
    init(_ title: String, action: @escaping () -> Void) {
        self.init(action: action) { Text(verbatim: L10n.t(title)) }
    }
}

extension View {
    /// `.navigationTitle(title)` with a `String` title.
    @_disfavoredOverload
    func navigationTitle(_ title: String) -> some View {
        navigationTitle(Text(verbatim: L10n.t(title)))
    }
}

/// The language picker, used by both settings screens. Each row shows the language in its own script.
struct LanguagePicker: View {
    @ObservedObject private var appState = KiniAppState.shared

    var body: some View {
        VStack(spacing: 8) {
            ForEach(AppLanguage.allCases) { language in
                let selected = appState.language == language
                Button {
                    appState.language = language
                } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: language.nativeName)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundColor(.primary)
                            if language != .english {
                                Text(verbatim: language.englishName)
                                    .font(.system(size: 12))
                                    .foregroundColor(.secondary)
                            }
                        }
                        Spacer()
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            .foregroundColor(selected ? .red : .gray.opacity(0.5))
                            .font(.system(size: 20))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(selected ? Color.red.opacity(0.10) : Color(uiColor: .label).opacity(0.03))
                    .cornerRadius(14)
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(selected ? Color.red.opacity(0.4) : Color.clear, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: "\(language.englishName), \(language.nativeName)"))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }
}
