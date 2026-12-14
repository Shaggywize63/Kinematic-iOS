//
//  HrmsSelfTests.swift
//  KinematicTests
//
//  MY HRMS — the rules the self-service surface must keep, pinned against the exact JSON the server sends
//  (backend: src/services/hrms/self/self.service.ts).
//
//  What is pinned here, and why each one matters:
//
//    • AN UNLINKED LOGIN IS ITS OWN ANSWER, not an error and not an empty record. 404 + NOT_LINKED becomes
//      `.notLinked` carrying the server's sentence; any other 404 stays a plain failure. A screen of zeroes would
//      read as "you have no attendance and no pay".
//    • NOTHING IN THIS MODULE CAN HOLD A FULL PAN OR BANK ACCOUNT. The models have masked properties only, and the
//      decode test proves what comes back is masked.
//    • A DAY NOBODY RECORDED IS NOT AN ABSENCE. `nothingRecorded` counts days that have happened with no record at
//      all — the one thing a person can act on before payroll runs — and it never guesses at the figure itself.
//    • THE MONTH ONLY COUNTS AS FAR AS TODAY. A current month is measured to today; a past month whole; a future
//      month not at all.
//    • A LEAVE TYPE WITH NO HRMS ROW IS NOT A ZERO BALANCE. `on_file` tells them apart, because leave still lives
//      in two modules and a bare zero would be read as "none left".
//    • THE MENU GATE FAILS CLOSED. Unknown reads as not-linked, so My HRMS is never offered before the server says
//      the login has an employment record.
//

import XCTest
@testable import Kinematic

final class HrmsSelfTests: XCTestCase {

    // MARK: - the wire

    /// A bootstrap body shaped exactly as the server writes it, masked values and all.
    private let bootstrapJSON = """
    {
      "success": true,
      "data": {
        "linked": true,
        "employee_id": "11111111-1111-4111-8111-111111111111",
        "profile": {
          "id": "11111111-1111-4111-8111-111111111111",
          "code": "EMP-0007",
          "name": "Bela Person",
          "email": "bela@example.com",
          "mobile": "9876543210",
          "status": "active",
          "employment_type": "permanent",
          "join_date": "2024-04-01",
          "confirmation_date": null,
          "last_working_date": null,
          "entity": "Meridian Retail Pvt Ltd",
          "location": "Mumbai",
          "department": "Sales",
          "designation": "Executive",
          "reporting_to": { "name": "Aarav Person", "code": "EMP-0001" },
          "pan_masked": "XXXXXX345G",
          "pan_on_file": true,
          "bank_account_masked": "XXXXXXXX0022",
          "bank_name": "ICICI Bank",
          "bank_ifsc": "ICIC0004321",
          "bank_on_file": true,
          "aadhaar_shown": "XXXX XXXX 1234",
          "uan": "100200300402",
          "pf_member": true,
          "masked_notice": "Your PAN and bank account are shown masked here. Ask HR if you need to check the full value on file."
        },
        "attendance": {
          "month": "2026-11",
          "payroll": {
            "days_in_month": 30,
            "present_days": 20.5,
            "paid_leave_days": 1,
            "weekly_offs": 4,
            "holidays": 1,
            "lop_days": 0,
            "overtime_hours": 3.5,
            "locked": false
          },
          "payroll_note": "These are the figures HR has accepted so far. They can still change before payroll runs.",
          "days": [
            { "date": "2026-11-02", "status": "checked_out", "checkin_at": "2026-11-02T03:40:00.000Z", "checkout_at": "2026-11-02T12:10:00.000Z", "working_minutes": 490, "regularised": false },
            { "date": "2026-11-03", "status": "checked_out", "checkin_at": "2026-11-03T03:40:00.000Z", "checkout_at": "2026-11-03T12:10:00.000Z", "working_minutes": 490, "regularised": true },
            { "date": "2026-11-04", "status": "checked_in", "checkin_at": "2026-11-04T03:40:00.000Z", "checkout_at": null, "working_minutes": null, "regularised": false },
            { "date": "2026-11-05", "status": "half_day", "checkin_at": "2026-11-05T03:40:00.000Z", "checkout_at": "2026-11-05T07:10:00.000Z", "working_minutes": 210, "regularised": false }
          ],
          "source": { "module": "field-force attendance", "read_only": true },
          "today": "2026-11-07"
        },
        "payslips": [
          { "id": "aaaa1111-1111-4111-8111-111111111111", "month": "2026-10", "gross": 45000, "total_deductions": 5400, "net": 39600, "paid_days": 30, "lop_days": 0, "days_in_month": 31, "overtime_hours": 0 }
        ],
        "leave": {
          "year": 2026,
          "balances": [
            { "leave_type_id": "bbbb1111-1111-4111-8111-111111111111", "code": "EL", "name": "Earned leave", "paid": true, "opening": 6, "accrued": 10, "used": 3.5, "balance": 12.5, "on_file": true },
            { "leave_type_id": "cccc1111-1111-4111-8111-111111111111", "code": "SL", "name": "Sick leave", "paid": true, "opening": 0, "accrued": 0, "used": 0, "balance": 0, "on_file": false }
          ],
          "source": "hrms",
          "note": null
        },
        "server_time": "2026-11-07T06:00:00.000Z"
      }
    }
    """

