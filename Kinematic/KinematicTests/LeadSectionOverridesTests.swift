//
//  LeadSectionOverridesTests.swift
//  KinematicTests
//
//  Per-client SECTION overrides — which whole CARDS the lead detail screen shows, and what they are called.
//  `LeadFieldOverridesModelTests` covers the field rows; this covers the cards around them.
//
//  The two properties worth pinning are the ones a render site cannot check for itself: nothing shows before
//  the settings arrive (a card the admin switched off must not flash up first), and a locked or unknown key
//  always shows (a stale setting must not be able to blank out part of a screen).
//

import XCTest
@testable import Kinematic

@MainActor
final class LeadSectionOverridesTests: XCTestCase {

    private typealias SO = LeadFieldOverridesModel.SectionOverride

    private func model(_ raw: [String: SO] = [:]) -> LeadFieldOverridesModel {
        let m = LeadFieldOverridesModel()
        m.ingestSections(raw)
        return m
    }

    // MARK: - Nothing configured

    func testNoOverrides_everyCardShows() {
        let m = model()
        for key in LeadFieldOverridesModel.leadDetailSectionKeys {
            XCTAssertTrue(m.showSection(key), "\(key) should show when nothing is configured")
        }
    }

    func testNoOverrides_labelsFallBackToTheBuiltInOnes() {
        let m = model()
        XCTAssertEqual(m.sectionLabel("lead_detail.recent_updates", "RECENT UPDATES"), "RECENT UPDATES")
        XCTAssertEqual(m.sectionLabel("lead_detail.products", "PRODUCTS"), "PRODUCTS")
    }

    // MARK: - The race the gate exists to prevent

    func testBeforeTheSettingsArrive_nothingShows() {
        // A fresh model has not loaded, so every card is withheld. This is the whole reason a view asks
        // showSection() and never reads `sections` itself: until the settings are back we do not know what the
        // admin hid, and a card drawn for one frame and then yanked is exactly the bug this prevents.
        let notLoaded = LeadFieldOverridesModel()
        XCTAssertFalse(notLoaded.didLoad)
        XCTAssertFalse(notLoaded.showSection("lead_detail.products"))
        XCTAssertFalse(notLoaded.showSection("lead_detail.next_best_action"))
        // Even the locked header waits: the screen draws it unconditionally, so nothing is lost, and this
        // keeps "showSection is false until loaded" true without exception.
        XCTAssertFalse(notLoaded.showSection("lead_detail.header"))

        // Once loaded, only what was actually hidden stays hidden.
        let loaded = model(["lead_detail.products": SO(hidden: true)])
        XCTAssertFalse(loaded.showSection("lead_detail.products"))
        XCTAssertTrue(loaded.showSection("lead_detail.next_best_action"))
    }

    // MARK: - Hiding and renaming

    func testHiddenTrue_hidesThatCardOnly() {
        let m = model(["lead_detail.next_best_action": SO(hidden: true)])
        XCTAssertFalse(m.showSection("lead_detail.next_best_action"))
        XCTAssertTrue(m.showSection("lead_detail.score"))
        XCTAssertTrue(m.showSection("lead_detail.products"))
    }

    func testHiddenFalse_showsIt_likeNoEntryAtAll() {
        let m = model(["lead_detail.score": SO(hidden: false)])
        XCTAssertTrue(m.showSection("lead_detail.score"))
    }

    func testLabel_replacesTheBuiltInName() {
        let m = model(["lead_detail.products": SO(label: "What they buy")])
        XCTAssertEqual(m.sectionLabel("lead_detail.products", "PRODUCTS"), "What they buy")
    }

    func testLabelIsTrimmed_andBlankFallsBack() {
        // A card with an empty heading would read as a bug, so a blank label means "use the built-in one".
        XCTAssertEqual(model(["lead_detail.products": SO(label: "  Interests  ")])
            .sectionLabel("lead_detail.products", "PRODUCTS"), "Interests")
        XCTAssertEqual(model(["lead_detail.products": SO(label: "   ")])
            .sectionLabel("lead_detail.products", "PRODUCTS"), "PRODUCTS")
    }

