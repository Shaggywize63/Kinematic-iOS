//
//  AttendanceFlowTests.swift
//  KinematicTests
//
//  The promise behind every attendance rule: a client that configured nothing is exactly the app it was. With the
//  default rules nobody is asked how they are travelling, today's record is the server's record untouched, and the
//  interrupted-Clock-In plumbing (the question's sheet) does what it says: carry on only after an answer, never after a
//  cancel.
//

import XCTest
@testable import Kinematic

@MainActor
final class AttendanceFlowTests: XCTestCase {

    private func record(date: String = "2026-10-12", checkin: String? = "2026-10-12T03:30:11.123Z",
                        mode: String? = nil) -> AttendanceRecord {
        AttendanceRecord(id: "srv-1", date: date, status: "checked_in", checkinAt: checkin, checkoutAt: nil,
                         totalHours: nil, checkinSelfieUrl: nil, checkoutSelfieUrl: nil, transportMode: mode)
    }

    // MARK: - nothing configured, nothing changes

    func testAClientThatConfiguredNothingIsNeverAskedHowItIsTravelling() {
        let vm = AttendanceViewModel()
        var resumed = false
        XCTAssertFalse(vm.askClockInQuestionIfNeeded(isCheckIn: true, resume: { resumed = true }))
        XCTAssertNil(vm.transportRequest)
        XCTAssertFalse(resumed)
        // and a check-out is never asked, whatever the rules
        XCTAssertFalse(vm.askClockInQuestionIfNeeded(isCheckIn: false, resume: { resumed = true }))
        XCTAssertNil(vm.transportRequest)
    }

    func testTodayIsTheServersRecordUntouchedWhenNothingIsQueuedAndNoModeIsKnown() throws {
        let vm = AttendanceViewModel()
        let server = record()
        let merged = try XCTUnwrap(vm.mergedToday(server))
        XCTAssertEqual(merged.id, "srv-1")
        XCTAssertEqual(merged.checkinAt, "2026-10-12T03:30:11.123Z")
        XCTAssertEqual(merged.status, "checked_in")
        XCTAssertNil(merged.transportMode)
        XCTAssertNil(vm.mergedToday(nil))
    }

    // MARK: - what the phone knows is laid over a read that leaves it out

    func testAKnownTravelModeIsLaidOverTheHomePayloadOfTheSameDayOnly() throws {
        let vm = AttendanceViewModel()
        vm.knownTransport = KnownTransportMode(date: "2026-10-12", mode: "car", label: "Car")
        let same = try XCTUnwrap(vm.mergedToday(record(date: "12--10--2026")))
        XCTAssertEqual(same.transportMode, "car")
        XCTAssertEqual(same.transportLabel, "Car")
        // another day's record never takes it
        let other = try XCTUnwrap(vm.mergedToday(record(date: "2026-10-13")))
        XCTAssertNil(other.transportMode)
        // a record that already holds a mode keeps it
        let own = try XCTUnwrap(vm.mergedToday(record(mode: "two_wheeler")))
        XCTAssertEqual(own.transportMode, "two_wheeler")
        // and nothing is invented before a check-in
        let before = try XCTUnwrap(vm.mergedToday(record(checkin: nil)))
        XCTAssertNil(before.transportMode)
    }

    func testTodaysModeFallsBackToWhatThePhoneKnows() {
        let std = KiniAppState.shared
        let saved = std.today
        defer { std.today = saved }
        let vm = AttendanceViewModel()

        std.today = record(mode: "car")
        XCTAssertEqual(vm.todayTransportMode, "car")

        std.today = record()
        XCTAssertNil(vm.todayTransportMode)
        vm.knownTransport = KnownTransportMode(date: "2026-10-12", mode: "two_wheeler", label: nil)
        XCTAssertEqual(vm.todayTransportMode, "two_wheeler")
        // a mode known for another day is not today's
        vm.knownTransport = KnownTransportMode(date: "2026-10-11", mode: "two_wheeler", label: nil)
        XCTAssertNil(vm.todayTransportMode)
    }

    // MARK: - the question's sheet

