import Foundation

/// Why the app is reading the rep's position.
///
/// iOS shows a blue location arrow — in the Dynamic Island on a phone that has
/// one, in the status bar otherwise — for as long as an app holds an active
/// location request. For a field-force app that is right DURING A SHIFT and
/// wrong at every other moment, and it was showing permanently: several places
/// called `LocationTrackingService.startTracking()` and only the Check-out
/// button ever called `stopTracking()`, so merely opening the Attendance tab
/// while checked out, or cancelling the selfie camera, or signing out, left iOS
/// reading the rep's position for the life of the process.
///
/// Naming the reason is what fixes that. A caller no longer switches tracking
/// on and off; it takes the hold that describes its own need and gives that
/// hold back, and the service reads the rep's position exactly while at least
/// one hold is out. A path that forgets to release can then only keep its own
/// reason alive, and `.punch` — the short-lived one, the one a rep can abandon
/// mid-flow — expires on its own.
enum TrackingHold: String, Hashable {
    /// The rep is checked in. Long-lived: taken when a punch is accepted or a
    /// Home refresh says the shift is live, released on check-out, on a refresh
    /// that says the shift is over, and on sign-out.
    case shift
    /// A punch is in flight and needs a GPS fix to stamp. Short-lived, and
    /// bounded by the service's own expiry.
    case punch
}

/// The rule a Home refresh applies to the `.shift` hold.
///
/// Kept out of the view model because the interesting case is the one that is
/// easy to get wrong: a **missing** record is not evidence that the shift is
/// over — it is also exactly what a failed Home read looks like — and ending
/// tracking on it would kill a live shift's trail every time the network
/// hiccuped. So only a record that actually states a status may decide.
enum ShiftTracking {
    /// `true` take the shift hold, `false` release it, `nil` leave it alone.
    static func holdChange(forStatus status: String?) -> Bool? {
        guard let status = status, !status.isEmpty else { return nil }
        return status == "present" || status == "checked_in"
    }
}