    func testHideAndRenameAreIndependent() {
        let m = model(["lead_detail.score": SO(hidden: true, label: "Fit")])
        XCTAssertFalse(m.showSection("lead_detail.score"))
        XCTAssertEqual(m.sectionLabel("lead_detail.score", "AI SCORE"), "Fit")
    }

    // MARK: - What may never be hidden

    func testLeadHeaderShowsEvenIfAStoredRowSaysHidden() {
        // The server refuses to store this, but a row written before that rule must not leave a detail screen
        // with no indication of whose record it is.
        let m = model(["lead_detail.header": SO(hidden: true, label: "Party")])
        XCTAssertTrue(m.showSection("lead_detail.header"))
        XCTAssertEqual(m.sectionLabel("lead_detail.header", "LEAD"), "Party")
    }

    func testUnknownKeyShows_ratherThanBlankingSomethingOut() {
        let m = model(["lead_detail.nxt_best_acton": SO(hidden: true)])
        XCTAssertTrue(m.showSection("lead_detail.nxt_best_acton"))
        XCTAssertTrue(m.showSection("something.invented"))
    }

    // MARK: - parseSectionOverrides

    func testParse_readsHiddenLabelAndOrder() {
        let raw: [String: AnyJSON] = [
            "lead_detail.score": .object(["hidden": .bool(true)]),
            "lead_detail.products": .object(["label": .string("Interests"), "order": .number(3)]),
        ]
        let parsed = LeadFieldOverridesModel.parseSectionOverrides(raw)
        XCTAssertEqual(parsed.count, 2)
        XCTAssertEqual(parsed["lead_detail.score"]?.hidden, true)
        XCTAssertEqual(parsed["lead_detail.products"]?.label, "Interests")
        XCTAssertEqual(parsed["lead_detail.products"]?.order, 3)
    }

    func testParse_skipsAnEntryOfTheWrongShapeWithoutLosingTheRest() {
        // The parser walks keys rather than casting wholesale, so one odd entry skips itself.
        let raw: [String: AnyJSON] = [
            "lead_detail.score": .string("not an object"),
            "lead_detail.products": .object(["hidden": .bool(true)]),
        ]
        let parsed = LeadFieldOverridesModel.parseSectionOverrides(raw)
        XCTAssertEqual(Array(parsed.keys), ["lead_detail.products"])
        XCTAssertEqual(parsed["lead_detail.products"]?.hidden, true)
    }

    func testParse_blankLabelIsDroppedAtParseTime() {
        let parsed = LeadFieldOverridesModel.parseSectionOverrides([
            "lead_detail.products": .object(["label": .string("   ")]),
        ])
        XCTAssertNil(parsed["lead_detail.products"]?.label)
    }

    func testParse_emptyInputYieldsEmptyMap() {
        XCTAssertTrue(LeadFieldOverridesModel.parseSectionOverrides([:]).isEmpty)
    }

    // MARK: - The key list is a cross-repo contract

    func testKeyList_isUniqueAndSurfacePrefixed() {
        // The same strings appear in the backend allowlist, the web registry and the Android resolver. A key
        // in only some of them is a switch that silently does nothing on the others.
        let keys = LeadFieldOverridesModel.leadDetailSectionKeys
        XCTAssertEqual(keys.count, 23)
        XCTAssertEqual(Set(keys).count, keys.count)
        XCTAssertTrue(keys.allSatisfy { $0.hasPrefix("lead_detail.") })
    }

    func testKeyList_coversTheSectionsAskedForByName() {
        let keys = LeadFieldOverridesModel.leadDetailSectionKeys
        XCTAssertTrue(keys.contains("lead_detail.next_best_action"))
        XCTAssertTrue(keys.contains("lead_detail.products"))
    }

    func testLockedSections_isExactlyTheHeader() {
        XCTAssertEqual(LeadFieldOverridesModel.lockedSections, ["lead_detail.header"])
    }
}
