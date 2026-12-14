//
//  LeadModelTests.swift
//  KinematicTests
//
//  Decode / encode round-trip + computed-property coverage for `Lead`.
//

import XCTest
@testable import Kinematic

@MainActor
final class LeadModelTests: XCTestCase {

    private let representativeJSON = """
    {
      "id": "lead-123",
      "org_id": "org-1",
      "first_name": "Asha",
      "last_name": "Rao",
      "email": "asha@example.com",
      "phone": "+919876543210",
      "alternate_mobiles": ["+919000000001", "+919000000002"],
      "company": "Tiscon Dealer",
      "title": "Owner",
      "source": "walk_in",
      "status": "new",
      "score": 85.5,
      "owner_id": "user-9",
      "owner_name": "Rep One",
      "assigned_to": "user-9",
      "created_by": "user-1",
      "tags": ["hot", "north"],
      "next_follow_up_at": "2026-01-10T09:00:00Z",
      "ghost_risk_score": 72,
      "ghost_risk_reason": "No reply in 9 days",
      "ghost_risk_updated_at": "2026-01-03T06:00:00Z",
      "last_contacted_at": "2026-01-01T10:00:00Z",
      "first_response_at": "2026-01-01T11:00:00Z",
      "custom_fields": {"budget": "500000", "vip": true},
      "notes": "Follow up next week",
      "is_b2c": false,
      "address_line1": "12 MG Road",
      "address_line2": "Suite 4",
      "city": "Pune",
      "state": "Maharashtra",
      "postal_code": "411001",
      "country": "India",
      "marketing_consent": true,
      "whatsapp_consent": false,
      "latitude": 18.52,
      "longitude": 73.85,
      "created_at": "2026-01-02T10:00:00Z",
      "updated_at": "2026-01-03T10:00:00Z"
    }
    """

    func testDecodeMapsSnakeCaseFields() throws {
        let lead = try TestFixtures.lead(json: representativeJSON)
        XCTAssertEqual(lead.id, "lead-123")
        XCTAssertEqual(lead.orgId, "org-1")
        XCTAssertEqual(lead.firstName, "Asha")
        XCTAssertEqual(lead.lastName, "Rao")
        XCTAssertEqual(lead.email, "asha@example.com")
        XCTAssertEqual(lead.score, 85.5)
        XCTAssertEqual(lead.ownerId, "user-9")
        XCTAssertEqual(lead.assignedTo, "user-9")
        XCTAssertEqual(lead.createdBy, "user-1")
        XCTAssertEqual(lead.isB2c, false)
        XCTAssertEqual(lead.city, "Pune")
        XCTAssertEqual(lead.postalCode, "411001")
        XCTAssertEqual(lead.latitude, 18.52)
        XCTAssertEqual(lead.longitude, 73.85)
        XCTAssertEqual(lead.tags?.count, 2)
        XCTAssertEqual(lead.alternateMobiles?.count, 2)
        XCTAssertEqual(lead.alternateMobiles?.first, "+919000000001")
        // Phase A: follow-up tracking, ghost-risk prediction, informational timestamps.
        XCTAssertEqual(lead.nextFollowUpAt, "2026-01-10T09:00:00Z")
        XCTAssertEqual(lead.ghostRiskScore, 72)
        XCTAssertEqual(lead.ghostRiskReason, "No reply in 9 days")
        XCTAssertEqual(lead.ghostRiskUpdatedAt, "2026-01-03T06:00:00Z")
        XCTAssertEqual(lead.lastContactedAt, "2026-01-01T10:00:00Z")
        XCTAssertEqual(lead.firstResponseAt, "2026-01-01T11:00:00Z")
    }

