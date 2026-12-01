//
//  SupportTicketTests.swift
//  KinematicTests
//
//  Help & Support on the phone. What is worth pinning here is everything that would be wrong *quietly*:
//  a status the server gained blanking the list, the customer's wording drifting from the web
//  dashboard's, a timestamp rendering in the device's zone instead of IST, and a support push landing
//  nowhere because its kind was never mapped.
//

import XCTest
import UIKit
@testable import Kinematic

@MainActor
final class SupportTicketTests: XCTestCase {

    // MARK: - Decoding

    private func decodeTicket(_ json: String) throws -> SupportTicket {
        try JSONDecoder().decode(SupportTicket.self, from: Data(json.utf8))
    }

    func testDecodesTheServersSnakeCaseTicket() throws {
        let ticket = try decodeTicket("""
        {
          "id": "a1b2", "ref": "KM-5007", "status": "waiting_on_customer", "priority": "high",
          "category": "issue", "platforms": ["android", "web"], "area": "attendance",
          "subject": "Attendance not syncing", "description": "No check-ins since this morning.",
          "channel": "app", "org_name": "Vanrakshak", "contact_name": "Asha Rao",
          "created_at": "2026-11-30T04:35:00Z", "updated_at": "2026-11-30T05:00:00Z",
          "csat_rating": null, "attachments": []
        }
        """)
        XCTAssertEqual(ticket.ref, "KM-5007")
        XCTAssertEqual(ticket.status, .waiting_on_customer)
        XCTAssertEqual(ticket.platforms, [.android, .web])
        XCTAssertEqual(ticket.area, .attendance)
        XCTAssertEqual(ticket.priority, .high)
        XCTAssertNil(ticket.csatRating)
    }

    func testAStatusTheServerGainedDoesNotBlankTheList() throws {
        // The server's taxonomy may grow before the app ships again. An unknown value has to decode to
        // something, or one new status throws and the whole list reads as "couldn't load your tickets".
        let ticket = try decodeTicket("""
        { "id": "x", "ref": "KM-1", "status": "awaiting_parts", "category": "teleportation",
          "priority": "critical", "platforms": ["hologram"], "area": "warp_core",
          "subject": "s", "description": "d", "channel": "telepathy" }
        """)
        XCTAssertEqual(ticket.status, .open)
        XCTAssertEqual(ticket.category, .other)
        XCTAssertEqual(ticket.priority, .normal)
        XCTAssertEqual(ticket.platforms, [.other])
        XCTAssertEqual(ticket.area, .other)
        XCTAssertEqual(ticket.channel, .app)
    }

    func testATicketMissingEverythingOptionalStillDecodes() throws {
        let ticket = try decodeTicket("""
        { "id": "x", "ref": "KM-2", "status": "open", "subject": "Only the basics", "description": "d" }
        """)
        XCTAssertEqual(ticket.subject, "Only the basics")
        XCTAssertTrue(ticket.platforms.isEmpty)
        XCTAssertTrue(ticket.attachments.isEmpty)
        XCTAssertNil(ticket.area)
    }

    func testListAndThreadDecodeWithTheirCountsAndSignedLinks() throws {
        let list = try JSONDecoder().decode(SupportTicketList.self, from: Data("""
        { "tickets": [], "counts": { "open": 2, "resolved": 1 }, "is_operator": false }
        """.utf8))
        XCTAssertEqual(list.counts["open"], 2)
        XCTAssertFalse(list.isOperator)

        let thread = try JSONDecoder().decode(SupportTicketThread.self, from: Data("""
        {
          "ticket": { "id": "a", "ref": "KM-3", "status": "resolved", "subject": "s", "description": "d" },
          "events": [
            { "id": "e1", "kind": "created", "author_type": "customer", "author_name": "Asha",
              "to_status": "open", "created_at": "2026-11-30T04:35:00Z" },
            { "id": "e2", "kind": "status", "author_type": "team", "author_name": "Sagar",
              "from_status": "open", "to_status": "resolved", "body": "Restarted the sync worker." }
          ],
          "attachments": [
            { "path": "support/org/1.png", "bucket": "support-attachments", "name": "1.png",
              "size": 2048, "content_type": "image/png", "url": "https://signed.example/1.png" },
            { "path": "support/org/gone.png", "bucket": "support-attachments", "name": "gone.png",
              "size": 1024, "content_type": "image/png", "url": null }
          ]
        }
        """.utf8))
        XCTAssertEqual(thread.events.count, 2)
        XCTAssertTrue(thread.events[1].isTeam)
        XCTAssertEqual(thread.events[1].headline, "Sagar · Resolved")
        XCTAssertEqual(thread.events[0].headline, "Asha · Raised")
        // A screenshot whose object has gone comes back with a null url, and the screen shows the name
        // without pretending it can be opened.
        XCTAssertNotNil(thread.attachments[0].url)
        XCTAssertNil(thread.attachments[1].url)
    }

    // MARK: - The customer's wording

