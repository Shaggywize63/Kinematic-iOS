import SwiftUI
import Combine
import CoreLocation
import AVFoundation
import Foundation

// --- MODELS ---
struct User: Codable, Identifiable {
    let id: String
    let name: String
    let role: String
    let email: String?
    let mobile: String?
    let orgId: String?
    let clientId: String?
    /// Human-readable organisation name (users → organisations.name), surfaced
    /// flat by /auth/login and /auth/me as `org_name`. The Profile screen shows
    /// this instead of the org_id UUID.
    let orgName: String?
    /// Admin-configured live-tracking cadence in seconds (org_settings
    /// `location_ping_interval_seconds`; 300/600/900 = 5/10/15 min). Drives the
    /// location-ping timer so the admin's choice actually takes effect on iOS.
    /// Absent on stale sessions → falls back to the previous 5-min default.
    let locationPingIntervalSeconds: Int?
    /// Profile picture URL stored on users.avatar_url. Optional — the
    /// ProfileView falls back to a coloured initial circle when absent.
    let avatarUrl: String?
    /// Per-client SKU module IDs (Field Force / CRM / Distribution + universal).
    /// Empty list = legacy session, treat as full access for backwards compat — unless `entitlementsStrict`, when the list is
    /// complete and empty means nothing.
    let enabledModules: [String]
    /// Package SKUs the client owns: field_force, distribution, crm, business, system, people, audit.
    let enabledPackages: [String]
    /// `entitlements_strict` from the server: true = `enabled_modules` / `enabled_packages` are the COMPLETE list this client
    /// was given, so an empty list means nothing (not "unknown, show everything"). False / absent = the older reading
    /// (platform users, Tata, a failed lookup, an older server): see `isLegacySession`.
    let entitlementsStrict: Bool
    /// Legacy per-user RBAC grants from user_module_permissions.
    let permissions: [String]
    /// Org-role designation (e.g. "Consumer Champion", "Business Manager").
    /// Source of truth is `org_roles.name` joined via `users.org_role_id`.
    let orgRoleName: String?
    /// Data-scope of the user's org role: own | team | all. Used by the CRM
    /// UI to gate write actions — reps with 'own' scope can only see leads
    /// they own, so reassignment must NOT be offered (it would hide the
    /// record from them entirely).
    let orgRoleDataScope: String?
    /// True until the user sets a fresh password. New accounts (and everyone
    /// still on their initial/shared password after the backfill) must change
    /// it before the app is usable — see SetPasswordView.
    let mustChangePassword: Bool
    /// Per-client app-UI customization (which side-menu items / bottom tabs /
    /// CRM-More destinations are shown), set from Client Management and served
    /// as `app_ui_config`. Nil = no overrides (use the app's built-in gates).
    let appUiConfig: AppUiConfig?

    enum CodingKeys: String, CodingKey {
        case id, name, email, role, mobile, permissions
        case orgId = "org_id"
        case clientId = "client_id"
        case orgName = "org_name"
        case locationPingIntervalSeconds = "location_ping_interval_seconds"
        case avatarUrl = "avatar_url"
        case enabledModules = "enabled_modules"
        case enabledPackages = "enabled_packages"
        case entitlementsStrict = "entitlements_strict"
        case orgRoleName = "org_role_name"
        case orgRoleDataScope = "org_role_data_scope"
        case mustChangePassword = "must_change_password"
        case appUiConfig = "app_ui_config"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id              = try c.decode(String.self, forKey: .id)
        name            = try c.decode(String.self, forKey: .name)
        role            = try c.decode(String.self, forKey: .role)
        email           = try c.decodeIfPresent(String.self, forKey: .email)
        mobile          = try c.decodeIfPresent(String.self, forKey: .mobile)
        orgId           = try c.decodeIfPresent(String.self, forKey: .orgId)
        clientId        = try c.decodeIfPresent(String.self, forKey: .clientId)
        orgName         = try c.decodeIfPresent(String.self, forKey: .orgName)
        locationPingIntervalSeconds = try? c.decode(Int.self, forKey: .locationPingIntervalSeconds)
        avatarUrl       = try c.decodeIfPresent(String.self, forKey: .avatarUrl)
        enabledModules  = (try? c.decode([String].self, forKey: .enabledModules)) ?? []
        enabledPackages = (try? c.decode([String].self, forKey: .enabledPackages)) ?? []
        entitlementsStrict = (try? c.decode(Bool.self, forKey: .entitlementsStrict)) ?? false
        permissions     = (try? c.decode([String].self, forKey: .permissions)) ?? []
        orgRoleName     = try c.decodeIfPresent(String.self, forKey: .orgRoleName)
        orgRoleDataScope = try c.decodeIfPresent(String.self, forKey: .orgRoleDataScope)
        mustChangePassword = (try? c.decode(Bool.self, forKey: .mustChangePassword)) ?? false
        appUiConfig     = try? c.decode(AppUiConfig.self, forKey: .appUiConfig)
    }
}

/// Per-client app-UI visibility overrides (see User.appUiConfig). Each map is
/// id -> visible; false force-hides the item, absent/true defers to the app's
/// built-in gate.
struct AppUiConfig: Codable {
    let menu: [String: Bool]?
    let tabs: [String: Bool]?
    let crmMore: [String: Bool]?
    let home: [String: Bool]?
    let settings: [String: Bool]?
    /// section -> id -> custom display name (rename override).
    let labels: [String: [String: String]]?
    /// Opt-in feature switches, id -> on (e.g. `rate_prompt`). ONLY an explicit `true` turns a feature on (absent /
    /// false = off) — see `featureOn`. Kept so the app's own round trip (the user is stored as JSON) does not drop it.
    let features: [String: Bool]?
    /// The arrangement an admin made by drag and drop (order of each container, which screens sit in the field-force bottom
    /// bar) — see `AppLayout`. Nil = never arranged: every container keeps its built-in order and the built-in bar.
    let layout: AppLayout?
    enum CodingKeys: String, CodingKey { case menu, tabs, home, settings, labels, features, layout; case crmMore = "crm_more" }

    /// Reads every map exactly as the synthesized decoder did. `features` alone is read forgivingly: an entry that is
    /// not a boolean is skipped, and a `features` that is not an object at all reads as none — whatever it holds, it
    /// can never make the rest of the config (and so every menu / tab override) fail to load.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        menu = try c.decodeIfPresent([String: Bool].self, forKey: .menu)
        tabs = try c.decodeIfPresent([String: Bool].self, forKey: .tabs)
        crmMore = try c.decodeIfPresent([String: Bool].self, forKey: .crmMore)
        home = try c.decodeIfPresent([String: Bool].self, forKey: .home)
        settings = try c.decodeIfPresent([String: Bool].self, forKey: .settings)
        labels = try c.decodeIfPresent([String: [String: String]].self, forKey: .labels)
        features = AppUiConfig.readFeatures(c)
        // Like `features`: whatever `layout` holds, it can never make the rest of the config fail to load.
        layout = try? c.decodeIfPresent(AppLayout.self, forKey: .layout)
    }

    /// One `features` entry: a boolean, or nothing.
    private struct LenientBool: Decodable {
        let value: Bool?
        init(from decoder: Decoder) throws {
            let single = try decoder.singleValueContainer()
            value = try? single.decode(Bool.self)
        }
    }

    private static func readFeatures(_ c: KeyedDecodingContainer<CodingKeys>) -> [String: Bool]? {
        guard let raw = try? c.decode([String: LenientBool].self, forKey: .features) else { return nil }
        var out: [String: Bool] = [:]
        for (key, entry) in raw {
            if let b = entry.value { out[key] = b }
        }
        return out
    }

    /// The maps are free-form id -> Bool, so a key the app does not know yet (e.g. `tabs.expenses`) survives
    /// decoding untouched and can be read later.
    /// True only when the tab is switched ON explicitly (`true`). Absent and `false` both mean "not on" —
    /// unlike `tabs[id] != false` (the hide-only check), which treats absent as visible.
    func tabExplicitlyOn(_ id: String) -> Bool { tabs?[id] == true }

    /// True only when the admin explicitly turned this opt-in feature ON for the client (`features[id] == true`);
    /// absent, false or unreadable config = off. Same shape as `tabExplicitlyOn`.
    func featureOn(_ id: String) -> Bool { features?[id] == true }

    /// The ids the admin listed for one container (`tabs`, `menu`, `settings`, `crm_more`, `home`), in order; empty = never arranged.
    func layoutOrder(_ section: String) -> [String] { layout?.order(for: section) ?? [] }
}

// MARK: - Entitlement helpers
extension User {
    /// True for legacy sessions stored before /auth/me started returning entitlements.
    /// Treated as full access so we never lock out an existing user mid-deploy.
    /// Never true when the server said `entitlements_strict`: the lists are then complete, so empty means nothing —
    /// `hasModule` / `hasPackage` read the lists only.
    var isLegacySession: Bool { !entitlementsStrict && enabledModules.isEmpty && enabledPackages.isEmpty }
    func hasModule(_ id: String)  -> Bool { isLegacySession || enabledModules.contains(id) }
    func hasPackage(_ pkg: String) -> Bool { isLegacySession || enabledPackages.contains(pkg) }
    /// For a screen that had NO module check before: under `entitlements_strict` it needs `module`; otherwise it keeps
    /// whatever gate it had (so an older server, a platform user or Tata sees exactly what they saw).
    func strictAllows(_ module: String) -> Bool { !entitlementsStrict || enabledModules.contains(module) }
    var hasFieldForce:  Bool { hasPackage("field_force") }
    var hasCrm:         Bool { hasPackage("crm") }
    var hasDistribution: Bool { hasPackage("distribution") }
    /// True when a client purchased only CRM. Replaces the manual `crm_only_mode`
    /// AppStorage hack; the app auto-flips into CRM-only mode when this is true.
    var isCrmOnly: Bool {
        !isLegacySession && hasCrm && !hasFieldForce && !hasDistribution
    }
    /// The platform master admin (s@kinematicapp.com). Gates the master-only
    /// "View as User" read-only impersonation control; everyone else never sees it.
    var isMasterAdmin: Bool {
        (email ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == KM_MASTER_ADMIN_EMAIL
    }
    // Per-client app-UI customization — hide-only override: false = force
    // hidden; absent/true = defer to the item's built-in gate.
    func menuVisible(_ id: String) -> Bool { appUiConfig?.menu?[id] != false }
    func tabVisible(_ id: String) -> Bool { appUiConfig?.tabs?[id] != false }
    /// Opt-in tabs: shown only when `tabs[id]` is explicitly `true` (absent / false = not shown).
    func tabExplicitlyOn(_ id: String) -> Bool { appUiConfig?.tabExplicitlyOn(id) ?? false }
    /// Opt-in features (e.g. `rate_prompt`): on only when `features[id]` is explicitly `true`.
    func featureOn(_ id: String) -> Bool { appUiConfig?.featureOn(id) ?? false }
    func crmMoreVisible(_ id: String) -> Bool { appUiConfig?.crmMore?[id] != false }
    func homeVisible(_ id: String) -> Bool { appUiConfig?.home?[id] != false }
    func settingsVisible(_ id: String) -> Bool { appUiConfig?.settings?[id] != false }
    /// The admin's order for one container (`tabs`, `menu`, `settings`, `crm_more`, `home`); empty = built-in order.
    func layoutOrder(_ section: String) -> [String] { appUiConfig?.layoutOrder(section) ?? [] }
    /// Admin-set custom name for an item (section -> id), if non-empty; else `def`.
    func label(_ section: String, _ id: String, default def: String) -> String {
        if let v = appUiConfig?.labels?[section]?[id] {
            let t = v.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { return t }
        }
        return def
    }
}

// --- APP STATE ---
enum SecondaryRoute: String, Identifiable {
    case profile, broadcast, learning, settings, camera
    case leaderboard, notifications, grievance, visitlog, stock, sos, activity
    // CRM lead-management Home (mission control) — universal; opened when a
    // daily-briefing notification is tapped (data.kind == "crm_home").
    case crmHome
    // Merged plant-visit capture (customer → plant/site → people met → product
    // forms). Universal CRM capability; opened from the CRM home.
    case plantVisit
    // Help & Support — raise and follow support tickets with the Kinematic team. Ungated: every signed-in
    // user can reach it (`menuEntryAllowed` falls through to true), exactly as on the web dashboard.
    case support
    // Expense claims (module `field_expenses`) — reachable from the side menu for field-force tenants
    // and opened when an expense push is tapped.
    case expenses
    // A day in time order — check-in, travel, visits, halts, check-out (module `timeline`, off by default; STRICT-gated).
    // Own day for field executives, plus a Team view for managers.
    case timeline
    // Whatever screen a tapped notification points at (lead, deal, leave approvals, chat thread, …).
    // The screen itself rides on ModalRoute.target — see NotificationRoute.
    case notificationTarget
    // Leave management + attendance regularization (universal — available to
    // every client, gated only by the API/role, not by a package SKU).
    case leave
    // Distribution module
    case orderHistory, orderCart, orderReview, orderDetail
    // Dealer-direct ordering (the dealer is the customer; no outlet). Gated on the
    // `distribution_orders` module, like Book Order.
    case dealerOrder
    case paymentCollect, returns, distributorStock, secondarySales
    // Van Sales Wave A — gated on their own module ids (ship OFF by default).
    case vanLoad
    // Damage / expiry register Wave B — gated on its own module id (OFF by default).
    case damageLog
    // Supply Chain — batch & expiry (+ receiving/GRN). STRICT-gated (see
    // `strictModule`): only clients explicitly granted `distribution_batches`.
    case stockBatches
    // Rep-facing "My Incentives" — own earnings for the window. STRICT-gated on
    // `distribution_incentives` (off by default), same rationale as stockBatches.
    case incentives
    // Rep-facing "Offers" — the trade schemes running today, read-only, from
    // /distribution/schemes/active. Gated on `distribution_schemes`.
    case offers
    // My HRMS — a person's OWN employment record, attendance, payslips and leave, from /api/v1/my/hrms. Universal
    // (no package SKU): HRMS self-service is a person's own data, not a purchased module. It is gated instead on
    // whether the login has an employment record behind it — `HrmsLinkStore`, which asks the server — so the menu
    // row never leads to a dead end. The screen itself shows the server's sentence if the link is missing.
    case myHrms
    var id: String { rawValue }

    /// Module ids that ship OFF by default AND must be gated STRICTLY — an empty
    /// legacy-session module list must NOT open them (unlike `requiredModule`,
    /// whose `hasModule` fallback treats a legacy session as full access). Keyed
    /// to the same module ids as `ClientFeatures.hasDistributionBatches` so the
    /// sheet can't be reached by a pre-entitlement session even if a nav row
    /// somehow rendered.
    var strictModule: String? {
        switch self {
        case .stockBatches: return "distribution_batches"
        case .incentives:   return "distribution_incentives"
        case .expenses:     return "field_expenses"
        case .timeline:     return "timeline"
        default:            return nil
        }
    }

    /// Fine-grained module id this route requires, checked ahead of the package
    /// gate. Non-nil only for capabilities that ship OFF by default via
    /// `enabled_modules` (Van Load + Distributor Stock), so an existing
    /// distribution client sees nothing new until the admin enables the module.
    var requiredModule: String? {
        switch self {
        case .vanLoad:          return "distribution_van"
        case .distributorStock: return "distribution_stock"
        case .damageLog:        return "distribution_damage"
        case .dealerOrder:      return "distribution_orders"
        // Offers rides the module the web Schemes page uses, with the same
        // `hasModule` semantics SideMenuView gates the row on — so the row and
        // the sheet can never disagree about whether a client has it.
        case .offers:           return "distribution_schemes"
        default:                return nil
        }
    }

    /// Which package SKU this route belongs to. Universal routes return `nil`
    /// and are always available. Used by SecondaryScreenHost + SideMenuView to
    /// hide / block sheets the user's client hasn't purchased.
    var requiredPackage: String? {
        switch self {
        // Universal — every client gets these
        // `.support` is universal on purpose: Help & Support is ungated on the web dashboard too, so a
        // client with no package at all can still tell us something is wrong. `.myHrms` is universal for a
        // different reason: HRMS self-service is a person's OWN record, not a module a client buys — it is gated
        // instead on whether their login has an employment record behind it (`HrmsLink`).
        case .profile, .settings, .learning, .notifications, .sos, .leave, .crmHome, .plantVisit, .expenses, .timeline, .notificationTarget,
             .support, .myHrms:
            return nil
        // Field Force
        case .broadcast, .leaderboard, .grievance, .visitlog, .stock, .activity, .camera:
            return "field_force"
        // Distribution / Supply Chain
        case .orderHistory, .orderCart, .orderReview, .orderDetail,
             .paymentCollect, .returns, .secondarySales:
            return "distribution"
        // Module-gated distribution routes — no package fallback; the module
        // gate above (`requiredModule` / `strictModule`) is the sole check.
        case .vanLoad, .distributorStock, .damageLog, .stockBatches, .dealerOrder, .incentives, .offers:
            return nil
        }
    }

    func isAvailable(for user: User?) -> Bool {
        // STRICT module routes (Supply Chain batch/expiry): require an explicit
        // grant with no legacy fallback, so a pre-entitlement session can't open
        // the sheet. Mirrors ClientFeatures.hasDistributionBatches.
        if let strict = strictModule {
            return user?.enabledModules.contains(strict) == true
        }
        // A specific module id (Van Load / Distributor Stock) wins over the
        // package gate, mirroring how SideMenuView reads `hasModule(...)`.
        if let mod = requiredModule {
            return user?.hasModule(mod) ?? true   // missing user → assume legacy / open
        }
        guard let pkg = requiredPackage else { return true }
        return user?.hasPackage(pkg) ?? true   // missing user → assume legacy / open
    }
}

struct ModalRoute: Identifiable {
    let id = UUID()
    let route: SecondaryRoute
    /// For `.notificationTarget`: the screen to show.
    var target: NotificationTarget? = nil
}

enum AppTheme: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
}

class KiniAppState: ObservableObject {
    static let shared = KiniAppState()

    /// Persisted across the auth flip so LoginView can show the user
    /// "you got kicked off because another device signed in" AFTER they're
    /// bounced back to the login screen. Cleared by the next successful
    /// login or via `clearSessionKickedMsg()`.
    @Published var sessionKickedMsg: String? = nil
    func clearSessionKickedMsg() { sessionKickedMsg = nil }

    @Published var isAuthenticated = Session.isAuthenticated
    /// True while the signed-in user still owes a password change (first login
    /// / initial password). ContentView shows SetPasswordView instead of the
    /// app until they set a fresh one.
    @Published var mustChangePassword = Session.currentUser?.mustChangePassword ?? false
    @Published var selectedTab: Int = 0
    /// Bumped to force a clean rebuild of the authenticated shell when the
    /// identity changes under the same auth state — entering/leaving a
    /// master-admin "View as User" session. ContentView `.id()`s on it so views
    /// re-read `Session.currentUser` as the new identity.
    @Published var identityEpoch = UUID()
    @Published var selectedOutlet: RouteOutlet? = nil
    @Published var attendanceVM = AttendanceViewModel()
    /// Non-nil when a geo-stamped attendance action (check-in / selfie flow)
    /// was blocked because location is off — drives the root-level blocking
    /// "turn on location" alert. Form submit uses its own local gate state
    /// because it presents inside a fullScreenCover.
    @Published var locationGatePrompt: LocationGatePrompt? = nil
    
    // --- Shared Home Data (Parity with Android AppViewModel) ---
    @Published var today: AttendanceRecord? = nil
    @Published var summary: AnalyticsSummary? = nil
    @Published var quote: MotivationQuote? = nil
    
    // --- Navigation & UI ---
    @Published var showSideMenu = false
    @Published var activeSecondaryRoute: ModalRoute? = nil

    /// The active plant visit's CRM links, set by the merged-visit flow after
    /// visit-intake and read when building a form submission so EVERY product
    /// form filled during the visit attaches to the same account / site /
    /// contact / visit (persists across multiple product forms — one visit →
    /// many products). Cleared when a new visit starts or the rep leaves.
    @Published var activeVisitContext: VisitContext? = nil
    func setVisitContext(_ ctx: VisitContext?) { activeVisitContext = ctx }
    func clearVisitContext() { activeVisitContext = nil }
    /// Last tapped push notification's data dict (type / lead_id / deal_id /
    /// task_id). Set by PushAppDelegate on tap; kept for deeper deep-linking.
    @Published var pendingPushData: [String: String]? = nil
    /// An expense claim to open — set when an expense push is tapped (to review / approved / rejected with a remark / reimbursed).
    /// The support ticket a tapped push named, consumed once by SupportTicketsView.
    @Published var pendingSupportTicketId: String? = nil
    @Published var pendingExpenseClaimId: String? = nil
    /// With `pendingExpenseClaimId`: open that claim straight in the editor (a REJECTED claim's push, and the draft
    /// "Add today's travel to expenses" just created). False = just open the claim.
    @Published var pendingExpenseClaimEdit: Bool = false
    /// A notification's screen waiting for the app to be ready — set by a tap that arrives
    /// before sign-in has finished (cold start from a push). Opened by `openPendingNotificationTarget()`.
    @Published var pendingNotificationTarget: NotificationTarget? = nil

    /// Open the screen a notification points at. Which target a payload maps to is decided in
    /// `NotificationRoute`; both a tapped push and a row in the in-app list come through here.
    func open(_ target: NotificationTarget) {
        // Not signed in yet (or still owing a password change): hold it until the app is ready.
        guard Session.isAuthenticated, !mustChangePassword else {
            pendingNotificationTarget = target
            return
        }
        switch target {
        case .checkIn:
            // Attendance is a tab in the field-force shell, not a sheet.
            activeSecondaryRoute = nil
            selectedTab = 1
        case .notificationList:
            activeSecondaryRoute = ModalRoute(route: .notifications)
        default:
            activeSecondaryRoute = ModalRoute(route: .notificationTarget, target: target)
        }
    }

    /// Open a notification screen held back by `open(_:)`, once the user is signed in.
    func openPendingNotificationTarget() {
        guard let target = pendingNotificationTarget, Session.isAuthenticated, !mustChangePassword else { return }
        pendingNotificationTarget = nil
        open(target)
    }
    /// Set true when the API starts returning 401s. UI can read this to
    /// surface a non-destructive "session expired, please sign in" prompt
    /// without wiping the user's local check-in state.
    @Published var needsReAuth: Bool = false
    @Published var theme: AppTheme = .system {
        didSet { UserDefaults.standard.set(theme.rawValue, forKey: "app_theme") }
    }
    /// The language the app is shown in (Settings → Language). Saved on this device.
    @Published var language: AppLanguage = AppLanguage.saved {
        didSet { if language != oldValue { language.persist(); L10n.current = language } }
    }
    
    // --- Visit Management ---
    @Published var activeVisitId: String? = nil
    @Published var activeVisitOutletId: String? = nil
    @Published var visitErrorMessage: String? = nil
    @Published var selectedActivity: RouteActivity? = nil
    
    // --- Navigation Morphing (iOS 26 Liquid Glass) ---
    @Published var isTabBarExpanded: Bool = true
    private var lastScrollY: CGFloat = 0
    
    // --- Ironclad Aura Flow (Flat State) ---
    @Published var capturedSelfie: UIImage? = nil

    /// DPDP §5 — the one-time "what we collect and why" sheet, set by the
    /// attendance flow before its first GPS fix or selfie capture on this
    /// device. See `DutyConsentNotice.swift`.
    @Published var dutyConsentNotice: DutyConsentNotice? = nil
    
    // --- GLOBAL FEEDBACK ---
    @Published var showGlobalSuccess = false
    @Published var lastSuccessMessage = "Data submitted successfully"
    
    func triggerCamera() {
        print("📸 [KiniAppState] triggerCamera() - High Reliability Signal (UUID Trigger)")
        DispatchQueue.main.async {
            self.activeSecondaryRoute = ModalRoute(route: .camera)
        }
    }
    
    func updateScrollProgress(_ y: CGFloat) {
        let delta = y - lastScrollY
        if abs(delta) > 5 { // Threshold to avoid jitter
            if delta > 0 && isTabBarExpanded {
                withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { isTabBarExpanded = false }
            } else if delta < 0 && !isTabBarExpanded {
                withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { isTabBarExpanded = true }
            }
            lastScrollY = y
        }
    }
    
    init() {
        // Load persisted theme or follow system appearance
        let savedTheme = UserDefaults.standard.string(forKey: "app_theme") ?? AppTheme.system.rawValue
        self.theme = AppTheme(rawValue: savedTheme) ?? .system
        
        // --- PERFORMANCE: Immediate Cache Restoration ---
        if let cachedHome = KinematicRepository.shared.loadCached(MobileHomeResponse.self, forKey: SessionCleanup.mobileHomeCacheKey) {
            self.today = cachedHome.today
            self.summary = cachedHome.summary
            self.quote = cachedHome.quote
            print("🚀 [KiniAppState] Instantly restored state from cache.")
        }

        // Every launch path lands here, with UI or without: a silent tracking push
        // and a significant-location relaunch both start the process without ever
        // presenting ContentView — and those are exactly the paths whose job is to
        // revive a dead trail. Configuring the cadence here means the ping hook is
        // already in place before any of them takes the shift hold.
        configureLiveTracking()
    }
    