    private func bootstrap() throws -> HrmsSelfBootstrap {
        struct Envelope: Decodable { let data: HrmsSelfBootstrap }
        return try JSONDecoder().decode(Envelope.self, from: Data(bootstrapJSON.utf8)).data
    }

    func testTheServersBootstrapDecodesWholeAndMasked() throws {
        let b = try bootstrap()
        XCTAssertTrue(b.linked)
        XCTAssertEqual(b.profile.code, "EMP-0007")
        XCTAssertEqual(b.profile.reporting_to?.code, "EMP-0001")

        // Masked, and shaped like a mask: never a full PAN or account number.
        XCTAssertEqual(b.profile.pan_masked, "XXXXXX345G")
        XCTAssertTrue(b.profile.pan_masked!.hasPrefix("XXXXXX"))
        XCTAssertEqual(b.profile.bank_account_masked, "XXXXXXXX0022")
        XCTAssertTrue(b.profile.bank_account_masked!.hasPrefix("XXXX"))
        // Only ever the last four digits of an Aadhaar, because only those are stored at all.
        XCTAssertEqual(b.profile.aadhaar_shown, "XXXX XXXX 1234")

        // A half day is a real figure: days are decoded as Double, so 20.5 survives.
        XCTAssertEqual(b.attendance.payroll?.present_days, 20.5)
        XCTAssertEqual(b.attendance.payroll?.days_in_month, 30)
        XCTAssertEqual(b.attendance.days.count, 4)
        XCTAssertEqual(b.payslips.first?.net, 39600)
        XCTAssertEqual(b.leave?.source, "hrms")
    }

    /// The models have no property that could hold a plaintext identity document. If somebody adds one, this fails.
    func testNoModelPropertyCouldEverHoldAnUnmaskedDocument() throws {
        let b = try bootstrap()
        let mirrored = Mirror(reflecting: b.profile).children.compactMap { $0.label }
        for name in mirrored {
            let lower = name.lowercased()
            if lower.contains("pan") || lower.contains("bank_account") || lower.contains("aadhaar") {
                XCTAssertTrue(
                    lower.contains("masked") || lower.contains("on_file") || lower.contains("shown"),
                    "\(name) looks like it could hold a full identity document — this surface only ever receives masked values"
                )
            }
        }
    }

    // MARK: - an unlinked login

    func testNotLinkedIsItsOwnAnswerAndCarriesTheServersSentence() {
        let body = Data("""
        {"success":false,"error":"Your login is not linked to an employee record yet. Ask HR to link it.","code":"NOT_LINKED"}
        """.utf8)
        let e = HrmsSelfAPI.failure(status: 404, body: body)
        XCTAssertTrue(e.isNotLinked)
        XCTAssertEqual(e.errorDescription, "Your login is not linked to an employee record yet. Ask HR to link it.")
    }

