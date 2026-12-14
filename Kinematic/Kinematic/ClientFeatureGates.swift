import Foundation

/// Tata Tiscon's CRM client id. Several features in the app were built
/// specifically for them (weighted-by-tonne pipeline view, line-item
/// per-kg pricing in the convert modal, …) and need to stay invisible
/// to every other client until those features are either generalised
/// or moved behind a tenant setting.
private let TATA_TISCON_CLIENT_ID = "a1f67468-526e-4734-be3a-2cb132cc2804"
/// The parent Kinematic tenant runs an inside-sales CRM, not a field-force
/// one — GPS lead-tagging is irrelevant, so location capture is hidden for
/// it on the lead form.
private let KINEMATIC_CLIENT_ID = "7ecd47d7-9268-4ea2-a8ce-384978c13667"
/// BMW runs an even leaner CRM than the other Kinematic-tenant clients:
/// Accounts and the business-card scan shortcut are hidden for them. Keyed
/// off the client id like the other tenant gates so the policy lives in one
/// place and is trivial to retarget.
private let BMW_CLIENT_ID = "2ee5e03a-3a56-41c9-aaa0-16468920f871"
/// MoiSoi — a retail-execution client running the planogram module. They get a
/// one-tap "Planogram" entry in the field-force side menu that opens the camera
/// and submits a storeless shelf capture (no outlet/store selection). Keyed off
/// the client id like the other tenant gates so the policy lives in one place.
/// Mirrors Android's `Entitlements.isMoiSoi` (same client id).
private let MOISOI_CLIENT_ID = "d0000000-0000-4000-a000-000000000002"
/// ByteBack — a field-force-ONLY client under the Kinematic tenant. Their reps
/// work ad-hoc (no route plan / outlet priorities / beat productivity / route
/// deviation — none of those modules are granted), so their bottom nav is a
/// slimmed field-force shell: Home · Attendance · Activity · ➕, where the ➕ tab
/// opens an ad-hoc form picker (fill a form anywhere, no outlet required)
/// instead of a Route tab. KINI never appears because they have no CRM package.
/// Keyed off the client id like the other tenant gates. Mirrors Android's
/// `Entitlements.isByteBack` (same client id).
private let BYTEBACK_CLIENT_ID = "9c8d7e6f-5a4b-4c3d-8e1f-0a1b2c3d4e5f"
/// Rajkamal — a HYBRID tenant (field-force + CRM modules). They get the
/// ad-hoc "Marketing Visit" flow: a GPS Start → End activity tied to a lead
/// (create a new customer on the spot or pick an existing lead), with an
/// End step that can move the lead's status and set a follow-up. Surfaced on
/// both the field-force Home and the CRM More menu, gated off this client id
/// like the other tenant gates so no other tenant ever sees it.
private let RAJKAMAL_CLIENT_ID = "0490f34d-d9a3-4f39-99e2-8f3adba8c583"
/// Bahwancy / AVOD (Areej Vegetable Oils) — a PLANOGRAM-ONLY "Store audit"
/// client under the Kinematic tenant. Like MoiSoi their rep gets a stripped-down
/// shell (no attendance / route / CRM), but store-backed: they pick a store from
/// the backend list (the `stores` module is granted) and shoot the shelf. Keyed
/// off the client id like the other tenant gates. Mirrors Android's
/// `Entitlements.isBahwancy` (same client id).
private let BAHWANCY_CLIENT_ID = "c7232547-554a-4ba1-9f14-1dc027f9febd"
/// Vanrakshak (A&S Creations) — wildlife / conservation field-force + CRM
/// tenant. Co-brands the app: the client's own logo shows on the Home
/// dashboard right after login. Keyed off the client id like the other tenant
/// gates. Mirrors the dashboard's `isVanrakshakActive` and Android's
/// `Entitlements.isVanrakshak` (same client id).
private let VANRAKSHAK_CLIENT_ID = "4413a585-cce9-473e-a7b0-793650427ace"