    func checkAuth() {
        self.isAuthenticated = Session.isAuthenticated
        self.mustChangePassword = Session.currentUser?.mustChangePassword ?? false
        // Populate the home-screen widget caches the moment we're authenticated
        // — this funnel covers login, password reset, and cold-launch restore
        // (ContentView calls checkAuth() at startup). Without this the Leads /
        // Field-Force / summary widgets show 0 until the user opens the CRM
        // analytics dashboard (the only other place these caches are written),
        // which a field executive may never do. Best-effort/silent.
        if self.isAuthenticated {
            Task.detached { await CRMService.shared.refreshHomeWidgets() }
        }
    }
    
    func logout() {
        Session.logout()
        // Session.logout() removed the persisted location pick; this empties the live store the filter bar reads.
        CRMLocationStore.shared.clear()
        OutletCache.shared.invalidateAll()
        // The attendance rules (and the travel mode / "today" the next person would otherwise inherit) are this person's.
        AttendanceRulesStore.shared.reset()
        self.attendanceVM.resetForSignOut()
        // "Add today's travel to expenses?" belongs to the person who left; the rate prompt's counters are per device and stay.
        TravelPromptModel.shared.reset()
        RatePromptCoordinator.shared.withdraw()
        self.isAuthenticated = false
        self.selectedTab = 0
        self.showSideMenu = false
        self.activeSecondaryRoute = nil
        // Signing out ends every reason to read this person's position: dropping
        // every hold stops the location updates AND the cadence timer that now
        // rides on the `.shift` hold, so neither the arrow nor the pings outlive
        // the session for whoever picks the phone up next.
        LocationTrackingService.shared.stopAllTracking()
    }
    
    // --- LIVE TRACKING ENGINE ---
    //
    // The cadence is NOT owned here any more. It used to be a `Timer` created by
    // `startTrackingTimer()`, and the only caller was ContentView's `.task`, which
    // runs once at launch and only when the restored session was ALREADY checked
    // in. A rep who checked in during the session therefore took the `.shift`
    // location hold but never got a cadence at all: their trail was whatever
    // `didUpdateLocations` happened to deliver, which on a stationary phone is
    // nothing. That is exactly the "1 ping today / tracking paused" report.
    //
    // So the cadence now follows the `.shift` HOLD, inside LocationTrackingService
    // (see `startCadenceTimer`), for the same reason the holds exist at all: a
    // decision left to the call sites keeps being forgotten at one of them. All
    // this does is hand the service the interval and the hook, once, at launch.

    /// Hand LocationTrackingService the admin cadence and the ping hook. Idempotent
    /// and independent of shift state — call it on every launch, checked in or not,
    /// so a check-in later in the session already has a cadence to start.
    func configureLiveTracking() {
        // Honor the admin-configured cadence (org_settings location_ping_interval_seconds,
        // 300/600/900 = 5/10/15 min) delivered on /auth/me + login. Clamp to a sane range
        // and fall back to the previous 5-min default for stale sessions that lack the field.
        let configured = Session.currentUser?.locationPingIntervalSeconds ?? 300
        let interval = TimeInterval(min(max(configured, 60), 3600))
        print("📡 [KiniAppState] Live tracking cadence = \(Int(interval))s")

        LocationTrackingService.shared.pingIntervalSeconds = interval
        LocationTrackingService.shared.onPingDue = { [weak self] in
            await self?.performLivePing()
        }
    }
    
    private func performLivePing() async {
        // Gate 1: Check Auth & Shift Status
        guard isAuthenticated, let shift = today, shift.isIn else { 
            print("💤 [Tracking] Shift inactive. Skipping ping.")
            return 
        }
        
        // Gate 2: Fetch Coordinates
        guard let location = LocationTrackingService.shared.lastLocation else {
            print("⚠️ [Tracking] No GPS fix. Skipping ping.")
            // A scheduled heartbeat couldn't get a fix (usually permission /
            // services off). Report the honest device-location state so the
            // dashboard doesn't just silently go stale.
            LocationTrackingService.shared.reportLocationStatus()
            return
        }
        
        // Gate 3: Fetch Battery
        let battery = Int(UIDevice.current.batteryLevel * 100)
        
        // SECURITY_AUDIT M-4: precise GPS is PII; don't log location on every ping in release.
        #if DEBUG
        print("📍 [Tracking] Sending Ping: \(location.coordinate.latitude), \(location.coordinate.longitude) | Battery: \(battery)%")
        #endif
        // Reset the shared throttle so a Timer-driven send also holds off the
        // fix-driven path (and vice-versa) for one cadence interval.
        LocationTrackingService.shared.markPinged()
        _ = await KinematicRepository.shared.sendLiveTrackingPing(
            lat: location.coordinate.latitude,
            lng: location.coordinate.longitude,
            battery: battery,
            location: location
        )
    }

    // ── Watchdog wake-up ────────────────────────────────────────────────

    /// Handle a tracking wake-up push: make sure tracking is running, then send a fix straight away.
    ///
    /// The server's watchdog sends this when a checked-in rep's last fix has gone stale — i.e. the OS
    /// stopped our location updates. Nothing is shown to the rep.
    ///
    /// Returns whether a ping was actually attempted, which [PushAppDelegate] maps to the
    /// `UIBackgroundFetchResult` iOS uses to decide how generous to be with our future background
    /// pushes: claiming `.newData` for a rep who is off shift spends that budget for nothing.
    @MainActor
    @discardableResult
    func wakeTrackingFromPush() async -> Bool {
        // Off shift, signed out, or no attendance record: there is no trail to keep alive. `today == nil`
        // is also what a failed Home read looks like, so this deliberately does nothing rather than
        // guessing — the next scheduled ping will pick it up once the record is known.
        guard isAuthenticated, let shift = today, shift.isIn else { return false }
        // Idempotent: taking a hold that is already held changes nothing, and this is the same hold the
        // shift itself takes, so the wake-up cannot outlive check-out.
        LocationTrackingService.shared.startTracking(for: .shift)
        await performLivePing()
        return true
    }
}

// Login Models
struct LoginResponseModel: Codable {
    let success: Bool
    let data: LoginData?
    let error: String?
}

struct LoginData: Codable {
    let accessToken: String
    /// Supabase refresh token. Long-lived (30 days, rotating). We persist
    /// it so the access token can be silently refreshed before/after it
    /// expires, keeping the user signed in until they explicitly log out.
    let refreshToken: String?
    /// Single-device-login session UUID. The backend rotates this on every
    /// mobile login and the client echoes it back as X-Session-Id on every
    /// authenticated request. Mismatch → backend returns 401 DEVICE_REPLACED
    /// and this device is force-logged-out by KiniAppState. Null on legacy
    /// or demo logins where enforcement is skipped.
    let sessionId: String?
    let user: User
    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case sessionId = "session_id"
        case user
    }
}

// Attendance Models
// Flexible Codable type that accepts any JSON value shape
struct AnyCodableValue: Codable {
    let value: Any
    
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let dict = try? container.decode([String: AnyCodableValue].self) {
            value = dict
        } else if let array = try? container.decode([AnyCodableValue].self) {
            value = array
        } else if let str = try? container.decode(String.self) {
            value = str
        } else if let num = try? container.decode(Double.self) {
            value = num
        } else if let bool = try? container.decode(Bool.self) {
            value = bool
        } else {
            value = NSNull()
        }
    }
    
    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        if let str = value as? String { try container.encode(str) }
        else if let num = value as? Double { try container.encode(num) }
        else if let bool = value as? Bool { try container.encode(bool) }
        else { try container.encodeNil() }
    }
}

/// Structured error details the backend attaches to failures. Today we read
/// `code` for the geo-stamp backstop (`"LOCATION_REQUIRED"`); all fields are
/// optional so existing decodes are unaffected.
struct ApiErrorDetails: Codable {
    let code: String?
}

struct ApiResponse<T: Codable>: Codable {
    let success: Bool
    let data: T?
    let error: String?
    let message: String?
    let details: ApiErrorDetails?

    private enum CodingKeys: String, CodingKey { case success, data, error, message, details }

    // The backend ships `error` in two shapes — a plain string, or `{ code, message }` (see APIEnvelope). A
    // `String?` here made the whole response fail to decode on the second shape, which callers then treated as
    // a network failure: a refusal read as "couldn't reach the server". Accept both and keep the message text,
    // so `res.error ?? res.message` consumers are unchanged. `message` and `details` are only ever extras, so a
    // value of an unexpected type is dropped rather than failing the response.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        success = try c.decode(Bool.self, forKey: .success)
        data = try c.decodeIfPresent(T.self, forKey: .data)
        if let s = try? c.decodeIfPresent(String.self, forKey: .error) {
            error = s
        } else if let o = try? c.decodeIfPresent(ApiErrorObject.self, forKey: .error) {
            error = o.message
        } else {
            error = nil
        }
        message = (try? c.decodeIfPresent(String.self, forKey: .message)) ?? nil
        details = (try? c.decodeIfPresent(ApiErrorDetails.self, forKey: .details)) ?? nil
    }

    /// The `{ code, message }` shape of `error`.
    private struct ApiErrorObject: Codable {
        let code: String?
        let message: String?
    }
}

/// Hands the HTTP status of a response back to a caller of `KinematicRepository.performRequest`, which decodes
/// the body and otherwise drops it. Callers that must tell "the server said no" from "the server is down" — and
/// get a status even when the body is not JSON (a gateway's HTML error page) — pass one in.
final class HTTPStatusBox {
    var status: Int?
}

// MARK: - Daily AI briefing — GET /crm/ai/daily-briefing
//
// One-shot KINI summary of the rep's day. The `data` wrapper carries a
// single `briefing` string; everything else in `context` is ignored here.
struct DailyBriefingResponse: Codable {
    let briefing: String?
}

// MARK: - Business-card scan — POST /crm/ai/scan-card
//
// Vision endpoint reads a photo of a business card and returns the
// parsed contact fields. Every field may be null, so all are optional.
// Used to pre-fill the lead-create form (values only — the form's
// existing field-override gating still decides what renders).
struct CardScanResponse: Codable {
    let firstName: String?
    let lastName: String?
    let company: String?
    let title: String?
    let email: String?
    let phone: String?
    let website: String?
    let address: String?

    enum CodingKeys: String, CodingKey {
        case firstName = "first_name"
        case lastName = "last_name"
        case company
        case title
        case email
        case phone
        case website
        case address
    }
}

// MARK: - My Day (rep agenda) — GET /crm/my-day
//
// Backend returns the rep's agenda for today: activities due today,
// overdue + upcoming activities, headline counts and open leads near
// the device (distance_km present only when lat/lng were sent).
struct MyDayResponse: Codable {
    let date: String?
    let counts: MyDayCounts?
    let activitiesToday: [MyDayActivity]?
    let overdue: [MyDayActivity]?
    let upcoming: [MyDayActivity]?
    let leads: [MyDayLead]?

    enum CodingKeys: String, CodingKey {
        case date, counts, overdue, upcoming, leads
        case activitiesToday = "activities_today"
    }
}

struct MyDayCounts: Codable {
    let today: Int?
    let overdue: Int?
    let upcoming: Int?
    let openLeads: Int?

    enum CodingKeys: String, CodingKey {
        case today, overdue, upcoming
        case openLeads = "open_leads"
    }
}

struct MyDayActivity: Codable, Identifiable, Hashable {
    let id: String
    let type: String?
    let subject: String?
    let status: String?
    let dueAt: String?
    let priority: String?
    let leadId: String?
    let dealId: String?

    enum CodingKeys: String, CodingKey {
        case id, type, subject, status, priority
        case dueAt = "due_at"
        case leadId = "lead_id"
        case dealId = "deal_id"
    }
}

struct MyDayLead: Codable, Identifiable, Hashable {
    let id: String
    let title: String?
    let status: String?
    // `city` is intentionally NOT decoded/exposed here — it's a built-in
    // lead field gated by the field-override contract (see CLAUDE.md), so
    // the My Day screen never renders it.
    let latitude: Double?
    let longitude: Double?
    let createdAt: String?
    let distanceKm: Double?

    enum CodingKeys: String, CodingKey {
        case id, title, status, latitude, longitude
        case createdAt = "created_at"
        case distanceKm = "distance_km"
    }
}

// MARK: - Leave Management + Attendance Regularization
//
// Backend base: /api/v1/leave (bearer auth). All responses use the shared
// `ApiResponse<T>` wrapper. Models mirror the columns the backend returns;
// snake_case is mapped via CodingKeys so the SwiftUI layer stays camelCase.

/// A leave category configured by the org (Casual, Sick, …). `GET /leave/types`.
struct LeaveType: Codable, Identifiable, Hashable {
    let id: String
    let name: String
    let code: String?
    let isPaid: Bool?
    let annualQuota: Double?
    let allowHalfDay: Bool?
    let requiresAttachment: Bool?
    let color: String?

    enum CodingKeys: String, CodingKey {
        case id, name, code, color
        case isPaid = "is_paid"
        case annualQuota = "annual_quota"
        case allowHalfDay = "allow_half_day"
        case requiresAttachment = "requires_attachment"
    }
}

/// The rep's balance for a single leave type in a given year.
/// `GET /leave/balances?year=`. Keyed by `leaveTypeId` (there is one row per
/// type, so that doubles as the `Identifiable` id).
struct LeaveBalance: Codable, Identifiable, Hashable {
    let leaveTypeId: String
    let name: String?
    let code: String?
    let color: String?
    let isPaid: Bool?
    let unlimited: Bool?
    let entitled: Double?
    let used: Double?
    let pending: Double?
    let available: Double?

    var id: String { leaveTypeId }

    enum CodingKeys: String, CodingKey {
        case name, code, color, unlimited, entitled, used, pending, available
        case leaveTypeId = "leave_type_id"
        case isPaid = "is_paid"
    }
}

/// A leave request row. `GET /leave/requests`, `POST /leave/requests`,
/// `GET /leave/requests/pending`. `status` is one of
/// pending | approved | rejected | cancelled.
struct LeaveRequest: Codable, Identifiable, Hashable {
    let id: String
    let userId: String?
    let leaveTypeId: String?
    let fromDate: String?
    let toDate: String?
    let halfDayStart: Bool?
    let halfDayEnd: Bool?
    let days: Double?
    let reason: String?
    let status: String?
    let approverId: String?
    let decidedAt: String?
    let decisionNote: String?
    let createdAt: String?
    // Convenience joins the backend may include for manager views.
    let userName: String?
    let leaveTypeName: String?

    enum CodingKeys: String, CodingKey {
        case id, days, reason, status
        case userId = "user_id"
        case leaveTypeId = "leave_type_id"
        case fromDate = "from_date"
        case toDate = "to_date"
        case halfDayStart = "half_day_start"
        case halfDayEnd = "half_day_end"
        case approverId = "approver_id"
        case decidedAt = "decided_at"
        case decisionNote = "decision_note"
        case createdAt = "created_at"
        case userName = "user_name"
        case leaveTypeName = "leave_type_name"
    }
}

/// An attendance-regularization request. `POST /leave/regularizations`,
/// `GET /leave/regularizations`, `GET /leave/regularizations/pending`.
struct Regularization: Codable, Identifiable, Hashable {
    let id: String
    let userId: String?
    let attDate: String?
    let type: String?
    let requestedCheckinAt: String?
    let requestedCheckoutAt: String?
    let reason: String?
    let status: String?
    let approverId: String?
    let decidedAt: String?
    let decisionNote: String?
    let createdAt: String?
    let userName: String?

    enum CodingKeys: String, CodingKey {
        case id, type, reason, status
        case userId = "user_id"
        case attDate = "att_date"
        case requestedCheckinAt = "requested_checkin_at"
        case requestedCheckoutAt = "requested_checkout_at"
        case approverId = "approver_id"
        case decidedAt = "decided_at"
        case decisionNote = "decision_note"
        case createdAt = "created_at"
        case userName = "user_name"
    }
}

// MARK: - Conversation Intelligence (Record call)
//
// Consent-gated call recording + AI analysis. A rep records a customer
// conversation from the lead-detail screen; the audio is PUT to Supabase
// storage, transcribed + analysed server-side, then the insights surface
// back on the lead. Gated behind the `crm_conversation_intel` module (see
// ClientFeatures.hasConversationIntel) — Tata-only today, replicable.
//
// Endpoints live under /crm (bearer auth) and use the shared ApiResponse<T>
// envelope. The `insights` payload is AI-generated and NOT type-stable
// (a budget may arrive as a number or a string), so the nested structs decode
// leniently and every field is optional — one oddly-typed field must never
// nuke the whole record.

// Lenient decoding of the AI `insights` payload reuses the shared
// `decodeLossyString` / `decodeLossyInt` / `decodeLossyStringArray` helpers on
// KeyedDecodingContainer (defined below), so a number-typed budget or a
// string-typed score never fails the whole record.

/// POST /crm/leads/{id}/conversations — reserves a row and a Supabase signed
/// upload URL for the audio. The client then PUTs the .m4a to `uploadUrl`.
struct CreateConversationResponse: Codable {
    let id: String
    let uploadUrl: String
    let token: String?
    let bucket: String?
    let path: String?
    let expiresIn: Int?

    enum CodingKeys: String, CodingKey {
        case id, token, bucket, path
        case uploadUrl = "upload_url"
        case expiresIn = "expires_in"
    }
}

/// POST /crm/conversations/{id}/process — kicks off transcription + analysis.
struct ConversationProcessResponse: Codable {
    let ok: Bool?
    let status: String?
}

/// Lead-detail Conversations list row. GET /crm/leads/{id}/conversations.
/// `intent` / `sentiment` here are flat strings (the full record nests them
/// under `insights`).
struct ConversationSummary: Codable, Identifiable, Hashable {
    let id: String
    let status: String?
    let durationSeconds: Int?
    let language: String?
    let createdAt: String?
    let intent: String?
    let sentiment: String?
    let summary: String?

    enum CodingKeys: String, CodingKey {
        case id, status, language, intent, sentiment, summary
        case durationSeconds = "duration_seconds"
        case createdAt = "created_at"
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? UUID().uuidString
        status = try? c.decodeIfPresent(String.self, forKey: .status)
        durationSeconds = c.decodeLossyInt(forKey: .durationSeconds)
        language = try? c.decodeIfPresent(String.self, forKey: .language)
        createdAt = try? c.decodeIfPresent(String.self, forKey: .createdAt)
        intent = c.decodeLossyString(forKey: .intent)
        sentiment = c.decodeLossyString(forKey: .sentiment)
        summary = try? c.decodeIfPresent(String.self, forKey: .summary)
    }
}

/// insights.intent — buying-stage read with a confidence score + signals.
struct ConversationIntent: Codable, Hashable {
    let stage: String?
    let score: Int?
    let signals: [String]?

    enum CodingKeys: String, CodingKey { case stage, score, signals }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        stage = c.decodeLossyString(forKey: .stage)
        score = c.decodeLossyInt(forKey: .score)
        signals = c.decodeLossyStringArray(forKey: .signals)
    }
}

/// insights.sentiment — overall tone + how it moved across the call.
struct ConversationSentiment: Codable, Hashable {
    let overall: String?
    let trajectory: String?

    enum CodingKeys: String, CodingKey { case overall, trajectory }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        overall = c.decodeLossyString(forKey: .overall)
        trajectory = c.decodeLossyString(forKey: .trajectory)
    }
}

/// insights.objections[] — a customer objection and whether the rep handled it.
struct ConversationObjection: Codable, Hashable, Identifiable {
    let type: String?
    let handled: Bool?
    let note: String?
    var id: String { (type ?? "") + "|" + (note ?? "") }

    enum CodingKeys: String, CodingKey { case type, handled, note }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        type = c.decodeLossyString(forKey: .type)
        handled = try? c.decodeIfPresent(Bool.self, forKey: .handled)
        note = c.decodeLossyString(forKey: .note)
    }
}

/// insights.competitors[] — a competitor mentioned + the context it came up in.
struct ConversationCompetitor: Codable, Hashable, Identifiable {
    let name: String?
    let context: String?
    var id: String { (name ?? "") + "|" + (context ?? "") }

    enum CodingKeys: String, CodingKey { case name, context }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = c.decodeLossyString(forKey: .name)
        context = c.decodeLossyString(forKey: .context)
    }
}

/// insights.extracted — structured deal facts pulled from the conversation.
struct ConversationExtracted: Codable, Hashable {
    let grade: String?
    let quantityTonnes: String?
    let budget: String?
    let timeline: String?
    let projectStage: String?
    let decisionMaker: String?

    enum CodingKeys: String, CodingKey {
        case grade, budget, timeline
        case quantityTonnes = "quantity_tonnes"
        case projectStage = "project_stage"
        case decisionMaker = "decision_maker"
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        grade = c.decodeLossyString(forKey: .grade)
        quantityTonnes = c.decodeLossyString(forKey: .quantityTonnes)
        budget = c.decodeLossyString(forKey: .budget)
        timeline = c.decodeLossyString(forKey: .timeline)
        projectStage = c.decodeLossyString(forKey: .projectStage)
        decisionMaker = c.decodeLossyString(forKey: .decisionMaker)
    }
    var isEmpty: Bool {
        [grade, quantityTonnes, budget, timeline, projectStage, decisionMaker]
            .allSatisfy { ($0 ?? "").isEmpty }
    }
}

/// insights.coaching — talk/listen balance + what the rep missed / should do.
struct ConversationCoaching: Codable, Hashable {
    let talkListenRatio: String?
    let missedQuestions: [String]?
    let tips: [String]?

    enum CodingKeys: String, CodingKey {
        case tips
        case talkListenRatio = "talk_listen_ratio"
        case missedQuestions = "missed_questions"
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        talkListenRatio = c.decodeLossyString(forKey: .talkListenRatio)
        missedQuestions = c.decodeLossyStringArray(forKey: .missedQuestions)
        tips = c.decodeLossyStringArray(forKey: .tips)
    }
    var isEmpty: Bool {
        (talkListenRatio ?? "").isEmpty && (missedQuestions ?? []).isEmpty && (tips ?? []).isEmpty
    }
}

/// The full `insights` object attached once status == "complete". Every field
/// is optional; a custom decoder isolates each so a malformed nested object
/// degrades to nil rather than failing the whole payload.
struct ConversationInsights: Codable, Hashable {
    let summary: String?
    let intent: ConversationIntent?
    let sentiment: ConversationSentiment?
    let positives: [String]?
    let improvements: [String]?
    let objections: [ConversationObjection]?
    let competitors: [ConversationCompetitor]?
    let commitments: [String]?
    let extracted: ConversationExtracted?
    let coaching: ConversationCoaching?
    let nextAction: String?
    let draftFollowup: String?
    let riskFlags: [String]?

    enum CodingKeys: String, CodingKey {
        case summary, intent, sentiment, positives, improvements
        case objections, competitors, commitments, extracted, coaching
        case nextAction = "next_action"
        case draftFollowup = "draft_followup"
        case riskFlags = "risk_flags"
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        summary = c.decodeLossyString(forKey: .summary)
        intent = try? c.decodeIfPresent(ConversationIntent.self, forKey: .intent)
        sentiment = try? c.decodeIfPresent(ConversationSentiment.self, forKey: .sentiment)
        positives = c.decodeLossyStringArray(forKey: .positives)
        improvements = c.decodeLossyStringArray(forKey: .improvements)
        objections = try? c.decodeIfPresent([ConversationObjection].self, forKey: .objections)
        competitors = try? c.decodeIfPresent([ConversationCompetitor].self, forKey: .competitors)
        commitments = c.decodeLossyStringArray(forKey: .commitments)
        extracted = try? c.decodeIfPresent(ConversationExtracted.self, forKey: .extracted)
        coaching = try? c.decodeIfPresent(ConversationCoaching.self, forKey: .coaching)
        nextAction = c.decodeLossyString(forKey: .nextAction)
        draftFollowup = c.decodeLossyString(forKey: .draftFollowup)
        riskFlags = c.decodeLossyStringArray(forKey: .riskFlags)
    }
}

/// Full conversation record. GET /crm/conversations/{id}. Poll this until
/// `status` is "complete" or "failed".
struct ConversationDetail: Codable, Identifiable, Hashable {
    let id: String
    let leadId: String?
    let status: String?
    let transcript: String?
    let insights: ConversationInsights?
    let audioUrl: String?
    let durationSeconds: Int?
    let language: String?
    let consentCaptured: Bool?
    let createdAt: String?