    func testStatusesReadAsTheCustomersOwnWording() {
        // These are the web dashboard's customer-side labels, word for word. The operator console says
        // "Triaged" / "Waiting on customer" / "Release pending" / "Rejected"; the person who raised the
        // ticket should never see those.
        XCTAssertEqual(TicketStatus.triaged.label, "Logged")
        XCTAssertEqual(TicketStatus.waiting_on_customer.label, "Waiting on you")
        XCTAssertEqual(TicketStatus.release_pending.label, "Fix ready")
        XCTAssertEqual(TicketStatus.rejected.label, "Not planned")
        XCTAssertEqual(TicketStatus.resolved.label, "Resolved")
        XCTAssertEqual(TicketStatus.in_progress.label, "In progress")
    }

    func testActiveAndFinishedNeverContradictEachOther() {
        for status in TicketStatus.allCases {
            // A ticket cannot be both still being worked and finished. The "Open" tab reads the first and
            // the rating ask reads the second, so a status that said yes to both would appear in the open
            // list *and* be asked to be rated.
            XCTAssertFalse(status.isActive && status.isFinished, "\(status) claims to be both active and finished")
        }
        XCTAssertTrue(TicketStatus.open.isActive)
        XCTAssertTrue(TicketStatus.release_pending.isActive)
        XCTAssertFalse(TicketStatus.resolved.isActive)
        XCTAssertFalse(TicketStatus.rejected.isActive)
        // The rating ask is for a ticket that finished, not one we declined.
        XCTAssertTrue(TicketStatus.resolved.isFinished)
        XCTAssertTrue(TicketStatus.closed.isFinished)
        XCTAssertFalse(TicketStatus.rejected.isFinished)
    }

    func testOnlyProductCategoriesAreAskedWhereTheySawIt() {
        XCTAssertTrue(TicketCategory.issue.asksPlatform)
        XCTAssertTrue(TicketCategory.bug.asksPlatform)
        XCTAssertTrue(TicketCategory.new_module.asksPlatform)
        // A billing question or a training request has no platform; asking would be noise.
        XCTAssertFalse(TicketCategory.billing.asksPlatform)
        XCTAssertFalse(TicketCategory.training.asksPlatform)
        XCTAssertFalse(TicketCategory.how_to.asksPlatform)
    }

    func testEveryCategoryAndAreaHasAReadableLabel() {
        for category in TicketCategory.allCases {
            XCTAssertFalse(category.label.isEmpty, "\(category) needs a form label")
            XCTAssertFalse(category.shortLabel.isEmpty, "\(category) needs a row label")
            XCTAssertFalse(category.label.contains("_"), "\(category.label) looks like a raw value")
        }
        for area in TicketArea.allCases {
            XCTAssertFalse(area.label.isEmpty, "\(area) needs a label")
            XCTAssertFalse(area.label.contains("_"), "\(area.label) looks like a raw value")
        }
    }

    func testTheFormOffersOnlyPlatformsSomeoneWouldPick() {
        // WhatsApp is how KINI raises a ticket, never something a person chooses on this form.
        XCTAssertFalse(TicketPlatform.selectable.contains(.whatsapp))
        XCTAssertTrue(TicketPlatform.selectable.contains(.ios))
        XCTAssertTrue(TicketPlatform.selectable.contains(.android))
    }

    // MARK: - IST

    func testTimesRenderInISTAndNeverInTheDevicesZone() {
        // 2026-11-30T04:35:00Z is 10:05 am IST the same day.
        let stamp = SupportTime.ist("2026-11-30T04:35:00Z")
        XCTAssertTrue(stamp.contains("30 Nov 2026"), stamp)
        XCTAssertTrue(stamp.lowercased().contains("10:05"), stamp)
        XCTAssertTrue(stamp.hasSuffix("IST"), stamp)
    }

    func testAnUnparseableTimeIsBlankRatherThanInvalidDate() {
        XCTAssertEqual(SupportTime.ist("not a date"), "")
        XCTAssertEqual(SupportTime.ist(nil), "")
        XCTAssertEqual(SupportTime.istRelative(""), "")
    }

    func testPostgresStyleTimestampsStillParse() {
        // The API usually answers ISO-8601, but a row read straight out of Postgres can arrive as
        // "2026-11-30 04:35:00+00" — space, no T. Blank timestamps on a timeline look like a bug.
        XCTAssertNotNil(SupportTime.parse("2026-11-30 04:35:00+00:00"))
        XCTAssertNotNil(SupportTime.parse("2026-11-30T04:35:00.123456+00:00"))
        XCTAssertNotNil(SupportTime.parse("2026-11-30T04:35:00Z"))
    }

    // MARK: - Form floors and attachment limits

    func testTheFormRefusesWhatTheServerWouldRefuse() {
        XCTAssertNotNil(SupportForm.subjectProblem("Hi"))
        XCTAssertNil(SupportForm.subjectProblem("Sync broken"))
        XCTAssertNotNil(SupportForm.subjectProblem(String(repeating: "x", count: 200)))
        XCTAssertNotNil(SupportForm.descriptionProblem("short"))
        XCTAssertNil(SupportForm.descriptionProblem("Nothing has synced since this morning."))
        // Whitespace is not detail: " " must fail the same way an empty box does.
        XCTAssertNotNil(SupportForm.subjectProblem("      "))
        XCTAssertNotNil(SupportForm.descriptionProblem("          "))
    }