enum ClientFeatures {
    /// True when the signed-in user belongs to a steel-dealer tenant — Tata
    /// Tiscon (a1f67468) or BMW (2ee5e03a). Both sell TMT by tonnage and share
    /// the same deal workflow, so BMW gets the affordances that were originally
    /// custom-built for Tata: weighted-by-tonne pipeline view, per-kg line-item
    /// pricing, the product-basket at lead→deal convert, the Products-of-Interest
    /// section moved to convert, the site-visit auto-log, and the B2C lock.
    /// Other clients see the simpler default UI.
    static var isTataTiscon: Bool {
        guard let cid = Session.currentUser?.clientId else { return false }
        return cid == TATA_TISCON_CLIENT_ID || cid == BMW_CLIENT_ID
    }

    /// True when the signed-in user belongs to the parent Kinematic tenant.
    /// Gates off the GPS location capture on the lead form (inside sales
    /// doesn't geo-tag leads).
    static var isKinematic: Bool {
        Session.currentUser?.clientId == KINEMATIC_CLIENT_ID
    }

    /// True when the signed-in user belongs to BMW. Gates off Accounts and
    /// the business-card scan shortcut, which BMW's leaner CRM doesn't use.
    static var isBmw: Bool {
        Session.currentUser?.clientId == BMW_CLIENT_ID
    }

    /// True when the signed-in user belongs to MoiSoi. Surfaces the one-tap
    /// "Planogram" entry in the field-force side menu (storeless shelf capture).
    static var isMoiSoi: Bool {
        Session.currentUser?.clientId == MOISOI_CLIENT_ID
    }

    /// True when the signed-in user belongs to Bahwancy / AVOD. The app opens
    /// the store-backed "Store audit" shell (pick a backend store → shoot the
    /// shelf). See `BAHWANCY_CLIENT_ID`. Mirrors Android's `Entitlements.isBahwancy`.
    static var isBahwancy: Bool {
        Session.currentUser?.clientId == BAHWANCY_CLIENT_ID
    }

    /// True when the signed-in user belongs to ByteBack. Drives the slimmed
    /// field-force bottom nav (Home · Attendance · Activity · ➕) with no Route
    /// tab; the ➕ tab opens the ad-hoc form picker. Mirrors Android's
    /// `Entitlements.isByteBack`.
    static var isByteBack: Bool {
        Session.currentUser?.clientId == BYTEBACK_CLIENT_ID
    }

    /// True when the signed-in user belongs to Rajkamal. Surfaces the ad-hoc
    /// "Marketing Visit" (GPS Start → End tied to a lead) entry points on the
    /// field-force Home and the CRM More menu. No other tenant sees them.
    /// True when the signed-in user belongs to Vanrakshak. Gates the client's
    /// co-brand logo on the Home dashboard. Mirrors Android's `isVanrakshak`.
    static var isVanrakshak: Bool {
        Session.currentUser?.clientId == VANRAKSHAK_CLIENT_ID
    }

    static var isRajkamal: Bool {
        Session.currentUser?.clientId == RAJKAMAL_CLIENT_ID
    }

    /// True when the signed-in user is a Consumer Champion (Tata Tiscon's
    /// frontline FE designation). Gates manager-tier surfaces — Lead
    /// Score breakdown, Boost-score suggestions, and Lead Analytics —
    /// which clutter the field rep's workflow without giving them
    /// anything actionable. Matched against `orgRoleName` as a
    /// substring so admin variants like "Consumer Champion Manager"
    /// also collapse into the same gate without an app release.
    static var isConsumerChampion: Bool {
        let raw = Session.currentUser?.orgRoleName ?? ""
        return raw.lowercased().contains("consumer champion")
    }

