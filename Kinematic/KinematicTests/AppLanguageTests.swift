import XCTest
@testable import Kinematic

/// The language setting: what is stored, what SwiftUI is told, and that a plain string is translated
/// when — and only when — it is a known label.
final class AppLanguageTests: XCTestCase {
    private func scratchDefaults() -> UserDefaults {
        let name = "AppLanguageTests-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    func testThreeLanguagesEachNamedInItsOwnScript() {
        XCTAssertEqual(AppLanguage.allCases.map(\.rawValue), ["en", "hi", "kn"])
        XCTAssertEqual(AppLanguage.hindi.nativeName, "हिन्दी")
        XCTAssertEqual(AppLanguage.kannada.nativeName, "ಕನ್ನಡ")
        XCTAssertEqual(AppLanguage.english.nativeName, "English")
    }

    func testAnUnknownOrMissingChoiceIsEnglish() {
        XCTAssertNil(AppLanguage(rawValue: "ta"))
        XCTAssertEqual(AppLanguage(rawValue: "") ?? .english, .english)
    }

    func testChoosingALanguageIsRememberedAndEnglishClearsTheSystemOverride() {
        let d = scratchDefaults()
        AppLanguage.kannada.persist(to: d)
        XCTAssertEqual(d.string(forKey: AppLanguage.storageKey), "kn")
        XCTAssertEqual(d.stringArray(forKey: "AppleLanguages"), ["kn"])
        AppLanguage.english.persist(to: d)
        XCTAssertEqual(d.string(forKey: AppLanguage.storageKey), "en")
        // English hands system text back to the device's own language setting.
        XCTAssertNil(d.object(forKey: "AppleLanguages"))
    }

    func testLocalesKeepIndiaAsTheRegion() {
        XCTAssertEqual(AppLanguage.hindi.locale.identifier, "hi_IN")
        XCTAssertEqual(AppLanguage.kannada.locale.identifier, "kn_IN")
        XCTAssertTrue(AppLanguage.english.locale.identifier.hasPrefix("en"))
    }

    func testTheTranslationTablesShipInTheApp() {
        XCTAssertNotNil(L10n.bundle(for: .hindi), "hi.lproj is missing from the app bundle")
        XCTAssertNotNil(L10n.bundle(for: .kannada), "kn.lproj is missing from the app bundle")
        XCTAssertNil(L10n.bundle(for: .english))
    }

    func testAKnownLabelIsTranslatedAndEverythingElsePassesThrough() {
        XCTAssertEqual(L10n.t("Cancel", language: .english), "Cancel")
        XCTAssertEqual(L10n.t("Cancel", language: .hindi), "रद्द करें")
        XCTAssertEqual(L10n.t("Cancel", language: .kannada), "ರದ್ದುಮಾಡಿ")
        // A person's name, a note, an address: not in the table, so shown exactly as it is.
        XCTAssertEqual(L10n.t("Rohan Kulkarni", language: .hindi), "Rohan Kulkarni")
        XCTAssertEqual(L10n.t("Flat *2BHK*, MG_Road_3", language: .kannada), "Flat *2BHK*, MG_Road_3")
        XCTAssertEqual(L10n.t("", language: .hindi), "")
    }
}