    func testTheInterruptedClockInGoesOnOnlyAfterTheSheetClosedWithAnAnswer() {
        let vm = AttendanceViewModel()
        var resumed = 0
        vm.afterTransportChoice = { resumed += 1 }
        vm.transportRequest = TransportPickRequest(options: [TransportOption(id: "car", label: "Car", vehicle: true)])

        vm.transportAnswered("car")
        // the sheet is on its way out: nothing runs yet (the camera must not open over it)
        XCTAssertEqual(resumed, 0)
        XCTAssertNil(vm.transportRequest)
        XCTAssertEqual(vm.transportChoice, "car")

        vm.transportSheetDismissed()
        XCTAssertEqual(resumed, 1)
        // once only
        vm.transportSheetDismissed()
        XCTAssertEqual(resumed, 1)
    }

    func testCancellingTheQuestionNeverContinuesTheClockIn() {
        let vm = AttendanceViewModel()
        var resumed = 0
        vm.afterTransportChoice = { resumed += 1 }
        vm.transportRequest = TransportPickRequest(options: [TransportOption(id: "car", label: "Car", vehicle: true)])

        vm.transportCancelled()
        vm.transportSheetDismissed()

        XCTAssertEqual(resumed, 0)
        XCTAssertNil(vm.transportRequest)
        XCTAssertNil(vm.transportChoice)
    }

    func testAnAnswerIsGoodOnlyForTheClockInItWasGivenFor() {
        let vm = AttendanceViewModel()
        var rules = AttendanceRules()
        rules.trackTransportMode = true
        rules.transportModes = [TransportOption(id: "car", label: "Car", vehicle: true)]

        XCTAssertFalse(vm.transportAnswerIsCurrent(rules))                 // nothing answered
        vm.transportChoice = "car"
        vm.transportChoiceAt = Date()
        XCTAssertTrue(vm.transportAnswerIsCurrent(rules))
        vm.transportChoiceAt = Date().addingTimeInterval(-(AttendanceViewModel.transportChoiceLifetime + 1))
        XCTAssertFalse(vm.transportAnswerIsCurrent(rules))                 // a stale answer is asked again
        vm.transportChoiceAt = Date()
        vm.transportChoice = "rocket"
        XCTAssertFalse(vm.transportAnswerIsCurrent(rules))                 // an id the rules no longer offer is not an answer
        vm.transportChoice = "car"
        vm.clearTransportChoice()
        XCTAssertFalse(vm.transportAnswerIsCurrent(rules))                 // used up by the Clock-In it belonged to
    }

    // MARK: - the final-check-out signal and sign-out

    func testTheFinalCheckOutSignalIsATakeOnceState() {
        let vm = AttendanceViewModel()
        XCTAssertNil(vm.freshCheckoutDate)
        vm.freshCheckoutDate = "2026-10-12"
        vm.consumeFreshCheckout()
        XCTAssertNil(vm.freshCheckoutDate)
    }

    func testSignOutLeavesNothingOfThePersonsAttendanceFlowForTheNextOne() {
        let vm = AttendanceViewModel()
        vm.transportChoice = "car"
        vm.transportChoiceAt = Date()
        vm.transportRequest = TransportPickRequest(options: [TransportOption(id: "car", label: "Car", vehicle: true)])
        vm.afterTransportChoice = { }
        vm.transportBusy = true
        vm.transportMessage = "Travel mode updated"
        vm.gpsPunching = true
        vm.freshCheckoutDate = "2026-10-12"
        vm.knownTransport = KnownTransportMode(date: "2026-10-12", mode: "car", label: "Car")

        vm.resetForSignOut()

        XCTAssertNil(vm.transportChoice)
        XCTAssertNil(vm.transportChoiceAt)
        XCTAssertNil(vm.transportRequest)
        XCTAssertNil(vm.afterTransportChoice)
        XCTAssertFalse(vm.transportBusy)
        XCTAssertNil(vm.transportMessage)
        XCTAssertFalse(vm.gpsPunching)
        XCTAssertNil(vm.freshCheckoutDate)
        XCTAssertNil(vm.knownTransport)
    }
}