    /// True when the signed-in user is a Telecaller — a phone agent (no field
    /// visits / GPS) who works the leads an admin assigned to them: call each,
    /// log a disposition, move the lead's status, optionally set a follow-up and
    /// a scheme amount. Drives the focused telecaller shell (My Calls /
    /// Follow-ups / Targets / More) and bypasses the mandatory-location gate.
    /// Matched against `orgRoleName` as a case-insensitive substring so admin
    /// variants like "Telecaller Lead" also collapse into the same gate without
    /// an app release — mirroring `isConsumerChampion`. The backend independently
    /// force-scopes a telecaller's lead list to their own owner_id.
    static var isTelecaller: Bool {
        let raw = Session.currentUser?.orgRoleName ?? ""
        return raw.lowercased().contains("telecaller")
    }

    /// True when the signed-in user is allowed to reassign a lead's owner.
    /// Reps with `data_scope='own'` (e.g. Tata Tiscon's Consumer Champion
    /// designation) only see leads they own — handing one off would hide
    /// the record from them entirely, so the assign affordance must be
    /// suppressed for them in the UI. Backend permissions still enforce
    /// the rule independently; this just hides the dead control.
    static var canReassignLeads: Bool {
        (Session.currentUser?.orgRoleDataScope ?? "all") != "own"
    }

    /// True when the signed-in user's org has the Conversation Intelligence
    /// module ("Record call") switched on. This is an opt-in premium module
    /// (Tata Tiscon today, replicable to any tenant), so the gate is STRICT:
    /// we check `enabled_modules` directly instead of routing through
    /// `User.hasModule`, whose legacy-session fallback treats an empty module
    /// list as full access — that would leak this unreleased surface to every
    /// pre-entitlement session. No `crm_conversation_intel` module ⇒ the
    /// Record-call button and the Conversations section never render.
    static var hasConversationIntel: Bool {
        Session.currentUser?.enabledModules.contains("crm_conversation_intel") == true
    }

    /// True when the signed-in org has the Face Attendance module switched on.
    /// STRICT entitlement check (like `hasConversationIntel`): an empty
    /// legacy-session module list must NOT enable this biometric surface, so we
    /// read `enabled_modules` directly rather than the lenient `User.hasModule`.
    /// Off ⇒ attendance behaves exactly as before (plain selfie, no face match).
    /// Route optimization (Phase B module route_optimization, off by default):
    /// the rep can auto-sequence their beat by shortest travel.
    static var hasRouteOptimization: Bool {
        Session.currentUser?.enabledModules.contains("route_optimization") == true
    }

    static var hasFaceAttendance: Bool {
        Session.currentUser?.enabledModules.contains("face_attendance") == true
    }

    /// Field Expense / Travel Claims module (field_expenses, off by default).
    /// STRICT entitlement check so an empty legacy-session module list does NOT
    /// surface it — only clients explicitly granted the module see Expenses.
    static var hasExpenses: Bool {
        Session.currentUser?.enabledModules.contains("field_expenses") == true
    }

    /// Timeline module (`timeline`, off by default): a day in time order — check-in, travel, visits, halts, check-out.
    /// STRICT entitlement check (like `hasExpenses`): an empty legacy-session module list must NOT surface it, so only
    /// clients explicitly granted the module see the Timeline menu entry. Mirrors Android's `Entitlements.showsTimeline`.
    static var hasTimeline: Bool {
        Session.currentUser?.enabledModules.contains("timeline") == true
    }

    /// IVR Call module (`ivr_call`, off by default): the "IVR Call" pill on the shared Call button, which places a
    /// recorded server-side click-to-call (CallerDesk). STRICT entitlement check (like `hasExpenses`): an empty
    /// legacy-session module list must NOT surface it. Mirrors Android's `modules.contains("ivr_call")`.
    static var hasIvrCall: Bool {
        Session.currentUser?.enabledModules.contains("ivr_call") == true
    }