    func testGhostRiskAndFollowUpFieldsDecodeAbsentAsNil() throws {
        let bare = try TestFixtures.lead(json: #"{"id":"x"}"#)
        XCTAssertNil(bare.nextFollowUpAt)
        XCTAssertNil(bare.tags)
        XCTAssertNil(bare.ghostRiskScore)
        XCTAssertNil(bare.ghostRiskReason)
        XCTAssertNil(bare.ghostRiskUpdatedAt)
        XCTAssertNil(bare.lastContactedAt)
        XCTAssertNil(bare.firstResponseAt)
    }

    func testDecodeCustomFieldsPreservesTypes() throws {
        let lead = try TestFixtures.lead(json: representativeJSON)
        // String custom field keeps its scalar-string convenience value.
        XCTAssertEqual(lead.customFields?["budget"]?.value, "500000")
        XCTAssertEqual(lead.customFields?["budget"]?.raw, .string("500000"))
        // Bool custom field: probed as Bool, not a number.
        XCTAssertEqual(lead.customFields?["vip"]?.raw, .bool(true))
        XCTAssertEqual(lead.customFields?["vip"]?.value, "true")
    }

    func testEncodeDecodeRoundTripIsStable() throws {
        let lead = try TestFixtures.lead(json: representativeJSON)
        let data = try JSONEncoder().encode(lead)
        let again = try JSONDecoder().decode(Lead.self, from: data)
        XCTAssertEqual(lead, again)
    }

    func testDisplayNameCombinesFirstAndLast() throws {
        let lead = try TestFixtures.lead(json: representativeJSON)
        XCTAssertEqual(lead.displayName, "Asha Rao")
    }

    func testDisplayNameFallsBackToEmailThenPlaceholder() throws {
        let emailOnly = try TestFixtures.lead(json: #"{"id":"x","email":"only@e.com"}"#)
        XCTAssertEqual(emailOnly.displayName, "only@e.com")

        let firstOnly = try TestFixtures.lead(json: #"{"id":"x","first_name":"Sam"}"#)
        XCTAssertEqual(firstOnly.displayName, "Sam")

        let bare = try TestFixtures.lead(json: #"{"id":"x"}"#)
        XCTAssertEqual(bare.displayName, "Unnamed Lead")
    }

    func testFullAddressJoinsPresentPartsInOrder() throws {
        let lead = try TestFixtures.lead(json: representativeJSON)
        XCTAssertEqual(lead.fullAddress, "12 MG Road, Suite 4, Pune, Maharashtra, 411001, India")
    }

    func testFullAddressSkipsMissingAndEmptyParts() throws {
        let partial = try TestFixtures.lead(json: #"{"id":"x","city":"Delhi","country":"India"}"#)
        XCTAssertEqual(partial.fullAddress, "Delhi, India")

        let none = try TestFixtures.lead(json: #"{"id":"x"}"#)
        XCTAssertNil(none.fullAddress)
    }
}

/// The lead close-out reason lists are a CROSS-PLATFORM CONTRACT, not a local UI detail.
///
/// `lost_reason` is stored as free text and the win/loss and disqualification reports group on the
/// string, so the same reason must read identically on web, iOS and Android — a wording that differs
/// by one character becomes a second bucket on the report. This list is where the drift actually
/// happened: it shipped without "Out of region", which the other two platforms offered all along, so
/// an iPhone could never file a lead under a bucket the reports were already counting.
///
/// The matching lists live in:
///   - kinematic-dashboard/src/components/crm/LeadDisqualifyModal.tsx
///   - Kinematic-App/.../ui/screens/crm/LeadDetailScreen.kt
final class LeadDisqualifyReasonTests: XCTestCase {

    /// The values shipped before the lists were widened. Rows already carry these strings, so
    /// dropping or rewording one orphans that history into a bucket nothing offers any more.
    func testEveryReasonShippedBeforeIsStillOffered() {
        for r in ["Not ready to buy", "No budget", "Wrong contact", "Needs revisit later", "Other"] {
            XCTAssertTrue(LeadDisqualifyView.unqualifiedReasons.contains(r), "dropped unqualified reason: \(r)")
        }
        for r in ["Lost to competitor", "No response", "Junk / spam", "Wrong fit", "Duplicate", "Other"] {
            XCTAssertTrue(LeadDisqualifyView.lostReasons.contains(r), "dropped lost reason: \(r)")
        }
    }

    func testTheListsAreTheAgreedCrossPlatformSet() {
        XCTAssertEqual(LeadDisqualifyView.unqualifiedReasons, [
            "Not ready to buy",
            "Needs revisit later",
            "Just checking prices",
            "No budget",
            "Budget below our range",
            "Requirement too small",
            "Requirement already fulfilled",
            "Not the decision maker",
            "Wrong contact",
            "Invalid / incorrect number",
            "Out of region",
            "Project not started yet",
            "Not interested in this category",
            "Other",
        ])
        XCTAssertEqual(LeadDisqualifyView.lostReasons, [
            "Lost to competitor",
            "Price too high",
            "Bought from another dealer",
            "No response",
            "Unreachable / number switched off",
            "Stopped responding after quotation",
            "Credit / payment terms not agreed",
            "Delivery time too long",
            "Quality / specification mismatch",
            "Chose a local / unbranded product",
            "Project cancelled or postponed",
            "No requirement anymore",
            "Wrong fit",
            "Junk / spam",
            "Duplicate",
            "Other",
        ])
    }

    /// "Out of region" is called out on its own because its absence is the bug this file documents:
    /// the web and Android have always offered it, and iOS silently did not.
    func testOutOfRegionIsOfferedOnThisPlatformToo() {
        XCTAssertTrue(LeadDisqualifyView.unqualifiedReasons.contains("Out of region"))
    }

    func testNoDuplicatesAndOtherIsLast() {
        for list in [LeadDisqualifyView.unqualifiedReasons, LeadDisqualifyView.lostReasons] {
            // A duplicate renders twice in the picker and splits one report bucket in two.
            XCTAssertEqual(Set(list).count, list.count, "duplicate entry in \(list)")
            // "Other" is the escape hatch — the only entry that opens the free-text box — so it
            // belongs at the bottom, not in the middle of the real reasons.
            XCTAssertEqual(list.last, "Other")
            // The string IS the report bucket, so stray whitespace makes an invisible near-duplicate.
            for r in list {
                XCTAssertFalse(r.isEmpty)
                XCTAssertEqual(r, r.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
    }
}
