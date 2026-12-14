// Does this login have an employment record behind it?
//
// WHY THIS EXISTS. My HRMS is only meaningful to somebody whose login is linked to an `hrms_employees` row (the
// identity link the backend added in src/services/hrms/identity). Most field logins in a tenant that has not
// adopted HRMS are not linked, and a menu row that always leads to "ask HR to link your login" is a dead end people
// learn to ignore. So the row appears only once the server has said the person is linked.
//
// THE RULES THIS KEEPS:
//
//   * IT NEVER DECIDES BY ITSELF. Linked-ness is the server's answer, from a real call. This only remembers it.
//   * IT FAILS CLOSED, AND ONLY ON A REAL ANSWER. A 404 NOT_LINKED hides the row. A transport failure does NOT: it
//     leaves whatever was last known in place, because "the network dropped" is not "you have no employment record".
//   * IT IS PER PERSON. The answer is remembered under the user's own id, so the next person to sign in on the same
//     phone never inherits it, and `SessionCleanup` removes the lot at sign-out.
//   * IT PROBES ONCE PER IDENTITY. Opening My HRMS loads its own data anyway, so there is nothing to gain from
//     asking again — and keying the "already asked" flag to the user id, rather than a bare boolean, means a master
//     admin entering or leaving "View as User" is asked afresh for whoever is in force.
//
// What it deliberately does NOT cache: the record itself. Nothing about somebody's pay or attendance is written to
// disk here — only the one boolean that decides whether a menu row is drawn.
//
// TWO TYPES, ON PURPOSE. `HrmsLink` is the decision and where it is kept: plain statics, no actor, so the menu gate
// (`ClientFeatures.menuEntryAllowed`, which both the side menu and the bottom bar call) and `SessionCleanup` can
// read it without reaching into main-actor state. `HrmsLinkStore` is only the observable wrapper that makes the
// menu redraw when an answer lands.

import Foundation
// `@Published` is Combine's, and this project builds with MEMBER_IMPORT_VISIBILITY on, so SwiftUI's re-export of
// Combine does not count — the defining module has to be imported here by name or the class does not conform to
// ObservableObject. Every other store in the app (IndustriesStore, the CRM view models) imports it the same way.
import Combine
import SwiftUI

/// The decision, and where it is remembered. No actor, no published state: just the question "is this login linked?"
enum HrmsLink {
    /// Keys look like "hrms_linked.<user id>" — see `SessionCleanup.userDefaultsKeyPrefixes`.
    static let keyPrefix = "hrms_linked."

    enum Known: Equatable {
        /// Nobody has asked yet. Reads as NOT linked everywhere, so nothing is offered before the server answers.
        case unknown
        /// The server answered: there is an employment record behind this login.
        case linked
        /// The server answered NOT_LINKED. The row stays hidden until HR links the login.
        case notLinked
    }

    static func key(for userId: String?) -> String? {
        guard let id = userId, !id.isEmpty else { return nil }
        return "\(keyPrefix)\(id)"
    }

    /// A remembered `true` is `.linked`, a remembered `false` is `.notLinked`, nothing remembered is `.unknown`.
    static func decide(stored: Bool?) -> Known {
        guard let stored = stored else { return .unknown }
        return stored ? .linked : .notLinked
    }

    static func stored(for userId: String?, defaults: UserDefaults = .standard) -> Bool? {
        guard let key = key(for: userId), defaults.object(forKey: key) != nil else { return nil }
        return defaults.bool(forKey: key)
    }

    static func remember(_ value: Bool, for userId: String?, defaults: UserDefaults = .standard) {
        guard let key = key(for: userId) else { return }
        defaults.set(value, forKey: key)
    }

    static func known(for userId: String?, defaults: UserDefaults = .standard) -> Known {
        decide(stored: stored(for: userId, defaults: defaults))
    }

    /// What the menu gate asks: is the signed-in login KNOWN to be linked? Unknown is a no.
    static func isLinked(defaults: UserDefaults = .standard) -> Bool {
        known(for: Session.currentUser?.id, defaults: defaults) == .linked
    }
}

/// When a settled answer is worth asking about again. Mirrors `AttendanceRulesRefresh`, deliberately: this app has
/// one throttle shape, and a pure pair like this is testable without a server.
///
/// ONLY AN UNLINKED ANSWER GOES STALE. Once the server has said `linked` the row is drawn and there is nothing to
/// re-ask for; HR unlinking somebody is rare, and My HRMS itself shows the server's sentence if it happens. What
/// must not get stuck is the other direction — HR links a login and the phone, having asked once before that, never
/// asks again. That was the bug: the probe ran once per process from one `onAppear`, so an app suspended since
/// before the link existed never re-asked.
enum HrmsLinkRefresh {
    /// How long an unlinked answer is trusted before it is worth asking again.
    static let ttl: TimeInterval = 10 * 60
    /// After a failed attempt (no answer at all), try again sooner than that.
    static let retryAfterFailure: TimeInterval = 60