    /// Form Builder module (`form_builder`, package `field_force`) — the ad-hoc
    /// forms capability. Drives the ad-hoc "New" (➕) bottom tab for ANY
    /// field-force client that holds the module, not just the hardcoded ByteBack
    /// tenant: the ➕ opens the ad-hoc form picker so a rep can fill a published
    /// form without an assigned outlet/route. The form itself is authored in the
    /// dashboard's Module Management.
    ///
    /// STRICT entitlement check (like `hasExpenses`): an empty legacy-session
    /// module list must NOT surface the tab until /auth/me confirms the module.
    /// Mirrors Android's `Entitlements.hasFormBuilder`.
    static var hasFormBuilder: Bool {
        Session.currentUser?.enabledModules.contains("form_builder") == true
    }

    /// Supply Chain — Batch & Expiry module (distribution_batches, off by
    /// default). STRICT entitlement check (like `hasConversationIntel`): an empty
    /// legacy-session module list must NOT surface the FEFO batch / expiry
    /// screen or its alerts, so we read `enabled_modules` directly rather than
    /// the lenient `User.hasModule`, whose legacy fallback reads an empty list as
    /// full access. No `distribution_batches` module ⇒ the Stock & Batches nav
    /// row and screen never render.
    static var hasDistributionBatches: Bool {
        Session.currentUser?.enabledModules.contains("distribution_batches") == true
    }

    /// Supply Chain — Receiving / GRN module (distribution_receiving, off by
    /// default). STRICT check (same rationale as `hasDistributionBatches`): the
    /// Receive (GRN) form is only reachable when the rep's org explicitly holds
    /// this module. Empty legacy-session module list ⇒ the Receive control is
    /// hidden entirely.
    static var hasDistributionReceiving: Bool {
        Session.currentUser?.enabledModules.contains("distribution_receiving") == true
    }

    /// Incentives module (distribution_incentives, off by default). STRICT check
    /// (same rationale as `hasDistributionBatches`): an empty legacy-session
    /// module list must NOT surface the rep's "My Incentives" screen, so we read
    /// `enabled_modules` directly rather than the lenient `User.hasModule`, whose
    /// legacy fallback reads an empty list as full access. No
    /// `distribution_incentives` module ⇒ the nav row and screen never render.
    /// Mirrors Android's `Entitlements.hasDistributionIncentives`.
    static var hasDistributionIncentives: Bool {
        Session.currentUser?.enabledModules.contains("distribution_incentives") == true
    }

    /// Emergency SOS module (`emergency_sos`, off by default). STRICT check: an
    /// empty legacy-session module list must NOT surface the always-on SOS
    /// button, so read `enabledModules` directly rather than the lenient
    /// `hasModule`. When on, a field rep gets a one-tap SOS at the top of every
    /// authenticated screen (ContentView's safe-area inset) that triggers the
    /// existing SOS flow — captures location and notifies supervisors/admins.
    static var hasEmergencySOS: Bool {
        Session.currentUser?.enabledModules.contains("emergency_sos") == true
    }

    // MARK: - SRS TATA Steel slimmed build

    /// True when the signed-in user belongs to SRS TATA Steel. This is the
    /// same tenant the app has historically labelled "Tata Tiscon" (client id
    /// a1f67468) — the client-management directory renamed it, but the data
    /// project + client id are unchanged, so it keys off the same id as
    /// `isTataTiscon`. Kept as its own named flag so the "hide these modules
    /// for SRS TATA Steel" policy lives in one place and is trivial to
    /// retarget if the client is ever moved to its own tenant.
    static var isSrsTataSteel: Bool { isTataTiscon }

    /// SRS TATA Steel runs a deliberately slimmed CRM: business-card scan,
    /// Conversation Intelligence, Accounts, and Leave are hidden for them.
    /// BMW is likewise slimmed — business-card scan and Accounts are hidden.
    /// Every other tenant keeps the full surface. Render sites gate on these
    /// intent-named switches rather than checking the client id inline.
    static var showsCardScan: Bool { !isSrsTataSteel && !isBmw }
    static var showsAccounts: Bool { !isSrsTataSteel && !isBmw }
    /// Custom objects are a general CRM capability; tenants with none defined
    /// simply see an empty list, so this only excludes the fixed-schema clients.
    static var showsCustomObjects: Bool { !isSrsTataSteel && !isBmw }