    enum CodingKeys: String, CodingKey {
        case id, status, transcript, insights, language
        case leadId = "lead_id"
        case audioUrl = "audio_url"
        case durationSeconds = "duration_seconds"
        case consentCaptured = "consent_captured"
        case createdAt = "created_at"
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? UUID().uuidString
        leadId = try? c.decodeIfPresent(String.self, forKey: .leadId)
        status = try? c.decodeIfPresent(String.self, forKey: .status)
        transcript = try? c.decodeIfPresent(String.self, forKey: .transcript)
        insights = try? c.decodeIfPresent(ConversationInsights.self, forKey: .insights)
        audioUrl = try? c.decodeIfPresent(String.self, forKey: .audioUrl)
        durationSeconds = c.decodeLossyInt(forKey: .durationSeconds)
        language = try? c.decodeIfPresent(String.self, forKey: .language)
        consentCaptured = try? c.decodeIfPresent(Bool.self, forKey: .consentCaptured)
        createdAt = try? c.decodeIfPresent(String.self, forKey: .createdAt)
    }
    var isComplete: Bool { (status ?? "").lowercased() == "complete" }
    var isFailed: Bool { (status ?? "").lowercased() == "failed" }
}

struct AttendanceRecord: Codable {
    let id: String?
    let date: String?
    var status: String?
    var checkinAt: String?
    var checkoutAt: String?
    let totalHours: Double?
    let checkinSelfieUrl: String?
    let checkoutSelfieUrl: String?
    let checkinLatitude: Double?
    let checkinLongitude: Double?
    let checkoutLatitude: Double?
    let checkoutLongitude: Double?
    var firstCheckinAt: String?
    var lastCheckoutAt: String?
    let checkinAddress: String?
    let checkoutAddress: String?
    let totalDuration: Int?
    /// Mode of transport the rep chose for the day (an id of the attendance rules' `transport_modes`) and its display
    /// label. Present ONLY for clients whose attendance rule `track_transport_mode` is on, once a mode was chosen.
    var transportMode: String?
    var transportLabel: String?
    /// `late` block — present ONLY for clients that configured shift rules, and only on a record with a check-in.
    var late: AttendanceLateInfo?
    /// Per-punch sessions for the day (multiple check-in/out). Present once the backend records
    /// sessions; nil for legacy payloads, so the flat checkin/checkout pair stays the fallback.
    /// See AttendanceSession + the AttendanceRecord session helpers in Models/AttendanceSession.swift.
    var sessions: [AttendanceSession]?

    enum CodingKeys: String, CodingKey {
        case id, date, status, sessions
        case transportMode = "transport_mode"
        case transportLabel = "transport_label"
        case late
        case checkinAt = "checkin_at"
        case checkoutAt = "checkout_at"
        case checkInAt = "check_in_at"
        case checkOutAt = "check_out_at"
        case totalHours = "total_hours"
        case totalHrs = "total_hrs"
        case checkinSelfieUrl = "checkin_selfie_url"
        case checkoutSelfieUrl = "checkout_selfie_url"
        case checkInSelfieUrl = "check_in_selfie_url"
        case checkOutSelfieUrl = "check_out_selfie_url"
        case checkinLatitude = "checkin_lat"
        case checkinLongitude = "checkin_lng"
        case checkoutLatitude = "checkout_lat"
        case checkoutLongitude = "checkout_lng"
        case checkinAddress = "checkin_address"
        case checkoutAddress = "checkout_address"
        case firstCheckinAt = "first_checkin_at"
        case lastCheckoutAt = "last_checkout_at"
        case totalDuration = "total_duration"
        case location
    }

    init(
        id: String?,
        date: String?,
        status: String?,
        checkinAt: String?,
        checkoutAt: String?,
        totalHours: Double?,
        checkinSelfieUrl: String?,
        checkoutSelfieUrl: String?,
        checkinLatitude: Double? = nil,
        checkinLongitude: Double? = nil,
        checkoutLatitude: Double? = nil,
        checkoutLongitude: Double? = nil,
        checkinAddress: String? = nil,
        checkoutAddress: String? = nil,
        firstCheckinAt: String? = nil,
        lastCheckoutAt: String? = nil,
        totalDuration: Int? = nil,
        transportMode: String? = nil,
        transportLabel: String? = nil,
        late: AttendanceLateInfo? = nil,
        sessions: [AttendanceSession]? = nil
    ) {
        self.id = id
        self.date = date
        self.status = status
        self.checkinAt = checkinAt
        self.checkoutAt = checkoutAt
        self.totalHours = totalHours
        self.checkinSelfieUrl = checkinSelfieUrl
        self.checkoutSelfieUrl = checkoutSelfieUrl
        self.checkinLatitude = checkinLatitude
        self.checkinLongitude = checkinLongitude
        self.checkoutLatitude = checkoutLatitude
        self.checkoutLongitude = checkoutLongitude
        self.checkinAddress = checkinAddress
        self.checkoutAddress = checkoutAddress
        self.firstCheckinAt = firstCheckinAt
        self.lastCheckoutAt = lastCheckoutAt
        self.totalDuration = totalDuration
        self.transportMode = transportMode
        self.transportLabel = transportLabel
        self.late = late
        self.sessions = sessions
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = container.decodeLossyString(forKey: .id)
        date = container.decodeLossyString(forKey: .date)
        status = container.decodeLossyString(forKey: .status)
        
        checkinAt = container.decodeLossyString(forKey: .checkinAt)
            ?? container.decodeLossyString(forKey: .checkInAt)
        checkoutAt = container.decodeLossyString(forKey: .checkoutAt)
            ?? container.decodeLossyString(forKey: .checkOutAt)
            
        totalHours = container.decodeLossyDouble(forKey: .totalHours)
            ?? container.decodeLossyDouble(forKey: .totalHrs)
            
        checkinSelfieUrl = container.decodeLossyString(forKey: .checkinSelfieUrl)
            ?? container.decodeLossyString(forKey: .checkInSelfieUrl)
        checkoutSelfieUrl = container.decodeLossyString(forKey: .checkoutSelfieUrl)
            ?? container.decodeLossyString(forKey: .checkOutSelfieUrl)
            
        checkinLatitude = container.decodeLossyDouble(forKey: .checkinLatitude)
        checkinLongitude = container.decodeLossyDouble(forKey: .checkinLongitude)
        checkoutLatitude = container.decodeLossyDouble(forKey: .checkoutLatitude)
        checkoutLongitude = container.decodeLossyDouble(forKey: .checkoutLongitude)
        
        checkinAddress = container.decodeLossyString(forKey: .checkinAddress)
            ?? container.decodeLossyString(forKey: .location)
        checkoutAddress = container.decodeLossyString(forKey: .checkoutAddress)
        
        firstCheckinAt = container.decodeLossyString(forKey: .firstCheckinAt)
        lastCheckoutAt = container.decodeLossyString(forKey: .lastCheckoutAt)
        totalDuration = container.decodeLossyInt(forKey: .totalDuration)
        // Opt-in keys: absent (or of another type) for every client that never configured them.
        transportMode = container.decodeLossyString(forKey: .transportMode)
        transportLabel = container.decodeLossyString(forKey: .transportLabel)
        late = try? container.decodeIfPresent(AttendanceLateInfo.self, forKey: .late)
        sessions = try? container.decodeIfPresent([AttendanceSession].self, forKey: .sessions)
    }
    
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(id, forKey: .id)
        try container.encodeIfPresent(date, forKey: .date)
        try container.encodeIfPresent(status, forKey: .status)
        try container.encodeIfPresent(checkinAt, forKey: .checkinAt)
        try container.encodeIfPresent(checkoutAt, forKey: .checkoutAt)
        try container.encodeIfPresent(totalHours, forKey: .totalHours)
        try container.encodeIfPresent(checkinSelfieUrl, forKey: .checkinSelfieUrl)
        try container.encodeIfPresent(checkoutSelfieUrl, forKey: .checkoutSelfieUrl)
        try container.encodeIfPresent(checkinLatitude, forKey: .checkinLatitude)
        try container.encodeIfPresent(checkinLongitude, forKey: .checkinLongitude)
        try container.encodeIfPresent(checkoutLatitude, forKey: .checkoutLatitude)
        try container.encodeIfPresent(checkoutLongitude, forKey: .checkoutLongitude)
        try container.encodeIfPresent(checkinAddress, forKey: .checkinAddress)
        try container.encodeIfPresent(checkoutAddress, forKey: .checkoutAddress)
        try container.encodeIfPresent(firstCheckinAt, forKey: .firstCheckinAt)
        try container.encodeIfPresent(lastCheckoutAt, forKey: .lastCheckoutAt)
        try container.encodeIfPresent(totalDuration, forKey: .totalDuration)
        try container.encodeIfPresent(transportMode, forKey: .transportMode)
        try container.encodeIfPresent(transportLabel, forKey: .transportLabel)
        try container.encodeIfPresent(late, forKey: .late)
        try container.encodeIfPresent(sessions, forKey: .sessions)
    }

    // Sessions-aware: an open latest punch ⇒ clocked in. Falls back to the flat
    // checkin/checkout pair when there is no session list (legacy / optimistic records).
    // Definition lives with AttendanceSession in Models/AttendanceSession.swift.
    var isIn: Bool { isClockedIn }
}

struct TrackingPingRequest: Codable {
    let latitude: Double
    let longitude: Double
    let batteryPercentage: Int
    
    enum CodingKeys: String, CodingKey {
        case latitude, longitude
        case batteryPercentage = "battery_percentage"
    }
}

// Robust ISO Parsing with Fractional Second and SQL fallback
func parseISO(_ s: String?) -> Date? {
    guard let s = s, !s.lowercased().contains("null") else { return nil }
    
    // 1. Try ISO8601 (Strict)
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let date = f.date(from: s) { return date }
    
    f.formatOptions = [.withInternetDateTime]
    if let date = f.date(from: s) { return date }
    
    // 2. Try Standard SQL Format (yyyy-MM-dd HH:mm:ss)
    let df = DateFormatter()
    df.locale = Locale(identifier: "en_US_POSIX")
    df.timeZone = TimeZone(secondsFromGMT: 0)
    
    df.dateFormat = "yyyy-MM-dd HH:mm:ss"
    if let date = df.date(from: s) { return date }
    
    // 3. Try Date-only fallback for specific server responses
    df.dateFormat = "yyyy-MM-dd"
    return df.date(from: s)
}

private extension KeyedDecodingContainer {
    func decodeLossyString(forKey key: Key) -> String? {
        if let value = try? decodeIfPresent(String.self, forKey: key) { return value }
        if let value = try? decodeIfPresent(Int.self, forKey: key) { return String(value) }
        if let value = try? decodeIfPresent(Double.self, forKey: key) {
            let intValue = Int(value)
            return value == Double(intValue) ? String(intValue) : String(value)
        }
        if let value = try? decodeIfPresent(Bool.self, forKey: key) { return String(value) }
        return nil
    }

    func decodeLossyDouble(forKey key: Key) -> Double? {
        if let value = try? decodeIfPresent(Double.self, forKey: key) { return value }
        if let value = try? decodeIfPresent(Int.self, forKey: key) { return Double(value) }
        if let value = try? decodeIfPresent(String.self, forKey: key) {
            return Double(value.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return nil
    }

    func decodeLossyInt(forKey key: Key) -> Int? {
        if let value = try? decodeIfPresent(Int.self, forKey: key) { return value }
        if let value = try? decodeIfPresent(String.self, forKey: key) {
            return Int(value.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        if let value = try? decodeIfPresent(Double.self, forKey: key) { return Int(value) }
        return nil
    }

    func decodeLossyBool(forKey key: Key) -> Bool? {
        if let value = try? decodeIfPresent(Bool.self, forKey: key) { return value }
        if let value = try? decodeIfPresent(Int.self, forKey: key) { return value != 0 }
        if let value = try? decodeIfPresent(String.self, forKey: key) {
            let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if ["true", "1", "yes", "y"].contains(normalized) { return true }
            if ["false", "0", "no", "n"].contains(normalized) { return false }
        }
        return nil
    }

    /// Tolerant `[String]` read for the AI `insights` payload — returns nil
    /// (instead of throwing) when the key is absent or not a string array.
    func decodeLossyStringArray(forKey key: Key) -> [String]? {
        try? decodeIfPresent([String].self, forKey: key)
    }
}

struct UploadResponse: Codable {
    let url: String
    let path: String?
}

struct AnalyticsSummary: Codable {
    var tffCount: Int
    enum CodingKeys: String, CodingKey {
        case tffCount = "tff_count"
    }
}

struct MotivationQuote: Codable {
    let quote: String?
    let author: String?
}

struct BroadcastOption: Codable {
    let label: String
    let value: String
}

struct BroadcastQuestion: Codable, Identifiable {
    let id: String
    let question: String
    let isUrgent: Bool
    var alreadyAnswered: Bool
    let options: [BroadcastOption]
    let createdAt: String?
    let deadlineAt: String?
    
    enum CodingKeys: String, CodingKey {
        case id, question, options
        case isUrgent = "is_urgent"
        case alreadyAnswered = "already_answered"
        case createdAt = "created_at"
        case deadlineAt = "deadline_at"
    }
}

struct SubmitAnswerRequest: Codable {
    let selected: Int
}

struct MobileHomeResponse: Codable {
    let today: AttendanceRecord?
    let summary: AnalyticsSummary?
    let routePlan: [RoutePlan]?
    let unreadCount: Int?
    let quote: MotivationQuote?
    var alreadyAnswered: Bool?
    var broadcast: BroadcastQuestion?
    
    enum CodingKeys: String, CodingKey {
        case today, attendance, attendanceToday
        case summary, quote, broadcast
        case unreadCount, unread_count
        case alreadyAnswered = "already_answered"
        case routePlan = "routePlan"
        case route_plan
        case routes
    }
    
    init(
        today: AttendanceRecord?,
        summary: AnalyticsSummary?,
        routePlan: [RoutePlan]?,
        unreadCount: Int?,
        quote: MotivationQuote?,
        alreadyAnswered: Bool?,
        broadcast: BroadcastQuestion?
    ) {
        self.today = today
        self.summary = summary
        self.routePlan = routePlan
        self.unreadCount = unreadCount
        self.quote = quote
        self.alreadyAnswered = alreadyAnswered
        self.broadcast = broadcast
    }
    
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        today = (try? container.decodeIfPresent(AttendanceRecord.self, forKey: .today))
            ?? (try? container.decodeIfPresent(AttendanceRecord.self, forKey: .attendance))
            ?? (try? container.decodeIfPresent(AttendanceRecord.self, forKey: .attendanceToday))

        summary = try? container.decodeIfPresent(AnalyticsSummary.self, forKey: .summary)
        routePlan = (try? container.decodeIfPresent([RoutePlan].self, forKey: .routePlan))
            ?? (try? container.decodeIfPresent([RoutePlan].self, forKey: .route_plan))
            ?? (try? container.decodeIfPresent([RoutePlan].self, forKey: .routes))

        unreadCount = container.decodeLossyInt(forKey: .unreadCount)
            ?? container.decodeLossyInt(forKey: .unread_count)
        quote = try? container.decodeIfPresent(MotivationQuote.self, forKey: .quote)
        alreadyAnswered = container.decodeLossyBool(forKey: .alreadyAnswered)
        broadcast = try? container.decodeIfPresent(BroadcastQuestion.self, forKey: .broadcast)
    }
    
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(today, forKey: .today)
        try container.encodeIfPresent(summary, forKey: .summary)
        try container.encodeIfPresent(routePlan, forKey: .routePlan)
        try container.encodeIfPresent(unreadCount, forKey: .unreadCount)
        try container.encodeIfPresent(quote, forKey: .quote)
        try container.encodeIfPresent(alreadyAnswered, forKey: .alreadyAnswered)
        try container.encodeIfPresent(broadcast, forKey: .broadcast)
    }
}

struct ActivityFeedItem: Codable, Identifiable {
    let id: String
    let outletName: String?
    let isConverted: Bool
    let submittedAt: String?
    // Added by the server for the Recent activity cards; all optional so an older server (or an older row) still
    // decodes. See ActivityFeedLogic for how they are combined into the card's title and subtitle.
    /// The form's "Customer Name" answer, when the form has one.
    let customerName: String?
    /// The form template's name.
    let formName: String?
    /// The server's own best title for the row (customer, else outlet, else form ...).
    let title: String?
    /// A second line the server chose for the row.
    let subtitle: String?

    enum CodingKeys: String, CodingKey {
        case id, title, subtitle
        case isConverted = "is_converted"
        case outletName = "outlet_name"
        case submittedAt = "submitted_at"
        case customerName = "customer_name"
        case formName = "form_name"
    }

    /// The server's older spelling of the converted flag (`isConverted`), still read when `is_converted` is absent.
    private enum LegacyKeys: String, CodingKey { case isConverted }

    init(id: String, outletName: String?, isConverted: Bool, submittedAt: String?,
         customerName: String? = nil, formName: String? = nil, title: String? = nil, subtitle: String? = nil) {
        self.id = id
        self.outletName = outletName
        self.isConverted = isConverted
        self.submittedAt = submittedAt
        self.customerName = customerName
        self.formName = formName
        self.title = title
        self.subtitle = subtitle
    }

    /// Tolerant on purpose: one odd row (a missing flag, a null name) must not fail the whole feed.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.decodeLossyString(forKey: .id) ?? UUID().uuidString
        outletName = c.decodeLossyString(forKey: .outletName)
        let legacy = try? decoder.container(keyedBy: LegacyKeys.self)
        isConverted = c.decodeLossyBool(forKey: .isConverted) ?? legacy?.decodeLossyBool(forKey: .isConverted) ?? false
        submittedAt = c.decodeLossyString(forKey: .submittedAt)
        customerName = c.decodeLossyString(forKey: .customerName)
        formName = c.decodeLossyString(forKey: .formName)
        title = c.decodeLossyString(forKey: .title)
        subtitle = c.decodeLossyString(forKey: .subtitle)
    }
}

// ── LEARNING MODELS (Parity with Android) ─────────────────
struct LearningProgress: Codable {
    let isCompleted: Bool?
    let progressPct: Int?
    let lastAccessed: String?
    
    enum CodingKeys: String, CodingKey {
        case isCompleted = "is_completed"
        case progressPct = "progress_pct"
        case lastAccessed = "last_accessed"
    }
}

struct LearningMaterial: Codable, Identifiable {
    let id: String
    let title: String
    let category: String?
    let type: String? // video, pdf, image, link
    let fileUrl: String?
    let description: String?
    let isMandatory: Bool?
    let thumbnailUrl: String?
    let myProgress: LearningProgress?
    
    enum CodingKeys: String, CodingKey {
        case id, title, category, type, description
        case fileUrl = "file_url"
        case isMandatory = "is_mandatory"
        case thumbnailUrl = "thumbnail_url"
        case myProgress = "my_progress"
    }
}

// ── FORMS MODELS (Parity with Android) ─────────────────────
struct FormTemplate: Codable {
    let id: String
    let activityId: String
    let name: String
    let description: String?
    let requiresPhoto: Bool
    let requiresGps: Bool
    let fields: [FormField]?
    let pages: [FormPage]?
    
    enum CodingKeys: String, CodingKey {
        case id, name, description
        case fields = "form_fields" // Matches Android @SerializedName("form_fields")
        case requiresPhoto = "requires_photo"
        case requiresGps = "requires_gps"
        case activityId = "activity_id"
        case pages = "form_pages"
    }
}

struct FormPage: Codable, Identifiable {
    let id: String
    let title: String
    let description: String?
    let order: Int
    
    enum CodingKeys: String, CodingKey {
        case id, title, description
        case order = "page_order"
    }
}
struct FormField: Codable, Identifiable {
    let id: String
    let label: String
    let fieldKey: String
    let fieldType: String
    let placeholder: String?
    let helpText: String?
    let isRequired: Bool
    let sortOrder: Int?
    let options: [FormOption]?
    let dependsOnId: String?
    let dependsOnValue: String?
    let imageCount: Int?
    let cameraOnly: Bool?
    let pageId: String?
    let keyboardType: String?
    /// Semantic target for the `card_scan` field: on a visiting-card scan, each scanned value is written into the
    /// sibling question whose `prefill_key` matches (contact_name / contact_title / contact_phone / contact_email /
    /// contact_company).
    let prefillKey: String?
    /// The builder's `validation.max` (a number, or a number in a string) — how many stars a rating question has
    /// (see FormFieldLogic.ratingMax). Read tolerantly: whatever else is in `validation`, or nothing at all, never
    /// fails the decoding of the whole form.
    let validationMax: Double?

    enum CodingKeys: String, CodingKey {
        case id, label, placeholder
        case validation
        case fieldKey = "field_key"
        case fieldType = "field_type"
        case helpText = "help_text"
        case isRequired = "is_required"
        case sortOrder = "sort_order"
        case options = "options"
        case fieldOptions = "field_options"
        case dependsOnId = "depends_on_id"
        case dependsOnValue = "depends_on_value"
        case imageCount = "image_count"
        case cameraOnly = "camera_only"
        case pageId = "page_id"
        case keyboardType = "keyboard_type"
        case prefillKey = "prefill_key"
    }
    
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        label = try container.decode(String.self, forKey: .label)
        fieldKey = try container.decode(String.self, forKey: .fieldKey)
        fieldType = try container.decode(String.self, forKey: .fieldType)
        placeholder = try? container.decodeIfPresent(String.self, forKey: .placeholder)
        helpText = try? container.decodeIfPresent(String.self, forKey: .helpText)
        isRequired = (try? container.decodeIfPresent(Bool.self, forKey: .isRequired)) ?? false
        sortOrder = try? container.decodeIfPresent(Int.self, forKey: .sortOrder)
        
        // Options can arrive in 3 formats from the backend:
        // 1. Array of objects: [{"label":"A","value":"a"}]  (FormOption directly)
        // 2. Array of plain strings: ["Option 1","Option 2"]  (DB stores this way)
        // 3. Under key "field_options" instead of "options"
        if let objOptions = try? container.decodeIfPresent([FormOption].self, forKey: .options), !objOptions.isEmpty {
            options = objOptions
        } else if let strOptions = try? container.decodeIfPresent([String].self, forKey: .options), !strOptions.isEmpty {
            options = strOptions.map { FormOption(label: $0, value: $0) }
        } else if let objOptions = try? container.decodeIfPresent([FormOption].self, forKey: .fieldOptions), !objOptions.isEmpty {
            options = objOptions
        } else if let strOptions = try? container.decodeIfPresent([String].self, forKey: .fieldOptions), !strOptions.isEmpty {
            options = strOptions.map { FormOption(label: $0, value: $0) }
        } else {
            options = nil
        }
        
        dependsOnId = try? container.decodeIfPresent(String.self, forKey: .dependsOnId)
        dependsOnValue = try? container.decodeIfPresent(String.self, forKey: .dependsOnValue)
        imageCount = try? container.decodeIfPresent(Int.self, forKey: .imageCount)
        cameraOnly = try? container.decodeIfPresent(Bool.self, forKey: .cameraOnly)
        pageId = try? container.decodeIfPresent(String.self, forKey: .pageId)
        keyboardType = try? container.decodeIfPresent(String.self, forKey: .keyboardType)
        prefillKey = try? container.decodeIfPresent(String.self, forKey: .prefillKey)
        // `validation` is free-form JSON: only `max` is read, and only when it is (or holds) a number.
        if let v = try? container.nestedContainer(keyedBy: ValidationKeys.self, forKey: .validation) {
            validationMax = v.decodeLossyDouble(forKey: .max)
        } else {
            validationMax = nil
        }
    }

    private enum ValidationKeys: String, CodingKey { case max }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(label, forKey: .label)
        try container.encode(fieldKey, forKey: .fieldKey)
        try container.encode(fieldType, forKey: .fieldType)
        if let m = validationMax {
            var v = container.nestedContainer(keyedBy: ValidationKeys.self, forKey: .validation)
            try v.encode(m, forKey: .max)
        }
        try container.encodeIfPresent(placeholder, forKey: .placeholder)
        try container.encodeIfPresent(helpText, forKey: .helpText)
        try container.encode(isRequired, forKey: .isRequired)
        try container.encodeIfPresent(sortOrder, forKey: .sortOrder)
        try container.encodeIfPresent(options, forKey: .options)
        try container.encodeIfPresent(dependsOnId, forKey: .dependsOnId)
        try container.encodeIfPresent(dependsOnValue, forKey: .dependsOnValue)
        try container.encodeIfPresent(imageCount, forKey: .imageCount)
        try container.encodeIfPresent(cameraOnly, forKey: .cameraOnly)
        try container.encodeIfPresent(pageId, forKey: .pageId)
        try container.encodeIfPresent(keyboardType, forKey: .keyboardType)
        try container.encodeIfPresent(prefillKey, forKey: .prefillKey)
    }

    init(id: String, label: String, fieldKey: String, fieldType: String, placeholder: String? = nil, helpText: String? = nil, isRequired: Bool = false, sortOrder: Int? = nil, options: [FormOption]? = nil, dependsOnId: String? = nil, dependsOnValue: String? = nil, imageCount: Int? = nil, cameraOnly: Bool? = nil, pageId: String? = nil, keyboardType: String? = nil, prefillKey: String? = nil, validationMax: Double? = nil) {
        self.id = id
        self.label = label
        self.fieldKey = fieldKey
        self.fieldType = fieldType
        self.placeholder = placeholder
        self.helpText = helpText
        self.isRequired = isRequired
        self.sortOrder = sortOrder
        self.options = options
        self.dependsOnId = dependsOnId
        self.dependsOnValue = dependsOnValue
        self.imageCount = imageCount
        self.cameraOnly = cameraOnly
        self.pageId = pageId
        self.keyboardType = keyboardType
        self.prefillKey = prefillKey
        self.validationMax = validationMax
    }
}

