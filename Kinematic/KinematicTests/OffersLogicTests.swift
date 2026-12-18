import XCTest
@testable import Kinematic

/// Offers — how the app arranges and dates the schemes the server sends.
///
/// What an offer GIVES is the server's sentence, deliberately not re-derived
/// here. What is tested is the part the app owns: a rep sees a readable type
/// rather than a database enum, the urgency rather than a date to count on
/// their fingers, and the offer closing soonest at the top.
final class OffersLogicTests: XCTestCase {

    private func scheme(
        id: String = "a", code: String = "SCH-1", name: String = "Scheme one",
        type: String = "VALUE_DISCOUNT", daysLeft: Int? = 10, endingSoon: Bool = false
    ) -> DistScheme {
        DistScheme(id: id, code: code, name: name, type: type,
                   summary: "Cart value ≥ ₹10,000 → 2% off.",
                   audience: "All outlets and customer types",
                   valid_from: "2026-12-01", valid_to: "2026-12-31",
                   days_left: daysLeft, ending_soon: endingSoon)
    }

    func testTheTypeIsShownAsWordsNotADatabaseEnum() {
        XCTAssertEqual(OffersLogic.typeLabel("QPS"), "Free goods")
        XCTAssertEqual(OffersLogic.typeLabel("SLAB_DISCOUNT"), "Quantity discount")
        XCTAssertEqual(OffersLogic.typeLabel("BXGY"), "Buy X get Y")
        XCTAssertEqual(OffersLogic.typeLabel("VALUE_DISCOUNT"), "Bill discount")
        XCTAssertEqual(OffersLogic.typeLabel("ANNOUNCEMENT"), "Announcement")
        // Lower case still resolves — the enum is the server's, not ours.
        XCTAssertEqual(OffersLogic.typeLabel("bxgy"), "Buy X get Y")
    }

    func testAnUnknownTypeIsShownAsItIsRatherThanBlank() {
        XCTAssertEqual(OffersLogic.typeLabel("SOMETHING_NEW"), "SOMETHING_NEW")
    }

    func testValidityReadsAsUrgencyNotADate() {
        XCTAssertEqual(OffersLogic.validityText(scheme(daysLeft: 0)), "Ends today")
        XCTAssertEqual(OffersLogic.validityText(scheme(daysLeft: 1)), "1 day left")
        XCTAssertEqual(OffersLogic.validityText(scheme(daysLeft: 6)), "6 days left")
        XCTAssertEqual(OffersLogic.validityText(scheme(daysLeft: nil)), "No end date")
    }

    func testAnOfferWhoseWindowHasClosedSaysSoRatherThanShowingANegativeCount() {
        XCTAssertEqual(OffersLogic.validityText(scheme(daysLeft: -3)), "Ended")
    }

    func testTheOfferClosingSoonestComesFirstAndOpenEndedOnesLast() {
        let rows = [
            scheme(id: "c", name: "Charlie", daysLeft: nil),
            scheme(id: "a", name: "Alpha", daysLeft: 12),
            scheme(id: "b", name: "Bravo", daysLeft: 2),
        ]
        XCTAssertEqual(OffersLogic.ordered(rows).map(\.id), ["b", "a", "c"])
    }

    func testOffersEndingOnTheSameDayKeepAStableOrderByName() {
        let rows = [
            scheme(id: "z", name: "Zebra scheme", daysLeft: 4),
            scheme(id: "m", name: "mango scheme", daysLeft: 4),
            scheme(id: "a", name: "Apple scheme", daysLeft: 4),
        ]
        // Case-insensitive, so "mango" sits between Apple and Zebra rather than
        // being sorted away by its lower-case initial.
        XCTAssertEqual(OffersLogic.ordered(rows).map(\.id), ["a", "m", "z"])
    }

    func testOrderingAnEmptyListIsNotAnError() {
        XCTAssertTrue(OffersLogic.ordered([]).isEmpty)
    }

    // ── Decoding ─────────────────────────────────────────────────────────────

    func testAnOfferDecodesWithTheDerivedFieldsTheServerAdds() throws {
        let json = """
        {"id":"sch-1","code":"SCH-1","name":"Diwali slab","type":"SLAB_DISCOUNT",
         "summary":"On Refined Oil 5L: 10+ units → 5% off.","audience":"Customer types: GT",
         "status":"live","valid_from":"2026-12-01","valid_to":"2026-12-18",
         "days_left":4,"ending_soon":true,"stackable":true}
        """.data(using: .utf8)!
        let s = try JSONDecoder().decode(DistScheme.self, from: json)
        XCTAssertEqual(s.code, "SCH-1")
        XCTAssertEqual(s.summary, "On Refined Oil 5L: 10+ units → 5% off.")
        XCTAssertEqual(s.audience, "Customer types: GT")
        XCTAssertEqual(s.days_left, 4)
        XCTAssertTrue(s.ending_soon)
        XCTAssertTrue(s.stackable)
    }

    func testAServerWithoutTheDerivedFieldsStillYieldsAReadableRow() throws {
        // A row straight off the table: no summary, no days_left, no ending_soon.
        let json = """
        {"id":"sch-2","code":"SCH-2","name":"Old scheme","type":"BXGY","valid_from":"2026-01-01"}
        """.data(using: .utf8)!
        let s = try JSONDecoder().decode(DistScheme.self, from: json)
        XCTAssertEqual(s.name, "Old scheme")
        XCTAssertEqual(s.summary, "")
        XCTAssertNil(s.days_left)
        XCTAssertFalse(s.ending_soon)
        XCTAssertFalse(s.stackable)
        // Nothing about it is "ending soon", and it dates as open-ended.
        XCTAssertEqual(OffersLogic.validityText(s), "No end date")
    }

    func testAListOfOffersDecodesFromTheApiEnvelope() throws {
        let json = """
        {"success":true,"data":[
          {"id":"a","code":"A","name":"A","type":"QPS","summary":"x","audience":"y","status":"live","days_left":1,"ending_soon":true},
          {"id":"b","code":"B","name":"B","type":"BXGY","summary":"x","audience":"y","status":"live","days_left":9,"ending_soon":false}],
         "as_on":"2026-12-14","outlet_id":null,"customer_class":null}
        """.data(using: .utf8)!
        // DistributionAPI's own Envelope is private to it, so the shape is
        // restated here — that is the contract under test, not the type.
        struct Env: Decodable { let success: Bool; let data: [DistScheme] }
        let env = try JSONDecoder().decode(Env.self, from: json)
        XCTAssertEqual(env.data.count, 2)
        XCTAssertEqual(OffersLogic.ordered(env.data).map(\.id), ["a", "b"])
    }
}