    /// Ask again? `force` always asks; a `linked` answer never needs to.
    static func shouldRefresh(known: HrmsLink.Known, now: Date, stamp: Date?, force: Bool) -> Bool {
        if force { return true }
        if known == .linked { return false }
        guard let stamp = stamp else { return true }
        if now < stamp { return true }                       // the clock moved back
        return now.timeIntervalSince(stamp) >= ttl
    }

    /// What to remember after an attempt at `now`, so a failure is retried after `retryAfterFailure` and an answer
    /// after `ttl`.
    static func stampAfterAttempt(now: Date, success: Bool) -> Date {
        success ? now : now.addingTimeInterval(-(ttl - retryAfterFailure))
    }
}

/// The observable half: asks the server once per identity, and publishes the answer so the side menu redraws.
@MainActor
final class HrmsLinkStore: ObservableObject {
    static let shared = HrmsLinkStore()

    @Published private(set) var known: HrmsLink.Known = .unknown
    private var probing = false
    /// The user id the last probe was FOR, not a bare "have we asked" flag — so an identity change is re-probed.
    private var probedFor: String?
    /// When the last attempt was made, for the throttle. In memory only: a cold start should always ask once.
    private var lastAttemptStamp: Date?

    private init() {
        known = HrmsLink.known(for: Session.currentUser?.id)
    }

    /// Whether the My HRMS row should be drawn, for a caller already on the main actor.
    var showsMyHrms: Bool { known == .linked }

    /// Ask once per identity. Safe to call from `onAppear` as often as the view redraws.
    func ensureProbed() {
        guard Session.isAuthenticated, !probing else { return }
        let who = Session.currentUser?.id ?? ""
        guard probedFor != who else { return }
        probing = true
        Task { await probe(for: who) }
    }

    /// Re-ask now, whatever was last known — after a sign-in, or when the person pulls to refresh inside My HRMS.
    func refresh() {
        probedFor = nil
        lastAttemptStamp = nil
        ensureProbed()
    }

    /// Re-ask if the answer has gone stale. Called when the app comes back to the foreground, so a login HR linked
    /// while the app was suspended shows its row without the person reinstalling or force-quitting. Costs nothing for
    /// somebody already linked, and at most one small call every `ttl` for anybody who is not.
    func refreshIfStale() {
        guard Session.isAuthenticated else { return }
        guard HrmsLinkRefresh.shouldRefresh(known: known, now: Date(), stamp: lastAttemptStamp, force: false) else { return }
        refresh()
    }

    /// Remember an answer somebody else already has. My HRMS's own load resolves linked-ness as a side effect — a
    /// bootstrap that returns is proof of a link, a NOT_LINKED is proof of none — so it records it here rather than
    /// making this store ask again for something already known.
    func record(linked: Bool) {
        let who = Session.currentUser?.id ?? ""
        guard Session.isAuthenticated, !who.isEmpty else { return }
        probedFor = who
        lastAttemptStamp = HrmsLinkRefresh.stampAfterAttempt(now: Date(), success: true)
        HrmsLink.remember(linked, for: who)
        known = linked ? .linked : .notLinked
    }

    /// Re-read for whoever is in force now, without asking the server. Called when the identity changes under the
    /// same auth state (a master admin entering or leaving "View as User").
    func forgetForIdentityChange() {
        probedFor = nil
        probing = false
        known = HrmsLink.known(for: Session.currentUser?.id)
    }

    private func probe(for who: String) async {
        defer { probing = false }
        var answered = false
        defer { lastAttemptStamp = HrmsLinkRefresh.stampAfterAttempt(now: Date(), success: answered) }
        do {
            // The smallest call that still resolves the link. The home screen loads the full bootstrap when it
            // opens, so there is nothing to gain from pulling a month of attendance here.
            _ = try await HrmsSelfAPI.shared.profile()
            answered = true
            probedFor = who
            HrmsLink.remember(true, for: who)
            known = .linked
        } catch let e as HrmsSelfAPIError where e.isNotLinked {
            answered = true
            probedFor = who
            HrmsLink.remember(false, for: who)
            known = .notLinked
        } catch {
            // A transport failure, a 500, a cancelled task: NOT an answer about linked-ness. Leave what was last
            // known alone and let the next run ask again.
        }
    }
}