    func testAttachmentLimitsMatchTheServers() {
        XCTAssertEqual(SupportAttachmentLimits.maxCount, 5)
        XCTAssertEqual(SupportAttachmentLimits.maxBytes, 8 * 1024 * 1024)
        XCTAssertTrue(SupportAttachmentLimits.allowedTypes.contains("image/jpeg"))
        XCTAssertEqual(SupportAttachmentLimits.sizeText(2048), "2 KB")
        XCTAssertEqual(SupportAttachmentLimits.sizeText(0), "")
        XCTAssertTrue(SupportAttachmentLimits.sizeText(3 * 1024 * 1024).hasSuffix("MB"))
    }

    func testAScreenshotIsDownscaledAndFitsTheCap() {
        let big = UIGraphicsImageRenderer(size: CGSize(width: 4032, height: 3024)).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 4032, height: 3024))
        }
        let shrunk = SupportImage.downscaled(big, maxEdge: SupportImage.maxEdge)
        XCTAssertEqual(max(shrunk.size.width, shrunk.size.height), SupportImage.maxEdge, accuracy: 1)
        // Aspect ratio is kept: a squashed screenshot is useless as evidence.
        XCTAssertEqual(shrunk.size.width / shrunk.size.height, 4032.0 / 3024.0, accuracy: 0.01)

        let data = SupportImage.jpegForUpload(big)
        XCTAssertNotNil(data)
        XCTAssertLessThanOrEqual(data?.count ?? .max, SupportAttachmentLimits.maxBytes)
    }

    func testASmallScreenshotIsLeftAlone() {
        let small = UIGraphicsImageRenderer(size: CGSize(width: 390, height: 844)).image { context in
            UIColor.black.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 390, height: 844))
        }
        XCTAssertEqual(SupportImage.downscaled(small, maxEdge: SupportImage.maxEdge).size, small.size)
    }

    // MARK: - Ratings

    func testRatingsReadAsWordsNotJustACount() {
        XCTAssertEqual(SupportCSAT.label(1), "Poor")
        XCTAssertEqual(SupportCSAT.label(5), "Excellent")
        XCTAssertEqual(SupportCSAT.label(0), "")
        XCTAssertEqual(SupportCSAT.label(9), "")
        XCTAssertEqual(SupportCSAT.max, 5)
    }

    func testOnlyAFinishedUnratedTicketIsAskedForARating() throws {
        let resolved = try decodeTicket("""
        { "id": "a", "ref": "KM-9", "status": "resolved", "subject": "s", "description": "d" }
        """)
        XCTAssertTrue(resolved.awaitsRating)

        let rated = try decodeTicket("""
        { "id": "a", "ref": "KM-9", "status": "resolved", "subject": "s", "description": "d", "csat_rating": 4 }
        """)
        XCTAssertFalse(rated.awaitsRating)

        let working = try decodeTicket("""
        { "id": "a", "ref": "KM-9", "status": "in_progress", "subject": "s", "description": "d" }
        """)
        XCTAssertFalse(working.awaitsRating)
    }

    // MARK: - Push routing

    func testASupportPushOpensTheTicketItNames() {
        let target = NotificationRoute.resolve(["kind": "support_ticket_update", "ticket_id": "t-1", "ref": "KM-5007"])
        XCTAssertEqual(target, .supportTicket("t-1"))
    }

    func testTheOlderSupportKindStillRoutes() {
        // `support_ticket` is kept as an alias: rows written before the kind was registered in the
        // server's notification catalogue carry that value, and they must still open something.
        XCTAssertEqual(NotificationRoute.resolve(["kind": "support_ticket", "ticket_id": "t-2"]), .supportTicket("t-2"))
    }

    func testASupportPushWithNoTicketOpensTheList() {
        XCTAssertEqual(NotificationRoute.resolve(["kind": "support_ticket_update"]), .support)
        XCTAssertEqual(NotificationRoute.resolve(["kind": "support_ticket_update", "ticket_id": " "]), .support)
    }

    // MARK: - Scope

    func testTheScopePickerAsksTheServerForTheRightStatus() {
        XCTAssertEqual(SupportViewModel.Scope.active.query, "active")
        XCTAssertEqual(SupportViewModel.Scope.all.query, "all")
        XCTAssertEqual(SupportViewModel.Scope.finished.query, "resolved")
    }

    // MARK: - The route is universal

    func testHelpAndSupportIsReachableByEveryClient() {
        // Ungated on purpose, exactly as on the web dashboard: a client with no package at all must still
        // be able to tell us something is wrong.
        XCTAssertNil(SecondaryRoute.support.requiredPackage)
        XCTAssertNil(SecondaryRoute.support.requiredModule)
        XCTAssertNil(SecondaryRoute.support.strictModule)
        XCTAssertTrue(SecondaryRoute.support.isAvailable(for: nil))
    }
}