    /// Tenants that are ALWAYS CRM-only, pinned by client id. These clients
    /// bought only the CRM product, so they must never fall into the
    /// field-force shell — not even during the brief pre-/auth/me window, or
    /// when a legacy/stale session has an empty entitlement list (which the
    /// SKU-derived `User.isCrmOnly` reads as full access). Tata Tiscon has
    /// always been guaranteed this way; BMW and the parent Kinematic tenant
    /// are folded in so all three behave identically. New CRM-only tenants
    /// still work off entitlements (`User.isCrmOnly`) — this list is only the
    /// belt-and-suspenders for the ones we ship to today.
    private static let PINNED_CRM_ONLY_CLIENT_IDS: Set<String> = [
        TATA_TISCON_CLIENT_ID, BMW_CLIENT_ID, KINEMATIC_CLIENT_ID,
    ]

    /// True when the signed-in client is one of the pinned CRM-only tenants.
    static var isPinnedCrmOnlyClient: Bool {
        guard let cid = Session.currentUser?.clientId else { return false }
        return PINNED_CRM_ONLY_CLIENT_IDS.contains(cid)
    }

    /// True when the signed-in client purchased ONLY the CRM package (no field
    /// force, no distribution). A pinned CRM-only tenant (Tata / BMW /
    /// Kinematic) is always true regardless of entitlement-load timing;
    /// everyone else delegates to the SKU-derived `User.isCrmOnly`, which
    /// treats a legacy/empty-entitlement session as NOT CRM-only so nothing
    /// over-hides during the brief pre-/auth/me window. Mirrors the
    /// dashboard's `isCrmOnlyClient` and Android's `Entitlements.isCrmOnly`.
    static var isCrmOnly: Bool { isPinnedCrmOnlyClient || (Session.currentUser?.isCrmOnly ?? false) }

    /// Leave / the "Workplace" section is hidden for SRS TATA Steel AND for
    /// every CRM-only tenant (BMW, new lean-CRM clients, the parent Kinematic
    /// tenant) — "People & Support" was dropped from the CRM-only build. Full
    /// field-force tenants keep it.
    static var showsLeave:    Bool { !isSrsTataSteel && !isCrmOnly }
    /// Expenses is a module-gated field-force capability that DOES appear on the
    /// CRM-only build (unlike Leave), so it's gated on the module grant, not
    /// `!isCrmOnly`. Strict module check keeps it hidden for tenants without it.
    static var showsExpenses: Bool { hasExpenses && !isSrsTataSteel }

    /// The "Expenses" bottom tab of the field-force shell: opt-in per client — it needs the Expenses module AND
    /// `app_ui_config.tabs.expenses == true`. Everyone else keeps the tab bar exactly as it was.
    static var showsExpensesTab: Bool {
        expensesTabShown(showsExpenses: showsExpenses, config: Session.currentUser?.appUiConfig)
    }

    /// Pure rule behind `showsExpensesTab` (unit-tested without a session).
    static func expensesTabShown(showsExpenses: Bool, config: AppUiConfig?) -> Bool {
        showsExpenses && (config?.tabExplicitlyOn("expenses") ?? false)
    }

    /// Conversation Intelligence surfaces require BOTH the module SKU to be on
    /// AND the tenant to not be SRS TATA Steel (who have it switched off). The
    /// extra client gate also closes Android-parity edge cases where a legacy
    /// session's empty module list would otherwise read as full access.
    static var showsConversationIntel: Bool { hasConversationIntel && !isSrsTataSteel }