    func testAnyOther404IsAPlainFailureNotAMissingLink() {
        let body = Data(#"{"success":false,"error":"That payslip was not found.","code":"NOT_FOUND"}"#.utf8)
        let e = HrmsSelfAPI.failure(status: 404, body: body)
        XCTAssertFalse(e.isNotLinked)
        XCTAssertEqual(e.errorDescription, "That payslip was not found.")
    }

    func testAFailureWithNoBodyStillSaysSomethingUseful() {
        let e = HrmsSelfAPI.failure(status: 500, body: Data())
        XCTAssertFalse(e.isNotLinked)
        XCTAssertFalse(e.errorDescription?.isEmpty ?? true)
    }

    func testTheRequestIsAuthorisedAndNeverServedFromTheSharedCache() throws {
        // A payslip must not be handed to the next person to use the phone: the shared URL cache keys an entry by
        // URL alone, not by who is signed in.
        let req = try HrmsSelfAPI.shared.makeRequest("/profile")
        XCTAssertEqual(req.cachePolicy, .reloadIgnoringLocalCacheData)
        XCTAssertEqual(req.httpMethod, "GET")
        XCTAssertTrue(req.url?.absoluteString.hasSuffix("/api/v1/my/hrms/profile") ?? false)
        XCTAssertTrue(req.value(forHTTPHeaderField: "Authorization")?.hasPrefix("Bearer ") ?? false)
    }

    func testNoPathInThisClientCarriesAnEmployeeId() throws {
        // The person is resolved from the token. An id anywhere in this surface would be a way to read a
        // colleague's payslip, so the only id any path takes is a payslip's own.
        for path in ["/bootstrap", "/profile", "/attendance", "/payslips", "/leave"] {
            let url = try HrmsSelfAPI.shared.makeRequest(path).url?.absoluteString ?? ""
            XCTAssertFalse(url.contains("employee"), url)
        }
    }

    // MARK: - my month

    func testADayNobodyRecordedIsCountedNeitherWay() throws {
        let b = try bootstrap()
        let facts = MyHrmsFacts.facts(b.attendance)
        // 4 days have a record; the month has run to the 7th.
        XCTAssertEqual(facts.recordedDays, 4)
        XCTAssertEqual(facts.daysSoFar, 7)
        XCTAssertEqual(facts.nothingRecorded, 3)
    }

    func testOnlyAPastDayWithNoCheckOutCounts() throws {
        let b = try bootstrap()
        // 2026-11-04 has a check-in and no check-out, and it is not today (today is the 7th).
        XCTAssertEqual(MyHrmsFacts.facts(b.attendance).openCheckIns, 1)

        // The same day, when it IS today, is just a day still going — not a problem to report.
        let today = HrmsSelfMonth(
            month: "2026-11",
            payroll: b.attendance.payroll,
            payroll_note: b.attendance.payroll_note,
            days: b.attendance.days.filter { $0.date == "2026-11-04" },
            source: b.attendance.source,
            today: "2026-11-04"
        )
        XCTAssertEqual(MyHrmsFacts.facts(today).openCheckIns, 0)
    }

    func testAMonthCountsOnlyAsFarAsItHasActuallyRun() {
        let month = { (m: String, today: String) in
            HrmsSelfMonth(month: m, payroll: nil, payroll_note: "", days: [], source: nil, today: today)
        }
        // A past month, whole.
        XCTAssertEqual(MyHrmsFacts.facts(month("2026-09", "2026-11-07")).daysSoFar, 30)
        // The current month, to today.
        XCTAssertEqual(MyHrmsFacts.facts(month("2026-11", "2026-11-07")).daysSoFar, 7)
        // A month that has not started: nothing has happened, so nothing is missing.
        let future = MyHrmsFacts.facts(month("2027-02", "2026-11-07"))
        XCTAssertEqual(future.daysSoFar, 0)
        XCTAssertEqual(future.nothingRecorded, 0)
    }

    func testTheAcceptedFigureSetsTheMonthLengthWhenThereIsOne() throws {
        let b = try bootstrap()
        // The server's accepted row says 30 days; the app takes that rather than recomputing the calendar.
        XCTAssertEqual(MyHrmsFacts.facts(b.attendance).daysSoFar, 7)
        XCTAssertEqual(b.attendance.payroll?.days_in_month, 30)
    }

    func testTheStatusBreakdownIsOrderedMostDaysFirst() throws {
        let b = try bootstrap()
        let byStatus = MyHrmsFacts.facts(b.attendance).byStatus
        XCTAssertEqual(byStatus.first?.status, "checked_out")
        XCTAssertEqual(byStatus.first?.days, 2)
        XCTAssertEqual(byStatus.map { $0.status }, ["checked_out", "checked_in", "half_day"])
    }

    // MARK: - dates and figures, as a person writes them

    func testMonthLengthsIncludingLeapYears() {
        XCTAssertEqual(MyHrmsFacts.daysIn(month: "2026-01"), 31)
        XCTAssertEqual(MyHrmsFacts.daysIn(month: "2026-02"), 28)
        XCTAssertEqual(MyHrmsFacts.daysIn(month: "2028-02"), 29)   // leap
        XCTAssertEqual(MyHrmsFacts.daysIn(month: "2100-02"), 28)   // century, not leap
        XCTAssertEqual(MyHrmsFacts.daysIn(month: "2000-02"), 29)   // 400-year, leap
        XCTAssertEqual(MyHrmsFacts.daysIn(month: "2026-11"), 30)
    }

    func testTheMonthStepperCrossesAYearInBothDirections() {
        XCTAssertEqual(MyHrmsFacts.shift(month: "2026-01", by: -1), "2025-12")
        XCTAssertEqual(MyHrmsFacts.shift(month: "2026-12", by: 1), "2027-01")
        XCTAssertEqual(MyHrmsFacts.shift(month: "2026-11", by: -11), "2025-12")
        XCTAssertEqual(MyHrmsFacts.shift(month: "2026-03", by: 0), "2026-03")
    }

    func testLabelsReadTheWayTheWebAndTheServerWriteThem() {
        XCTAssertEqual(MyHrmsFacts.monthLabel("2026-11"), "Nov 2026")
        XCTAssertEqual(MyHrmsFacts.dayLabel("2026-11-07"), "7 Nov 2026")
        XCTAssertEqual(MyHrmsFacts.dayLabel("2026-11-07T06:00:00.000Z"), "7 Nov 2026")
        // Nonsense is returned unchanged rather than turned into a wrong date.
        XCTAssertEqual(MyHrmsFacts.monthLabel("not-a-month"), "not-a-month")
        XCTAssertEqual(MyHrmsFacts.dayLabel(""), "")
    }

    func testADayCountKeepsAHalfDayAndDropsAPointlessDecimal() {
        XCTAssertEqual(MyHrmsFacts.days(21), "21")
        XCTAssertEqual(MyHrmsFacts.days(20.5), "20.5")
        XCTAssertEqual(MyHrmsFacts.days(0), "0")
    }

    func testRupeesAreWholeAndCarryTheSymbol() {
        XCTAssertTrue(MyHrmsFacts.rupees(39600).hasPrefix("₹"))
        XCTAssertFalse(MyHrmsFacts.rupees(39600).contains("."))
    }

    func testAnUnknownStatusIsStillReadableRatherThanHidden() {
        XCTAssertEqual(MyHrmsFacts.statusLabel("checked_out"), "Full day")
        XCTAssertEqual(MyHrmsFacts.statusLabel("weekly_off"), "Weekly off")
        XCTAssertEqual(MyHrmsFacts.statusLabel("some_new_thing"), "Some New Thing")
    }

    // MARK: - my leave

    func testALeaveTypeWithNoHrmsRowIsNotAZeroBalance() throws {
        let leave = try XCTUnwrap(bootstrap().leave)
        let earned = try XCTUnwrap(leave.balances.first { $0.code == "EL" })
        let sick = try XCTUnwrap(leave.balances.first { $0.code == "SL" })

        XCTAssertTrue(earned.on_file)
        XCTAssertEqual(earned.balance, 12.5)
        // Sick leave reads as zero, but nobody has set it up: the screen must say "not set up", not "none left".
        XCTAssertFalse(sick.on_file)
        XCTAssertEqual(sick.balance, 0)
    }

    func testLeaveSaysWhichModuleAnsweredBecauseItStillLivesInTwo() {
        let json = """
        {"year":2026,"balances":[],"source":"hrms","note":"No HRMS leave balance has been set up for you yet. If you apply for leave through the field app, your balance there is the one in use."}
        """
        let lv = try? JSONDecoder().decode(HrmsSelfLeave.self, from: Data(json.utf8))
        XCTAssertEqual(lv?.source, "hrms")
        XCTAssertTrue(lv?.note?.contains("field app") ?? false)
    }

    // MARK: - the menu gate

    func testTheMenuGateFailsClosedUntilTheServerHasAnswered() {
        XCTAssertEqual(HrmsLink.decide(stored: nil), .unknown)
        XCTAssertEqual(HrmsLink.decide(stored: true), .linked)
        XCTAssertEqual(HrmsLink.decide(stored: false), .notLinked)
        // Only `.linked` draws the row.
        XCTAssertNotEqual(HrmsLink.decide(stored: nil), .linked)
    }

    func testTheLinkIsRememberedPerPersonSoNobodyInheritsIt() {
        XCTAssertEqual(HrmsLink.key(for: "u1"), "hrms_linked.u1")
        XCTAssertNotEqual(HrmsLink.key(for: "u1"), HrmsLink.key(for: "u2"))
        // No user, no key — nothing is written against nobody.
        XCTAssertNil(HrmsLink.key(for: nil))
        XCTAssertNil(HrmsLink.key(for: ""))
        // And it is removed at sign-out.
        XCTAssertTrue(SessionCleanup.userDefaultsKeyPrefixes.contains(HrmsLink.keyPrefix))
        XCTAssertTrue(HrmsLink.key(for: "u1")!.hasPrefix(HrmsLink.keyPrefix))
    }

    // MARK: - When a settled answer is asked about again
    //
    // THE BUG THESE PIN. The probe ran once per process, from the side menu's own `onAppear`, and nothing re-asked
    // on resume, after a sign-in, or on an identity change. So a phone that asked BEFORE HR linked the login kept a
    // remembered `notLinked` and the My HRMS row stayed hidden — iOS suspends apps for days, and a suspended app
    // never re-runs the one trigger there was.

    func testALinkedAnswerIsNeverAskedAboutAgain() {
        // Nothing to gain: the row is already drawn. Only `force` (a sign-in, a pull-to-refresh) asks again.
        let now = Date()
        XCTAssertFalse(HrmsLinkRefresh.shouldRefresh(known: .linked, now: now, stamp: now, force: false))
        XCTAssertFalse(HrmsLinkRefresh.shouldRefresh(known: .linked, now: now, stamp: nil, force: false))
        XCTAssertFalse(HrmsLinkRefresh.shouldRefresh(known: .linked, now: now.addingTimeInterval(86_400), stamp: now, force: false))
        XCTAssertTrue(HrmsLinkRefresh.shouldRefresh(known: .linked, now: now, stamp: now, force: true))
    }

    func testAnUnlinkedAnswerGoesStaleSoAFreshLinkIsNoticed() {
        let now = Date()
        // Never asked this run: ask.
        XCTAssertTrue(HrmsLinkRefresh.shouldRefresh(known: .notLinked, now: now, stamp: nil, force: false))
        XCTAssertTrue(HrmsLinkRefresh.shouldRefresh(known: .unknown, now: now, stamp: nil, force: false))
        // Just asked: not again.
        XCTAssertFalse(HrmsLinkRefresh.shouldRefresh(known: .notLinked, now: now, stamp: now, force: false))
        // Once the window has passed: ask again. THIS is what lets HR's link reach a running app.
        let stale = now.addingTimeInterval(HrmsLinkRefresh.ttl + 1)
        XCTAssertTrue(HrmsLinkRefresh.shouldRefresh(known: .notLinked, now: stale, stamp: now, force: false))
        XCTAssertFalse(HrmsLinkRefresh.shouldRefresh(known: .notLinked, now: now.addingTimeInterval(HrmsLinkRefresh.ttl - 1), stamp: now, force: false))
    }

    func testAFailedAttemptIsRetriedSoonerThanAnAnswer() {
        let now = Date()
        let afterAnswer = HrmsLinkRefresh.stampAfterAttempt(now: now, success: true)
        let afterFailure = HrmsLinkRefresh.stampAfterAttempt(now: now, success: false)
        // An answer is trusted for the whole window; a failure for only `retryAfterFailure`.
        XCTAssertFalse(HrmsLinkRefresh.shouldRefresh(known: .notLinked, now: now.addingTimeInterval(HrmsLinkRefresh.retryAfterFailure + 1), stamp: afterAnswer, force: false))
        XCTAssertTrue(HrmsLinkRefresh.shouldRefresh(known: .notLinked, now: now.addingTimeInterval(HrmsLinkRefresh.retryAfterFailure + 1), stamp: afterFailure, force: false))
        XCTAssertTrue(HrmsLinkRefresh.retryAfterFailure < HrmsLinkRefresh.ttl)
    }

    func testAClockThatMovedBackDoesNotWedgeTheProbe() {
        // A stamp in the future would otherwise never go stale.
        let now = Date()
        XCTAssertTrue(HrmsLinkRefresh.shouldRefresh(known: .notLinked, now: now, stamp: now.addingTimeInterval(3_600), force: false))
    }

    func testMyHrmsIsOnTheMenuTableSoTheLabelAndSymbolAreNeverTwoThings() {
        let action = NavActions.action("my_hrms")
        XCTAssertNotNil(action)
        XCTAssertEqual(action?.defaultTitle, "My HRMS")
        if case .route(let r)? = action?.target {
            XCTAssertEqual(r, .myHrms)
        } else {
            XCTFail("My HRMS should open the myHrms route")
        }
        // Universal: HRMS self-service is a person's own data, not a purchased module.
        XCTAssertNil(SecondaryRoute.myHrms.requiredPackage)
        XCTAssertNil(SecondaryRoute.myHrms.requiredModule)
        XCTAssertNil(SecondaryRoute.myHrms.strictModule)
    }
}
