//
//  ActivitySmartFillTests.swift
//  KinematicTests
//
//  The mapping rules behind "Smart Fill" / "Fill with voice" on Log Activity:
//  which fields of a POST /crm/ai/extract-activity draft overwrite the form,
//  and in particular that a due date only ever lands on a "task" (the only
//  type this composer ever leaves open) and an outcome only ever lands on a
//  completed draft.
//

import XCTest
@testable import Kinematic

final class ActivitySmartFillTests: XCTestCase {

    private let allTypes: Set<String> = ["call", "meeting", "email", "note", "task", "sms", "whatsapp"]

    private func extracted(
        type: String? = "call", subject: String? = "Call Ravi", body: String? = "Spoke to Ravi",
        dueAt: String? = nil, status: String? = "open", outcome: String? = nil,
        priority: String? = nil, source: String? = "ai"
    ) -> ExtractedActivity {
        ExtractedActivity(type: type, subject: subject, body: body, dueAt: dueAt, status: status,
                           outcome: outcome, priority: priority, source: source)
    }

    func testFillsTypeSubjectAndBody() {
        let e = extracted()
        let p = ActivitySmartFill.patch(for: e, validTypeSlugs: allTypes, currentType: "meeting")
        XCTAssertEqual(p.type, "call")
        XCTAssertEqual(p.subject, "Call Ravi")
        XCTAssertEqual(p.body, "Spoke to Ravi")
        XCTAssertNil(p.dueAt)
        XCTAssertNil(p.outcome)
    }

    func testTypeOutsideComposerChoicesIsDropped() {
        // A custom tenant type ("whatsapp") that the current composer doesn't offer.
        let e = extracted(type: "whatsapp")
        let p = ActivitySmartFill.patch(for: e, validTypeSlugs: ["call", "meeting"], currentType: "call")
        XCTAssertNil(p.type)
    }

    func testBlankSubjectAndBodyAreDroppedNotCleared() {
        let e = extracted(subject: "   ", body: "")
        let p = ActivitySmartFill.patch(for: e, validTypeSlugs: allTypes, currentType: "call")
        XCTAssertNil(p.subject)
        XCTAssertNil(p.body)
    }

    func testOpenTaskGetsItsDueDate() {
        let e = extracted(type: "task", dueAt: "2026-12-11T04:30:00.000Z", status: "open")
        let p = ActivitySmartFill.patch(for: e, validTypeSlugs: allTypes, currentType: "call")
        XCTAssertEqual(p.type, "task")
        XCTAssertNotNil(p.dueAt)
        XCTAssertEqual(p.dueAt?.timeIntervalSince1970, 1_796_963_400, accuracy: 1)
    }

    /// A non-task type is always logged completed at `when` by this composer — an
    /// extracted "open, due" draft for a call/meeting/etc. has nowhere to put the
    /// due date, so it must not leak onto the activity's timestamp.
    func testOpenNonTaskNeverGetsADueDate() {
        let e = extracted(type: "call", dueAt: "2026-12-11T04:30:00.000Z", status: "open")
        let p = ActivitySmartFill.patch(for: e, validTypeSlugs: allTypes, currentType: "call")
        XCTAssertEqual(p.type, "call")
        XCTAssertNil(p.dueAt)
    }

    /// The extracted type can itself turn the draft into a task — the due date
    /// should still apply even though the composer opened on a different type.
    func testDueDateAppliesWhenExtractionSwitchesTypeToTask() {
        let e = extracted(type: "task", dueAt: "2026-12-11T04:30:00.000Z", status: "open")
        let p = ActivitySmartFill.patch(for: e, validTypeSlugs: allTypes, currentType: "meeting")
        XCTAssertNotNil(p.dueAt)
    }

    func testCompletedDraftCarriesOutcomeNotDueDate() {
        let e = extracted(type: "meeting", dueAt: nil, status: "completed", outcome: "Discussed the TMT order")
        let p = ActivitySmartFill.patch(for: e, validTypeSlugs: allTypes, currentType: "meeting")
        XCTAssertEqual(p.outcome, "Discussed the TMT order")
        XCTAssertNil(p.dueAt)
    }

    func testOpenDraftNeverCarriesAnOutcome() {
        let e = extracted(status: "open", outcome: "should never apply")
        let p = ActivitySmartFill.patch(for: e, validTypeSlugs: allTypes, currentType: "call")
        XCTAssertNil(p.outcome)
    }

    func testBlankOutcomeOnCompletedDraftIsDropped() {
        let e = extracted(status: "completed", outcome: "  ")
        let p = ActivitySmartFill.patch(for: e, validTypeSlugs: allTypes, currentType: "call")
        XCTAssertNil(p.outcome)
    }

    // MARK: - ExtractedActivity decoding (matches extractActivity.service.ts's response shape)

    func testExtractedActivityDecodesTheBackendsSnakeCaseShape() throws {
        let json = """
        {"type":"call","subject":"Call Ravi","body":"Spoke to Ravi","due_at":"2026-12-11T04:30:00.000Z",
         "status":"open","outcome":null,"priority":null,"source":"ai"}
        """
        let e = try JSONDecoder().decode(ExtractedActivity.self, from: Data(json.utf8))
        XCTAssertEqual(e.type, "call")
        XCTAssertEqual(e.dueAt, "2026-12-11T04:30:00.000Z")
        XCTAssertEqual(e.status, "open")
        XCTAssertNil(e.outcome)
        XCTAssertEqual(e.source, "ai")
    }
}