    // MARK: - Per-client app-UI customization (Client Management → app_ui_config)
    // Hide-only overrides: an id turned OFF force-hides the item; ON/absent
    // defers to the item's built-in gate. Nil user (legacy/no session) = visible.
    static func menuVisible(_ id: String) -> Bool { Session.currentUser?.menuVisible(id) ?? true }
    static func tabVisible(_ id: String) -> Bool { Session.currentUser?.tabVisible(id) ?? true }
    /// Opt-in tab: on only when the client's config says `tabs[id] == true` (absent / false = off; no user = off).
    static func tabExplicitlyOn(_ id: String) -> Bool { Session.currentUser?.tabExplicitlyOn(id) ?? false }
    /// Opt-in feature (`app_ui_config.features[id]`, e.g. `rate_prompt`): on only when explicitly `true`
    /// (absent / false / no user / unreadable config = off).
    static func featureOn(_ id: String) -> Bool { Session.currentUser?.featureOn(id) ?? false }
    static func crmMoreVisible(_ id: String) -> Bool { Session.currentUser?.crmMoreVisible(id) ?? true }
    static func homeVisible(_ id: String) -> Bool { Session.currentUser?.homeVisible(id) ?? true }
    static func settingsVisible(_ id: String) -> Bool { Session.currentUser?.settingsVisible(id) ?? true }
    /// Admin-set custom name for a nav/home/settings item, or `def` if unset.
    /// `section` is one of: tabs, menu, crm_more, home, settings.
    static func labelFor(_ section: String, _ id: String, default def: String) -> String {
        Session.currentUser?.label(section, id, default: def) ?? def
    }

    // MARK: - Strict module list (`entitlements_strict`)
    // For a screen that had NO module check of its own. Under `entitlements_strict` it needs its module (the list is
    // complete, an empty one means nothing); on an older server, for a platform user or for Tata it keeps what it had.
    // No user (legacy/no session) = shown.
    static func strictAllows(_ module: String) -> Bool { Session.currentUser?.strictAllows(module) ?? true }

    // The CRM shell's main bottom tabs are not in `app_ui_config`, so the app gates them itself (Home and More are essential).
    // The Dashboard tab shows the same screen as More → Dashboard, whose module is `crm_dashboard`.
    static var showsCrmDashboardTab: Bool { strictAllows("crm_dashboard") }
    static var showsCrmLeadsTab: Bool { strictAllows("crm_leads") }
    static var showsCrmDealsTab: Bool { strictAllows("crm_deals") }
    /// More → Work → Activities.
    static var showsCrmActivities: Bool { strictAllows("crm_activities") }

    // MARK: - App layout (Client Management drag and drop → `app_ui_config.layout`)
    // Order only: hide flags and the gates each screen already has still decide whether it is shown at all.

    /// The ids the admin listed for one container (`tabs`, `menu`, `settings`, `crm_more`, `home`); empty = never arranged.
    static func layoutOrder(_ section: String) -> [String] { Session.currentUser?.layoutOrder(section) ?? [] }

    /// `items` in the admin's order for `section` (listed ids first, the rest in their default order). Pass only the items
    /// that are shown.
    static func ordered<T>(_ items: [T], section: String, id: (T) -> String) -> [T] {
        AppLayoutOrder.sorted(items, listed: layoutOrder(section), id: id)
    }

    /// True when the field-force shell's tabs (Attendance, Route …) may show: a pinned CRM-only tenant never shows them,
    /// even on a legacy session.
    static var hasFieldForceTabs: Bool {
        if isPinnedCrmOnlyClient { return false }
        return Session.currentUser?.hasFieldForce ?? true
    }

    /// The field-force bottom bar the admin laid out (Home + these ids, in order, each filtered by its own gate and hide
    /// flag), or nil when no bar was laid out — then the built-in bar applies unchanged. See `BottomBarPlan`.
    static func layoutBarTabs() -> [String]? {
        BottomBarPlan.compose(layoutTabs: layoutOrder("tabs"), isAllowed: { barItemAllowed($0) })
    }