struct FormOption: Codable, Identifiable {
    var id: String { "\(label)_\(value)" } // Deterministic identity for ForEach
    let label: String
    let value: String
    
    enum CodingKeys: String, CodingKey {
        case label, value, name, id
    }
    
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let parsedLabel = container.decodeLossyString(forKey: .label) 
             ?? container.decodeLossyString(forKey: .name) 
             ?? "Option"
        label = parsedLabel
        
        value = container.decodeLossyString(forKey: .value) 
             ?? container.decodeLossyString(forKey: .id) 
             ?? parsedLabel
    }
    
    init(label: String, value: String) {
        self.label = label
        self.value = value
    }
    
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(label, forKey: .label)
        try container.encode(value, forKey: .value)
    }
}

struct FormSubmissionRequest: Codable {
    let templateId: String?
    let activityId: String?
    let outletId: String?
    let outletName: String?
    let latitude: Double?
    let longitude: Double?
    let submittedAt: String
    let isConverted: Bool?
    let responses: [FormResponse]
    // Check-in / check-out on a form (attendance rule `form_checkin_required`): when the visit started and ended, and
    // where ("lat,lng"). Nil for every client that did not turn the rule on — and a nil is not encoded, so their
    // request is exactly what it always was. See FormVisit.
    var checkInAt: String? = nil
    var checkOutAt: String? = nil
    var checkInGps: String? = nil
    var checkOutGps: String? = nil
    // CRM visit links — set by the merged plant-visit flow so this product-survey
    // submission attaches to the customer account / plant site / contact /
    // opportunity / visit. Nil (and so not encoded) for a form filled outside a
    // visit, keeping the request byte-for-byte unchanged there.
    var accountId: String? = nil
    var siteId: String? = nil
    var contactId: String? = nil
    var dealId: String? = nil
    var visitId: String? = nil

    enum CodingKeys: String, CodingKey {
        case responses, latitude, longitude
        case templateId = "template_id"
        case activityId = "activity_id"
        case outletId = "outlet_id"
        case outletName = "outlet_name"
        case submittedAt = "submitted_at"
        case isConverted = "is_converted"
        case checkInAt = "check_in_at"
        case checkOutAt = "check_out_at"
        case checkInGps = "check_in_gps"
        case checkOutGps = "check_out_gps"
        case accountId = "account_id"
        case siteId = "site_id"
        case contactId = "contact_id"
        case dealId = "deal_id"
        case visitId = "visit_id"
    }
}

struct FormResponse: Codable {
    let fieldId: String
    let value: String?
    let photo: String?
    let gps: String?
    
    enum CodingKeys: String, CodingKey {
        case value, photo, gps
        case fieldId = "field_id"
    }
}


struct RoutePlan: Codable, Identifiable {
    let id: String?
    let planDate: String?
    let status: String?
    let activityId: String? // Added for dashboard parity
    let totalOutlets: Int?
    let visitedOutlets: Int?
    let completionPct: Double?
    var outlets: [RouteOutlet]?

    enum CodingKeys: String, CodingKey {
        case id, status, outlets, stores
        case planDate = "plan_date"
        case activityId = "activity_id" // Maps to Android activity_id
        case totalOutlets = "total_outlets"
        case visitedOutlets = "visited_outlets"
        case completionPct = "completion_pct"
        case date
    }

    init(id: String?, planDate: String?, status: String?, activityId: String?, outlets: [RouteOutlet]?,
         totalOutlets: Int? = nil, visitedOutlets: Int? = nil, completionPct: Double? = nil) {
        self.id = id
        self.planDate = planDate
        self.status = status
        self.activityId = activityId
        self.outlets = outlets
        self.totalOutlets = totalOutlets
        self.visitedOutlets = visitedOutlets
        self.completionPct = completionPct
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(String.self, forKey: .id)
        planDate = try container.decodeIfPresent(String.self, forKey: .planDate)
            ?? container.decodeIfPresent(String.self, forKey: .date)
        status = try container.decodeIfPresent(String.self, forKey: .status)
        activityId = try container.decodeIfPresent(String.self, forKey: .activityId)
        totalOutlets = try container.decodeIfPresent(Int.self, forKey: .totalOutlets)
        visitedOutlets = try container.decodeIfPresent(Int.self, forKey: .visitedOutlets)
        completionPct = try container.decodeIfPresent(Double.self, forKey: .completionPct)
        outlets = try container.decodeIfPresent([RouteOutlet].self, forKey: .outlets)
            ?? container.decodeIfPresent([RouteOutlet].self, forKey: .stores)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(id, forKey: .id)
        try container.encodeIfPresent(planDate, forKey: .planDate)
        try container.encodeIfPresent(status, forKey: .status)
        try container.encodeIfPresent(activityId, forKey: .activityId)
        try container.encodeIfPresent(totalOutlets, forKey: .totalOutlets)
        try container.encodeIfPresent(visitedOutlets, forKey: .visitedOutlets)
        try container.encodeIfPresent(completionPct, forKey: .completionPct)
        try container.encodeIfPresent(outlets, forKey: .outlets)
    }

    /// Computed completion percentage that prefers the server-supplied value
    /// but falls back to local counts so the UI is always populated.
    var derivedCompletionPct: Double {
        if let pct = completionPct { return pct }
        let total = totalOutlets ?? outlets?.count ?? 0
        guard total > 0 else { return 0 }
        let done = visitedOutlets ?? outlets?.filter {
            ($0.status ?? "").lowercased() == "completed" || $0.checkoutAt != nil
        }.count ?? 0
        return Double(done) / Double(total) * 100.0
    }
}

struct RouteOutlet: Codable, Identifiable {
    let rawId: String?
    let storeId: String?
    let storeName: String?
    let address: String?
    let status: String?
    let activityId: String?
    var activities: [RouteActivity]?
    let visitOrder: Int?
    let checkinAt: String?
    let checkoutAt: String?
    let geofenceRadius: Double?
    let isGeofenced: Bool?
    let storeLat: Double?
    let storeLng: Double?

    var id: String { storeId ?? rawId ?? UUID().uuidString }

    enum CodingKeys: String, CodingKey {
        case status, activities, address, tasks
        case rawId = "id"
        case storeId = "store_id"
        case storeName = "store_name"
        case activityId = "activity_id"
        case name
        case visitOrder = "visit_order"
        case checkinAt = "checkin_at"
        case checkoutAt = "checkout_at"
        case geofenceRadius = "geofence_radius"
        case isGeofenced = "is_geofenced"
        case storeLat = "store_lat"
        case storeLng = "store_lng"
    }

    init(rawId: String?, storeId: String?, storeName: String?, address: String?, status: String?,
         activityId: String?, activities: [RouteActivity]?,
         visitOrder: Int? = nil, checkinAt: String? = nil, checkoutAt: String? = nil,
         geofenceRadius: Double? = nil, isGeofenced: Bool? = nil,
         storeLat: Double? = nil, storeLng: Double? = nil) {
        self.rawId = rawId
        self.storeId = storeId
        self.storeName = storeName
        self.address = address
        self.status = status
        self.activityId = activityId
        self.activities = activities
        self.visitOrder = visitOrder
        self.checkinAt = checkinAt
        self.checkoutAt = checkoutAt
        self.geofenceRadius = geofenceRadius
        self.isGeofenced = isGeofenced
        self.storeLat = storeLat
        self.storeLng = storeLng
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        rawId = try container.decodeIfPresent(String.self, forKey: .rawId)
        storeId = try container.decodeIfPresent(String.self, forKey: .storeId)
        storeName = try container.decodeIfPresent(String.self, forKey: .storeName)
            ?? container.decodeIfPresent(String.self, forKey: .name)
        address = try container.decodeIfPresent(String.self, forKey: .address)
        status = try container.decodeIfPresent(String.self, forKey: .status)
        activityId = try container.decodeIfPresent(String.self, forKey: .activityId)
        activities = try container.decodeIfPresent([RouteActivity].self, forKey: .activities)
            ?? container.decodeIfPresent([RouteActivity].self, forKey: .tasks)
        visitOrder = try container.decodeIfPresent(Int.self, forKey: .visitOrder)
        checkinAt = try container.decodeIfPresent(String.self, forKey: .checkinAt)
        checkoutAt = try container.decodeIfPresent(String.self, forKey: .checkoutAt)
        geofenceRadius = try container.decodeIfPresent(Double.self, forKey: .geofenceRadius)
        isGeofenced = try container.decodeIfPresent(Bool.self, forKey: .isGeofenced)
        storeLat = try container.decodeIfPresent(Double.self, forKey: .storeLat)
        storeLng = try container.decodeIfPresent(Double.self, forKey: .storeLng)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(rawId, forKey: .rawId)
        try container.encodeIfPresent(storeId, forKey: .storeId)
        try container.encodeIfPresent(storeName, forKey: .storeName)
        try container.encodeIfPresent(address, forKey: .address)
        try container.encodeIfPresent(status, forKey: .status)
        try container.encodeIfPresent(activityId, forKey: .activityId)
        try container.encodeIfPresent(activities, forKey: .activities)
        try container.encodeIfPresent(visitOrder, forKey: .visitOrder)
        try container.encodeIfPresent(checkinAt, forKey: .checkinAt)
        try container.encodeIfPresent(checkoutAt, forKey: .checkoutAt)
        try container.encodeIfPresent(geofenceRadius, forKey: .geofenceRadius)
        try container.encodeIfPresent(isGeofenced, forKey: .isGeofenced)
        try container.encodeIfPresent(storeLat, forKey: .storeLat)
        try container.encodeIfPresent(storeLng, forKey: .storeLng)
    }
}

struct RouteActivity: Codable, Identifiable {
    let id: String?
    let name: String?
    var status: String? // Changed to var for local state updates
    // Route-plan assignment type: order_collection | merchandising | display_check
    // | stock_check | scheme_communication | data_collection | general. Drives
    // which per-visit actions the store-visit screen offers (planogram audit,
    // book order …) so those appear only when actually assigned — see
    // StoreVisitView.assignedTargetTypes.
    var targetType: String?

    init(id: String?, name: String?, status: String?, targetType: String? = nil) {
        self.id = id
        self.name = name
        self.status = status
        self.targetType = targetType
    }

    enum CodingKeys: String, CodingKey {
        case id, name, status
        case targetType = "target_type"
    }
}

// --- SERVICES ---
class Session: ObservableObject {
    static let shared = Session()
    
    // Auth credentials are stored in the Keychain (encrypted at rest), NOT
    // plaintext UserDefaults — SECURITY_AUDIT_2026-07.md M-1. The API is
    // unchanged; `KeychainTokenStore` lazily migrates any legacy UserDefaults
    // value on first read so signed-in users are not logged out.
    static var sharedToken: String {
        get { KeychainTokenStore.get("auth_token") }
        set { KeychainTokenStore.set(newValue, for: "auth_token") }
    }

    /// Supabase refresh token. Long-lived. Used by `KinematicRepository.refreshAccessToken`
    /// to silently swap a stale access token for a fresh one, so the user
    /// never gets kicked out unless they explicitly log out.
    static var refreshToken: String {
        get { KeychainTokenStore.get("refresh_token") }
        set { KeychainTokenStore.set(newValue, for: "refresh_token") }
    }

    static var isDemoMode: Bool {
        get { UserDefaults.standard.bool(forKey: "is_demo_mode") }
        set { UserDefaults.standard.set(newValue, forKey: "is_demo_mode") }
    }

    /// Number of consecutive 401s where refresh ALSO failed. Stays 0 in
    /// the normal case because each 401 is now resolved by a silent refresh.
    /// We only surface a re-auth prompt once the refresh token itself is
    /// rejected — we no longer force-logout based on this counter.
    static var unauthorizedHits: Int = 0

    static var isAuthenticated: Bool { !sharedToken.isEmpty || isDemoMode }
    static var currentUser: User? {
        get {
            guard let data = UserDefaults.standard.data(forKey: "current_user") else { return nil }
            return try? JSONDecoder().decode(User.self, from: data)
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                UserDefaults.standard.set(data, forKey: "current_user")
            }
        }
    }
    /// Single-device-login session UUID, written by /auth/login and echoed
    /// back as X-Session-Id on every authenticated request. Stored in
    /// UserDefaults (matches sharedToken / refreshToken so cold-start
    /// restores all three together). Cleared on logout.
    static var sessionId: String? {
        // Session credential — Keychain-backed alongside the tokens (M-1).
        get { let v = KeychainTokenStore.get("active_session_id"); return v.isEmpty ? nil : v }
        set { KeychainTokenStore.set(newValue ?? "", for: "active_session_id") }
    }

    /// When the current login session began (nil = unknown). Written at login; cleared at logout. For a session
    /// that began before this was recorded it is read once from the Keychain modification date of the
    /// session-id item (which is only written at login) and kept. Offline queues use it to tell rows queued
    /// during this login — which are certainly the current user's — from older ones (see QueueOwnership).
    /// Every uncertain case answers nil, which only ever makes the queues more cautious.
    static var sessionStartedAt: Date? {
        get {
            if let t = UserDefaults.standard.object(forKey: "session_started_at") as? Date { return t }
            guard !sessionStartProbed, !sharedToken.isEmpty else { return nil }
            sessionStartProbed = true
            guard let t = KeychainTokenStore.modificationDate("active_session_id") else { return nil }
            UserDefaults.standard.set(t, forKey: "session_started_at")
            return t
        }
        set {
            sessionStartProbed = false
            if let v = newValue { UserDefaults.standard.set(v, forKey: "session_started_at") }
            else { UserDefaults.standard.removeObject(forKey: "session_started_at") }
        }
    }
    private static var sessionStartProbed = false

    /// Multi-project routing key resolved from the user's email at login
    /// (backend GET /auth/project-for-email), persisted so every request can
    /// echo it back as `X-Kinematic-Project`. Only a non-"default" project is
    /// stored / sent, so Tata (the default project) traffic is byte-for-byte
    /// unchanged — no header at all, exactly as before.
    static var project: String? {
        get { UserDefaults.standard.string(forKey: "kinematic_project") }
        set {
            if let v = newValue, !v.isEmpty, v != "default" {
                UserDefaults.standard.set(v, forKey: "kinematic_project")
            } else {
                UserDefaults.standard.removeObject(forKey: "kinematic_project")
            }
        }
    }

    static func logout() {
        sharedToken = ""
        refreshToken = ""
        sessionId = nil
        sessionStartedAt = nil
        project = nil
        currentUser = nil
        isDemoMode = false
        // Everything else that is this person's: the picked client, the location filter, the cached Home / Route
        // payloads, the remembered owner-assignment setting — and the shared URL cache, whose entries are keyed by
        // URL, not by who asked. The next sign-in on this phone starts from nothing of theirs.
        SessionCleanup.clearPersistedUserState()
        SessionCleanup.clearTransientCaches()
    }
}

