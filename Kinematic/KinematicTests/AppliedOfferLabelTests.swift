import XCTest
@testable import Kinematic

/// What the checkout screens put in front of a rep when the pricing engine
/// applied a trade offer.
///
/// The engine has always applied offers silently: a discount appeared on the
/// total and a FREE line among the items, with nothing naming the scheme that
/// did it. A rep cannot defend a figure they cannot name, so Confirm Order and
/// Book Order now list what applied — and what they list has to survive a
/// server that sends the list without the name, which is the whole of what is
/// tested here.
final class AppliedOfferLabelTests: XCTestCase {

    private func decode(_ json: String) throws -> AppliedSchemeRef {
        try JSONDecoder().decode(AppliedSchemeRef.self, from: Data(json.utf8))
    }

    func testTheNameIsWhatARepIsShown() throws {
        let s = try decode(#"{"scheme_id":"s1","scheme_code":"FGO-25","scheme_name":"Bhendi Salar 600 free goods","scheme_type":"QPS"}"#)
        XCTAssertEqual(s.label, "Bhendi Salar 600 free goods")
    }

    /// An older server sends the applied list without `scheme_name`. The office
    /// code is a poor label but an honest one; a blank row would be worse.
    func testTheOfficeCodeStandsInWhenTheServerSentNoName() throws {
        let s = try decode(#"{"scheme_id":"s1","scheme_code":"FGO-25","scheme_type":"QPS"}"#)
        XCTAssertEqual(s.label, "FGO-25")
    }

    /// A name that is only spaces is not a name.
    func testBlankNamesFallThroughRatherThanRenderingAnEmptyLine() throws {
        let s = try decode(#"{"scheme_id":"s1","scheme_code":"FGO-25","scheme_name":"   "}"#)
        XCTAssertEqual(s.label, "FGO-25")
    }

    func testNothingToShowRatherThanAnEmptyOffersHeading() throws {
        let s = try decode(#"{"scheme_id":"s1"}"#)
        XCTAssertNil(s.label)
    }

    /// The whole point of the lenient decode: an applied offer the app cannot
    /// name must not take the order preview down with it.
    func testAnUnknownShapeStillDecodes() throws {
        let s = try decode(#"{}"#)
        XCTAssertNil(s.label)
        XCTAssertFalse(s.id.isEmpty)
    }

    /// Identity falls back through id → code, so two unnamed offers in one
    /// order do not collide in a ForEach.
    func testIdentityPrefersTheSchemeIdThenTheCode() throws {
        XCTAssertEqual(try decode(#"{"scheme_id":"s1","scheme_code":"FGO-25"}"#).id, "s1")
        XCTAssertEqual(try decode(#"{"scheme_code":"FGO-25"}"#).id, "FGO-25")
    }
}
