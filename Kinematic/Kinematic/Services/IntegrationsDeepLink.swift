//
//  IntegrationsDeepLink.swift
//  Kinematic
//
//  Phase 5 of the integrations plan. Connecting Google/Outlook Calendar or
//  Gmail happens in the system browser (there is no in-app /dashboard/... to
//  land on after consent), so the backend's OAuth callback redirects the
//  browser to this app's own `kinematic://integrations-connected` URL —
//  `KinematicApp.onOpenURL` hands it here, and `ProductivityIntegrationsView`
//  observes `pendingRefresh` to re-check every provider's status the moment
//  the user is bounced back into the app. Mirrors WidgetDeepLink's shape.
//

import Foundation
import Combine

/// Process-wide bus for the OAuth-return deep link. The view re-checks ALL
/// three providers on a signal rather than just the one in the URL — cheap
/// (three quick GETs) and avoids any risk of refreshing the wrong one if a
/// stale link is ever replayed.
@MainActor
final class IntegrationsDeepLink: ObservableObject {
    static let shared = IntegrationsDeepLink()
    private init() {}

    @Published private(set) var pendingRefresh = false

    /// Returns true if this URL was ours to handle (so `onOpenURL` doesn't
    /// also try to match it against another known deep link).
    func handle(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "kinematic",
              (url.host ?? "").lowercased() == "integrations-connected" else { return false }
        pendingRefresh = true
        return true
    }

    func consume() {
        pendingRefresh = false
    }
}