class LocationTrackingService: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = LocationTrackingService()
    private let locationManager = CLLocationManager()
    @Published var lastLocation: CLLocation?

    // --- Mandatory-location gate state (delegate- + foreground-driven) ---
    // The full-screen LocationRequiredGate can't poll; it must react the
    // instant authorization flips or the Location Services master switch is
    // toggled. We mirror both inputs onto @Published properties here — updated
    // from the authorization-change delegate callback and re-read on every app
    // foreground — so a SwiftUI gate bound to this single shared manager
    // auto-dismisses the moment location becomes usable. The synchronous
    // `isLocationUsable` below is unchanged and still used for one-off,
    // action-time checks (attendance check-in / selfie / form submit).
    @Published private(set) var authorizationStatus: CLAuthorizationStatus = .notDetermined
    /// Device-level Location Services master switch. Defaults to `true` so a
    /// returning, already-authorized user never flashes the gate before the
    /// first (off-main) read lands.
    @Published private(set) var locationServicesOn: Bool = true
    /// Full (precise) vs reduced ("approximate") accuracy, mirrored for the UI so
    /// the approximate-location nudge reacts the instant it changes. Defaults to
    /// `true` so we never flash the nudge before the first read lands.
    @Published private(set) var isPreciseAuthorizedPublished: Bool = true

    /// Purpose key matched to `NSLocationTemporaryUsageDescriptionDictionary` in
    /// Info.plist. iOS shows that dictionary's string when we ask a rep who is on
    /// "approximate location" to grant precise accuracy for this session.
    static let fullAccuracyPurposeKey = "LiveTracking"

    // --- Fix-driven live ping (trail density) ---
    // The trail was showing only a couple of points/day because the live
    // ping was driven *solely* by a repeating Timer at the admin cadence:
    // the first point wasn't sent until one whole interval (e.g. 15 min)
    // after shift start, so a short foreground session logged 0–1 points.
    // We also ping on real GPS fixes here (throttled to the same cadence
    // floor) so the FIRST fix is sent immediately and movement is tracked,
    // while `lastPingAt` is shared with the Timer path so the two never
    // double-ping. (Background coverage is a separate matter — it needs the
    // paid background-location entitlement; without it iOS suspends updates
    // when backgrounded and tracking stays foreground-only, by design.)
    var pingIntervalSeconds: TimeInterval = 300
    var onPingDue: (() async -> Void)?
    private(set) var lastPingAt = Date.distantPast
    /// Called by whichever path actually sends a ping (Timer or fix-driven)
    /// so the shared throttle window resets for both.
    func markPinged() { lastPingAt = Date() }

    override private init() {
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyBest
        locationManager.distanceFilter = 10 // Update every 10 meters if moving fast
        // Seed the gate-state mirrors from the current authorization so a
        // returning, already-authorized user never flashes the location gate;
        // the master-switch read happens off the main thread.
        self.authorizationStatus = locationManager.authorizationStatus
        self.refreshServicesEnabled()
        self.isPreciseAuthorizedPublished = locationManager.accuracyAuthorization == .fullAccuracy

        // Defer background update activation to prevent launch-time crashes.
        //
        // CLLocationManager.allowsBackgroundLocationUpdates = true throws
        // at runtime if UIBackgroundModes:[location] isn't in Info.plist
        // (which is the case on free-Apple-ID dev builds — the entitlement
        // is gated behind the paid Apple Developer Program). We probe the
        // Info.plist at runtime and only enable background updates when
        // the entitlement is actually present.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            #if !targetEnvironment(simulator)
            let modes = Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String] ?? []
            if modes.contains("location") {
                self.locationManager.allowsBackgroundLocationUpdates = true
                self.locationManager.pausesLocationUpdatesAutomatically = false
                self.locationManager.showsBackgroundLocationIndicator = true
            } else {
                // Should never happen in a shipped build: Info.plist declares it.
                // If it does, the trail silently stops the moment the phone is locked,
                // which reads to everyone as "tracking is broken" — so say what is
                // actually wrong rather than blaming the signing account.
                print("📍 [LocationTrackingService] UIBackgroundModes:location MISSING from Info.plist — background location is OFF, so tracking will stop whenever the app is not in the foreground. Restore the key in Kinematic/Info.plist.")
            }
            #endif
        }
    }
    
    func requestPermissions() {
        // Apple guidance: request the cheapest permission tier on launch
        // (WhenInUse). Upgrade to Always *only* when the user does
        // something that needs it (e.g. starts a visit / attendance).
        // Calling requestAlwaysAuthorization() immediately after
        // requestWhenInUseAuthorization() on a fresh install was found to
        // deadlock the SwiftUI launch path on iOS 26: the second prompt
        // never appeared, but the app stayed stuck on the launch screen
        // until the user force-quit and reopened. Removing the eager
        // Always request fixes that first-install hang.
        locationManager.requestWhenInUseAuthorization()
    }

    func upgradeToAlwaysIfPossible() {
        // Call this from a user-initiated moment (visit start, attendance
        // check-in) — iOS only allows the Always upgrade prompt to
        // appear once the WhenInUse decision is settled.
        if locationManager.authorizationStatus == .authorizedWhenInUse {
            locationManager.requestAlwaysAuthorization()
        }
    }
    
    // MARK: - Why continuous tracking is on
    //
    // The blue location arrow in the Dynamic Island is iOS telling the rep that
    // their position is being read. During a shift that is correct and required;
    // at every other moment it is wrong — and it was on permanently. Five call
    // sites started continuous updates and only the check-out button ever
    // stopped them, so opening the Attendance tab while checked out, cancelling
    // the selfie camera, or signing out each left updates running for the life of
    // the process, background included (`allowsBackgroundLocationUpdates`).
    //
    // So the decision no longer sits at the call sites, where it kept being
    // forgotten. Each one takes a named HOLD and gives it back; iOS is asked for
    // updates exactly while at least one hold is out:
    //
    //   .shift — the rep is checked in. Taken when a punch is accepted or a Home
    //            refresh says they are on shift; released on check-out, on a
    //            refresh that says the shift is over, and on sign-out.
    //   .punch — a punch is in flight and needs a fix. Released when the punch
    //            concludes, and it also EXPIRES ON ITS OWN, so an abandoned
    //            camera cannot leave the arrow on.
    private var holds: Set<TrackingHold> = []
    private var punchHoldExpiry: Timer?
    /// The heartbeat for a stationary rep, running exactly while the `.shift` hold
    /// is out. See `startCadenceTimer()`.
    private var cadenceTimer: Timer?
    /// Whether iOS is currently being asked for continuous updates — i.e. whether
    /// the rep is seeing the arrow because of us.
    private(set) var isTracking = false

    /// A `.punch` hold is a request for a fix, not a session, so it is bounded:
    /// long enough for a cold GPS lock on a poor signal, short enough that a
    /// punch the rep walked away from is not a leak.
    private static let punchHoldSeconds: TimeInterval = 90

    func startTracking(for hold: TrackingHold = .shift) {
        // Tata Tiscon reps reported battery drain — continuous tracking
        // is disabled for that tenant. The one-shot OneShotLocationProvider
        // used by lead-create / activity capture is unaffected.
        if ClientFeatures.isTataTiscon {
            // Unchanged for this tenant: no hold is ever granted, and updates are
            // stopped outright rather than through applyHolds(), so the refusal
            // cannot depend on what the hold bookkeeping currently believes.
            holds.removeAll()
            punchHoldExpiry?.invalidate(); punchHoldExpiry = nil
            isTracking = false
            locationManager.stopUpdatingLocation()
            return
        }
        holds.insert(hold)
        if hold == .punch { armPunchHoldExpiry() }
        applyHolds()
    }

    func stopTracking(for hold: TrackingHold = .shift) {
        holds.remove(hold)
        if hold == .punch { punchHoldExpiry?.invalidate(); punchHoldExpiry = nil }
        applyHolds()
    }

    /// Every hold at once — for sign-out, which ends the session rather than one
    /// reason for it. Without this the arrow stayed on past the sign-in screen.
    func stopAllTracking() {
        holds.removeAll()
        punchHoldExpiry?.invalidate(); punchHoldExpiry = nil
        applyHolds()
    }

    private func applyHolds() {
        // The cadence rides on the SHIFT hold. It used to be a Timer in KiniAppState
        // started from exactly one place — ContentView's launch `.task`, and only for
        // a session that was already checked in — so checking in mid-session gave a
        // rep location updates with no cadence behind them. Driving it from the hold
        // means every path that starts a shift starts the pings, and none can forget.
        let onShift = holds.contains(.shift)
        if onShift {
            startCadenceTimer()
            startShiftRelaunchBackstop()
        } else {
            stopCadenceTimer()
            stopShiftRelaunchBackstop()
        }

        if holds.isEmpty {
            guard isTracking else { return }
            isTracking = false
            locationManager.stopUpdatingLocation()
            print("📍 [LocationTrackingService] no holds — stopped reading location")
        } else {
            // Re-asserted on every request rather than only on the transition: iOS
            // can drop updates on its own (authorization revoked and restored), and
            // the periodic refresh re-asserting the shift hold is what recovers a
            // live shift's trail. `startUpdatingLocation()` is safe to repeat.
            isTracking = true
            locationManager.startUpdatingLocation()
            // A rep on "approximate location" (iOS reduced accuracy) only ever
            // sends km-scale fixes, which the live trail then drops — so the map
            // looks empty and distance is wrong. The moment we start reading
            // location, ask iOS for precise accuracy for this session.
            requestPreciseAccuracyIfNeeded()
        }
    }

    /// When location is authorized but only at REDUCED accuracy ("approximate
    /// location"), ask iOS for temporary full accuracy — the system
    /// "Allow Precise Location?" prompt, keyed to the Info.plist purpose string.
    /// Granting it gives full-accuracy fixes for the rest of this app session; a
    /// rep who wants it permanent flips Precise Location on in Settings. No-op
    /// when already precise, when unauthorized, or for a tenant that doesn't track
    /// continuously (nothing to make precise there). Routed to main because the
    /// shared manager was created there and a punch hold can start off-main.
    func requestPreciseAccuracyIfNeeded() {
        guard !ClientFeatures.isTataTiscon else { return }
        // The shared manager was created on main and a punch hold can start
        // off-main, so hop to main before touching it or raising the prompt.
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in self?.requestPreciseAccuracyIfNeeded() }
            return
        }
        switch locationManager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse: break
        default: return
        }
        guard locationManager.accuracyAuthorization == .reducedAccuracy else {
            refreshPreciseAuthorizedMirror()
            return
        }
        locationManager.requestTemporaryFullAccuracyAuthorization(withPurposeKey: Self.fullAccuracyPurposeKey) { [weak self] _ in
            // Whatever the rep chose, mirror the resulting accuracy for the UI and
            // re-report the honest state so the dashboard reflects it immediately.
            self?.refreshPreciseAuthorizedMirror()
            self?.reportLocationStatus()
        }
    }

    /// Republish `isPreciseAuthorizedPublished` from the live authorization, on main.
    func refreshPreciseAuthorizedMirror() {
        let precise = locationManager.accuracyAuthorization == .fullAccuracy
        if Thread.isMainThread { self.isPreciseAuthorizedPublished = precise }
        else { DispatchQueue.main.async { self.isPreciseAuthorizedPublished = precise } }
    }

    // MARK: - Shift cadence + relaunch backstop

    /// The repeating heartbeat, for a stationary rep. `didUpdateLocations` only
    /// fires on movement (`distanceFilter`), so without this a rep standing in a
    /// shop sends nothing at all and the dashboard reads "tracking paused".
    ///
    /// Added to the MAIN run loop rather than via `Timer.scheduledTimer`, which
    /// attaches to the *calling* thread's run loop: a shift hold taken off the main
    /// thread (a punch concluding, a Home refresh) would otherwise get a timer that
    /// never fires — the same trap `armPunchHoldExpiry` documents below.
    private func startCadenceTimer() {
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in self?.startCadenceTimer() }
            return
        }
        guard cadenceTimer == nil else { return }
        let timer = Timer(timeInterval: pingIntervalSeconds, repeats: true) { [weak self] _ in
            guard let self = self, let hook = self.onPingDue else { return }
            // Shares `lastPingAt` with the fix-driven path so the two never double-send.
            guard Date().timeIntervalSince(self.lastPingAt) >= self.pingIntervalSeconds else { return }
            self.markPinged()
            Task { await hook() }
        }
        RunLoop.main.add(timer, forMode: .common)
        cadenceTimer = timer
        print("📍 [LocationTrackingService] shift cadence started (\(Int(pingIntervalSeconds))s)")
    }

    private func stopCadenceTimer() {
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in self?.stopCadenceTimer() }
            return
        }
        guard cadenceTimer != nil else { return }
        cadenceTimer?.invalidate()
        cadenceTimer = nil
        print("📍 [LocationTrackingService] shift cadence stopped")
    }

    /// Significant-location-change monitoring, purely as a relaunch backstop.
    ///
    /// `startUpdatingLocation` keeps us alive in the background, but it does NOT
    /// survive the app being terminated — and iOS will not relaunch an app for
    /// standard location updates. Significant-change monitoring is the documented
    /// mechanism that does: on the next tower-scale move iOS relaunches us, the
    /// shift hold is re-asserted, and the trail picks up instead of staying dead
    /// until the rep happens to open the app. Needs Always authorization; without
    /// it this is a no-op rather than an error.
    private func startShiftRelaunchBackstop() {
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in self?.startShiftRelaunchBackstop() }
            return
        }
        guard CLLocationManager.significantLocationChangeMonitoringAvailable(),
              locationManager.authorizationStatus == .authorizedAlways else { return }
        locationManager.startMonitoringSignificantLocationChanges()
    }

    private func stopShiftRelaunchBackstop() {
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in self?.stopShiftRelaunchBackstop() }
            return
        }
        locationManager.stopMonitoringSignificantLocationChanges()
    }

    private func armPunchHoldExpiry() {
        punchHoldExpiry?.invalidate()
        punchHoldExpiry = nil
        // Added to the MAIN run loop explicitly rather than via
        // `Timer.scheduledTimer`, which attaches to the *calling* thread's run
        // loop: a punch hold taken off the main thread would then get a timer that
        // never fires, and a watchdog that silently never fires is the bug this
        // whole change is about. `.common` so a scroll or drag cannot delay it.
        let timer = Timer(timeInterval: Self.punchHoldSeconds, repeats: false) { [weak self] _ in
            guard let self = self else { return }
            self.punchHoldExpiry = nil
            print("📍 [LocationTrackingService] punch hold expired — the punch never concluded")
            self.stopTracking(for: .punch)
        }
        RunLoop.main.add(timer, forMode: .common)
        punchHoldExpiry = timer
    }

    /// How old a fix may be and still be allowed to drive a trail ping.
    ///
    /// When iOS hands a woken app its updates, the first one is often whatever was
    /// CACHED before we were suspended — minutes old, and at cell-tower accuracy
    /// because no GPS was running to produce it. Sending that writes a phantom trail
    /// point: we have seen the identical coordinate land twice thirteen minutes
    /// apart, and a cached fix kilometres from the rep's real position trip the
    /// backend's "impossible speed" check seconds after a perfectly good check-in.
    private static let maxFixAgeSeconds: TimeInterval = 120

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        // A negative horizontalAccuracy means CoreLocation could not fix at all.
        guard let fix = locations.last, fix.horizontalAccuracy >= 0 else { return }
        let isFresh = Date().timeIntervalSince(fix.timestamp) <= Self.maxFixAgeSeconds

        // A cached fix may still seed the live dot when we have nothing whatsoever
        // to show — better a stale position than none — but it never drives a ping.
        if isFresh || lastLocation == nil { self.lastLocation = fix }
        guard isFresh else { return }

        // Fire a live ping as soon as we have a fix, throttled to the admin
        // cadence and sharing `lastPingAt` with the cadence timer so we never send
        // two pings inside one interval. This makes the first trail point
        // land promptly (rather than after a full interval) and tracks
        // movement while the app is foregrounded.
        if Date().timeIntervalSince(lastPingAt) >= pingIntervalSeconds, let hook = onPingDue {
            markPinged()
            Task { await hook() }
        }
    }

    // MARK: - Location honesty (shared apps↔backend contract)

    /// Current authorization mapped to the backend `permission` field.
    var permissionField: String {
        switch locationManager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse: return "granted"
        case .denied:                                 return "denied"
        case .restricted:                             return "restricted"
        case .notDetermined:                          return "not_determined"
        @unknown default:                             return "not_determined"
        }
    }

    /// Precise (full-accuracy) vs reduced location authorization — the
    /// `precise` field on both the location-status report and the heartbeat.
    var isPreciseAuthorized: Bool {
        locationManager.accuracyAuthorization == .fullAccuracy
    }

    /// True only when the app can actually read a fix: permission granted AND
    /// the device Location Services master switch is on. Gates the geo-stamped
    /// actions (check-in / selfie / form submit).
    var isLocationUsable: Bool {
        let granted: Bool
        switch locationManager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse: granted = true
        default:                                      granted = false
        }
        return granted && CLLocationManager.locationServicesEnabled()
    }

    /// Published mirror driven by the delegate and the foreground re-check (not a
    /// live read), so a SwiftUI gate bound to it re-renders the instant either
    /// input changes.
    ///
    /// Compulsory "Always" (Allow all the time): only `.authorizedAlways` AND the
    /// device Location Services switch being on clears the gate. "While Using the
    /// App" is deliberately NOT enough — this is a field-force product that must
    /// keep tracking visits and attendance in the background, so the gate keeps
    /// prompting for the Always upgrade until the user grants it.
    var isLocationUsablePublished: Bool {
        return authorizationStatus == .authorizedAlways && locationServicesOn
    }

    /// Re-read the device Location Services master switch OFF the main thread
    /// (`locationServicesEnabled()` warns/blocks when called on main) and
    /// publish the result back on main. Cheap; safe to call often.
    func refreshServicesEnabled() {
        Task.detached {
            let on = CLLocationManager.locationServicesEnabled()
            await MainActor.run { self.locationServicesOn = on }
        }
    }

    /// Re-check the whole location-gate state (authorization + master switch).
    /// Called on every app foreground, where the OS fires no authorization
    /// delegate callback if the master switch was toggled while backgrounded.
    func refreshLocationGateState() {
        self.authorizationStatus = locationManager.authorizationStatus
        refreshServicesEnabled()
        refreshPreciseAuthorizedMirror()
        // Returning to the foreground on "approximate location": re-raise the
        // precise prompt. iOS throttles a repeat request (it no-ops if it recently
        // asked or the rep declined), so this never spams.
        requestPreciseAccuracyIfNeeded()
    }

    /// Fire-and-forget honest report of the device's location state to
    /// PATCH /users/location-status. Never blocks the UI; the 204 that tenants
    /// with live tracking disabled return is ignored downstream.
    func reportLocationStatus() {
        guard Session.isAuthenticated else { return }
        let permission = permissionField
        let precise = isPreciseAuthorized
        Task.detached {
            // locationServicesEnabled() can block, so read it off the main thread.
            let servicesOn = CLLocationManager.locationServicesEnabled()
            // Background App Refresh is UIApplication state, so it has to be read
            // on the main actor — not inside this detached task's own context.
            let background = await LocationStatusUpdate.backgroundUnrestrictedNow()
            await KinematicRepository.shared.reportLocationStatus(
                permission: permission,
                servicesEnabled: servicesOn,
                precise: precise,
                backgroundUnrestricted: background
            )
        }
    }

    /// Fires right after the permission prompt is answered and on any later
    /// authorization / accuracy change — including changes triggered by a
    /// prompt raised on the one-shot manager, since authorization is app-wide.
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        // Keep the mandatory-location gate's mirrors current so it reacts the
        // instant the user answers the permission prompt or flips the setting.
        self.authorizationStatus = manager.authorizationStatus
        refreshServicesEnabled()
        refreshPreciseAuthorizedMirror()
        reportLocationStatus()
        // Just granted location (or the accuracy setting changed): if it landed on
        // reduced accuracy, immediately ask for precise so tracking isn't km-scale.
        requestPreciseAccuracyIfNeeded()
    }
}

class KinematicRepository {
    static let shared = KinematicRepository()
    private let baseURL = "https://api.kinematicapp.com/api/v1"
    // Single source of truth for the key names: SessionCleanup wipes both at sign-out.
    private let cachedMobileHomeKey = SessionCleanup.mobileHomeCacheKey
    private let cachedRoutePlanKey = SessionCleanup.routePlanCacheKey
    
    func logVisit(outletId: String, lat: Double, lng: Double) async -> String? {
        let payload: [String: Any] = [
            "visit_outlet_id": outletId,
            "latitude": lat,
            "longitude": lng,
            "rating": "good",
            "remarks": "Visit started"
        ]
        do {
            let body = try? JSONSerialization.data(withJSONObject: payload)
            // Using a generic [String: Any] response dictionary for flexibility with the visit log ID
            let res: ApiResponse<[String: String]>? = try await performRequest(
                "/visits",
                method: "POST",
                body: body
            )
            // Server accepted but returned no id → still start the visit locally.
            return res?.data?["id"] ?? "local_visit_\(UUID().uuidString)"
        } catch let urlError as URLError where [
            .notConnectedToInternet, .timedOut, .cannotConnectToHost,
            .networkConnectionLost, .dataNotAllowed,
        ].contains(urlError.code) {
            // OFFLINE: queue the visit-start so it posts when connectivity
            // returns, and hand back a local id so the rep can keep working
            // through the visit (activities/forms submitted meanwhile queue too).
            await MainActor.run {
                OfflineMutationQueue.shared.enqueue(
                    method: "POST",
                    path: "/api/v1/visits",
                    body: payload,
                    displayLabel: "Store visit",
                    clientId: Session.currentUser?.clientId,
                    lastError: urlError.localizedDescription
                )
            }
            return "local_visit_\(UUID().uuidString)"
        } catch {
            print("❌ LOG_VISIT_ERROR: \(error). Returning local id.")
            return "local_visit_\(UUID().uuidString)"
        }
    }
    
    func sendLiveTrackingPing(lat: Double, lng: Double, battery: Int, location: CLLocation? = nil) async -> Bool {
        // Hard kill switch for Tata Tiscon — even if a stale timer fires
        // (e.g. user logged in elsewhere then the JWT swapped), skip the
        // network round-trip so we don't drain battery on a 204 from
        // the backend.
        if ClientFeatures.isTataTiscon {
            return true
        }
        do {
            // Tag the heartbeat with whether this fix was precise/full-accuracy
            // (contract feature 2) — everything else stays exactly as before.
            let payload = UserStatusUpdate.heartbeat(
                lat: lat, lng: lng, battery: battery, location: location,
                precise: LocationTrackingService.shared.isPreciseAuthorized
            )
            let body = try? JSONEncoder().encode(payload)
            let res: ApiResponse<[String: String]>? = try await performRequest(
                "/users/status",
                method: "PATCH",
                body: body
            )
            let success = res?.success ?? false
            if success {
                print("✅ [Tracking] Status update successful.")
            } else {
                print("⚠️ [Tracking] Ping rejected: \(res?.error ?? res?.message ?? "Unknown error")")
            }
            return success
        } catch {
            print("❌ TRACKING_PING_FAILED: \(error)")
            return false
        }
    }

    /// Feature 1 — honest device-location state → PATCH /users/location-status.
    /// Fire-and-forget: the backend returns 200 `{data:{location_status,changed}}`
    /// or 204 for tenants with live tracking disabled. We ignore the body and
    /// never surface an error — an empty 204 body simply fails to decode and is
    /// swallowed here.
    func reportLocationStatus(
        permission: String,
        servicesEnabled: Bool,
        precise: Bool,
        backgroundUnrestricted: Bool? = nil
    ) async {
        do {
            let payload = LocationStatusUpdate(
                permission: permission,
                servicesEnabled: servicesEnabled,
                precise: precise,
                backgroundUnrestricted: backgroundUnrestricted
            )
            let body = try? JSONEncoder().encode(payload)
            let _: ApiResponse<AnyCodableValue>? = try await performRequest(
                "/users/location-status",
                method: "PATCH",
                body: body
            )
        } catch {
            #if DEBUG
            print("ℹ️ [LocationStatus] report skipped: \(error)")
            #endif
        }
    }
    
    /// Upload this device's APNs token so the backend can send iOS push.
    /// PATCH /notifications/fcm-token with platform:"ios". Best-effort — the
    /// caller ignores failures (the dispatcher simply has no iOS token to
    /// target until the next successful registration).
    func registerPushToken(token: String, platform: String) async -> Bool {
        do {
            let body = try? JSONSerialization.data(withJSONObject: ["token": token, "platform": platform])
            let res: ApiResponse<[String: String]>? = try await performRequest(
                "/notifications/fcm-token",
                method: "PATCH",
                body: body
            )
            let success = res?.success ?? false
            print(success ? "📲 [Push] token registered with backend" : "⚠️ [Push] token registration rejected")
            return success
        } catch {
            print("❌ [Push] token register failed: \(error)")
            return false
        }
    }

    /// Fetch the rep's "My Day" agenda — activities due today / overdue /
    /// upcoming plus open leads near the device. `lat`/`lng` are optional;
    /// when supplied the backend stamps `distance_km` on each lead so the
    /// UI can sort/show proximity. Returns nil on failure (caller renders
    /// an empty / retry state).
    func fetchMyDay(lat: Double? = nil, lng: Double? = nil) async -> MyDayResponse? {
        do {
            var query: [URLQueryItem]? = nil
            if let lat = lat, let lng = lng {
                query = [
                    URLQueryItem(name: "lat", value: String(lat)),
                    URLQueryItem(name: "lng", value: String(lng))
                ]
            }
            let res: ApiResponse<MyDayResponse>? = try await performRequest(
                "/crm/my-day",
                queryItems: query
            )
            return res?.data
        } catch {
            print("❌ FETCH_MY_DAY_FAILED: \(error)")
            return nil
        }
    }

    /// Fetch the KINI daily AI briefing — a one-shot natural-language summary
    /// of the rep's day (counts, who to start with). Single-shot helper, no
    /// quota cost; may take ~1-2s. Returns nil on error or when the briefing
    /// is empty so the caller can hide the card entirely.
    func fetchDailyBriefing() async -> String? {
        do {
            let res: ApiResponse<DailyBriefingResponse>? = try await performRequest(
                "/crm/ai/daily-briefing"
            )
            let text = res?.data?.briefing?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (text?.isEmpty == false) ? text : nil
        } catch {
            print("❌ FETCH_DAILY_BRIEFING_FAILED: \(error)")
            return nil
        }
    }

    /// Scan a business-card photo via the backend's vision endpoint and
    /// return the parsed contact fields so the rep can land on the
    /// lead-create form pre-filled. POST /crm/ai/scan-card with the JPEG
    /// downscaled + base64-encoded (NO `data:` prefix) — the backend body
    /// limit is 2 MB, so callers must compress first. Returns nil on any
    /// failure (network / non-200 / unparseable card) so the caller can
    /// fall back to a blank form.
    func scanCard(imageBase64: String) async -> CardScanResponse? {
        do {
            let payload: [String: Any] = [
                "image_base64": imageBase64,
                "media_type": "image/jpeg"
            ]
            let body = try? JSONSerialization.data(withJSONObject: payload)
            let res: ApiResponse<CardScanResponse>? = try await performRequest(
                "/crm/ai/scan-card",
                method: "POST",
                body: body
            )
            guard res?.success == true else { return nil }
            return res?.data
        } catch {
            print("❌ SCAN_CARD_FAILED: \(error)")
            return nil
        }
    }

    /// Visiting-card OCR for the Form Builder's `card_scan` field. Same single-shot
    /// vision helper as `scanCard`, but hits the auth-only `/forms/scan-card` route
    /// so a rep filling a survey (who may not have the CRM module) can still scan.
    func scanCardForForm(imageBase64: String) async -> CardScanResponse? {
        do {
            let payload: [String: Any] = [
                "image_base64": imageBase64,
                "media_type": "image/jpeg"
            ]
            let body = try? JSONSerialization.data(withJSONObject: payload)
            let res: ApiResponse<CardScanResponse>? = try await performRequest(
                "/forms/scan-card",
                method: "POST",
                body: body
            )
            guard res?.success == true else { return nil }
            return res?.data
        } catch {
            print("❌ FORM_SCAN_CARD_FAILED: \(error)")
            return nil
        }
    }

    // MARK: - Conversation Intelligence (Record call)
    //
    // Consent-gated call recording + AI analysis. The RecordCallView drives:
    //   1. createConversation     -> reserves a row + Supabase signed upload URL
    //   2. uploadAudio            -> raw PUT of the .m4a bytes to that signed URL
    //                                (NO app Authorization header — the URL is
    //                                pre-signed and carries its own token)
    //   3. processConversation    -> start transcription + insight generation
    //   4. getConversation        -> poll until status == complete | failed
    //   5. listLeadConversations  -> the lead-detail Conversations list
    // Gated behind the `crm_conversation_intel` module (ClientFeatures).

    /// POST /crm/leads/{id}/conversations — records consent and reserves the
    /// signed upload URL. Consent is mandatory, so it is always sent `true`
    /// (the UI blocks recording until the rep confirms it). Returns nil on any
    /// failure so the flow surfaces a retry.
    func createConversation(leadId: String, consentMethod: String = "in_app", durationSeconds: Int) async -> CreateConversationResponse? {
        do {
            let payload: [String: Any] = [
                "consent": true,
                "consent_method": consentMethod,
                "duration_seconds": durationSeconds,
                "ext": "m4a",
                "language": "unknown"
            ]
            let body = try? JSONSerialization.data(withJSONObject: payload)
            let res: ApiResponse<CreateConversationResponse>? = try await performRequest(
                "/crm/leads/\(leadId)/conversations",
                method: "POST",
                body: body
            )
            guard res?.success == true else { return nil }
            return res?.data
        } catch {
            print("❌ CREATE_CONVERSATION_FAILED: \(error)")
            return nil
        }
    }

    /// Raw PUT of the recorded audio to the Supabase signed upload URL. This
    /// deliberately does NOT go through `performRequest`: the URL is pre-signed
    /// and attaching the app's Bearer token would break the signature. Returns
    /// true on any 2xx.
    func uploadAudio(to uploadUrl: String, fileURL: URL) async -> Bool {
        guard let url = URL(string: uploadUrl) else {
            print("❌ UPLOAD_AUDIO_FAILED: invalid upload URL")
            return false
        }
        do {
            let data = try Data(contentsOf: fileURL)
            var req = URLRequest(url: url)
            req.httpMethod = "PUT"
            req.timeoutInterval = 60
            req.setValue("audio/m4a", forHTTPHeaderField: "Content-Type")
            let (_, response) = try await URLSession.shared.upload(for: req, from: data)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            let ok = (200..<300).contains(code)
            print(ok ? "✅ [Conversation] audio uploaded (HTTP \(code))"
                     : "⚠️ [Conversation] upload rejected (HTTP \(code))")
            return ok
        } catch {
            print("❌ UPLOAD_AUDIO_FAILED: \(error)")
            return false
        }
    }

    /// POST /crm/conversations/{id}/process — start transcription + analysis.
    func processConversation(id: String) async -> Bool {
        do {
            let res: ApiResponse<ConversationProcessResponse>? = try await performRequest(
                "/crm/conversations/\(id)/process",
                method: "POST"
            )
            return res?.success ?? false
        } catch {
            print("❌ PROCESS_CONVERSATION_FAILED: \(error)")
            return false
        }
    }

    /// GET /crm/conversations/{id} — the full record. Poll this every ~5s until
    /// `isComplete` / `isFailed`.
    func getConversation(id: String) async -> ConversationDetail? {
        do {
            let res: ApiResponse<ConversationDetail>? = try await performRequest(
                "/crm/conversations/\(id)"
            )
            return res?.data
        } catch {
            print("❌ GET_CONVERSATION_FAILED: \(error)")
            return nil
        }
    }

    /// GET /crm/leads/{id}/conversations — summary rows for the lead-detail list.
    func listLeadConversations(leadId: String) async -> [ConversationSummary] {
        do {
            let res: ApiResponse<[ConversationSummary]>? = try await performRequest(
                "/crm/leads/\(leadId)/conversations"
            )
            return res?.data ?? []
        } catch {
            print("❌ LIST_LEAD_CONVERSATIONS_FAILED: \(error)")
            return []
        }
    }

    // MARK: - Leave Management + Attendance Regularization
    //
    // All endpoints live under /leave (bearer auth) and use the shared
    // ApiResponse<T> envelope. Read helpers return [] on failure so the UI
    // renders an empty state; write helpers return a (Bool, String?) tuple so
    // the caller can surface the backend's error message (e.g. quota exceeded,
    // 403 for a non-manager hitting a manager route).

    /// GET /leave/types — the org's configured leave categories.
    func fetchLeaveTypes() async -> [LeaveType] {
        do {
            let res: ApiResponse<[LeaveType]>? = try await performRequest("/leave/types")
            return res?.data ?? []
        } catch {
            print("❌ FETCH_LEAVE_TYPES_FAILED: \(error)")
            return []
        }
    }

    /// GET /leave/balances?year= — the rep's per-type balances. `year` defaults
    /// to the current calendar year when nil.
    func fetchLeaveBalances(year: Int? = nil) async -> [LeaveBalance] {
        do {
            let y = year ?? Calendar.current.component(.year, from: Date())
            let res: ApiResponse<[LeaveBalance]>? = try await performRequest(
                "/leave/balances",
                queryItems: [URLQueryItem(name: "year", value: String(y))]
            )
            return res?.data ?? []
        } catch {
            print("❌ FETCH_LEAVE_BALANCES_FAILED: \(error)")
            return []
        }
    }

    /// GET /leave/requests — the signed-in rep's own leave requests.
    func fetchMyLeaveRequests() async -> [LeaveRequest] {
        do {
            let res: ApiResponse<[LeaveRequest]>? = try await performRequest("/leave/requests")
            return res?.data ?? []
        } catch {
            print("❌ FETCH_MY_LEAVE_REQUESTS_FAILED: \(error)")
            return []
        }
    }