    /// Is this bar-capable screen available to the signed-in client? The same gate the screen has everywhere else (module,
    /// package, tenant rules), plus its hide flag. Mirrors the built-in bar's conditions: Attendance / Route / Activity / New
    /// need the field-force tabs (ByteBack's slimmed bar has no Route and no module check on New), Expenses needs the module.
    /// The opt-in `tabs.expenses == true` is not needed — listing Expenses in the layout is the opt-in. Every other id is an
    /// action tab with its side-menu entry's gate.
    static func barItemAllowed(_ id: String) -> Bool {
        switch id {
        case "attendance": return (isByteBack || hasFieldForceTabs) && tabVisible("attendance")
        case "route_plan": return !isByteBack && hasFieldForceTabs && tabVisible("route_plan")
        case "activity":   return (isByteBack || hasFieldForceTabs) && tabVisible("activity")
        case "new_form":   return (isByteBack || (hasFieldForceTabs && hasFormBuilder)) && tabVisible("new_form")
        case "expenses":   return !isByteBack && hasFieldForceTabs && showsExpenses && tabVisible("expenses")
        default:           return BottomBarPlan.isActionTab(id) && menuEntryAllowed(id)
        }
    }

    /// Is this side-menu entry available to the signed-in client? The gate the menu has always applied (package, module,
    /// tenant rules) and the entry's hide flag. The side menu draws from this, and so does an action tab in the bottom bar,
    /// so a screen can never be open in one and closed in the other.
    static func menuEntryAllowed(_ id: String) -> Bool {
        let user = Session.currentUser
        let hasCrm = user?.hasCrm ?? true
        let hasFieldForce = user?.hasFieldForce ?? true
        let hasDistribution = user?.hasDistribution ?? true
        func hasModule(_ module: String) -> Bool { user?.hasModule(module) ?? true }
        let gate: Bool
        switch id {
        case "crm":               gate = hasCrm
        // New Plant Visit — the merged customer → plant → people-met → product-form capture.
        // It had NO case here, so it fell to `default: gate = true` and drew in EVERY tenant's
        // side menu, including field-force-only clients with no CRM at all. Worse than clutter:
        // the screen posts to `POST /crm/visit-intake`, which the backend gates with
        // `requireModuleAccess('crm_accounts')`, so for anyone without that module the row opened
        // a form that could only 403. Gate it on exactly what the server already enforces.
        // (Android never had this problem: it surfaces the same screen as a tile inside CRM Home.)
        case "plant_visit":       gate = hasCrm && hasModule("crm_accounts")
        case "planogram":         gate = isMoiSoi
        case "book_order":        gate = hasDistribution && hasModule("distribution_orders")
        case "dealer_order":      gate = hasDistribution && hasModule("distribution_orders")
        case "collect_payment":   gate = hasDistribution && hasModule("distribution_payments")
        case "my_orders":         gate = hasDistribution
        case "van_load":          gate = hasModule("distribution_van")
        case "distributor_stock": gate = hasModule("distribution_stock")
        case "log_damage":        gate = hasModule("distribution_damage")
        case "stock_batches":     gate = hasDistributionBatches
        // Offers is a READ of the schemes the head office already publishes, so
        // it rides the same module the web Schemes page does rather than a new
        // SKU: a tenant that buys schemes wants its reps to be able to quote them.
        case "offers":            gate = hasModule("distribution_schemes")
        case "incentives":        gate = hasDistributionIncentives
        case "leave":             gate = showsLeave
        case "expenses":          gate = showsExpenses
        case "timeline":          gate = hasTimeline
        case "broadcast":         gate = hasModule("broadcast")
        case "leaderboard", "activity_feed", "log_visit", "stock":
                                  gate = hasFieldForce
        case "grievance":         gate = hasModule("grievances")
        // My HRMS: not a purchased module — a person's own employment record. The gate is whether this login HAS an
        // employment record behind it, which only the server knows (`HrmsLinkStore` asks once per identity and fails
        // closed only on a real answer). Without that, the row would be a dead end for the many field logins in a
        // tenant that has not adopted HRMS.
        case "my_hrms":           gate = HrmsLink.isLinked()
        default:                  gate = true   // profile, notifications, learning_hub, emergency_sos: the hide flag only
        }
        return gate && (user?.menuVisible(id) ?? true)
    }
}
