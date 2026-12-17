//
//  LocationHonestyPayloadTests.swift
//  KinematicTests
//
//  The wire shape of PATCH /users/location-status.
//
//  The backend reads snake_case keys and silently ignores anything else, so a wrong CodingKey here
//  does not fail — the column just stays NULL for every rep forever, and "we have no telemetry"
//  is indistinguishable from "no phone is restricted". Hence these keys are pinned by a test.
//

import XCTest
import UIKit
@testable import Kinematic

final class LocationHonestyPayloadTests: XCTestCase {

    private func encode(_ u: LocationStatusUpdate) throws -> [String: Any] {
        let data = try JSONEncoder().encode(u)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func testSendsTheBackendsSnakeCaseKeys() throws {
        let o = try encode(LocationStatusUpdate(
            permission: "granted", servicesEnabled: true, precise: true, backgroundUnrestricted: false
        ))
        XCTAssertEqual(Set(o.keys), ["permission", "services_enabled", "precise", "background_unrestricted"])
        XCTAssertEqual(o["permission"] as? String, "granted")
        XCTAssertEqual(o["services_enabled"] as? Bool, true)
        XCTAssertEqual(o["precise"] as? Bool, true)
        XCTAssertEqual(o["background_unrestricted"] as? Bool, false)
    }

    func testRestrictedIsSentAsFalseRatherThanOmitted() throws {
        // The whole point: `false` has to reach the server. An omitted key means
        // "never reported", which the server treats as "leave the stored value alone".
        let o = try encode(LocationStatusUpdate(
            permission: "granted", servicesEnabled: true, precise: true, backgroundUnrestricted: false
        ))
        XCTAssertNotNil(o["background_unrestricted"])
        XCTAssertEqual(o["background_unrestricted"] as? Bool, false)
    }

    func testAnUnknownSettingIsOmittedSoTheServerKeepsItsLastValue() throws {
        // `@unknown default` on backgroundRefreshStatus reports nil rather than guessing.
        let o = try encode(LocationStatusUpdate(
            permission: "granted", servicesEnabled: true, precise: true, backgroundUnrestricted: nil
        ))
        XCTAssertNil(o["background_unrestricted"])
        XCTAssertEqual(Set(o.keys), ["permission", "services_enabled", "precise"])
    }

    @MainActor
    func testBackgroundRefreshMapsToTheContract() {
        // Whatever this device reports, it must be one of the three contract values and never crash.
        let v = LocationStatusUpdate.backgroundUnrestrictedNow()
        XCTAssertTrue(v == true || v == false || v == nil)
        switch UIApplication.shared.backgroundRefreshStatus {
        case .available:           XCTAssertEqual(v, true)
        case .denied, .restricted: XCTAssertEqual(v, false)
        @unknown default:          XCTAssertNil(v)
        }
    }
}