    /// POST /leave/requests — apply for leave. Dates are "YYYY-MM-DD". Returns
    /// (success, message) so the form can show the backend's error verbatim.
    func applyLeave(
        leaveTypeId: String,
        fromDate: String,
        toDate: String,
        halfDayStart: Bool? = nil,
        halfDayEnd: Bool? = nil,
        reason: String? = nil,
        contactNumber: String? = nil,
        attachmentUrl: String? = nil
    ) async -> (Bool, String?) {
        do {
            var payload: [String: Any] = [
                "leave_type_id": leaveTypeId,
                "from_date": fromDate,
                "to_date": toDate
            ]
            if let halfDayStart = halfDayStart { payload["half_day_start"] = halfDayStart }
            if let halfDayEnd = halfDayEnd { payload["half_day_end"] = halfDayEnd }
            if let reason = reason, !reason.isEmpty { payload["reason"] = reason }
            if let contactNumber = contactNumber, !contactNumber.isEmpty { payload["contact_number"] = contactNumber }
            if let attachmentUrl = attachmentUrl, !attachmentUrl.isEmpty { payload["attachment_url"] = attachmentUrl }
            let body = try? JSONSerialization.data(withJSONObject: payload)
            let res: ApiResponse<LeaveRequest>? = try await performRequest(
                "/leave/requests",
                method: "POST",
                body: body
            )
            let ok = res?.success ?? false
            return (ok, ok ? nil : (res?.error ?? res?.message))
        } catch {
            print("❌ APPLY_LEAVE_FAILED: \(error)")
            return (false, error.localizedDescription)
        }
    }

    /// PATCH /leave/requests/{id}/cancel — withdraw a pending request.
    func cancelLeaveRequest(id: String) async -> Bool {
        do {
            let res: ApiResponse<LeaveRequest>? = try await performRequest(
                "/leave/requests/\(id)/cancel",
                method: "PATCH"
            )
            return res?.success ?? false
        } catch {
            print("❌ CANCEL_LEAVE_FAILED: \(error)")
            return false
        }
    }

    /// GET /leave/requests/pending — leave requests awaiting the manager's
    /// decision. Returns [] (and logs) if the backend 403s a non-manager.
    func fetchPendingLeaveRequests() async -> [LeaveRequest] {
        do {
            let res: ApiResponse<[LeaveRequest]>? = try await performRequest("/leave/requests/pending")
            return res?.data ?? []
        } catch {
            print("❌ FETCH_PENDING_LEAVE_FAILED: \(error)")
            return []
        }
    }

    /// PATCH /leave/requests/{id}/decision — approve or reject a request.
    func decideLeaveRequest(id: String, decision: String, note: String? = nil) async -> Bool {
        do {
            var payload: [String: Any] = ["decision": decision]
            if let note = note, !note.isEmpty { payload["note"] = note }
            let body = try? JSONSerialization.data(withJSONObject: payload)
            let res: ApiResponse<LeaveRequest>? = try await performRequest(
                "/leave/requests/\(id)/decision",
                method: "PATCH",
                body: body
            )
            return res?.success ?? false
        } catch {
            print("❌ DECIDE_LEAVE_FAILED: \(error)")
            return false
        }
    }

    /// POST /leave/regularizations — raise an attendance regularization.
    /// `attDate` is "YYYY-MM-DD"; requested times are ISO-8601. Returns
    /// (success, message).
    func createRegularization(
        attDate: String,
        type: String,
        requestedCheckinAt: String? = nil,
        requestedCheckoutAt: String? = nil,
        reason: String? = nil
    ) async -> (Bool, String?) {
        do {
            var payload: [String: Any] = [
                "att_date": attDate,
                "type": type
            ]
            if let requestedCheckinAt = requestedCheckinAt { payload["requested_checkin_at"] = requestedCheckinAt }
            if let requestedCheckoutAt = requestedCheckoutAt { payload["requested_checkout_at"] = requestedCheckoutAt }
            if let reason = reason, !reason.isEmpty { payload["reason"] = reason }
            let body = try? JSONSerialization.data(withJSONObject: payload)
            let res: ApiResponse<Regularization>? = try await performRequest(
                "/leave/regularizations",
                method: "POST",
                body: body
            )
            let ok = res?.success ?? false
            return (ok, ok ? nil : (res?.error ?? res?.message))
        } catch {
            print("❌ CREATE_REGULARIZATION_FAILED: \(error)")
            return (false, error.localizedDescription)
        }
    }

    /// GET /leave/regularizations — the rep's own regularization requests.
    func fetchMyRegularizations() async -> [Regularization] {
        do {
            let res: ApiResponse<[Regularization]>? = try await performRequest("/leave/regularizations")
            return res?.data ?? []
        } catch {
            print("❌ FETCH_MY_REGULARIZATIONS_FAILED: \(error)")
            return []
        }
    }

    /// GET /leave/regularizations/pending — regularizations awaiting the
    /// manager's decision.
    func fetchPendingRegularizations() async -> [Regularization] {
        do {
            let res: ApiResponse<[Regularization]>? = try await performRequest("/leave/regularizations/pending")
            return res?.data ?? []
        } catch {
            print("❌ FETCH_PENDING_REGULARIZATIONS_FAILED: \(error)")
            return []
        }
    }

    /// PATCH /leave/regularizations/{id}/decision — approve or reject.
    func decideRegularization(id: String, decision: String, note: String? = nil) async -> Bool {
        do {
            var payload: [String: Any] = ["decision": decision]
            if let note = note, !note.isEmpty { payload["note"] = note }
            let body = try? JSONSerialization.data(withJSONObject: payload)
            let res: ApiResponse<Regularization>? = try await performRequest(
                "/leave/regularizations/\(id)/decision",
                method: "PATCH",
                body: body
            )
            return res?.success ?? false
        } catch {
            print("❌ DECIDE_REGULARIZATION_FAILED: \(error)")
            return false
        }
    }

    /// Silently swap the stored access token for a fresh one using the
    /// long-lived refresh token. Returns true on success. Serialised via
    /// `refreshLock` so a burst of concurrent 401s only triggers one POST
    /// to `/auth/refresh`.
    private static let refreshLock = NSLock()
    private static var refreshInFlight: Task<Bool, Never>?

    /// Clean teardown for an unrecoverable/dead session — the refresh token was
    /// rejected (revoked / expired / rotated) or is absent. Mirrors the
    /// DEVICE_REPLACED path so the user is routed back to Login with a friendly
    /// explainer instead of being stranded on cached screens that all 401
    /// (the "Session expired on every action" symptom). No-op in demo mode and
    /// idempotent — logout() empties the token, so a coalesced/duplicate call
    /// is harmless. Only ever called on a DEFINITIVE rejection (4xx / no token),
    /// never on a transient network / 5xx failure, so an offline blip can't sign
    /// the user out.
    private func endDeadSession() async {
        if Session.isDemoMode { return }
        if Session.sharedToken.isEmpty { return }
        // A read-only "View as User" session uses a short-lived minted token with
        // no refresh token. When it dies, return to the master's own session
        // instead of signing out (which would lose the master too).
        if await ImpersonationManager.shared.returnToMasterIfImpersonating() { return }
        await MainActor.run {
            KiniAppState.shared.sessionKickedMsg = "Your session has expired. Please sign in again."
            KiniAppState.shared.logout()
        }
    }

    /// When the last successful refresh finished. A caller that 401s on the OLD access token just after that point
    /// replays with the current one instead of rotating the refresh token again (see AuthRefreshPolicy).
    private static var lastRefreshSuccessAt: Date?

    func refreshAccessToken() async -> Bool {
        let saved = Session.refreshToken
        guard !saved.isEmpty else {
            // No refresh token to recover with — a real (non-demo) authenticated
            // request that 401s with no way to refresh has a dead session.
            await endDeadSession()
            return false
        }

        // Coalesce — if another caller already kicked off a refresh, await
        // its result instead of issuing a second POST.
        Self.refreshLock.lock()
        if let inflight = Self.refreshInFlight {
            Self.refreshLock.unlock()
            return await inflight.value
        }
        // A refresh finished a moment ago: this caller's request carried the token it replaced. The current access
        // token is already good — do not rotate the refresh token a second time.
        if AuthRefreshPolicy.shouldReuseRecentRefresh(lastSuccess: Self.lastRefreshSuccessAt) {
            Self.refreshLock.unlock()
            return true
        }
        let task = Task<Bool, Never> {
            defer {
                Self.refreshLock.lock()
                Self.refreshInFlight = nil
                Self.refreshLock.unlock()
            }
            guard let url = URL(string: "\(baseURL)/auth/refresh") else { return false }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.timeoutInterval = 15
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            // Refresh tokens are minted per-project; target the same project
            // this session logged into so the token verifies.
            if let proj = Session.project, !proj.isEmpty {
                req.setValue(proj, forHTTPHeaderField: "X-Kinematic-Project")
            }
            req.httpBody = try? JSONEncoder().encode(["refresh_token": saved])

            // The server rotates the refresh token the moment it answers. If iOS suspends the app between the server
            // answering and us storing the new token, the next refresh would present a token the server has already
            // used and revoke the whole session. A background task keeps the app running long enough to finish.
            let bgTask = await MainActor.run {
                UIApplication.shared.beginBackgroundTask(withName: "auth-refresh", expirationHandler: nil)
            }
            defer {
                if bgTask != .invalid { Task { @MainActor in UIApplication.shared.endBackgroundTask(bgTask) } }
            }

            do {
                let (data, response) = try await URLSession.shared.data(for: req)
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                switch AuthRefreshPolicy.outcome(status: code, body: data) {
                case .rejected:
                    // 400 / 401: the refresh token itself was rejected (revoked / expired / already used) -> dead
                    // session, tear down and route to Login. This is the ONLY outcome that signs the user out.
                    print("🚩 REFRESH_REJECTED: status \(code)")
                    // Only if it is still the session we refreshed for (a new login may have replaced it meanwhile).
                    if Session.refreshToken == saved { await self.endDeadSession() }
                    return false
                case .transient:
                    // 429 / 403 / 5xx / unreadable reply: we could not find out. Keep the session; the next
                    // request tries again.
                    print("🚩 REFRESH_FAILED (transient): status \(code)")
                    return false
                case .refreshed(let newAccess, let newRefresh):
                    // Signed out while we were on the wire: do not resurrect the session.
                    guard Session.refreshToken == saved else { return false }
                    // Refresh token first: it is the one that cannot be recovered if lost.
                    if let newRefresh { Session.refreshToken = newRefresh }
                    Session.sharedToken = newAccess
                    Self.refreshLock.lock()
                    Self.lastRefreshSuccessAt = Date()
                    Self.refreshLock.unlock()
                    print("✅ REFRESH_OK")
                    return true
                }
            } catch {
                // Offline / timeout / cancelled: not proof the session is dead.
                print("🚩 REFRESH_ERROR: \(error.localizedDescription)")
                return false
            }
        }
        Self.refreshInFlight = task
        Self.refreshLock.unlock()
        return await task.value
    }

    // --- New Deep Diagnostic Helper ---
    private func performRequest<T: Codable>(
        _ path: String,
        method: String = "GET",
        body: Data? = nil,
        queryItems: [URLQueryItem]? = nil,
        idempotencyKey: String? = nil,
        // Optional — receives the HTTP status of the response (see HTTPStatusBox).
        statusBox: HTTPStatusBox? = nil,
        // Internal — set on the recursive retry after a silent refresh so
        // we never spin in an infinite refresh loop.
        _retryingAfterRefresh: Bool = false
    ) async throws -> ApiResponse<T>? {
        // Read-only "View as User" session: refuse writes locally (the backend
        // also 403s them) so the master gets a clean message, not a server error.
        // /auth/* stays allowed (logout, refresh, me, impersonate view-switch).
        if ImpersonationState.readOnly,
           ["POST", "PUT", "PATCH", "DELETE"].contains(method.uppercased()),
           !path.hasPrefix("/auth/") {
            throw NSError(domain: "ReadOnly", code: 403, userInfo: [NSLocalizedDescriptionKey: "You're viewing as another user (read-only). You can't make changes in this mode."])
        }
        var urlComponents = URLComponents(string: "\(baseURL)\(path)")
        if let queryItems = queryItems {
            urlComponents?.queryItems = queryItems
        }

        guard let url = urlComponents?.url else {
            print("🚩 ERROR: Invalid URL for path \(path)")
            return nil
        }

        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 15.0 // Prevent hangs
        req.setValue("Bearer \(Session.sharedToken)", forHTTPHeaderField: "Authorization")
        // Single-device-login + platform headers. Backend uses
        // X-Kinematic-Platform to decide whether to enforce session
        // checking; mismatch on X-Session-Id returns 401 DEVICE_REPLACED.
        // Device-* headers populate the kicked-device toast on the
        // OTHER device ("signed in on iPhone15,3 · iOS 17.4").
        req.setValue("ios", forHTTPHeaderField: "X-Kinematic-Platform")
        req.setValue(UIDevice.current.modelName, forHTTPHeaderField: "X-Device-Model")
        req.setValue("Apple", forHTTPHeaderField: "X-Device-Brand")
        req.setValue(UIDevice.current.systemVersion, forHTTPHeaderField: "X-OS-Version")
        if let sid = Session.sessionId, !sid.isEmpty {
            req.setValue(sid, forHTTPHeaderField: "X-Session-Id")
        }
        // Multi-project routing — echo the project resolved from the user's
        // email at login so the backend authenticates + queries the right
        // Supabase project. Absent for Tata (default), so default traffic is
        // byte-for-byte unchanged.
        if let proj = Session.project, !proj.isEmpty {
            req.setValue(proj, forHTTPHeaderField: "X-Kinematic-Project")
        }

        // --- PROD SYNC: Inject X-Org-Id if available ---
        if let orgId = Session.currentUser?.orgId {
            req.setValue(orgId, forHTTPHeaderField: "X-Org-Id")
        }
        if let key = idempotencyKey {
            req.setValue(key, forHTTPHeaderField: "Idempotency-Key")
        }

        if let body = body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = body
        }

        print("🚀 API_START: \(method) \(url.absoluteString)")
        if let orgId = req.value(forHTTPHeaderField: "X-Org-Id") {
            print("🔑 ORG_ID: \(orgId)")
        }

        let (data, response) = try await URLSession.shared.data(for: req)

        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        statusBox?.status = statusCode
        print("📡 API_END: Status \(statusCode) for \(path)")


        // Session resilience:
        //   On 401 we silently refresh the access token using the long-lived
        //   refresh token and replay the request once. The user never gets
        //   kicked out unless they explicitly hit Sign Out OR the refresh
        //   token itself is rejected (revoked / 30d-stale). Only in that
        //   final case do we set `needsReAuth` so the UI can offer a
        //   gentle re-login — we no longer wipe the local session
        //   automatically.
        if statusCode == 401 {
            // Single-device-login: if the body carries DEVICE_REPLACED,
            // this device's session UUID is stale because the SAME user
            // logged in on another device. Refreshing the access token
            // would NOT help (the session_id mismatch survives token
            // rotation), so skip the refresh path and force-logout
            // immediately with a friendly explainer.
            let bodyStr = String(data: data, encoding: .utf8) ?? ""
            if bodyStr.contains("DEVICE_REPLACED") {
                // Extract the human-readable device label from the JSON
                // body ("device":"Realme 12 Pro · Android 14"). Plain
                // string-splitting instead of NSRegularExpression because
                // we only need this one shape and the body is small
                // enough that O(n) scanning is trivial.
                let deviceLabel: String? = {
                    let needle = "\"device\""
                    guard let keyRange = bodyStr.range(of: needle) else { return nil }
                    let after = bodyStr[keyRange.upperBound...]
                    guard let openQuote = after.range(of: "\"") else { return nil }
                    let valueStart = openQuote.upperBound
                    guard let closeQuote = after.range(of: "\"", range: valueStart..<after.endIndex) else { return nil }
                    return String(after[valueStart..<closeQuote.lowerBound])
                }()
                await MainActor.run {
                    let label = deviceLabel ?? "another device"
                    KiniAppState.shared.sessionKickedMsg = "Your account was signed in on \(label). This device has been signed out."
                    KiniAppState.shared.logout()
                }
                return nil
            }
            if !_retryingAfterRefresh {
                print("⚠️ AUTH_ERROR: 401 on \(path). Attempting silent refresh.")
                let refreshed = await refreshAccessToken()
                if refreshed {
                    Session.unauthorizedHits = 0
                    return try await performRequest(
                        path, method: method, body: body,
                        queryItems: queryItems, idempotencyKey: idempotencyKey,
                        statusBox: statusBox,
                        _retryingAfterRefresh: true
                    )
                }
            }
            // Refresh failed (or this IS the retry hitting 401 again).
            // Surface a flag the UI can prompt on, but DO NOT auto-logout.
            Session.unauthorizedHits += 1
            await MainActor.run { KiniAppState.shared.needsReAuth = true }
        } else if statusCode >= 200 && statusCode < 400 {
            // Reset the counter on any successful response so a re-login
            // (or token refresh on the backend) resumes normal behaviour.
            if Session.unauthorizedHits > 0 { Session.unauthorizedHits = 0 }
            if KiniAppState.shared.needsReAuth {
                await MainActor.run { KiniAppState.shared.needsReAuth = false }
            }
        }
        