/// When the app may read the rep's position.
///
/// iOS shows the location arrow (the Dynamic Island on a phone that has one) for as long as the app holds an active
/// location request, and it was showing permanently: tracking was switched on from several screens and only the
/// Check-out button ever switched it off. The reasons are named holds now, and this is the rule for the long-lived
/// one — the one a Home refresh decides.
final class ShiftTrackingHoldTests: XCTestCase {

    func testALiveShiftTakesTheHold() {
        XCTAssertEqual(ShiftTracking.holdChange(forStatus: "present"), true)
        XCTAssertEqual(ShiftTracking.holdChange(forStatus: "checked_in"), true)
    }

    func testAnEndedShiftGivesItBack() {
        // The case that was missing entirely: a shift that ended anywhere but this phone's own Check-out button —
        // an admin check-out, a new day — left iOS reading the rep's position with nothing to stop it.
        XCTAssertEqual(ShiftTracking.holdChange(forStatus: "checked_out"), false)
        XCTAssertEqual(ShiftTracking.holdChange(forStatus: "absent"), false)
        XCTAssertEqual(ShiftTracking.holdChange(forStatus: "on_leave"), false)
    }

    func testNoRecordDecidesNothing() {
        // The trap. `nil` is not evidence that the shift is over — it is also exactly what a FAILED Home read looks
        // like. Releasing the hold on it would drop a live shift's trail every time the network hiccuped, so a
        // refresh that learned nothing must leave the hold exactly as it found it.
        XCTAssertNil(ShiftTracking.holdChange(forStatus: nil))
        XCTAssertNil(ShiftTracking.holdChange(forStatus: ""))
    }

    func testTheTwoHoldsAreDistinct() {
        // A punch hold must not be mistaken for a shift: releasing one may never release the other, which is what
        // keeps a cancelled selfie from ending a live shift's tracking, and a live shift from keeping the arrow on
        // after a punch is done.
        XCTAssertNotEqual(TrackingHold.shift, TrackingHold.punch)
        XCTAssertEqual(Set<TrackingHold>([.shift, .punch]).count, 2)
    }
}

/// The silent push that restarts a tracker iOS has stopped.
///
/// Until this shipped the server could not wake an iPhone at all: its watchdog selected reps by
/// `fcm_token`, and an iPhone's token lives in `apns_token`, so every iOS rep was skipped in silence.
final class TrackingWakeupPushTests: XCTestCase {

    func testTheKindMatchesTheServerAndAndroid() {
        // backend src/services/trackingWatchdog.service.ts: WAKEUP_KIND = 'tracking_wakeup'
        // android TrackingPolicy.KIND_WAKEUP = "tracking_wakeup"
        // A mismatch fails silently — the push arrives and is ignored — so it is pinned here.
        XCTAssertEqual(ShiftTracking.wakeupPushKind, "tracking_wakeup")
    }

    func testAWakeupPayloadIsRecognised() {
        XCTAssertTrue(ShiftTracking.isWakeupPush(["kind": "tracking_wakeup"]))
    }

    func testEveryOtherPushIsLeftAlone() {
        // All of these reach the same delegate method. Mistaking one for a wake-up would switch on
        // location tracking off the back of an ordinary notification.
        XCTAssertFalse(ShiftTracking.isWakeupPush(["kind": "lead_assigned", "lead_id": "1"]))
        XCTAssertFalse(ShiftTracking.isWakeupPush([:]))
        XCTAssertFalse(ShiftTracking.isWakeupPush(["lead_id": "1"]))
    }

    func testTheMatchIsExact() {
        // `kind` is whatever the payload says it is: a non-string, or the right word in the wrong
        // case, is not our push.
        XCTAssertFalse(ShiftTracking.isWakeupPush(["kind": 7]))
        XCTAssertFalse(ShiftTracking.isWakeupPush(["kind": "TRACKING_WAKEUP"]))
        XCTAssertFalse(ShiftTracking.isWakeupPush(["kind": "tracking_wakeup "]))
    }
}