        do {
            let decoder = JSONDecoder()
            let result = try decoder.decode(ApiResponse<T>.self, from: data)
            if !result.success {
                print("🚨 API_LOGIC_ERROR: \(result.error ?? result.message ?? "Unknown error")")
            }
            return result
        } catch {
            if let rawJson = String(data: data, encoding: .utf8) {
                print("❌ DECODE_ERROR at \(path): \(error)")
                print("📦 RAW_JSON: \(rawJson)")
            }
            throw error
        }
    }
    
    func getFormTemplates(activityId: String) async -> FormTemplate? {
        print("LOADING_TEMPLATE_FOR_ACTIVITY: \(activityId)")

        guard !activityId.isEmpty else { return nil }

        do {
            let res: ApiResponse<[FormTemplate]>? = try await performRequest(
                "/forms/templates",
                queryItems: [URLQueryItem(name: "activity_id", value: activityId)]
            )
            return res?.data?.first
        } catch {
            print("⚠️ FETCH_TEMPLATES_FAILED: \(error)")
            return nil
        }
    }

    /// Every published form template for the org (no activity filter). Backs the
    /// ByteBack ad-hoc form picker (➕): reps pick any form and fill it without an
    /// assigned outlet / activity. Returns [] on any failure so the picker can
    /// render an empty state instead of crashing.
    func getAllFormTemplates() async -> [FormTemplate] {
        do {
            let res: ApiResponse<[FormTemplate]>? = try await performRequest(
                "/forms/templates",
                queryItems: [URLQueryItem(name: "is_active", value: "true")]
            )
            return res?.data ?? []
        } catch {
            print("⚠️ FETCH_ALL_TEMPLATES_FAILED: \(error)")
            return []
        }
    }

    func submitForm(request: FormSubmissionRequest) async -> FormSubmitOutcome {
        do {
            let body = try? JSONEncoder().encode(request)
            // Backend returns the full submission object (mixed types: strings, ints, booleans, dates)
            // Use a flexible decode type that won't fail on type mismatches
            let res: ApiResponse<AnyCodableValue>? = try await performRequest(
                "/forms/submit",
                method: "POST",
                body: body
            )
            if res?.success == true { return .success }
            // Server backstop: strict tenants reject a location-less submission
            // with details.code == "LOCATION_REQUIRED" — same gate as check-in.
            if res?.details?.code == "LOCATION_REQUIRED" { return .locationRequired }
            return .failed
        } catch let urlError as URLError where [
            .notConnectedToInternet, .timedOut, .cannotConnectToHost,
            .networkConnectionLost, .dataNotAllowed,
        ].contains(urlError.code) {
            // OFFLINE: persist the submission for replay. Any captured photos are
            // already `kinematic-offline://image-…` placeholders (see
            // ActivitySubmissionView) which the queue uploads + rewrites on
            // replay before POSTing. Encode → dict so the queue stores it verbatim.
            if let body = try? JSONEncoder().encode(request),
               let dict = try? JSONSerialization.jsonObject(with: body) as? [String: Any] {
                await MainActor.run {
                    OfflineMutationQueue.shared.enqueue(
                        method: "POST",
                        path: "/api/v1/forms/submit",
                        body: dict,
                        displayLabel: "Form · \(request.outletName ?? "submission")",
                        clientId: Session.currentUser?.clientId,
                        lastError: urlError.localizedDescription
                    )
                }
                return .success // optimistic — queued, will sync when back online
            }
            print("❌ SUBMIT_FORM_OFFLINE_ENCODE_FAILED")
            return .failed
        } catch {
            print("❌ SUBMIT_FORM_ERROR: \(error)")
            return .failed
        }
    }

    // --- MY FORM SUBMISSIONS (field executive: view / edit / export own filled forms) ---

    /// The signed-in rep's OWN submitted forms, newest first (`GET /forms/submissions`). One page at a time.
    /// Pass `templateId` to list a single form's reports (what "My Reports" does once a category is opened).
    /// Returns nil on any failure so the list can show an error state instead of crashing.
    func getMyFormSubmissions(page: Int = 1, limit: Int = 20, templateId: String? = nil) async -> FormSubmissionPage? {
        do {
            var items = [
                URLQueryItem(name: "page", value: String(max(1, page))),
                URLQueryItem(name: "limit", value: String(max(1, limit))),
            ]
            if let templateId = templateId, !templateId.isEmpty {
                items.append(URLQueryItem(name: "template_id", value: templateId))
            }
            let res: ApiResponse<FormSubmissionPage>? = try await performRequest("/forms/submissions", queryItems: items)
            return res?.data
        } catch {
            print("⚠️ FETCH_MY_SUBMISSIONS_FAILED: \(error)")
            return nil
        }
    }

    /// The rep's own submissions folded by form (`GET /forms/submissions/groups`) — the categories
    /// "My Reports" opens on. Nil on any failure, so the view falls back to the flat list.
    func getMyFormSubmissionGroups() async -> FormSubmissionGroupsPayload? {
        do {
            let res: ApiResponse<FormSubmissionGroupsPayload>? = try await performRequest("/forms/submissions/groups")
            return res?.data
        } catch {
            print("⚠️ FETCH_MY_SUBMISSION_GROUPS_FAILED: \(error)")
            return nil
        }
    }

    /// One submission with its answers + signed photos (`GET /forms/submissions/:id`). Nil on any failure.
    func getFormSubmission(id: String) async -> FormSubmissionDetail? {
        guard !id.isEmpty else { return nil }
        do {
            let res: ApiResponse<FormSubmissionDetail>? = try await performRequest("/forms/submissions/\(id)")
            return res?.data
        } catch {
            print("⚠️ FETCH_SUBMISSION_FAILED: \(error)")
            return nil
        }
    }

    /// The self-contained export of one submission (`GET /forms/submissions/:id/export`) — ref no, title,
    /// submitter, every answer, and 7-day signed photo URLs. Nil on any failure.
    func exportFormSubmission(id: String) async -> FormSubmissionExport? {
        guard !id.isEmpty else { return nil }
        do {
            let res: ApiResponse<FormSubmissionExport>? = try await performRequest("/forms/submissions/\(id)/export")
            return res?.data
        } catch {
            print("⚠️ EXPORT_SUBMISSION_FAILED: \(error)")
            return nil
        }
    }

    /// Edit the rep's OWN submission — text answers, outlet, address (`PATCH /forms/submissions/:id`). Returns
    /// the refreshed detail on success, nil otherwise (read-only "view as user" and non-owners 403).
    func updateFormSubmission(id: String, _ edit: FormSubmissionEditRequest) async -> FormSubmissionDetail? {
        guard !id.isEmpty, !edit.isEmpty else { return nil }
        do {
            let body = try? JSONEncoder().encode(edit)
            let res: ApiResponse<FormSubmissionDetail>? = try await performRequest(
                "/forms/submissions/\(id)", method: "PATCH", body: body
            )
            return (res?.success == true) ? res?.data : nil
        } catch {
            print("❌ UPDATE_SUBMISSION_FAILED: \(error)")
            return nil
        }
    }

    // --- BROADCAST ---
    func getBroadcastHistory() async -> [BroadcastQuestion] {
        do {
            let res: ApiResponse<[BroadcastQuestion]>? = try await performRequest("/analytics/broadcasts")
            return res?.data ?? []
        } catch {
            return []
        }
    }
    
    func sendBroadcastAnswer(id: String, selectedIndex: Int) async -> Bool {
        do {
            let payload = SubmitAnswerRequest(selected: selectedIndex)
            let body = try? JSONEncoder().encode(payload)
            let res: ApiResponse<[String: String]>? = try await performRequest(
                "/analytics/broadcasts/\(id)/answer",
                method: "POST",
                body: body
            )
            return res?.success ?? false
        } catch {
            return false
        }
    }

    /// Fire an emergency SOS. POSTs the rep's location to /api/v1/sos/trigger,
    /// which notifies their supervisor + city managers + admins. Mirrors the
    /// Android `triggerSOS`. Returns true when the alert was accepted.
    func triggerSOS(latitude: Double, longitude: Double) async -> Bool {
        struct Body: Codable { let latitude: Double; let longitude: Double }
        struct SOSResult: Codable { let id: String?; let status: String? }
        do {
            let body = try? JSONEncoder().encode(Body(latitude: latitude, longitude: longitude))
            let res: ApiResponse<SOSResult>? = try await performRequest("/sos/trigger", method: "POST", body: body)
            return res?.success ?? false
        } catch {
            return false
        }
    }

    // --- LEARNING HUB ---
    func getLearningMaterials() async -> [LearningMaterial] {
        do {
            let res: ApiResponse<[LearningMaterial]>? = try await performRequest("/analytics/learning")
            return res?.data ?? []
        } catch {
            return []
        }
    }

    /// Re-pull `/auth/me` and overwrite the cached `Session.currentUser` so
    /// entitlement-driven UI gating (CRM-only mode, FF tabs, etc.) reflects
    /// the latest server-side SKU state. Critical for users whose session was
    /// stored before `enabled_modules` / `enabled_packages` rolled out — those
    /// stale rows have empty arrays which the User model treats as a "legacy
    /// session" (i.e. full access), so a CRM-only client like Hemanth was
    /// seeing Field Force tabs until this refresh ran.
    @discardableResult
    func refreshMe() async -> User? {
        guard !Session.sharedToken.isEmpty else { return nil }
        do {
            let res: ApiResponse<User>? = try await performRequest("/auth/me")
            guard let user = res?.data else { return nil }
            await MainActor.run { Session.currentUser = user }
            return user
        } catch {
            print("🚩 refreshMe failed: \(error.localizedDescription)")
            return nil
        }
    }

    // MARK: - Master-admin "View as User" (read-only impersonation)

    /// Search users across every tenant for the master-admin picker. The backend
    /// gates this to the master caller (s@kinematicapp.com); a non-master → 403 → [].
    func impersonateSearch(_ q: String) async -> [ImpersonateSearchUser] {
        guard !Session.sharedToken.isEmpty else { return [] }
        let items = [URLQueryItem(name: "q", value: q), URLQueryItem(name: "limit", value: "25")]
        do {
            let res: ApiResponse<[ImpersonateSearchUser]>? = try await performRequest("/auth/impersonate/search", queryItems: items)
            return res?.data ?? []
        } catch {
            return []
        }
    }

    /// Mint a READ-ONLY (`ro:true`) session token for `userId` in `project`.
    /// The returned token's identity IS the target; the backend forces
    /// is_read_only so every write 403s.
    func impersonateStart(userId: String, project: String?) async throws -> ImpersonateStartData {
        struct Body: Encodable { let user_id: String; let project: String? }
        let body = try JSONEncoder().encode(Body(user_id: userId, project: project))
        let res: ApiResponse<ImpersonateStartData>? = try await performRequest("/auth/impersonate/start", method: "POST", body: body)
        guard let data = res?.data else {
            throw NSError(domain: "Impersonate", code: 0, userInfo: [NSLocalizedDescriptionKey: "No session token returned."])
        }
        return data
    }

    /// Self-profile patch. Backend allow-list (auth.controller.ts) is
    /// avatar_url + name today; pass nil to skip a field. Returns true
    /// when the server accepted the update so the caller can decide
    /// whether to mirror the change optimistically.
    func patchMyProfile(avatarUrl: String? = nil, name: String? = nil) async -> Bool {
        guard !Session.sharedToken.isEmpty else { return false }
        struct Body: Encodable {
            let avatar_url: String?
            let name: String?
        }
        let body = try? JSONEncoder().encode(Body(avatar_url: avatarUrl, name: name))
        do {
            // Only `success` matters here. The reply is just the few columns
            // that were selected back, so decode it leniently rather than as a
            // full `User` (a missing field there would turn a saved change into
            // a reported failure).
            let res: ApiResponse<AnyCodableValue>? = try await performRequest(
                "/auth/me",
                method: "PATCH",
                body: body
            )
            return res?.success ?? false
        } catch {
            print("🚩 patchMyProfile failed: \(error.localizedDescription)")
            return false
        }
    }

    /// Remove the profile picture. `patchMyProfile(avatarUrl: nil)` can't do
    /// this — the synthesized encoder OMITS nil optionals, so no key reaches the
    /// server. Backend `updateMe` clears `avatar_url` only when the key is
    /// present with an explicit JSON null (an empty string is ignored), so build
    /// the body by hand.
    func clearMyAvatar() async -> Bool {
        guard !Session.sharedToken.isEmpty else { return false }
        let payload: [String: Any] = ["avatar_url": NSNull()]
        let body = try? JSONSerialization.data(withJSONObject: payload)
        do {
            let res: ApiResponse<AnyCodableValue>? = try await performRequest(
                "/auth/me",
                method: "PATCH",
                body: body
            )
            return res?.success ?? false
        } catch {
            print("🚩 clearMyAvatar failed: \(error.localizedDescription)")
            return false
        }
    }

    /// Authenticated password change — powers the forced "set a new password
    /// on first login" screen. On success the backend clears
    /// must_change_password; the caller should refreshMe() to pick that up.
    /// Sends ONLY `new_password`: the server accepts that solely while the
    /// account is flagged must_change_password. A voluntary change from
    /// Settings goes through `changePassword(current:new:)` instead.
    func changePassword(newPassword: String) async -> (Bool, String?) {
        await postChangePassword(currentPassword: nil, newPassword: newPassword)
    }

    /// Voluntary password change (Settings → Change password). Sends
    /// `current_password` too; the server verifies it before touching anything.
    /// On failure the second tuple element is the server's own human-readable
    /// reason (wrong current password, same password, policy rejection, too
    /// many attempts) — show it as-is.
    func changePassword(current: String, new newPassword: String) async -> (Bool, String?) {
        guard !current.isEmpty else { return (false, "Enter your current password.") }
        return await postChangePassword(currentPassword: current, newPassword: newPassword)
    }

    /// Shared POST /auth/change-password for both flows above. `currentPassword`
    /// nil = the forced first-login body (`new_password` only). Failures are
    /// HTTP 400 `{success:false, error:"…", code:"…"}` (429 TOO_MANY_REQUESTS
    /// when retried too often); performRequest decodes those into the envelope,
    /// so `res.error` carries the text the user should see.
    private func postChangePassword(currentPassword: String?, newPassword: String) async -> (Bool, String?) {
        guard !Session.sharedToken.isEmpty else { return (false, "You're not signed in.") }
        if let problem = PasswordPolicy.newPasswordProblem(newPassword) { return (false, problem) }
        // Codable (not just Decodable): performRequest/ApiResponse are generic
        // over `T: Codable`, so the envelope's payload type must encode too.
        struct OK: Codable { let ok: Bool? }
        var payload: [String: String] = ["new_password": newPassword]
        if let currentPassword = currentPassword { payload["current_password"] = currentPassword }
        let body = try? JSONEncoder().encode(payload)
        do {
            let res: ApiResponse<OK>? = try await performRequest(
                "/auth/change-password",
                method: "POST",
                body: body
            )
            if res?.success == true { return (true, nil) }
            if let message = res?.error, !message.isEmpty { return (false, message) }
            return (false, "Couldn't update your password. Try again.")
        } catch let urlError as URLError {
            return (false, urlError.localizedDescription)
        } catch {
            // A body that isn't the usual envelope (e.g. a request-validation
            // reply whose `details` is an array) — don't surface a DecodingError.
            return (false, "Couldn't update your password. Try again.")
        }
    }

    /// Self-service password reset — step 1. Backend always returns
    /// 200 with {ok:true} regardless of whether the email is on file
    /// (anti-enumeration), so we just surface "Check your inbox"
    /// after any 2xx and let the user retry with a different address
    /// if they got the wrong one.
    func forgotPassword(email: String) async -> (Bool, String?) {
        guard let url = URL(string: "\(baseURL)/auth/forgot-password") else { return (false, "Invalid URL") }
        let cleaned = email.trimmingCharacters(in: .whitespaces).lowercased()
        guard !cleaned.isEmpty else { return (false, "Enter your email.") }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONEncoder().encode(["email": cleaned])
        do {
            let (_, response) = try await URLSession.shared.data(for: req)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            if (200...299).contains(code) { return (true, nil) }
            return (false, "Couldn't send the reset email. Try again in a minute.")
        } catch {
            return (false, error.localizedDescription)
        }
    }

    /// Self-service password reset — step 2. Backend verifies the
    /// Supabase recovery token, sets the new password, then signs the
    /// user in with the new credentials and returns a fresh session.
    /// We mirror the login save path so the rep lands straight on the
    /// home tab without re-entering credentials.
    func resetPassword(email: String, token: String, newPassword: String) async -> (Bool, String?) {
        guard let url = URL(string: "\(baseURL)/auth/reset-password") else { return (false, "Invalid URL") }
        let cleanedEmail = email.trimmingCharacters(in: .whitespaces).lowercased()
        let cleanedToken = token.trimmingCharacters(in: .whitespaces)
        guard !cleanedEmail.isEmpty, !cleanedToken.isEmpty else {
            return (false, "Reset link is incomplete. Request a fresh one.")
        }
        guard newPassword.count >= 6 else { return (false, "Password must be at least 6 characters.") }

        let payload: [String: String] = [
            "email": cleanedEmail,
            "token": cleanedToken,
            "password": newPassword,
        ]
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // Identify this as a phone, exactly like /auth/login does, so the backend claims the single-device session
        // for it and returns a session_id. Without the platform header the reset signed the phone in with NO session
        // id while users.active_session_id still held an earlier login's (iOS sign-out never calls /auth/logout), and
        // the first request after the reset came back 401 DEVICE_REPLACED — "reset my password, got kicked out".
        req.setValue("ios", forHTTPHeaderField: "X-Kinematic-Platform")
        req.setValue(UIDevice.current.modelName, forHTTPHeaderField: "X-Device-Model")
        req.setValue("Apple", forHTTPHeaderField: "X-Device-Brand")
        req.setValue(UIDevice.current.systemVersion, forHTTPHeaderField: "X-OS-Version")
        req.httpBody = try? JSONEncoder().encode(payload)
        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            if (200...299).contains(code) {
                // Response mirrors /auth/login so we can reuse the same
                // decoder + save sequence, including the session_id the
                // backend now issues for a phone (nil from an older backend
                // — then no enforcement applies to this device).
                if let result = try? JSONDecoder().decode(LoginResponseModel.self, from: data),
                   result.success, let t = result.data?.accessToken {
                    await MainActor.run {
                        Session.sharedToken = t
                        Session.refreshToken = result.data?.refreshToken ?? ""
                        Session.sessionId = result.data?.sessionId
                        Session.sessionStartedAt = Date()
                        Session.currentUser = result.data?.user
                        KiniAppState.shared.clearSessionKickedMsg()
                        KiniAppState.shared.checkAuth()
                    }
                    return (true, nil)
                }
                return (false, "Password updated, but couldn't auto-sign in. Sign in manually.")
            }
            // 4xx — usually expired/used token. Surface the backend
            // error string when we get one.
            if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let msg = json["error"] as? String {
                return (false, msg)
            }
            return (false, "Reset link is invalid or has expired. Request a new one.")
        } catch {
            return (false, error.localizedDescription)
        }
    }

    /// Resolve which Supabase project an account belongs to, from its email,
    /// via the backend's pre-login config lookup (`GET /auth/project-for-email`).
    /// Returns "default" for mobile-number logins, network errors, or unmatched
    /// emails — so Tata (default) behaviour is never altered and a lookup blip
    /// can never block login.
    func resolveProject(for identifier: String) async -> String {
        guard identifier.contains("@"),
              let enc = identifier.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "\(baseURL)/auth/project-for-email?email=\(enc)")
        else { return "default" }
        var req = URLRequest(url: url)
        req.timeoutInterval = 10
        req.setValue("ios", forHTTPHeaderField: "X-Kinematic-Platform")
        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return "default" }
            struct Resp: Codable { let data: Inner?; struct Inner: Codable { let project: String? } }
            let proj = (try? JSONDecoder().decode(Resp.self, from: data))?.data?.project ?? "default"
            return proj.isEmpty ? "default" : proj
        } catch {
            return "default"
        }
    }

    func login(email: String, phone: String?, pass: String) async -> (Bool, String?) {
        guard let url = URL(string: "\(baseURL)/auth/login") else { return (false, "Invalid URL") }
        let identifier = (phone != nil && !phone!.isEmpty) ? phone! : email
        let payload: [String: String] = ["email": identifier, "password": pass]

        // Multi-project routing: resolve which Supabase project this account
        // lives in (from its email) BEFORE authenticating, and persist it so
        // the login request — and every request after it — targets the right
        // project. Mobile-number logins / unmatched emails resolve to "default"
        // (Tata) → no header → unchanged behaviour.
        Session.project = await resolveProject(for: identifier)

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // Stamp platform + device headers so the backend can identify
        // mobile traffic at login and build a friendly device label for
        // the OTHER device's kicked-device toast when this login rotates
        // the session_id.
        req.setValue("ios", forHTTPHeaderField: "X-Kinematic-Platform")
        req.setValue(UIDevice.current.modelName, forHTTPHeaderField: "X-Device-Model")
        req.setValue("Apple", forHTTPHeaderField: "X-Device-Brand")
        req.setValue(UIDevice.current.systemVersion, forHTTPHeaderField: "X-OS-Version")
        if let proj = Session.project, !proj.isEmpty {
            req.setValue(proj, forHTTPHeaderField: "X-Kinematic-Project")
        }
        req.httpBody = try? JSONEncoder().encode(payload)
        
        // SECURITY_AUDIT M-4: the login identifier is PII (email/phone); don't log in release.
        #if DEBUG
        print("🚀 API_LOGIN_START: \(url.absoluteString) for \(identifier)")
        #endif
        
        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            print("📡 API_LOGIN_END: Status \(statusCode)")
            
            do {
                let result = try JSONDecoder().decode(LoginResponseModel.self, from: data)
                if result.success, let t = result.data?.accessToken {
                    await MainActor.run {
                        Session.sharedToken = t
                        // Persist the refresh token so the access token can
                        // be silently swapped when it expires (~1h Supabase
                        // default), keeping the user signed in for the full
                        // refresh-token lifetime (~30d, rolling) without a
                        // re-login prompt.
                        Session.refreshToken = result.data?.refreshToken ?? ""
                        // Single-device-login session UUID — persisted so
                        // every subsequent request can echo it back as
                        // X-Session-Id. Clear any leftover kicked-device
                        // toast from a previous forced logout.
                        Session.sessionId = result.data?.sessionId
                        Session.sessionStartedAt = Date()
                        KiniAppState.shared.clearSessionKickedMsg()
                        Session.currentUser = result.data?.user
                        KiniAppState.shared.checkAuth()
                    }
                    return (true, nil)
                }
                return (false, result.error ?? "Login rejected")
            } catch {
                // SECURITY_AUDIT M-4: the raw login response body can contain
                // access/refresh tokens; never log it in release builds.
                #if DEBUG
                if let rawJson = String(data: data, encoding: .utf8) {
                    print("❌ LOGIN_DECODE_ERROR: \(error)")
                    print("📦 RAW_JSON: \(rawJson)")
                }
                #endif
                return (false, error.localizedDescription)
            }
        } catch {
            return (false, error.localizedDescription)
        }
    }
    
    func uploadImage(image: UIImage, type: String) async -> String? {
        let url = URL(string: "\(baseURL)/upload/\(type)")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(Session.sharedToken)", forHTTPHeaderField: "Authorization")
        if let orgId = Session.currentUser?.orgId { request.setValue(orgId, forHTTPHeaderField: "X-Org-Id") }
        if let proj = Session.project, !proj.isEmpty { request.setValue(proj, forHTTPHeaderField: "X-Kinematic-Project") }

        let boundary = "Boundary-\(UUID().uuidString)"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        
        // Resize + iteratively compress so the upload payload is ~50–150 KB
        // instead of the 1.5–2 MB an iPhone selfie produces. Cuts upload time
        // ~5-10× on 3G/4G — selfie upload is the biggest chunk of perceived
        // attendance latency.
        guard let imageData = Self.compressForUpload(image, maxDim: 1280, targetKB: 150) else { return nil }
        
        var body = Data()
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"photo\"; filename=\"selfie.jpg\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: image/jpeg\r\n\r\n".data(using: .utf8)!)
        body.append(imageData)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
        
        request.httpBody = body
        
        print("🚀 UPLOAD_START: \(url.absoluteString)")
        
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            
            if !(200..<300).contains(statusCode) {
                let rawBody = String(data: data, encoding: .utf8) ?? "no body"
                print("❌ UPLOAD_SERVER_ERROR: Status \(statusCode). Body: \(rawBody)")
                return nil
            }
            
            let res = try JSONDecoder().decode(ApiResponse<UploadResponse>.self, from: data)
            return res.data?.url
        } catch {
            print("❌ UPLOAD_NETWORK_ERROR: \(error)")
            return nil
        }
    }
    
    /// Send one attendance punch. The result says whether it worked and, if not, WHY (see
    /// `AttendanceSyncPolicy`): only a failure to get through to the server (no network, timeout, 408 / 429 /
    /// 5xx) is `.transient` — worth queueing and retrying. A refusal from the server is `.rejected` and carries
    /// its message. A 2xx the app could not read still counts as success: the server accepted the punch.
    func markAttendance(isCheckIn: Bool, lat: Double, lng: Double, selfieUrl: String? = nil, battery: Int? = nil,
                        faceScore: Double? = nil, faceVerified: Bool? = nil, faceModelId: String? = nil,
                        isMock: Bool? = nil, locationAccuracyM: Double? = nil,
                        idempotencyKey: String? = nil,
                        // Opt-in extras, all nil for a client that never configured the matching attendance rule — the
                        // request is then exactly what it always was. `transportMode`: the answer to "How are you
                        // travelling today?" (check-in only). `capturedAt` / `dateQuery`: the real punch time and the
                        // `?date=` of its attendance day, sent only by an offline-capable punch (rule allow_offline_checkin).
                        transportMode: String? = nil,
                        capturedAt: String? = nil,
                        dateQuery: String? = nil) async -> AttendanceSubmitResult {
        let endpoint = isCheckIn ? "/attendance/checkin" : "/attendance/checkout"
        let status = HTTPStatusBox()

        do {
            // The body (see AttendancePunch.requestPayload): lat / lng, the selfie, battery, the face match (module
            // face_attendance) and the GPS-integrity signals; plus, ONLY when set, the opt-in extras above. Sorted keys:
            // the server hashes the body against the Idempotency-Key, so a replay must serialise to the same bytes.
            let payload = AttendancePunch.requestPayload(
                isCheckIn: isCheckIn, lat: lat, lng: lng, selfieUrl: selfieUrl, battery: battery,
                faceScore: faceScore, faceVerified: faceVerified, faceModelId: faceModelId,
                isMock: isMock, locationAccuracyM: locationAccuracyM,
                transportMode: transportMode, capturedAt: capturedAt)
            let body = AttendancePunch.requestBody(payload)
            let query = AttendancePunch.queryItems(dateQuery: dateQuery)
            let res: ApiResponse<AttendanceRecord>? = try await performRequest(
                endpoint,
                method: "POST",
                body: body,
                queryItems: query,
                idempotencyKey: idempotencyKey,
                statusBox: status
            )
            if res?.success == true { return .ok(record: res?.data, httpStatus: status.status) }
            // Server backstop: a strict tenant rejects a location-less punch
            // with details.code == "LOCATION_REQUIRED". The caller shows the
            // same "turn on location" gate.
            let kind = AttendanceSyncPolicy.classify(urlErrorCode: nil, httpStatus: status.status, serverCode: res?.details?.code)
            let message = AttendanceSyncPolicy.userMessage(
                serverMessage: res?.error ?? res?.message, urlErrorCode: nil, httpStatus: status.status,
                fallback: "Failed to mark attendance")
            return .failed(kind, message: message, httpStatus: status.status)
        } catch {
            // The server did answer 2xx but the reply was not in a shape we read: it accepted the punch.
            if AttendanceSyncPolicy.acceptedDespiteUnreadableReply(httpStatus: status.status) {
                print("⚠️ ATTENDANCE_REPLY_UNREADABLE (accepted, HTTP \(status.status ?? 0)): \(error)")
                return .ok(record: nil, httpStatus: status.status)
            }
            let code = (error as? URLError)?.code
            let kind = AttendanceSyncPolicy.classify(urlErrorCode: code, httpStatus: status.status, serverCode: nil)
            let message = AttendanceSyncPolicy.userMessage(for: error, httpStatus: status.status, fallback: "Failed to mark attendance")
            return .failed(kind, message: message, httpStatus: status.status)
        }
    }

    // MARK: Face-recognition attendance (module face_attendance)
    private struct FaceEnrollmentDTO: Codable {
        let enrolled: Bool
        let embedding: [Double]?
        let embedding_dim: Int?
        let model_id: String?
    }

    /// Enrol / replace the caller's reference face embedding. Returns success.
    func enrollFace(embedding: [Float], modelId: String, selfieUrl: String?, quality: Double?) async -> Bool {
        var payload: [String: Any] = ["embedding": embedding.map { Double($0) }, "model_id": modelId]
        if let selfieUrl { payload["selfie_url"] = selfieUrl }
        if let quality { payload["quality_score"] = quality }
        do {
            let body = try? JSONSerialization.data(withJSONObject: payload)
            let res: ApiResponse<FaceEnrollmentDTO>? = try await performRequest(
                "/attendance/face/enroll", method: "POST", body: body)
            return res?.success == true
        } catch { return false }
    }

    /// The caller's reference embedding for the on-device match. nil ⇒ not enrolled.
    func fetchFaceEnrollment() async -> (embedding: [Float], modelId: String)? {
        do {
            let res: ApiResponse<FaceEnrollmentDTO>? = try await performRequest("/attendance/face/enrollment")
            guard let d = res?.data, d.enrolled, let emb = d.embedding, let mid = d.model_id else { return nil }
            return (emb.map { Float($0) }, mid)
        } catch { return nil }
    }

    // MARK: Route plan outlet update (Android parity — PATCH /route-plan/outlets/{id})
    /// Update an outlet visit's status / checkin / checkout. `status` is one of
    /// "pending" | "in_progress" | "completed" | "skipped". Coordinates and
    /// photo URL are optional and only sent when present.
    func updateRouteOutlet(outletId: String,
                           status: String? = nil,
                           checkinLat: Double? = nil,
                           checkinLng: Double? = nil,
                           checkinAt: String? = nil,
                           checkoutAt: String? = nil,
                           photoUrl: String? = nil,
                           notes: String? = nil) async -> (Bool, String?) {
        var payload: [String: Any] = [:]
        if let status { payload["status"] = status }
        if let checkinLat { payload["checkin_lat"] = checkinLat }
        if let checkinLng { payload["checkin_lng"] = checkinLng }
        if let checkinAt { payload["checkin_at"] = checkinAt }
        if let checkoutAt { payload["checkout_at"] = checkoutAt }
        if let photoUrl { payload["photo_url"] = photoUrl }
        if let notes { payload["visit_notes"] = notes }
        do {
            let body = try? JSONSerialization.data(withJSONObject: payload)
            let res: ApiResponse<[String: String]>? = try await performRequest(
                "/route-plan/outlets/\(outletId)", method: "PATCH", body: body)
            if res?.success == true { return (true, nil) }
            return (false, res?.error ?? res?.message ?? "Failed to update outlet")
        } catch { return (false, error.localizedDescription) }
    }

    // MARK: Breaks (Android parity — POST /attendance/break/start, /break/end)
    func startBreak() async -> (Bool, String?) {
        await breakCall("/attendance/break/start", fallback: "Failed to start break")
    }

    func endBreak() async -> (Bool, String?) {
        await breakCall("/attendance/break/end", fallback: "Failed to end break")
    }

    /// One break call. A failure is reported in plain words (the server's own message, or "No internet
    /// connection…"), never a raw system error; a 2xx whose reply the app can't read still counts as done.
    private func breakCall(_ path: String, fallback: String) async -> (Bool, String?) {
        let status = HTTPStatusBox()
        do {
            let res: ApiResponse<[String: String]>? = try await performRequest(
                path, method: "POST", body: Data("{}".utf8), statusBox: status)
            if res?.success == true { return (true, nil) }
            return (false, AttendanceSyncPolicy.userMessage(
                serverMessage: res?.error ?? res?.message, urlErrorCode: nil, httpStatus: status.status, fallback: fallback))
        } catch {
            if AttendanceSyncPolicy.acceptedDespiteUnreadableReply(httpStatus: status.status) { return (true, nil) }
            return (false, AttendanceSyncPolicy.userMessage(for: error, httpStatus: status.status, fallback: fallback))
        }
    }

    // MARK: History (Android parity — GET /attendance/history)
    func getAttendanceHistory(page: Int = 1, limit: Int = 30) async -> [AttendanceRecord] {
        do {
            // The payload is an object (`items` / `data` + pagination), not a bare
            // array — AttendanceHistoryPayload reads every shape the server has used.
            let res: ApiResponse<AttendanceHistoryPayload>? = try await performRequest(
                "/attendance/history?page=\(page)&limit=\(limit)")
            return res?.data?.records ?? []
        } catch {
            // Don't fail silently: an empty list here used to hide a decode error for months.
            print("❌ ATTENDANCE_HISTORY_ERROR: \(error)")
            return []
        }
    }

    // MARK: Attendance rules + mode of transport (opt-in per client BY DATA — see AttendanceRules.swift)

    /// GET /attendance/rules — the resolved rules for the caller's client. Nil when the request failed or the reply
    /// could not be read at all (the caller keeps what it had: the remembered copy, else today's defaults).
    func fetchAttendanceRules() async -> AttendanceRulesInfo? {
        do {
            let res: ApiResponse<AnyJSON>? = try await performRequest("/attendance/rules")
            guard res?.success == true else { return nil }
            return AttendanceRulesParser.info(from: res?.data)
        } catch {
            print("⚠️ ATTENDANCE_RULES_FAILED: \(error)")
            return nil
        }
    }

    /// GET /attendance/today — the caller's record for today (null when there is none). Unlike the Home payload it
    /// carries `transport_mode` / `transport_label`, which is why Home asks for it when the travel question is on.
    func fetchAttendanceToday() async -> AttendanceRecord? {
        do {
            let res: ApiResponse<AttendanceRecord>? = try await performRequest("/attendance/today")
            guard res?.success == true else { return nil }
            return res?.data
        } catch {
            print("⚠️ ATTENDANCE_TODAY_FAILED: \(error)")
            return nil
        }
    }

    /// PATCH /attendance/transport-mode — set or change the mode of transport on the caller's own attendance row.
    /// ONLINE ONLY (it is never queued): the result says whether it worked and, if not, why (see AttendanceSyncPolicy).
    /// `date` (`YYYY-MM-DD`) only for a day other than today (IST).
    func setTransportMode(_ mode: String, date: String? = nil) async -> AttendanceSubmitResult {
        let status = HTTPStatusBox()
        do {
            var payload: [String: Any] = ["mode": mode]
            if let date, !date.isEmpty { payload["date"] = date }
            let body = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
            let res: ApiResponse<AttendanceRecord>? = try await performRequest(
                "/attendance/transport-mode", method: "PATCH", body: body, statusBox: status)
            if res?.success == true { return .ok(record: res?.data, httpStatus: status.status) }
            let kind = AttendanceSyncPolicy.classify(urlErrorCode: nil, httpStatus: status.status, serverCode: res?.details?.code)
            let message = AttendanceSyncPolicy.userMessage(
                serverMessage: res?.error ?? res?.message, urlErrorCode: nil, httpStatus: status.status,
                fallback: "Couldn't change your travel mode.")
            return .failed(kind, message: message, httpStatus: status.status)
        } catch {
            if AttendanceSyncPolicy.acceptedDespiteUnreadableReply(httpStatus: status.status) {
                return .ok(record: nil, httpStatus: status.status)
            }
            let code = (error as? URLError)?.code
            let kind = AttendanceSyncPolicy.classify(urlErrorCode: code, httpStatus: status.status, serverCode: nil)
            let message = AttendanceSyncPolicy.userMessage(for: error, httpStatus: status.status, fallback: "Couldn't change your travel mode.")
            return .failed(kind, message: message, httpStatus: status.status)
        }
    }

    /// How an upload of already-compressed selfie bytes ended — used by the offline-capable punch, which must tell
    /// "no connection, try again later" from "the server will not take it" (`uploadImage` only says nil).
    enum SelfieUploadOutcome {
        case uploaded(String)
        /// Nothing wrong with the photo: no network, a timeout, 408 / 429 / 5xx, or a sign-in that needs refreshing.
        case transient(String)
        /// The server looked at it and said no, or the reply held no address.
        case failed(String)
    }

    /// POST /upload/selfie with `data` (a JPEG, already compressed). One silent token refresh on a 401.
    func uploadSelfieData(_ data: Data, retriedAfterRefresh: Bool = false) async -> SelfieUploadOutcome {
        guard let url = URL(string: "\(baseURL)/upload/selfie") else { return .failed("Bad upload address") }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("Bearer \(Session.sharedToken)", forHTTPHeaderField: "Authorization")
        if let orgId = Session.currentUser?.orgId { request.setValue(orgId, forHTTPHeaderField: "X-Org-Id") }
        if let proj = Session.project, !proj.isEmpty { request.setValue(proj, forHTTPHeaderField: "X-Kinematic-Project") }
        let boundary = "Boundary-\(UUID().uuidString)"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        var body = Data()
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"photo\"; filename=\"selfie.jpg\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: image/jpeg\r\n\r\n".data(using: .utf8)!)
        body.append(data)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
        request.httpBody = body
        do {
            let (respData, response) = try await URLSession.shared.data(for: request)
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            if statusCode == 401 {
                if !retriedAfterRefresh, await refreshAccessToken() {
                    return await uploadSelfieData(data, retriedAfterRefresh: true)
                }
                return .transient("Your session has expired — sign in again.")
            }
            if (200..<300).contains(statusCode) {
                if let res = try? JSONDecoder().decode(ApiResponse<UploadResponse>.self, from: respData),
                   let u = res.data?.url, !u.isEmpty {
                    return .uploaded(u)
                }
                return .failed("The server did not return the selfie address.")
            }
            if AttendanceSyncPolicy.isTransient(httpStatus: statusCode) {
                return .transient(AttendanceSyncPolicy.userMessage(serverMessage: nil, urlErrorCode: nil, httpStatus: statusCode, fallback: "The server is busy."))
            }
            let serverMessage: String? = (try? JSONDecoder().decode(ApiResponse<UploadResponse>.self, from: respData)).flatMap { $0.error ?? $0.message }
            return .failed(AttendanceSyncPolicy.userMessage(serverMessage: serverMessage, urlErrorCode: nil, httpStatus: statusCode, fallback: "The selfie could not be uploaded."))
        } catch {
            if let ue = error as? URLError, AttendanceSyncPolicy.isTransient(urlError: ue.code) {
                return .transient(AttendanceSyncPolicy.userMessage(for: error, httpStatus: nil, fallback: "No connection."))
            }
            return .failed("The selfie could not be uploaded.")
        }
    }

    func logSecurityViolation(type: String, action: String, lat: Double?, lng: Double?) async {
        do {
            let payload: [String: Any?] = ["type": type, "action": action, "lat": lat, "lng": lng]
            let body = try? JSONSerialization.data(withJSONObject: payload)
            _ = try await performRequest(
                "/security/alert",
                method: "POST",
                body: body
            ) as ApiResponse<[String: String]>?
        } catch {
            print("❌ SECURITY_LOG_ERROR: \(error)")
        }
    }
    
    func getMobileHome() async -> MobileHomeResponse? {
        if let cached = OutletCache.shared.get(MobileHomeResponse.self, key: .mobileHome) {
            return cached
        }
        do {
            let res: ApiResponse<MobileHomeResponse>? = try await performRequest("/analytics/mobile-home")
            if let home = res?.data {
                OutletCache.shared.put(home, key: .mobileHome)
                cache(home, forKey: cachedMobileHomeKey)
                if let routes = home.routePlan, !routes.isEmpty {
                    cache(routes, forKey: cachedRoutePlanKey)
                }
                return home
            }
            return loadCached(MobileHomeResponse.self, forKey: cachedMobileHomeKey)
        } catch {
            return loadCached(MobileHomeResponse.self, forKey: cachedMobileHomeKey)
        }
    }
    
    func getFeed() async -> [ActivityFeedItem] {
        do {
            // The backend serves the feed at /analytics/activity-feed (the path Android uses); there is no /feed route,
            // so the Work Feed used to ask for a path that does not exist and always came back empty.
            let res: ApiResponse<[ActivityFeedItem]>? = try await performRequest("/analytics/activity-feed")
            return res?.data ?? []
        } catch {
            return []
        }
    }
    
    // Response of POST /route-plan/optimize/apply (module route_optimization).
    private struct OptimizeRouteDTO: Codable { let total_saved_km: Double?; let date: String? }

    /// Optimize + PERSIST the caller's route for today (nearest-neighbour + 2-opt
    /// on the server). Returns km saved. Invalidates the route-plan cache so the
    /// next fetch shows the reordered stops. Gated server-side by the
    /// route_optimization module (403 when the client lacks it).
    func optimizeMyRoute(start: (lat: Double, lng: Double)? = nil) async -> (ok: Bool, savedKm: Double?, error: String?) {
        let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd"; df.timeZone = .current
        let date = df.string(from: Date())
        do {
            var payload: [String: Any] = ["date": date]
            // Start from the device's fresh GPS when we have it, so the route is
            // ordered from where the rep actually is. Omitted → the server falls
            // back to their last known location.
            if let start { payload["start"] = ["lat": start.lat, "lng": start.lng] }
            let body = try? JSONSerialization.data(withJSONObject: payload)
            let res: ApiResponse<OptimizeRouteDTO>? = try await performRequest(
                "/route-plan/optimize/apply", method: "POST", body: body)
            if res?.success == true {
                OutletCache.shared.invalidate(.routePlan)
                return (true, res?.data?.total_saved_km, nil)
            }
            return (false, nil, res?.error ?? res?.message ?? "Optimization unavailable")
        } catch {
            return (false, nil, error.localizedDescription)
        }
    }

    func fetchMyRoutePlan() async -> [RoutePlan] {
        if let cached = OutletCache.shared.get([RoutePlan].self, key: .routePlan) {
            return cached
        }
        // Use local timezone date so IST/non-UTC users get the correct date
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyy-MM-dd"
        dateFormatter.timeZone = TimeZone.current
        let date = dateFormatter.string(from: Date())
        print("🔍 FETCH_ROUTE_PLAN_START: Date=\(date)")
        do {
            let res: ApiResponse<[RoutePlan]>? = try await performRequest(
                "/route-plan/me",
                queryItems: [URLQueryItem(name: "date", value: date)]
            )

            if let data = res?.data {
                print("✅ FETCH_ROUTE_PLAN_SUCCESS: Found \(data.count) plans")
                if !data.isEmpty {
                    OutletCache.shared.put(data, key: .routePlan)
                    cache(data, forKey: cachedRoutePlanKey)
                } else {
                    UserDefaults.standard.removeObject(forKey: cachedRoutePlanKey)
                }
                return data
            } else {
                print("⚠️ FETCH_ROUTE_PLAN_EMPTY: Success but no data.")
                return loadCached([RoutePlan].self, forKey: cachedRoutePlanKey) ?? []
            }
        } catch {
            print("❌ FETCH_ROUTE_PLAN_ERROR: \(error)")
            return loadCached([RoutePlan].self, forKey: cachedRoutePlanKey) ?? []
        }
    }
    
    // MARK: - Date Helpers
    private var todayString: String {
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyy-MM-dd"
        dateFormatter.timeZone = TimeZone.current
        return dateFormatter.string(from: Date())
    }
    
    private func cache<T: Encodable>(_ value: T, forKey key: String) {
        guard let encoded = try? JSONEncoder().encode(value) else { return }
        UserDefaults.standard.set(encoded, forKey: key)
    }
    
    fileprivate func loadCached<T: Decodable>(_ type: T.Type, forKey key: String) -> T? {
        guard let raw = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: raw)
    }
    // --- MOCK DATA PROVIDER ---
    private func mockMobileHome() -> MobileHomeResponse {
        return MobileHomeResponse(
            today: AttendanceRecord(id: "1", date: "2024-04-08", status: "present", checkinAt: "2024-04-08T09:00:00Z", checkoutAt: nil, totalHours: 4.5, checkinSelfieUrl: nil, checkoutSelfieUrl: nil, checkinLatitude: nil, checkinLongitude: nil, checkoutLatitude: nil, checkoutLongitude: nil, checkinAddress: nil, checkoutAddress: nil, firstCheckinAt: nil, lastCheckoutAt: nil, totalDuration: 16200),
            summary: AnalyticsSummary(tffCount: 12),
            routePlan: mockRoute(),
            unreadCount: 5,
            quote: MotivationQuote(quote: "Success is not final; failure is not fatal: it is the courage to continue that counts.", author: "Winston Churchill"),
            alreadyAnswered: false,
            broadcast: nil
        )
    }
    
    private func mockFeed() -> [ActivityFeedItem] {
        return [
            ActivityFeedItem(id: "1", outletName: "Reliance Fresh, Koramangala", isConverted: true, submittedAt: "2024-04-08T10:30:00Z"),
            ActivityFeedItem(id: "2", outletName: "Big Bazaar, Indiranagar", isConverted: false, submittedAt: "2024-04-08T11:15:00Z"),
            ActivityFeedItem(id: "3", outletName: "Star Market, Whitefield", isConverted: true, submittedAt: "2024-04-08T12:00:00Z"),
            ActivityFeedItem(id: "4", outletName: "Nature's Basket, MG Road", isConverted: true, submittedAt: "2024-04-08T13:45:00Z"),
            ActivityFeedItem(id: "5", outletName: "Spencer's, JP Nagar", isConverted: false, submittedAt: "2024-04-08T14:30:00Z")
        ]
    }
    
    private func mockRoute() -> [RoutePlan] {
        let outlets = [
            RouteOutlet(rawId: "o1", storeId: "s1", storeName: "Apex Retail", address: "Andheri East, Mumbai", status: "pending", activityId: "form_123", activities: []),
            RouteOutlet(rawId: "o2", storeId: "s2", storeName: "Global Mart", address: "Powai, Mumbai", status: "visited", activityId: "form_123", activities: [])
        ]
        return [RoutePlan(id: "p1", planDate: "2024-04-08", status: "active", activityId: "form_123", outlets: outlets)]
    }

    /// Resize the longest side to `maxDim` and iteratively lower JPEG quality
    /// until the result is below `targetKB`. iPhone selfies are 12 MP / ~2 MB
    /// out of the camera; this typically lands at 50–150 KB while staying
    /// readable for face-recognition / ID purposes. Hot path on attendance.
    static func compressForUpload(_ image: UIImage, maxDim: CGFloat = 1280, targetKB: Int = 150) -> Data? {
        // 0. Bake the capture's orientation into the pixels. A camera image carries
        // its rotation in `imageOrientation` (EXIF); encoding without flattening it
        // can leave the photo sideways for consumers that don't honour the tag.
        // The resize path below already redraws (and so normalizes), but a small,
        // un-resized image would otherwise pass straight through — so normalize up
        // front. Parity with the Android selfie-orientation fix.
        let upright: UIImage
        if image.imageOrientation != .up {
            UIGraphicsBeginImageContextWithOptions(image.size, false, image.scale)
            image.draw(in: CGRect(origin: .zero, size: image.size))
            upright = UIGraphicsGetImageFromCurrentImageContext() ?? image
            UIGraphicsEndImageContext()
        } else {
            upright = image
        }

        // 1. Resize so neither dimension exceeds maxDim. Aspect-ratio preserved.
        let resized: UIImage
        let w = upright.size.width, h = upright.size.height
        let longest = max(w, h)
        if longest > maxDim {
            let scale = maxDim / longest
            let newSize = CGSize(width: w * scale, height: h * scale)
            UIGraphicsBeginImageContextWithOptions(newSize, false, 1.0)
            upright.draw(in: CGRect(origin: .zero, size: newSize))
            resized = UIGraphicsGetImageFromCurrentImageContext() ?? upright
            UIGraphicsEndImageContext()
        } else {
            resized = upright
        }

        // 2. Iteratively reduce quality until under target, floor at 0.4.
        var quality: CGFloat = 0.8
        let targetBytes = targetKB * 1024
        var data = resized.jpegData(compressionQuality: quality)
        while let d = data, d.count > targetBytes, quality > 0.4 {
            quality -= 0.1
            data = resized.jpegData(compressionQuality: quality)
        }
        return data
    }
}

/// Identifiable wrapper for the deep-link reset payload — required by
/// SwiftUI's `sheet(item:)` so the email + token presented to
/// ResetPasswordView are inspectable on every set.
private struct PendingReset: Identifiable {
    let id = UUID()
    let email: String
    let token: String
}

@main
struct KinematicApp: App {
    // Bridges UIKit APNs callbacks (device-token registration, notification
    // taps) into SwiftUI. Inert on free-Apple-ID dev builds — see
    // PushNotificationManager for the activation steps.
    @UIApplicationDelegateAdaptor(PushAppDelegate.self) private var pushDelegate
    @StateObject private var locationService = LocationTrackingService.shared
    @StateObject private var appState = KiniAppState.shared
    /// Biometric App Lock. Covers the app with a Face ID / passcode lock screen
    /// on cold launch + foreground while a session exists and the feature is on.
    @StateObject private var lockManager = LockManager.shared
    @Environment(\.scenePhase) private var scenePhase
    /// Brand splash shown for a brief minimum on launch (parity with Android).
    /// Dismissed purely on a timer so it can never hang on a setup task.
    @State private var showSplash = true
    // Captures kinematic://reset-password?email=…&token=… deep links
    // from the password-reset email. When the user taps the link from
    // their inbox on this device, .onOpenURL fills these and the
    // sheet attached to ContentView opens straight onto the new-
    // password screen — works whether the app was foregrounded or
    // cold-started.
    @State private var pendingReset: (email: String, token: String)?

    init() {
        print("🚀 APP_LIFE: KinematicApp launched")
        // When this phone first ran the app (once): the install age the rate-the-app prompt counts from.
        RatePromptStore.recordFirstLaunchIfNeeded()
    }

    var body: some Scene {
        WindowGroup {
            // The iOS UILaunchScreen (configured in Info.plist with
            // UIImageName=LaunchLogo + UIColorName=DeepNavy) is the single
            // splash. We previously layered a SwiftUI SplashView on top,
            // which caused two visible loaders AND was implicated in the
            // splash-hang the user reported (the SwiftUI flag could fail
            // to flip if the awaited setup task got cancelled). ContentView
            // now mounts directly — the system launch screen seamlessly
            // hands off to our app.
            ZStack {
            ContentView()
                .environmentObject(locationService)
                .environmentObject(appState)
                // The chosen language. The locale is what SwiftUI translates literals with; the id
                // rebuilds the screens on a change, so labels that were worked out as plain strings
                // (L10n.t) are worked out again in the new language.
                .environment(\.locale, appState.language.locale)
                .id(appState.language)
                .preferredColorScheme(appState.theme == .system ? nil : (appState.theme == .dark ? .dark : .light))
                .task {
                    // App-launch security check. We can't gate the
                    // splash on it (no GPS fix yet, no action to
                    // block), but we DO want a VPN sniff to land an
                    // audit row + manager push the moment the rep
                    // opens the app with a VPN already active.
                    if Session.isAuthenticated {
                        _ = await SecurityCheck.preflight(action: "APP_LAUNCH", location: nil)
                    }
                }
                // Deep-link handler. The password-reset email embeds
                // `kinematic://reset-password?email=…&token=…`. Tapping
                // it from any inbox app on this device routes here
                // (registered via CFBundleURLTypes in Info.plist). We
                // pull the params off and flip pendingReset, which the
                // sheet below renders.
                .onOpenURL { url in
                    guard url.scheme?.lowercased() == "kinematic" else { return }
                    // Home-screen widget taps (leads / new-lead / lead?id / my-day
                    // / checkin / team) steer the CRM tab once inside the app.
                    if WidgetRoute(url: url) != nil {
                        WidgetDeepLink.shared.handle(url)
                        return
                    }
                    // Returning from the system browser after connecting Google/
                    // Outlook Calendar or Gmail (Phase 5 of the integrations plan).
                    if IntegrationsDeepLink.shared.handle(url) { return }
                    guard (url.host ?? "").lowercased() == "reset-password" else { return }
                    let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
                    let q = comps?.queryItems ?? []
                    let email = q.first(where: { $0.name == "email" })?.value ?? ""
                    let token = q.first(where: { $0.name == "token" })?.value ?? ""
                    if !email.isEmpty, !token.isEmpty {
                        pendingReset = (email: email, token: token)
                    }
                }
                .sheet(item: Binding(
                    get: { pendingReset.map { PendingReset(email: $0.email, token: $0.token) } },
                    set: { pendingReset = $0.map { ($0.email, $0.token) } }
                )) { item in
                    ResetPasswordView(email: item.email, token: item.token)
                }
                .onChange(of: scenePhase) { _, phase in
                    // Drain queued attendance + distribution writes whenever
                    // the app comes back to the foreground.
                    if phase == .active && Session.isAuthenticated {
                        // Distribution clients: send the orders / payments / returns saved on the phone.
                        Task { await DistributionSync.kickIfDistribution() }
                        Task { await AttendanceCache.shared.flush() }
                        // The attendance rules (selfie / travel question / offline check-in): asked again at most every
                        // few minutes; a failure keeps what is held.
                        Task { await AttendanceRulesStore.shared.refresh() }
                        // Whether this login has an employment record behind it. Asked again here because HR may have
                        // linked it while the app was suspended, and iOS suspends for days — without this the My HRMS
                        // row stays hidden until a genuine cold start. Throttled, and free for anyone already linked.
                        HrmsLinkStore.shared.refreshIfStale()
                        // Same VPN-on-resume check. A rep can leave
                        // the app, enable a VPN, then return — the
                        // scene-phase callback is the only place we
                        // catch that without polling.
                        Task { _ = await SecurityCheck.preflight(action: "APP_RESUME", location: nil) }
                        // Re-pull /auth/me so profile changes made elsewhere
                        // (e.g. a DP/avatar set on the web dashboard) and the
                        // latest entitlements show up without a re-login.
                        Task { await KinematicRepository.shared.refreshMe() }
                        // Report the honest device-location state on every
                        // foreground/resume — the master switch can be toggled
                        // while we're backgrounded, where no delegate fires.
                        LocationTrackingService.shared.reportLocationStatus()
                        // Repaint the home-screen widgets with fresh numbers on
                        // every resume, independent of which screen is open, so
                        // they never go stale (or sit at 0) between dashboard
                        // visits. Best-effort/silent.
                        Task { await CRMService.shared.refreshHomeWidgets() }
                    }

                    // Biometric App Lock lifecycle. Arm on real background;
                    // prompt on foreground. `.inactive` is intentionally NOT a
                    // trigger — it fires for transient states (Control Centre /
                    // notification pulldown, the biometric sheet itself) that
                    // must NOT lock the app or re-loop the prompt.
                    switch phase {
                    case .active:     lockManager.handleForeground()
                    case .background: lockManager.handleBackground()
                    default:          break
                    }
                }
                .task {
                    UIDevice.current.isBatteryMonitoringEnabled = true
                    // Location permission is requested by the mandatory-location
                    // gate (LocationRequiredGate) alone — it wraps the authenticated
                    // shell and raises the right prompt itself (When-In-Use, then the
                    // Always upgrade). Asking here too was redundant and fired before
                    // login; driving it only from the gate means a single prompt
                    // sequence, shown post-login and in context. (Camera permission is
                    // still requested lazily on first use — see the selfie sheet.)
                }

                if showSplash {
                    SplashView()
                        .preferredColorScheme(appState.theme == .system ? nil : (appState.theme == .dark ? .dark : .light))
                        .environment(\.locale, appState.language.locale)
                        .transition(.opacity)
                        .zIndex(10)
                }

                // Biometric App Lock — sits above EVERYTHING (splash included)
                // so no app content is revealed until the user authenticates.
                if lockManager.isLocked {
                    AppLockOverlay(lock: lockManager) {
                        // Reuse the existing app-wide logout (Session.logout()).
                        appState.logout()
                        lockManager.clearForLogout()
                    }
                    .zIndex(20)
                    .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: lockManager.isLocked)
            .onAppear {
                // Cold launch: `.onChange(of: scenePhase)` does NOT fire for the
                // initial `.active`, so prompt here. No-op unless enabled + a
                // session exists (LockManager.init already armed isLocked).
                lockManager.handleForeground()
            }
            .task {
                // The iOS launch screen (now configured with UIImageName=LaunchLogo
                // in Info.plist) already shows the brand mark on cold launch, so
                // the SwiftUI SplashView is mostly a hand-off cross-fade. Keeping
                // it at 1.6s caused the login UI to feel locked behind a static
                // image on first install — drop to a brief 350ms so the splash
                // dissolves almost immediately into the interactive view. Pure
                // timer, never gated on auth/network, so it can't hang.
                try? await Task.sleep(nanoseconds: 350_000_000)
                withAnimation(.easeInOut(duration: 0.25)) { showSplash = false }
            }
        }
    }
}


// MARK: - UIDevice.modelName
// Returns the marketing identifier from sysctl (e.g. "iPhone15,3" for iPhone
// 14 Pro Max). The default UIDevice.current.model gives generic "iPhone" /
// "iPad" — not granular enough for the kicked-device toast that surfaces on
// the OTHER device when the same user logs in on a new phone. Falls back to
// UIDevice.current.model on sysctl error so the header is never empty.
extension UIDevice {
    var modelName: String {
        var systemInfo = utsname()
        uname(&systemInfo)
        let machineMirror = Mirror(reflecting: systemInfo.machine)
        let id = machineMirror.children.reduce("") { acc, element in
            guard let value = element.value as? Int8, value != 0 else { return acc }
            return acc + String(UnicodeScalar(UInt8(value)))
        }
        return id.isEmpty ? UIDevice.current.model : id
    }
}
