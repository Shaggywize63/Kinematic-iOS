import SwiftUI
import Combine
import CoreLocation
import Foundation

// --- DESIGN SYSTEM (Liquid Glass) ---
extension View {
    func liquidGlass(cornerRadius: CGFloat = 20, opacity: Double = 0.05) -> some View {
        self.modifier(LiquidGlassModifier(cornerRadius: cornerRadius, opacity: opacity))
    }
}

struct LiquidGlassModifier: ViewModifier {
    var cornerRadius: CGFloat
    var opacity: Double
    // The field-ops section now follows the CRM design system: a single flat
    // `secondarySystemBackground` card, no glass/material/stroke/shadow. The
    // modifier name is kept so the dozens of existing call-sites don't churn —
    // redefining it here re-skins every field-force surface in one place.
    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Color(uiColor: .secondarySystemBackground))
            )
    }
}

// --- HELPERS (Global Scope) ---
func formatTime(_ iso: String?) -> String {
    guard let date = parseISO(iso) else { return "--:--" }
    let out = DateFormatter()
    out.dateFormat = "h:mm a"
    return out.string(from: date)
}


// --- MAIN VIEWS ---
struct ContentView: View {
    @EnvironmentObject var appState: KiniAppState
    @StateObject private var updateChecker = AppUpdateChecker()
    // Master-admin "View as User" read-only session (drives the top banner).
    @ObservedObject private var impersonation = ImpersonationManager.shared

    var body: some View {
        // GLOBAL CANVAS (Root-Level Atmospheric Background). The KINI FAB
        // used to float here above MainTabView — that meant the assistant
        // appeared in the Field Force tabs for every full-access client,
        // which sales reps doing route visits didn't want. The FAB has
        // moved into CRMTabView so it now only shows inside the CRM
        // module.
        ZStack {
            if !appState.isAuthenticated {
                LoginView(onSuccess: { appState.checkAuth() })
            } else if appState.mustChangePassword {
                // Forced "set a new password" gate — the app is unreachable
                // until the user rotates off their initial/temp password.
                SetPasswordView(onSuccess: { appState.checkAuth() })
            } else {
                // Mandatory location: the post-login app is blocked behind a
                // full-screen gate whenever location is unusable (permission
                // not granted, or the device Location Services switch is off).
                // The gate auto-dismisses the instant location becomes usable.
                // Scoped to MainTabView so login / set-password stay reachable.
                //
                // Telecallers are phone agents (no field visits / GPS), so their
                // shell skips the gate entirely — a telecaller must reach their
                // call list even with Location Services off. Every other
                // authenticated shell stays behind the gate. The role is fixed
                // for the session, so the branch identity is stable.
                Group {
                    if ClientFeatures.isTelecaller {
                        MainTabView()
                    } else {
                        MainTabView()
                            .locationRequiredGate()
                    }
                }
                // Rebuild the whole authenticated shell when the identity changes
                // under the same auth state — entering/leaving "View as User".
                .id(appState.identityEpoch)
            }
        }
        // Master-admin read-only "View as User" banner across every shell.
        .safeAreaInset(edge: .top) {
            // Master-admin read-only "View as User" banner. (Emergency SOS now
            // lives as a compact button in the Home toolbar, not a global strip.)
            if let active = impersonation.active {
                ImpersonationBanner(active: active) { _ = ImpersonationManager.shared.stop() }
            }
        }
        .background(VibrantBackgroundView().ignoresSafeArea())
        // Feature 3: blocking "turn on location" gate for the attendance
        // check-in / selfie flow. Attendance lives in a tab (not a modal), so
        // a root-level alert presents reliably. The form submit hosts its own
        // gate because it runs inside a fullScreenCover.
        .locationGateAlert($appState.locationGatePrompt)
        // The REQUIRED "How are you travelling today?" step in front of Clock-In (clients whose attendance rule asks it).
        .clockInTransportHost(appState.attendanceVM)
        // The OPTIONAL daily odometer capture after a punch reaches the server — START at check-in, END at check-out
        // (daily-trip policies only; the model self-gates, so it is inert for every other client).
        .odometerCaptureHost()
        .fullScreenCover(item: $appState.activeSecondaryRoute) { route in
            SecondaryScreenHost(route: route)
        }
        // Update prompt — sits above the app when this build is behind the
        // App Store. A required update is a hard gate; a soft one is
        // dismissable. Runs independent of auth (the check is unauthenticated).
        .overlay {
            AppUpdateOverlay(checker: updateChecker)
                .animation(.easeInOut(duration: 0.25), value: updateChecker.state)
        }
        .task { await updateChecker.check() }
        .task(id: appState.isAuthenticated) {
            // Prefetch on auth so the FAB chip (now inside CRMTabView) is
            // populated on first paint. Without this, sessions cached
            // before entitlements rolled out have empty arrays — the User
            // model treats that as a legacy session and grants full
            // access, which is why CRM-only Hemanth was seeing Field
            // Force tabs.
            guard appState.isAuthenticated else { return }
            await KinematicRepository.shared.refreshMe()
            // Re-sync the forced-password-change gate from the fresh /auth/me —
            // catches existing users flagged by the backfill whose cached
            // session pre-dates the flag.
            await MainActor.run { appState.checkAuth() }
            // Ask for push permission + register this device's APNs token now
            // that we have an auth token to attach to the upload. Idempotent,
            // and inert on free-Apple-ID dev builds (see PushNotificationManager).
            PushNotificationManager.requestAuthorizationAndRegister()
            // A push tapped before sign-in finished (cold start) opens its screen now.
            await MainActor.run { appState.openPendingNotificationTarget() }
            // Distribution clients: send the orders / payments / returns saved on the phone (cold start / sign-in).
            // Its own task, so a slow send never holds up anything above.
            Task { await DistributionSync.kickIfDistribution() }
        }
    }
}

struct MainTabView: View {
    @EnvironmentObject var appState: KiniAppState
    @Namespace private var animation // For Matched Geometry (Liquid Pod)
    /// Legacy manual override (Tata Tiscon-era hack). Kept so existing
    /// installs continue to work, but the SKU-derived `User.isCrmOnly`
    /// computed property is the new source of truth.
    @AppStorage("crm_only_mode") private var crmOnlyModeOverride: Bool = false
    /// The CRM module, presented full screen when the admin put "CRM" in the bottom bar (the same cover the side menu opens).
    @State private var showCRM = false

    /// True when the app should run in CRM-only mode — either because the
    /// client only purchased the CRM SKU, or the manual override is on, or the
    /// client is a pinned CRM-only tenant (Tata / BMW / Kinematic). The pin
    /// makes these tenants immune to the legacy/stale-session fallback that
    /// otherwise dropped them into the field-force shell before /auth/me
    /// re-hydrated entitlements — the exact bug BMW hit.
    private var crmOnlyMode: Bool {
        // A FIELD-FORCE-ONLY client (e.g. ByteBack) is never CRM-only. Force the
        // field-force shell even if the legacy per-device `crm_only_mode` toggle
        // was left on from a prior CRM session on this device — otherwise a
        // ByteBack rep lands in the CRM shell and hits "Module not enabled: crm".
        if ClientFeatures.isByteBack { return false }
        if crmOnlyModeOverride { return true }
        if ClientFeatures.isCrmOnly { return true }   // pinned-client OR SKU-derived
        return Session.currentUser?.isCrmOnly ?? false
    }

    /// Whether the Field Force tabs (Attendance, Route) should be visible.
    /// A pinned CRM-only tenant never shows them, even on a legacy session.
    private var hasFieldForce: Bool { ClientFeatures.hasFieldForceTabs }

    /// The bottom bar the admin arranged in Client Management (`app_ui_config.layout.tabs`): the ids after Home, in order,
    /// each already filtered by its own gate and hide flag. Nil = nothing was arranged — the built-in bar below, unchanged.
    private var layoutBar: [String]? { ClientFeatures.layoutBarTabs() }

    private func barTitle(_ id: String) -> String { BottomBarPlan.spec(for: id)?.title ?? id }
    private func barIcon(_ id: String) -> String { BottomBarPlan.spec(for: id)?.icon ?? "circle" }

    /// What a laid-out tab shows. The first three are the bar's own content tabs; New and Expenses are the existing tabs of
    /// the same name; every other id is an action tab, whose tap opens its screen instead (see `openBarAction`).
    @ViewBuilder
    private func layoutTabContent(_ id: String) -> some View {
        switch id {
        case "attendance": AttendanceView()
        case "route_plan": RoutePlansView()
        case "activity":   NavigationStack { ActivityFeedView() }
        case "new_form":   AdHocFormsView()
        case "expenses":   NavigationStack { ExpenseClaimsView() }
        default:           Color.clear   // an action tab is never left selected, so this is never on screen
        }
    }

    /// Open the screen an action tab stands for: the same destination as its side-menu entry.
    private func openBarAction(_ id: String) {
        guard let action = NavActions.action(id) else { return }
        switch action.target {
        case .route(let route): appState.activeSecondaryRoute = ModalRoute(route: route)
        case .crm:              showCRM = true
        }
    }

    /// An action tab opens its screen and the tab that was selected stays selected; a selection that no tab of this bar has
    /// (e.g. Home's "view all" asking for Route when Route is not in the bar) goes Home. Only a laid-out bar does this.
    private func handleBarSelection(from old: Int, to new: Int) {
        guard let bar = layoutBar else { return }
        switch BottomBarPlan.outcome(selected: new, bar: bar) {
        case .keep:
            break
        case .goHome:
            appState.selectedTab = 0
        case .runAction(let id):
            appState.selectedTab = BottomBarPlan.outcome(selected: old, bar: bar) == .keep ? old : 0
            openBarAction(id)
        }
    }

    var body: some View {
        // CRM-only deployments (e.g. Tata Tiscon, or any client with a CRM-only SKU)
        // get the full CRM tab shell as the root of the app — Dashboard / Leads /
        // Pipeline / Activities / More — so CRM feels like its own product.
        // Full-access clients keep the field-ops MainTabView and reach CRM via
        // the side menu, which presents the same CRMTabView as a fullScreenCover.
        if ClientFeatures.isBahwancy {
            // Bahwancy / AVOD planogram-only "Store audit" shell: pick a backend
            // store, then run a shelf audit. No field-force / CRM surface. Checked
            // first so this single-purpose client never lands in another shell.
            StoreAuditView()
        } else if ClientFeatures.isTelecaller {
            // Telecaller (outbound "Call Tracker", phase 1): a focused phone-agent
            // shell — My Calls / Follow-ups / Targets / More — with every
            // field/GPS surface hidden. Checked before crmOnlyMode because a
            // hybrid tenant (Rajkamal: field-force + CRM) is NOT crm-only, and a
            // telecaller there must still land in this shell, never the
            // field-ops one.
            TelecallerTabView()
        } else if crmOnlyMode {
            CRMTabView()
        } else {
            mainTabBody
        }
    }

    /// The bottom-bar tabs in order: Home first, then the admin's App-layout
    /// bar, or the ByteBack / field-force shells, each slot gated exactly as
    /// before. Built independently of how the tab bar renders them, so the same
    /// set works on the iOS 18 `Tab { }` API and the iOS 17 fallback.
    private var mainTabSpecs: [AdaptiveTabSpec] {
        var specs: [AdaptiveTabSpec] = [
            AdaptiveTabSpec(title: "Home", systemImage: "house", value: 0) { HomeView() },
        ]
        if let bar = layoutBar {
            // The admin's bar (Client Management → App layout): Home + up to four more, in their order.
            // `bar` is already filtered by each screen's gate and hide flag.
            for item in bar.prefix(4) {
                specs.append(AdaptiveTabSpec(title: barTitle(item), systemImage: barIcon(item),
                                             value: BottomBarPlan.tabValue(for: item)) { layoutTabContent(item) })
            }
        } else if ClientFeatures.isByteBack {
            // Route-less field-force shell: Home · Attendance · Activity · ➕ (the ➕ tab opens the
            // ad-hoc form picker). Each tab is gated by the per-client App Customization config (tabVisible).
            if ClientFeatures.tabVisible("attendance") {
                specs.append(AdaptiveTabSpec(title: ClientFeatures.labelFor("tabs", "attendance", default: "Attendance"),
                                             systemImage: "person.text.rectangle", value: 1) { AttendanceView() })
            }
            if ClientFeatures.tabVisible("activity") {
                specs.append(AdaptiveTabSpec(title: ClientFeatures.labelFor("tabs", "activity", default: "Activity"),
                                             systemImage: "square.grid.2x2", value: 2) { NavigationStack { ActivityFeedView() } })
            }
            if ClientFeatures.tabVisible("new_form") {
                specs.append(AdaptiveTabSpec(title: ClientFeatures.labelFor("tabs", "new_form", default: "New"),
                                             systemImage: "plus.circle.fill", value: 3) { AdHocFormsView() })
            }
        } else if hasFieldForce {
            if ClientFeatures.tabVisible("attendance") {
                specs.append(AdaptiveTabSpec(title: ClientFeatures.labelFor("tabs", "attendance", default: "Attendance"),
                                             systemImage: "person.text.rectangle", value: 1) { AttendanceView() })
            }
            if ClientFeatures.tabVisible("route_plan") {
                specs.append(AdaptiveTabSpec(title: ClientFeatures.labelFor("tabs", "route_plan", default: "Route"),
                                             systemImage: "map", value: 2) { RoutePlansView() })
            }
            // Ad-hoc forms: any field-force client with the Form Builder module gets a "New" tab (the same
            // entry point ByteBack uses, generalised). Gated by tabVisible so an admin can hide it per client.
            if ClientFeatures.hasFormBuilder && ClientFeatures.tabVisible("new_form") {
                specs.append(AdaptiveTabSpec(title: ClientFeatures.labelFor("tabs", "new_form", default: "New"),
                                             systemImage: "plus.circle.fill", value: 3) { AdHocFormsView() })
            }
            // Expenses: opt-in per client; sits in the last slot (value 4 never collides with the fixed values above).
            if ClientFeatures.showsExpensesTab {
                specs.append(AdaptiveTabSpec(title: ClientFeatures.labelFor("tabs", "expenses", default: "Expenses"),
                                             systemImage: "receipt", value: 4) { NavigationStack { ExpenseClaimsView() } })
            }
        }
        return specs
    }

    private var mainTabBody: some View {
        // The bottom tab bar. AdaptiveTabView uses the native iOS 18 `Tab { }`
        // API where available (iOS 26 keeps Liquid Glass + minimize-on-scroll)
        // and the classic tab API on iOS 17, so the app can run on iOS 17.
        // Attendance + Route are Field Force features; clients without that
        // SKU only see the Home tab.
        AdaptiveTabView(selection: $appState.selectedTab, tabs: mainTabSpecs)
        .tint(Brand.red)
        .onChange(of: appState.selectedTab) { old, new in
            handleBarSelection(from: old, to: new)
        }
        // "CRM" as an action tab opens the CRM module the way the side menu does; its "Switch to Field Force" row closes it.
        .fullScreenCover(isPresented: $showCRM) {
            CRMTabView(onExit: { showCRM = false })
                .environmentObject(appState)
        }
        .overlay(alignment: .bottom) {
            if appState.showGlobalSuccess {
                SuccessOverlay(message: appState.lastSuccessMessage) {
                    withAnimation { appState.showGlobalSuccess = false }
                }
                .transition(.asymmetric(insertion: .move(edge: .bottom), removal: .opacity))
                .padding(.bottom, 90)
                .zIndex(200)
            }
        }
        .overlay {
            SideMenuView(isOpen: $appState.showSideMenu)
        }
        // Outlet detail is presented as a real full-screen cover (Apple HIG)
        // rather than an overlay so it gets standard iOS modal behaviour
        // (slide-in, safe-area handling, NavigationStack chrome) and the
        // left-edge text cropping seen in the prior overlay layout is gone.
        // Using `isPresented` (not `item:`) because @Published optionals have
        // tripped the SwiftUI presentation machinery in some iOS 18 builds,
        // which manifested as the app hanging on splash after the previous
        // PR landed.
        .fullScreenCover(isPresented: Binding(
            get: { appState.selectedOutlet != nil },
            set: { presented in if !presented { appState.selectedOutlet = nil } }
        )) {
            StoreVisitView()
                .environmentObject(appState)
        }
        .onReceive(NotificationCenter.default.publisher(for: .triggerCamera)) { _ in
            print("📸 [MainTab] Caught Broadcast Signal - Forcing Camera Presentation")
            appState.triggerCamera()
        }
        .onChange(of: appState.capturedSelfie) { _, newSelfie in
            // Single, post-migration onChange handler. The previous code had
            // a duplicate zero-param `.onChange(of: capturedSelfie)` left over
            // from PR #46's deprecation migration; both fired on every change
            // and the second one always saw nil (since the first nilled the
            // value), but the doubled render churn was a real cost.
            guard let img = newSelfie else { return }
            print("📸 [Root] Captured Selfie handoff. Triggering attendance logic...")
            appState.capturedSelfie = nil
            appState.attendanceVM.selfie = img
            if let loc = LocationTrackingService.shared.lastLocation {
                Task { await appState.attendanceVM.toggleAttendance(loc: loc) }
            } else {
                appState.attendanceVM.message = "Waiting for GPS... Tap Check-in again."
            }
        }
        .task {
            // --- STABILITY: Initial Data Load ---
            // We fetch dashboard data ONLY ONCE when the main UI settles.
            print("📡 [MainTab] Performing Initial Dashboard Refresh")
            await appState.attendanceVM.refresh()

            // Hand the location service the cadence + ping hook on EVERY launch,
            // checked in or not: the cadence itself now rides on the `.shift` hold,
            // so a rep who checks in later in the session starts pinging straight
            // away instead of having to relaunch the app first.
            appState.configureLiveTracking()

            // Auto-resume tracking if the restored session is already on shift.
            if appState.today?.isIn == true {
                LocationTrackingService.shared.startTracking(for: .shift)
            }
        }
    }
}

struct TabBtn: View {
    let i: String; let l: String; let s: Bool
    let ns: Namespace.ID
    let a: () -> Void
    
    var body: some View {
        Button(action: a) {
            VStack(spacing: 2) {
                ZStack {
                    if s {
                        ZStack {
                            Capsule()
                                .fill(.regularMaterial)
                                .opacity(0.6)
                                .scaleEffect(1.3)
                                .matchedGeometryEffect(id: "pod", in: ns)
                            
                            Capsule()
                                .stroke(
                                    LinearGradient(
                                        colors: [Color(uiColor: .label).opacity(0.2), .clear],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    ),
                                    lineWidth: 1
                                )
                                .matchedGeometryEffect(id: "pod_glint", in: ns)
                        }
                        .frame(width: 44, height: 28)
                        .shadow(color: .black.opacity(0.1), radius: 5, x: 0, y: 2)
                    }
                    
                    Image(systemName: s ? "\(i).fill" : i)
                        .font(.system(size: 19, weight: s ? .black : .bold))
                        .symbolEffect(.bounce, value: s)
                        .foregroundStyle(s ? AnyShapeStyle(Color(uiColor: .label)) : AnyShapeStyle(Color(uiColor: .secondaryLabel)))
                        .scaleEffect(s ? 1.2 : 1.0)
                }
                Text(l)
                    .font(.system(size: 8, weight: .black, design: .rounded))
                    .foregroundStyle(s ? AnyShapeStyle(Color(uiColor: .label)) : AnyShapeStyle(Color(uiColor: .secondaryLabel)))
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct HomeView: View {
    @EnvironmentObject var appState: KiniAppState
    @StateObject var vm = HomeViewModel()
    /// This month's sales / collection targets (opt-in per client: the card below the tiles only appears for a
    /// client that configured rupee targets — see RupeeTargets).
    @StateObject private var targets = MyTargetsViewModel()
    /// Rajkamal-only: presents the ad-hoc Marketing Visit flow (GPS Start →
    /// End tied to a lead) as a full-screen cover. Gated on
    /// `ClientFeatures.isRajkamal` so no other tenant sees the card.
    @State private var showMarketingVisit = false
    // Emergency SOS popup (shown in place, gated on the emergency_sos module).
    @State private var showSosConfirm = false
    @State private var sosSending = false
    @State private var sosSent = false

    /// Fire the SOS: posts the rep's last known location to the backend, which
    /// notifies supervisors + admins. Shown as a popup, not a separate screen.
    private func triggerSos() async {
        sosSending = true
        let loc = LocationTrackingService.shared.lastLocation
        let ok = await KinematicRepository.shared.triggerSOS(
            latitude: loc?.coordinate.latitude ?? 0,
            longitude: loc?.coordinate.longitude ?? 0
        )
        sosSending = false
        if ok { sosSent = true }
    }

    @ViewBuilder
    private func homeBlockView(_ block: HomeBlock) -> some View {
        switch block {
        case .tiles(let ids): homeTiles(ids)
        case .myTargets:      myTargetsBlock
        case .session:        sessionBlock
        case .route:          routeBlock
        }
    }

    // Home stat tiles — each is admin-manageable per client
    // (App Customization → Home: stores / visited / forms) and
    // relabelable. Hidden ids drop out; the rest keep their slot.
    // The first two tiles of a run share a row, a third is full width (the built-in order is Stores · Visited / Forms).
    private func homeTiles(_ ids: [String]) -> some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                ForEach(Array(ids.prefix(2)), id: \.self) { id in
                    homeTile(id)
                }
            }
            ForEach(Array(ids.dropFirst(2)), id: \.self) { id in
                homeTile(id)
            }
        }
        .padding(.horizontal, 20)
    }

    @ViewBuilder
    private func homeTile(_ id: String) -> some View {
        switch id {
        case "stores":
            if ClientFeatures.homeVisible("stores") {
                StatTile(label: ClientFeatures.labelFor("home", "stores", default: "Store Target"), value: "\(vm.totalStoreCount)", icon: "storefront.fill", color: Brand.red)
            }
        case "visited":
            if ClientFeatures.homeVisible("visited") {
                StatTile(label: ClientFeatures.labelFor("home", "visited", default: "Visited"), value: "\(vm.visitedStoreCount)", icon: "checkmark.seal.fill", color: .green)
            }
        default:
            if ClientFeatures.homeVisible("forms") {
                StatTile(label: ClientFeatures.labelFor("home", "forms", default: "Data Forms Submitted Today"), value: "\(vm.data?.summary?.tffCount ?? 0)", icon: "doc.text.fill", color: Brand.red)
            }
        }
    }

    // My targets — below the tiles; draws nothing at all unless the client has rupee targets.
    private var myTargetsBlock: some View {
        MyTargetsCard(model: targets, title: ClientFeatures.labelFor("home", "my_targets", default: "My targets"),
                      horizontalPadding: 20)
    }

    // The cards that are not admin-ordered: the session timer, the travel prompt, and the submission / broadcast card.
    @ViewBuilder
    private var sessionBlock: some View {
        SessionCard(record: appState.today).padding(.horizontal, 20)

        // After check-out: the way back into "Add today's travel to expenses" (clients whose expense policy
        // pays GPS distance; draws nothing for everyone else, until added or closed for the day).
        TravelPromptCard()

        if vm.showSubmissionSuccess {
            HStack(spacing: 15) {
                ZStack {
                    Circle().fill(Color.green.opacity(0.15)).frame(width: 44, height: 44)
                    Image(systemName: "checkmark.seal.fill").font(.title3).foregroundColor(.green)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Submission Successful!").font(.headline).foregroundColor(Color(uiColor: .label))
                    Text("Thank you for your response.").font(.caption).foregroundColor(.secondary)
                }
                Spacer()
            }
            .padding(18)
            .background(RoundedRectangle(cornerRadius: 16).fill(Color(uiColor: .secondarySystemBackground)))
            .padding(.horizontal, 32).transition(.scale.combined(with: .opacity))
        } else if let b = vm.data?.broadcast, !(vm.data?.alreadyAnswered ?? b.alreadyAnswered) {
            BroadcastCard(broadcast: b) { selectedIndex in
                Task { await vm.submitBroadcastAnswer(id: b.id, selectedIndex: selectedIndex) }
            }
            .padding(.horizontal, 20)
        }
    }

    // Home "Today's Route" preview — admin-manageable per client
    // (App Customization → Home: todays_route) and relabelable.
    @ViewBuilder
    private var routeBlock: some View {
        if ClientFeatures.homeVisible("todays_route") {
          VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(ClientFeatures.labelFor("home", "todays_route", default: "TODAY'S ROUTE")).font(.system(size: 11, weight: .bold)).foregroundColor(.secondary).tracking(1)
                Spacer()
                Button(action: {
                    if appState.today?.checkinAt != nil { appState.selectedTab = 2 }
                }) {
                    Text("VIEW ALL").font(.system(size: 11, weight: .bold)).foregroundColor(appState.today?.checkinAt != nil ? .red : .gray)
                }
            }
            let previewOutlets = Array(vm.uniqueOutlets.prefix(3))
            if appState.today?.checkinAt == nil {
                HStack {
                    Image(systemName: "lock.fill").foregroundColor(.gray)
                    Text("Check in to unlock route").font(.caption).foregroundColor(.gray)
                }
                .padding(.vertical, 8)
            } else if !previewOutlets.isEmpty {
                ForEach(previewOutlets) { outlet in
                    Button(action: {
                        withAnimation(.spring()) { appState.selectedOutlet = outlet; appState.selectedTab = 2 }
                    }) {
                        RoutePreviewRow(outlet: outlet)
                    }
                }
            } else {
                Text("No stores assigned for today").font(.subheadline).foregroundColor(.secondary).padding(.vertical, 8)
            }
          }
          .padding(20)
          .background(RoundedRectangle(cornerRadius: 18).fill(Color(uiColor: .secondarySystemBackground)))
          .padding(.horizontal, 20)
        }
    }

    var body: some View {
        ZStack {
            ScrollView {
                VStack(spacing: 26) {
                    HStack(spacing: 10) {
                        KinematicBrandMark(size: 32)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Kinematic").font(.title2.bold()).foregroundColor(Color(uiColor: .label))
                            Text("Field Operations Hub").font(.caption).fontWeight(.semibold).foregroundColor(.secondary).tracking(0.5)
                        }
                        Spacer()
                        // Emergency SOS — compact top button; taps show a confirm
                        // popup in place (not a separate screen). Gated on the
                        // emergency_sos module.
                        if ClientFeatures.hasEmergencySOS {
                            Button { showSosConfirm = true } label: {
                                Text("SOS")
                                    .font(.system(size: 13, weight: .heavy))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 12)
                                    .frame(height: 40)
                                    .background(Capsule().fill(Color.red))
                            }
                            .accessibilityLabel("Emergency SOS")
                        }
                        Button(action: { withAnimation { appState.showSideMenu = true } }) {
                            Image(systemName: "line.3.horizontal")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundColor(Color(uiColor: .label))
                                .frame(width: 40, height: 40)
                                .background(Color(uiColor: .secondarySystemBackground), in: Circle())
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 8)

                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Summary").font(.subheadline).foregroundColor(.secondary)
                            Text(Session.currentUser?.name ?? "Field Executive").font(.title2).fontWeight(.bold).foregroundColor(Color(uiColor: .label))
                        }
                        Spacer()
                        // Refresh button removed — pull-down on the
                        // ScrollView (.refreshable below) is the only refresh
                        // gesture so the toolbar stays uncluttered.
                        Button(action: { appState.logout() }) {
                            Image(systemName: "power").font(.system(size: 14, weight: .medium)).frame(width: 36, height: 36).background(Color.red.opacity(0.12), in: Circle()).foregroundColor(.red)
                        }
                    }
                    .padding(.horizontal, 20)

                    SelfieStatusCard(record: appState.today).padding(.horizontal, 20)

                    // Late line, offline-punch notice, travel-mode chip (each only for a client whose attendance rules
                    // produce it; draws nothing otherwise).
                    AttendanceStatusExtras(vm: appState.attendanceVM, showsPunchMessage: true).padding(.horizontal, 20)

                    // Marketing Visit (Rajkamal) — prominent entry into the
                    // ad-hoc GPS Start → End visit flow. Rajkamal is a hybrid
                    // (field-force + CRM) tenant running this field-force shell,
                    // so the card lives on Home. Gated strictly on the client id.
                    if ClientFeatures.isRajkamal && ClientFeatures.homeVisible("marketing_visit") {
                        Button {
                            showMarketingVisit = true
                        } label: {
                            HStack(spacing: 14) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 12)
                                        .fill(Brand.red.opacity(0.15))
                                        .frame(width: 46, height: 46)
                                    Image(systemName: "figure.walk.motion")
                                        .font(.system(size: 20, weight: .semibold))
                                        .foregroundColor(Brand.red)
                                }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(ClientFeatures.labelFor("home", "marketing_visit", default: "Marketing Visit"))
                                        .font(.system(size: 16, weight: .bold))
                                        .foregroundColor(Color(uiColor: .label))
                                    Text("Start a GPS visit for a customer")
                                        .font(.caption).foregroundColor(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundColor(.secondary)
                            }
                            .padding(18)
                            .background(RoundedRectangle(cornerRadius: 18).fill(Color(uiColor: .secondarySystemBackground)))
                        }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 20)
                    }

                    // The admin-manageable cards (stat tiles, My targets, the session / broadcast cards, Today's Route), drawn in
                    // the built-in order unless the admin arranged Home in Client Management (app_ui_config.layout.home).
                    ForEach(HomeLayout.blocks(listed: ClientFeatures.layoutOrder("home")), id: \.self) { block in
                        homeBlockView(block)
                    }

                    Spacer().frame(height: 110)
                }
            }
            .refreshable {
                async let t: Void = targets.loadIfEnabled()
                await vm.refresh()
                await t
            }
        }
        .onAppear {
            Task { await vm.refresh() }
            Task { await targets.loadIfEnabled() }
        }
        // Rajkamal ad-hoc Marketing Visit flow. Presented full-screen with its
        // own NavigationStack so MarketingVisitView (which carries no nav chrome
        // of its own) gets a title bar + the "Done" closer.
        .fullScreenCover(isPresented: $showMarketingVisit) {
            NavigationStack {
                MarketingVisitView(onClose: { showMarketingVisit = false })
            }
        }
        // Opt-in prompts hosted by Home (nothing for a client that did not turn them on): "Add today's travel to
        // expenses?" after the final check-out, and the rate-the-app prompt.
        .homePrompts()
        .alert("Send SOS alert?", isPresented: $showSosConfirm) {
            Button("Send SOS", role: .destructive) { Task { await triggerSos() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your manager and admins will be alerted immediately with your current location.")
        }
        .alert("SOS sent", isPresented: $sosSent) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Your manager and admins have been alerted with your location.")
        }
    }
}

// --- SHARED COMPONENTS ---

struct SelfieStatusCard: View {
    @EnvironmentObject var appState: KiniAppState
    let record: AttendanceRecord?
    @State private var showCheckoutAlert = false
    /// A client whose attendance rule says no selfie sees "Check-In", not "Selfie" (everyone else: the text it always had).
    @ObservedObject private var rulesStore = AttendanceRulesStore.shared

    var isIn: Bool { record?.isIn ?? false }
    
    var body: some View {
        // Sessions-aware (multiple check-in/out per day): check-in intent whenever not
        // currently clocked in; "ended" = clocked in earlier and currently out (not a lock).
        let isCheckInIntent = !(appState.today?.isClockedIn ?? false)
        let isShiftEnded = appState.today?.hasCheckedOut ?? false
        // The card's words: the ones it always had, unless the client's attendance rule says no selfie.
        let needsSelfie: Bool = rulesStore.rules.selfieRequired
        let headline: String = AttendancePunch.headline(shiftEnded: isShiftEnded, isIn: isIn, hasCheckin: record?.checkinAt != nil, selfieRequired: needsSelfie)
        let tapHint: String = AttendancePunch.tapHint(selfieRequired: needsSelfie)
        let glyph: String = AttendancePunch.actionGlyph(shiftEnded: isShiftEnded, selfieRequired: needsSelfie)

        Button(action: {
            // Multiple check-in/out per day: a clocked-out rep taps to check in again.
            if isCheckInIntent {
                appState.attendanceVM.startFlow()
            } else {
                showCheckoutAlert = true
            }
        }) {
            HStack(spacing: 20) {
                // Branded Indicator
                ZStack {
                    Circle()
                        .fill(isIn ? Color.green.opacity(0.15) : Color.red.opacity(0.15))
                        .frame(width: 56, height: 56)
                    
                    Image(systemName: isIn ? "person.badge.shield.checkmark.fill" : "person.badge.key.fill")
                        .font(.title2)
                        .foregroundColor(isIn ? .green : .red)
                        .symbolEffect(.pulse, value: !isIn)
                }
                
                VStack(alignment: .leading, spacing: 6) {
                    // Explicit Status Badge
                    HStack(spacing: 6) {
                        Text(isIn ? "CHECKED IN" : "OFFLINE")
                            .font(.system(size: 10, weight: .black))
                            .foregroundColor(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(isIn ? Color.green : Color.red)
                            .clipShape(Capsule())
                        
                        if let _ = record?.checkoutAt, !isIn {
                            Text("SHIFT PAUSED")
                                .font(.system(size: 10, weight: .black))
                                .foregroundColor(.orange)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.orange.opacity(0.1))
                                .clipShape(Capsule())
                        }
                    }
                    
                    Text(headline)
                        .font(.system(size: 18, weight: .black, design: .rounded))
                        .foregroundColor(Color(uiColor: .label))

                    Text(isShiftEnded ? "Tap to check in again" : (isIn ? "Ongoing since \(formatTime(record?.checkinAt))" : (record?.checkinAt == nil ? tapHint : "Last seen at \(formatTime(record?.checkoutAt))")))
                        .font(.caption)
                        .fontWeight(.bold)
                        .foregroundColor(.secondary)
                }
                
                Spacer()
                
                // Action Glyph (Dynamic)
                Image(systemName: glyph)
                    .font(.title3)
                    .foregroundColor(.white)
                    .frame(width: 44, height: 44)
                    .background(Brand.red, in: Circle())
            }
            .padding(20)
            // Flat CRM-style card. Status stays legible via the badge + the
            // green/red indicator disc, but the card chrome matches the CRM.
            .background(RoundedRectangle(cornerRadius: 18).fill(Color(uiColor: .secondarySystemBackground)))
        }
        .alert("End shift?", isPresented: $showCheckoutAlert) {
            Button("Stay clocked in", role: .cancel) { }
            Button("Clock out", role: .destructive) {
                // Parity with the full Attendance screen: route check-out through startFlow(), which opens the
                // check-out selfie camera when the client requires a selfie (and punches with GPS only when it
                // doesn't). Previously a NON-executive with a GPS fix was clocked out directly from here, so no
                // check-out selfie was ever captured — the selfie-required clients lost the check-out selfie.
                appState.attendanceVM.startFlow()
            }
        } message: {
            Text(rulesStore.rules.selfieRequired
                 ? "You'll take a quick check-out selfie to confirm. Once you clock out you won't be able to clock in again today — make sure you've finished all visits and submissions."
                 : "Once you clock out you won't be able to clock in again today — make sure you've finished all visits and submissions.")
        }
    }
}

struct StatTile: View {
    let label: String; let value: String; let icon: String
    // `color` retained for call-site compatibility, but the field-ops home now
    // follows the CRM design system: a single Brand.red accent on flat
    // secondarySystemBackground cards (no multi-colour glass), matching the
    // CRM dashboard's KPI tiles.
    var color: Color = Brand.red
    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle().fill(Brand.red.opacity(0.12)).frame(width: 42, height: 42)
                Image(systemName: icon).foregroundColor(Brand.red).font(.system(size: 17, weight: .bold))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(value)
                    .font(.system(size: 22, weight: .black))
                    .foregroundColor(Color(uiColor: .label))
                    .lineLimit(1).minimumScaleFactor(0.6)
                Text(label.uppercased())
                    .font(.system(size: 9, weight: .black)).tracking(0.5)
                    .foregroundColor(.gray)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 16).fill(Color(uiColor: .secondarySystemBackground)))
    }
}

struct SessionCard: View {
    let record: AttendanceRecord?
    var body: some View {
        if let ciStr = record?.checkinAt, let ci = parseISO(ciStr) {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                SessionCardContent(checkinDate: ci, checkoutDate: parseISO(record?.checkoutAt), now: context.date)
            }
        } else {
            SessionCardContent(checkinDate: nil, checkoutDate: nil, now: .now)
        }
    }
}

struct SessionCardContent: View {
    @EnvironmentObject var appState: KiniAppState
    let checkinDate: Date?
    let checkoutDate: Date?
    let now: Date
    
    private var isActive: Bool { appState.today?.isIn ?? false }
    private var startDate: Date? {
        if let first = appState.today?.firstCheckinAt, let date = parseISO(first) { return date }
        return checkinDate
    }
    private var endDate: Date {
        if isActive { return now }
        let lastDisplay = appState.today?.lastCheckoutAt ?? appState.today?.checkoutAt
        if let str = lastDisplay, let date = parseISO(str) { return date }
        return checkoutDate ?? now
    }
    private var elapsed: TimeInterval { 
        // Logic: Total working time = Past total duration + Current session elapsed time
        let pastDuration = Double(appState.today?.totalDuration ?? 0)
        guard let start = checkinDate, isActive else { return pastDuration }
        let currentSession = max(0, now.timeIntervalSince(start))
        return pastDuration + currentSession
    }
    private var progress: Double { min(elapsed / (9 * 3600), 1.0) } // Increased target to 9h for full-day visibility
    private var elapsedLabel: String {
        let h = Int(elapsed) / 3600; let m = (Int(elapsed) % 3600) / 60; let s = Int(elapsed) % 60
        return String(format: "%02d:%02d:%02d", h, m, s)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("TOTAL DAILY SHIFT").font(.system(size: 11, weight: .bold)).foregroundStyle(.secondary).tracking(1)
                Spacer()
                if startDate != nil {
                    HStack(spacing: 4) {
                        if isActive { Circle().fill(.green).frame(width: 6, height: 6) }
                        Text(isActive ? "ACTIVE" : "COMPLETED").font(.system(size: 9, weight: .black)).foregroundStyle(isActive ? .green : .secondary)
                    }
                }
            }
            if let start = startDate {
                HStack(spacing: 16) {
                    ZStack {
                        Circle().stroke(Color.primary.opacity(0.08), lineWidth: 8)
                        Circle().trim(from: 0, to: progress).stroke(progress >= 1.0 ? Color.green : Brand.red, style: StrokeStyle(lineWidth: 8, lineCap: .round)).rotationEffect(.degrees(-90))
                        VStack(spacing: 1) {
                            Text("\(Int(progress * 100))%").font(.system(size: 16, weight: .black, design: .rounded))
                            Text("of 9h").font(.system(size: 8, weight: .semibold)).foregroundStyle(.secondary)
                        }
                        .scaleEffect(isActive ? (1.0 + 0.05 * sin(now.timeIntervalSince1970 * 2)) : 1.0)
                    }
                    .frame(width: 72, height: 72)
                    VStack(alignment: .leading, spacing: 10) {
                        SessionTimeRow(label: "First Check-In", value: start.formatted(date: .omitted, time: .shortened), icon: "arrow.right.circle.fill", color: .green)
                        if !isActive { 
                            SessionTimeRow(label: "Final Check-Out", value: endDate.formatted(date: .omitted, time: .shortened), icon: "arrow.left.circle.fill", color: .red) 
                        }
                        else { SessionTimeRow(label: "Total Elapsed", value: elapsedLabel, icon: "timer", color: .orange) }
                    }
                    Spacer()
                }
            } else {
                HStack(spacing: 12) {
                    Image(systemName: "clock.badge.questionmark").font(.title2).foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("No session started").font(.subheadline).fontWeight(.semibold)
                        Text("Check in to begin your daily shift tracking").font(.caption).foregroundStyle(.secondary)
                    }
                }.padding(.vertical, 4)
            }
        }
        .padding(20)
        .background(RoundedRectangle(cornerRadius: 18).fill(Color(uiColor: .secondarySystemBackground)))
    }
}

struct SessionTimeRow: View {
    let label: String; let value: String; let icon: String; let color: Color
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon).font(.caption).foregroundStyle(color).frame(width: 14)
            VStack(alignment: .leading, spacing: 0) {
                Text(label).font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
                Text(value).font(.system(size: 14, weight: .bold, design: .rounded)).foregroundStyle(Color(uiColor: .label))
            }
        }
    }
}

struct BroadcastCard: View {
    let broadcast: BroadcastQuestion; let onAnswer: (Int) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                HStack(spacing: 6) { Image(systemName: "megaphone.fill").font(.caption); Text("ANNOUNCEMENT").font(.system(size: 10, weight: .bold)).tracking(1) }.foregroundColor(Brand.red)
                Spacer()
                if broadcast.alreadyAnswered { Text("ANSWERED").font(.system(size: 8, weight: .bold)).padding(4).background(Color.green.opacity(0.2)).foregroundColor(.green).cornerRadius(4) }
            }
            Text(broadcast.question).font(.subheadline).fontWeight(.bold).foregroundColor(Color(uiColor: .label)).lineLimit(3)
            if !broadcast.alreadyAnswered {
                VStack(spacing: 8) {
                    ForEach(Array(broadcast.options.prefix(3).enumerated()), id: \.offset) { index, opt in
                        Button(action: { onAnswer(index) }) {
                            HStack { Text(opt.label).font(.caption).foregroundColor(Color(uiColor: .label)); Spacer(); Image(systemName: "circle").font(.caption).foregroundColor(.gray) }.padding(10).background(Color(uiColor: .label).opacity(0.05)).cornerRadius(10)
                        }
                    }
                }
            }
        }
        .padding(20)
        .background(RoundedRectangle(cornerRadius: 18).fill(Color(uiColor: .secondarySystemBackground)))
    }
}

struct RoutePreviewRow: View {
    let outlet: RouteOutlet
    var body: some View {
        HStack {
            Image(systemName: outlet.status == "visited" ? "checkmark.circle.fill" : "storefront").foregroundColor(outlet.status == "visited" ? .green : .gray)
            VStack(alignment: .leading) {
                Text(outlet.storeName ?? "Unknown Store").font(.subheadline).fontWeight(.bold).foregroundColor(Color(uiColor: .label))
                if let activities = outlet.activities, !activities.isEmpty { Text("\(activities.count) tasks assigned").font(.system(size: 10)).foregroundColor(.gray) }
            }
            Spacer(); Image(systemName: "chevron.right").font(.caption).foregroundColor(.gray)
        }
    }
}

/// Hands a stop (or the whole remaining beat) to Google Maps for turn-by-turn.
/// Uses the universal https dir links: iOS routes them into the Google Maps
/// APP when it's installed and falls back to the browser otherwise — no
/// LSApplicationQueriesSchemes entry needed because we never call canOpenURL.
enum MapsNavigator {
    static func navigate(toLat lat: Double, lng: Double) {
        open("https://www.google.com/maps/dir/?api=1&destination=\(lat),\(lng)&travelmode=driving")
    }

    /// Whole route in optimized visit order: intermediate stops become
    /// waypoints (Google Maps caps them at 9 — keep the first 9 in order),
    /// destination = the final stop. Origin is left empty so Maps starts
    /// from the rep's live location.
    static func navigateRoute(_ stops: [(lat: Double, lng: Double)]) {
        guard let last = stops.last else { return }
        var s = "https://www.google.com/maps/dir/?api=1&destination=\(last.lat),\(last.lng)&travelmode=driving"
        let mids = stops.dropLast().prefix(9).map { "\($0.lat),\($0.lng)" }.joined(separator: "%7C")
        if !mids.isEmpty { s += "&waypoints=\(mids)" }
        open(s)
    }

    private static func open(_ s: String) {
        guard let url = URL(string: s) else { return }
        UIApplication.shared.open(url)
    }
}

struct RoutePlansView: View {
    @EnvironmentObject var appState: KiniAppState
    @StateObject var vm = RoutePlansViewModel()
    var body: some View {
        // Root ContentView already lays VibrantBackgroundView on the global
        // canvas; a second one stacked here just doubled the blur cost.
        ZStack {
            VStack(spacing: 0) {
                HStack {
                    Button(action: { withAnimation { appState.showSideMenu = true } }) {
                        Image(systemName: "line.3.horizontal")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(Color(uiColor: .label))
                            .frame(width: 40, height: 40)
                            .background(Color(uiColor: .secondarySystemBackground), in: Circle()) 
                    }
                    Text("Today's Route").font(.title3).fontWeight(.bold).foregroundColor(Color(uiColor: .label)).padding(.leading, 8)
                    Spacer()
                    // Navigate the remaining beat in Google Maps (visit order
                    // preserved as waypoints). Hidden when no pending stop has
                    // coordinates.
                    if !remainingGeoStops.isEmpty {
                        Button(action: { MapsNavigator.navigateRoute(remainingGeoStops) }) {
                            Image(systemName: "arrow.triangle.turn.up.right.diamond.fill")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundColor(.blue)
                                .frame(width: 40, height: 40)
                                .background(Color(uiColor: .secondarySystemBackground), in: Circle())
                        }
                    }
                    // Optimize my beat — only when the client carries the module.
                    if ClientFeatures.hasRouteOptimization {
                        Button(action: { Task { await vm.optimize() } }) {
                            Group {
                                if vm.optimizing {
                                    ProgressView()
                                } else {
                                    Image(systemName: "wand.and.stars")
                                        .font(.system(size: 16, weight: .semibold))
                                        .foregroundColor(Color(uiColor: .label))
                                }
                            }
                            .frame(width: 40, height: 40)
                            .background(Color(uiColor: .secondarySystemBackground), in: Circle())
                        }
                        .disabled(vm.optimizing)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 8)
                
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        Text("Route Details").font(.largeTitle).fontWeight(.black).foregroundColor(Color(uiColor: .label)).padding(.horizontal, 20)

                        // PROGRESS HEADER — surfaces the totals/percent fields
                        // that Android + dashboard already show. Sums across
                        // all plans for the day; falls back to local counts.
                        if !vm.plans.isEmpty {
                            RoutePlanProgressHeader(plans: vm.plans).padding(.horizontal, 20)
                        }

                        // Result of an "optimize my beat" run (module route_optimization).
                        if let msg = vm.optimizeMessage {
                            HStack(spacing: 8) {
                                Image(systemName: "wand.and.stars")
                                Text(msg).font(.footnote).fontWeight(.semibold)
                            }
                            .foregroundColor(Color(uiColor: .label))
                            .padding(.horizontal, 14).padding(.vertical, 10)
                            .background(Color(uiColor: .secondarySystemBackground), in: Capsule())
                            .padding(.horizontal, 20)
                            .transition(.opacity)
                        }

                        let isShiftEnded = appState.today?.checkoutAt != nil
                        if appState.today?.checkinAt == nil {
                            VStack(spacing: 20) {
                                Image(systemName: "lock.shield.fill")
                                    .font(.system(size: 64))
                                    .foregroundStyle(LinearGradient(colors: [.red, .orange], startPoint: .top, endPoint: .bottom))
                                    .padding(.bottom, 10)
                                Text("SHIFT RESTRICTED").font(.system(size: 12, weight: .black)).tracking(2).foregroundColor(.red)
                                Text("Checkpoint Required").font(.title2).fontWeight(.black).foregroundColor(Color(uiColor: .label))
                                Text("Your route plans and store tasks are locked until your first check-in of the day is completed.").font(.subheadline).multilineTextAlignment(.center).foregroundColor(.secondary).padding(.horizontal, 20)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.top, 80)
                        }
                        else if isShiftEnded {
                             VStack(spacing: 12) {
                                HStack {
                                    Image(systemName: "flag.checkered").foregroundColor(.gray)
                                    Text("SHIFT COMPLETED").font(.system(size: 10, weight: .black)).tracking(1).foregroundColor(.gray)
                                    Spacer()
                                }
                                .padding(.horizontal, 20).padding(.top, 10)
                                
                                ForEach(vm.plans) { plan in ForEach(orderedOutlets(plan)) { outlet in OutletCard(outlet: outlet) } }
                             }
                        }
                        else if vm.isLoading && vm.plans.isEmpty { ProgressView().tint(.red).frame(maxWidth: .infinity).padding(.top, 50) }
                        else if vm.plans.isEmpty {
                            VStack(spacing: 15) { Image(systemName: "calendar.badge.exclamationmark").font(.system(size: 50)).foregroundColor(.gray); Text("No routes planned for today").foregroundColor(.gray) }.frame(maxWidth: .infinity).padding(.top, 100)
                        } else {
                            ForEach(vm.plans) { plan in ForEach(plan.outlets ?? []) { outlet in OutletCard(outlet: outlet) } }
                        }
                        Spacer().frame(height: 120)
                    }
                }
                .refreshable { await vm.refresh() }
            }
        }.onAppear { Task { await vm.refresh() } }
    }

    /// Pending stops (not yet visited) with coordinates, in visit order —
    /// the payload for the header's "navigate my beat" hand-off to Maps.
    private var remainingGeoStops: [(lat: Double, lng: Double)] {
        vm.plans.flatMap { orderedOutlets($0) }
            .filter { o in
                let s = (o.status ?? "").lowercased()
                return !(s == "visited" || s == "completed" || o.checkoutAt != nil)
            }
            .compactMap { o in
                guard let la = o.storeLat, let ln = o.storeLng else { return nil }
                return (lat: la, lng: ln)
            }
    }

    /// Sort outlets by visit_order (Android parity). Outlets without an
    /// order are appended at the end in their decoded sequence.
    private func orderedOutlets(_ plan: RoutePlan) -> [RouteOutlet] {
        // Stable sort: outlets with a visit_order come first in ascending
        // order; outlets without one fall back to their decoded sequence.
        (plan.outlets ?? []).enumerated()
            .sorted { lhs, rhs in
                switch (lhs.element.visitOrder, rhs.element.visitOrder) {
                case let (l?, r?): return l < r
                case (.some, .none): return true
                case (.none, .some): return false
                case (.none, .none): return lhs.offset < rhs.offset
                }
            }
            .map { $0.element }
    }
}

/// Mirrors the dashboard / Android progress strip: total / visited counts
/// and a horizontal completion bar. Sums across all plans for the day.
struct RoutePlanProgressHeader: View {
    let plans: [RoutePlan]

    private var totals: (total: Int, visited: Int, pct: Double) {
        let total = plans.reduce(0) { $0 + ($1.totalOutlets ?? $1.outlets?.count ?? 0) }
        let visited = plans.reduce(0) { sum, p in
            sum + (p.visitedOutlets ?? (p.outlets ?? []).filter {
                ($0.status ?? "").lowercased() == "completed" ||
                ($0.status ?? "").lowercased() == "visited" ||
                $0.checkoutAt != nil
            }.count)
        }
        let pct = total > 0 ? Double(visited) / Double(total) * 100.0 : 0
        return (total, visited, pct)
    }

    var body: some View {
        let t = totals
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(t.visited)").font(.system(size: 28, weight: .black))
                Text("of \(t.total) visited").font(.caption).foregroundColor(.gray)
                Spacer()
                Text(String(format: "%.0f%%", t.pct))
                    .font(.system(size: 16, weight: .black))
                    .foregroundColor(t.pct >= 100 ? .green : Brand.red)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.08)).frame(height: 6)
                    Capsule()
                        .fill(LinearGradient(colors: [Brand.red.opacity(0.8), Brand.red], startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(6, geo.size.width * CGFloat(t.pct / 100.0)), height: 6)
                }
            }.frame(height: 6)
        }
        .padding(16)
        .liquidGlass()
    }
}

struct OutletCard: View {
    @EnvironmentObject var appState: KiniAppState
    let outlet: RouteOutlet

    private var isDone: Bool {
        let s = (outlet.status ?? "").lowercased()
        return s == "visited" || s == "completed" || outlet.checkoutAt != nil
    }

    private static let isoParser: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let timeFmt: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "h:mm a"; return f
    }()

    private func shortTime(_ iso: String?) -> String? {
        guard let iso else { return nil }
        let date = Self.isoParser.date(from: iso)
            ?? ISO8601DateFormatter().date(from: iso)
        return date.map { Self.timeFmt.string(from: $0) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                // Visit-order badge (Android parity)
                if let order = outlet.visitOrder {
                    ZStack {
                        Circle().fill(isDone ? Color.green.opacity(0.2) : Brand.red.opacity(0.2))
                            .frame(width: 28, height: 28)
                        Text("\(order)")
                            .font(.system(size: 12, weight: .black))
                            .foregroundColor(isDone ? .green : Brand.red)
                    }
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(outlet.storeName ?? "Unknown Store")
                        .font(.headline).foregroundColor(Color(uiColor: .label))
                    Text(outlet.address ?? "No address provided")
                        .font(.caption).foregroundColor(.gray)
                }
                Spacer()
                if isDone {
                    Text("COMPLETED").font(.system(size: 8, weight: .bold))
                        .padding(5).background(Color.green.opacity(0.2))
                        .foregroundColor(.green).cornerRadius(5)
                }
            }

            // Check-in / out times — surfaced now that we decode them
            if outlet.checkinAt != nil || outlet.checkoutAt != nil {
                HStack(spacing: 14) {
                    if let t = shortTime(outlet.checkinAt) {
                        Label(t, systemImage: "arrow.right.circle.fill")
                            .labelStyle(.titleAndIcon).font(.caption2).foregroundColor(.green)
                    }
                    if let t = shortTime(outlet.checkoutAt) {
                        Label(t, systemImage: "arrow.left.circle.fill")
                            .labelStyle(.titleAndIcon).font(.caption2).foregroundColor(.red)
                    }
                }
            }

            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    Image(systemName: "list.clipboard").font(.caption)
                    Text("\((outlet.activities ?? []).count) Tasks").font(.caption).fontWeight(.bold)
                }.foregroundColor(Brand.red)

                // Geofence pill
                if outlet.isGeofenced == true, let r = outlet.geofenceRadius, r > 0 {
                    HStack(spacing: 3) {
                        Image(systemName: "location.circle.fill").font(.caption2)
                        Text("\(Int(r))m geofence").font(.caption2).fontWeight(.bold)
                    }
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Color.orange.opacity(0.15)).foregroundColor(.orange)
                    .cornerRadius(10)
                }

                Spacer()
                // Tap-to-navigate: hands this stop to Google Maps turn-by-turn.
                if let la = outlet.storeLat, let ln = outlet.storeLng {
                    Button(action: { MapsNavigator.navigate(toLat: la, lng: ln) }) {
                        HStack(spacing: 4) {
                            Image(systemName: "location.fill").font(.system(size: 9, weight: .black))
                            Text("Navigate").font(.caption2).fontWeight(.black)
                        }
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Color.blue.opacity(0.15))
                        .foregroundColor(.blue).cornerRadius(15)
                    }
                }
                let isShiftEnded = appState.today?.checkoutAt != nil
                Button(action: { if !isShiftEnded || isDone { appState.selectedOutlet = outlet } }) {
                    Text(isDone ? "View Details" : (isShiftEnded ? "Shift Ended" : "Start Visit"))
                        .font(.caption2).fontWeight(.black)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(isDone ? Color.gray.opacity(0.2) : (isShiftEnded ? Color.gray.opacity(0.4) : Color.red))
                        .foregroundColor(.white).cornerRadius(15)
                }
                .disabled(isShiftEnded && !isDone)
            }.padding(.top, 5)
        }.padding(20).liquidGlass().padding(.horizontal, 20)
    }
}

struct AttendanceView: View {
    @EnvironmentObject var appState: KiniAppState
    var vm: AttendanceViewModel { appState.attendanceVM }
    /// Observes the same view model, so the one-tap (GPS-only) punch's spinner and the offline notice stay current.
    @ObservedObject private var observedVM = KiniAppState.shared.attendanceVM
    /// The attendance rules: a client whose rule says no selfie sees "Check In", not "Take Selfie".
    @ObservedObject private var rulesStore = AttendanceRulesStore.shared
    @EnvironmentObject var locationService: LocationTrackingService
    @State private var currentTime = Date()
    @State private var showCheckoutAlert = false
    @State private var showHistory = false
    // Update the on-screen clock once per minute instead of once per second
    // — the seconds digit isn't visible anyway and the per-second tick was
    // re-laying out the whole card every render.
    let timer = Timer.publish(every: 60, on: .main, in: .common).autoconnect()
    var body: some View {
        // Root ContentView already lays VibrantBackgroundView on the global
        // canvas; a second one stacked here just doubled the blur cost.
        ZStack {
            VStack(spacing: 0) {
                HStack {
                    Button(action: { withAnimation { appState.showSideMenu = true } }) {
                        Image(systemName: "line.3.horizontal")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(Color(uiColor: .label))
                            .frame(width: 40, height: 40)
                            .background(Color(uiColor: .secondarySystemBackground), in: Circle()) 
                    }
                    Spacer()
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                
                ScrollView {
                    VStack(spacing: 25) {
                        Text("Attendance").font(.largeTitle).fontWeight(.black).foregroundColor(Color(uiColor: .label)).padding(.top, 10).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20)
                        
                        VStack(spacing: 20) {
                            // Sessions-aware (multiple check-in/out per day): check-in intent
                            // whenever not currently clocked in; "ended" = clocked in earlier
                            // and currently out (may clock in again — not a lock).
                            let isCheckInIntent = !(appState.today?.isClockedIn ?? false)
                            let isShiftEnded = appState.today?.hasCheckedOut ?? false
                            // Every role needs the photo now (AttendancePunch.selfieDemanded), so the role test is gone:
                            // a check-OUT asks for the selfie too, which is what the server requires of everybody.
                            let needsSelfie = rulesStore.rules.selfieRequired && vm.selfie == nil

                            // ── 1. Clocked-out summary — NOT a lock. Multiple check-in/out per
                            //       day: the active block below still offers Check In.
                            if isShiftEnded {
                                VStack(spacing: 6) {
                                    Image(systemName: "checkmark.seal.fill")
                                        .font(.system(size: 40))
                                        .foregroundColor(.green)
                                    if let hrs = appState.today?.totalHours, hrs > 0 {
                                        Text(String(format: "%.1f hours logged today", hrs))
                                            .font(.subheadline).fontWeight(.semibold)
                                            .foregroundColor(Color(uiColor: .label))
                                    }
                                    Text("Clocked out — you can check in again below.")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                            }

                            // ── 2. Active / pre-shift / re-check-in state (always shown).
                                VStack(spacing: 4) {
                                    Text(currentTime.formatted(date: .omitted, time: .shortened))
                                        .font(.system(size: 44, weight: .black, design: .rounded))
                                        .foregroundColor(Color(uiColor: .label))
                                    Text(currentTime.formatted(date: .complete, time: .omitted))
                                        .font(.caption).fontWeight(.bold)
                                        .foregroundColor(.gray).textCase(.uppercase)
                                }

                                Button(action: {
                                    print("📸 [AttendanceView] Take Selfie Button Tapped")
                                    // A client with no selfie punches straight from startFlow(), so a stray tap here must not
                                    // clock the rep out without the "End shift?" confirmation the main button shows.
                                    if !rulesStore.rules.selfieRequired && !isCheckInIntent {
                                        showCheckoutAlert = true
                                    } else {
                                        vm.startFlow()
                                    }
                                }) {
                                    ZStack {
                                        Circle().fill(Color.white.opacity(0.05)).frame(width: 130, height: 130)
                                        if let img = vm.selfie {
                                            Image(uiImage: img).resizable().aspectRatio(contentMode: .fill)
                                                .frame(width: 120, height: 120).clipShape(Circle())
                                        } else if let selfieUrl = appState.today?.checkinSelfieUrl,
                                                  !selfieUrl.isEmpty {
                                            SignedAsyncImage(urlString: selfieUrl) { image in
                                                image.resizable().aspectRatio(contentMode: .fill)
                                                    .frame(width: 120, height: 120).clipShape(Circle())
                                            } placeholder: {
                                                ProgressView().tint(.gray).frame(width: 120, height: 120)
                                            }
                                        } else {
                                            VStack(spacing: 6) {
                                                Image(systemName: rulesStore.rules.selfieRequired ? "camera.fill" : "location.fill").font(.title2).foregroundColor(.red)
                                                Text(rulesStore.rules.selfieRequired ? "Take Selfie" : (isCheckInIntent ? "Check In" : "Check Out")).font(.caption2).fontWeight(.bold).foregroundColor(.gray)
                                            }
                                        }
                                    }.overlay(Circle().stroke(Color.white.opacity(0.1), lineWidth: 1))
                                }
                                .contentShape(Circle())

                                // Status + GPS condensed to a single line.
                                let isIn = appState.today?.isIn ?? false
                                HStack(spacing: 8) {
                                    Circle().fill(isIn ? Color.green : Color.red).frame(width: 8, height: 8)
                                    Text(isIn ? "Shift active" : "Not clocked in")
                                        .font(.subheadline).fontWeight(.semibold)
                                        .foregroundColor(Color(uiColor: .label))
                                    if locationService.lastLocation == nil {
                                        Text("· Waiting for GPS")
                                            .font(.caption2).foregroundColor(.red.opacity(0.8))
                                    }
                                }

                                if !vm.message.isEmpty {
                                    Text(vm.message)
                                        .font(.caption)
                                        .foregroundColor(vm.message.contains("Success") ? .green : .red)
                                        .padding(.horizontal, 12).padding(.vertical, 4)
                                        .background(Color.white.opacity(0.05))
                                        .cornerRadius(8)
                                }

                                Button(action: {
                                    if isCheckInIntent {
                                        // (No selfie for this client: startFlow() punches with GPS only, from a fresh fix.)
                                        if needsSelfie || !rulesStore.rules.selfieRequired { vm.startFlow() }
                                        else if let loc = locationService.lastLocation {
                                            Task { await vm.toggleAttendance(loc: loc) }
                                        }
                                    } else {
                                        showCheckoutAlert = true
                                    }
                                }) {
                                    HStack(spacing: 10) {
                                        if vm.isLoading || vm.gpsPunching { ProgressView().tint(.white) }
                                        else if needsSelfie && isCheckInIntent {
                                            Image(systemName: "camera.fill")
                                            Text("TAKE SELFIE TO CHECK IN").fontWeight(.black)
                                        }
                                        else if isCheckInIntent {
                                            Image(systemName: "arrow.right.circle.fill")
                                            Text("CHECK IN NOW").fontWeight(.black)
                                        }
                                        else {
                                            Image(systemName: "arrow.left.circle.fill")
                                            Text("CHECK OUT").fontWeight(.black)
                                        }
                                    }
                                }
                                .frame(maxWidth: .infinity).padding()
                                .background(isCheckInIntent ? (needsSelfie ? Brand.red : Color.green) : Color.red)
                                .foregroundColor(.white).cornerRadius(18)
                                .disabled(vm.isLoading || vm.gpsPunching)

                                // BREAK TOGGLE — only mid-shift.
                                if !isCheckInIntent {
                                    Button(action: { Task { await vm.toggleBreak() } }) {
                                        HStack(spacing: 10) {
                                            if vm.breakBusy { ProgressView().tint(.white) }
                                            else if vm.isOnBreak {
                                                Image(systemName: "play.fill")
                                                Text("END BREAK").fontWeight(.black)
                                            } else {
                                                Image(systemName: "pause.fill")
                                                Text("START BREAK").fontWeight(.black)
                                            }
                                        }
                                    }
                                    .frame(maxWidth: .infinity).padding(.vertical, 12)
                                    .background(vm.isOnBreak ? Color.orange : Color.white.opacity(0.08))
                                    .foregroundColor(.white)
                                    .cornerRadius(14)
                                    .disabled(vm.breakBusy)
                                }

                                // Today's punches — shown when the rep clocked in/out more than
                                // once; a single-session day looks exactly as before.
                                if let punches = appState.today?.sessionsInOrder, punches.count >= 2 {
                                    VStack(alignment: .leading, spacing: 8) {
                                        Divider().overlay(Color.white.opacity(0.1))
                                        Text("Today's punches")
                                            .font(.subheadline).fontWeight(.bold)
                                            .foregroundColor(Color(uiColor: .label))
                                        ForEach(Array(punches.enumerated()), id: \.offset) { idx, s in
                                            HStack {
                                                Text("\(idx + 1).  \(AttendanceSession.localTime(s.checkinAt)) → \(s.isOpen ? "in progress" : AttendanceSession.localTime(s.checkoutAt))")
                                                    .font(.subheadline)
                                                    .foregroundColor(s.isOpen ? .green : Color(uiColor: .label))
                                                Spacer()
                                                if let dur = s.durationText, !s.isOpen {
                                                    Text(dur).font(.caption).foregroundColor(.gray)
                                                }
                                            }
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                }
                        }.padding(28).liquidGlass().padding(.horizontal, 20)
                        .alert("End shift?", isPresented: $showCheckoutAlert) {
                            Button("Stay clocked in", role: .cancel) { }
                            Button("Clock out", role: .destructive) {
                                // Capture a check-out selfie first — parity with check-in.
                                // startFlow() opens the camera; on capture,
                                // processCapturedSelfie → checkLocationAndSubmit auto-submits
                                // toggleAttendance once the photo (and GPS) are ready, so the
                                // selfie uploads as the check-out selfie. Previously this called
                                // toggleAttendance directly whenever GPS was present, clocking
                                // the user out with no selfie.
                                vm.startFlow()
                            }
                        } message: {
                            Text(rulesStore.rules.selfieRequired
                                 ? "You'll take a quick check-out selfie to confirm. Once you clock out you won't be able to clock in again today — make sure you've finished all visits and submissions."
                                 : "Once you clock out you won't be able to clock in again today — make sure you've finished all visits and submissions.")
                        }

                        // Late line, offline-punch notice, travel-mode chip (each only for a client whose attendance
                        // rules produce it; draws nothing otherwise).
                        AttendanceStatusExtras(vm: vm).padding(.horizontal, 20)

                        SessionCard(record: appState.today).padding(.horizontal, 20)

                        HStack {
                            Text("RECENT HISTORY").font(.caption).fontWeight(.bold).foregroundColor(.gray).tracking(1)
                            Spacer()
                            Button { showHistory = true } label: {
                                Text("View all").font(.caption).fontWeight(.bold).foregroundColor(Brand.red)
                            }
                        }.padding(.horizontal, 20)
                        VStack(spacing: 12) {
                            if let t = appState.today { AttendanceHistoryRow(record: t, localLocationStamp: vm.checkinLocationStamp) }
                            else { EmptyHistoryRow() }
                        }.padding(.horizontal, 20)
                        Spacer().frame(height: 120)
                    }
                }
            }
        }.onReceive(timer) { _ in currentTime = Date() }
        // Opening this screen is not a shift. It used to start continuous location
        // updates unconditionally, and nothing but the Check-out button ever stopped
        // them, so one look at Attendance while checked out left the location arrow
        // on for good. The refresh below takes the shift hold when — and only when —
        // today's record says the rep is actually checked in.
        .onAppear { Task { await vm.refresh() } }
        .sheet(isPresented: $showHistory) {
            NavigationStack { AttendanceHistoryView() }
        }
    }
}

struct AttendanceHistoryRow: View {
    let record: AttendanceRecord; var localLocationStamp: String? = nil
    private var dayString: String { guard let dateStr = record.date, let d = parseDate(dateStr) else { return "--" }; let fmt = DateFormatter(); fmt.dateFormat = "dd"; return fmt.string(from: d) }
    private var monthString: String { guard let dateStr = record.date, let d = parseDate(dateStr) else { return "---" }; let fmt = DateFormatter(); fmt.dateFormat = "MMM"; return fmt.string(from: d).uppercased() }
    private func parseDate(_ s: String) -> Date? { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; return f.date(from: s) }
    var body: some View {
        let displayCheckin = record.firstCheckinAt ?? record.checkinAt
        let displayCheckout = record.lastCheckoutAt ?? record.checkoutAt
        
        return HStack(spacing: 15) {
            if let selfieUrl = record.checkinSelfieUrl, !selfieUrl.isEmpty { SignedAsyncImage(urlString: selfieUrl) { image in image.resizable().aspectRatio(contentMode: .fill).frame(width: 50, height: 50).clipShape(RoundedRectangle(cornerRadius: 12)) } placeholder: { dateBadge } }
            else { dateBadge }
            VStack(alignment: .leading, spacing: 4) {
                Text(record.isClockedIn ? "Shift In Progress" : (displayCheckout != nil ? "Clocked Out" : (displayCheckin != nil ? "Shift In Progress" : "Present"))).font(.subheadline).fontWeight(.bold).foregroundColor(Color(uiColor: .label))
                // "Late by N min" — only for a client that tracks it (the API adds `late` for those alone).
                if let lateText = AttendanceLate.label(record.late) {
                    Text(lateText).font(.caption2).fontWeight(.semibold).foregroundColor(.orange)
                }
                HStack(spacing: 10) { 
                    Label(formatTime(displayCheckin), systemImage: "clock").font(.caption2).foregroundColor(.gray)
                    if let co = displayCheckout { 
                        Label(formatTime(co), systemImage: "clock.fill").font(.caption2).foregroundColor(.gray) 
                    } 
                }
            }
            Spacer()
        }.padding().liquidGlass()
    }
    private var dateBadge: some View { ZStack { RoundedRectangle(cornerRadius: 12).fill(Color.green.opacity(0.1)).frame(width: 50, height: 50); VStack(spacing: -2) { Text(dayString).font(.headline).foregroundColor(Color(uiColor: .label)); Text(monthString).font(.system(size: 8, weight: .bold)).foregroundColor(.green) } } }
}

struct EmptyHistoryRow: View {
    var body: some View { HStack { Image(systemName: "calendar").foregroundColor(.gray); Text("Attendance history will appear here").font(.subheadline).foregroundColor(.gray); Spacer() }.padding().liquidGlass() }
}

struct ActivityFeedView: View {
    @EnvironmentObject var appState: KiniAppState
    @StateObject var vm = ActivityFeedViewModel()
    // 20pt horizontal gutter matches the rest of the app on phones — the
    // previous 60pt left content squeezed into the middle third of the
    // screen and looked broken.
    private let H: CGFloat = 20

    var body: some View {
        // StoreVisitView is now presented globally via MainTabView's
        // .fullScreenCover, so no in-place mount needed here.
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Work Feed")
                            .font(.system(size: 28, weight: .black))
                            .foregroundColor(Color(uiColor: .label))
                        Text("Recent submissions and check-ins")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                }
                .padding(.top, 12)
                .padding(.horizontal, H)

                if vm.isLoading && vm.items.isEmpty {
                    ProgressView().tint(.red)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 8)
                } else if vm.items.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "bubble.left.and.exclamationmark.bubble.right")
                            .font(.system(size: 44))
                            .foregroundColor(.gray.opacity(0.5))
                        Text("No recent activity")
                            .font(.subheadline).foregroundColor(.gray)
                        Text("Pull down to refresh")
                            .font(.caption2).foregroundColor(.gray.opacity(0.7))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 80)
                } else {
                    VStack(spacing: 10) {
                        ForEach(vm.items) { item in ActivityRow(item: item) }
                    }
                    .padding(.horizontal, H)
                }

                Spacer().frame(height: 100)
            }
        }
        .refreshable { await vm.refresh() }
        .onAppear { Task { await vm.refresh() } }
    }
}

struct ActivityRow: View {
    let item: ActivityFeedItem
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "doc.plaintext.fill")
                .foregroundColor(Brand.red)
                .font(.system(size: 18))
                .frame(width: 40, height: 40)
                .background(Brand.red.opacity(0.12))
                .clipShape(Circle())
            VStack(alignment: .leading, spacing: 3) {
                // Title = the customer / outlet / form the submission is about (ActivityFeedLogic), not just the outlet.
                Text(ActivityFeedLogic.title(item))
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundColor(Color(uiColor: .label))
                    .lineLimit(1)
                if let sub = ActivityFeedLogic.subtitle(item) {
                    Text(sub)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
                // Time of day for today's submissions, "11 Oct, 04:30 PM" for older ones.
                Text(ActivityFeedLogic.timeLine(item.submittedAt, now: Date()))
                    .font(.caption2)
                    .foregroundColor(.gray)
            }
            Spacer()
            if item.isConverted {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundColor(.green)
                    .font(.system(size: 16))
            }
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 14)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(uiColor: .secondarySystemBackground))
        )
    }
}

struct SOSView: View {
    @Environment(\.dismiss) var d; @StateObject var vm = SOSViewModel()
    var body: some View {
        ZStack {
            Color.red.ignoresSafeArea()
            VStack(spacing: 40) { Text("EMERGENCY SOS").font(.largeTitle.bold()).foregroundColor(.white); Text("\(vm.countdown)").font(.system(size: 120, weight: .bold)).foregroundColor(.white); Button("CANCEL") { d() }.padding().background(.white.opacity(0.2)).cornerRadius(12).foregroundColor(.white) }
        }.onAppear { vm.start() }
    }
}

// MARK: - App update prompt
//
// Launch-time version check. Fetches the public GET /api/v1/app/version and,
// if the installed build is behind what's live on the App Store, publishes an
// `UpdateState` that ContentView renders as a prompt. A soft (optional) prompt
// is dismissable and remembers the version the user deferred so it doesn't
// re-nag; a hard (required) prompt — installed build below the server minimum —
// blocks the app until they update.

@MainActor
final class AppUpdateChecker: ObservableObject {
    enum UpdateState: Equatable {
        case none
        case optional(latest: String, storeURL: String, message: String?)
        case required(latest: String, storeURL: String, message: String?)
    }

    @Published var state: UpdateState = .none

    private let dismissedKey = "dismissed_update_version"
    private let endpoint = "https://api.kinematicapp.com/api/v1/app/version"

    func check() async {
        guard let url = URL(string: endpoint) else { return }
        do {
            var req = URLRequest(url: url)
            req.timeoutInterval = 10
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else { return }
            let decoded = try JSONDecoder().decode(AppVersionResponse.self, from: data)
            guard let platform = decoded.ios,
                  let latest = platform.latestVersion, !latest.isEmpty,
                  let storeURL = platform.storeURL, !storeURL.isEmpty else { return }
            let current = Self.installedVersion
            let minimum = platform.minimumVersion?.isEmpty == false ? platform.minimumVersion! : "0.0.0"

            // Already on latest (or ahead) — nothing to prompt.
            guard Self.compare(current, latest) < 0 else { return }

            if Self.compare(current, minimum) < 0 {
                state = .required(latest: latest, storeURL: storeURL, message: platform.message)
            } else {
                // Soft prompt — honour a prior "Later" for this same version.
                if UserDefaults.standard.string(forKey: dismissedKey) == latest { return }
                state = .optional(latest: latest, storeURL: storeURL, message: platform.message)
            }
        } catch {
            // Network / decode failure — never block the app on the check.
        }
    }

    /// Dismiss a soft prompt and remember the version so we don't re-nag until
    /// a newer one ships. A required prompt has no dismiss path.
    func dismissOptional() {
        if case let .optional(latest, _, _) = state {
            UserDefaults.standard.set(latest, forKey: dismissedKey)
        }
        state = .none
    }

    static var installedVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.0.0"
    }

    /// Compare dotted numeric versions ("1.0" vs "1.0.0"), padding missing
    /// components with 0 so "1.0" == "1.0.0". Returns <0 when a<b, 0 equal, >0 a>b.
    static func compare(_ a: String, _ b: String) -> Int {
        let pa = a.split(separator: ".").map { Int($0) ?? 0 }
        let pb = b.split(separator: ".").map { Int($0) ?? 0 }
        let n = max(pa.count, pb.count)
        for i in 0..<n {
            let x = i < pa.count ? pa[i] : 0
            let y = i < pb.count ? pb[i] : 0
            if x != y { return x < y ? -1 : 1 }
        }
        return 0
    }
}

/// GET /api/v1/app/version — public, unwrapped (no ApiResponse envelope).
struct AppVersionResponse: Codable {
    let ios: AppVersionInfo?
    let android: AppVersionInfo?
}

struct AppVersionInfo: Codable {
    let latestVersion: String?
    let minimumVersion: String?
    let storeURL: String?
    let message: String?

    enum CodingKeys: String, CodingKey {
        case latestVersion = "latest_version"
        case minimumVersion = "minimum_version"
        case storeURL = "store_url"
        case message
    }
}

/// The update prompt itself. Renders nothing in `.none`; a dimmed card
/// otherwise. Required blocks (scrim tap does nothing, no "Later"); optional
/// is dismissable.
struct AppUpdateOverlay: View {
    @ObservedObject var checker: AppUpdateChecker
    @Environment(\.openURL) private var openURL

    var body: some View {
        switch checker.state {
        case .none:
            EmptyView()
        case let .optional(_, storeURL, message):
            card(required: false, storeURL: storeURL, message: message)
        case let .required(_, storeURL, message):
            card(required: true, storeURL: storeURL, message: message)
        }
    }

    private func card(required: Bool, storeURL: String, message: String?) -> some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
                .onTapGesture { if !required { checker.dismissOptional() } }

            VStack(spacing: 18) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 46))
                    .foregroundColor(Brand.red)

                Text(required ? "Update required" : "Update available")
                    .font(.title2.bold())
                    .multilineTextAlignment(.center)
                    .foregroundColor(Color(uiColor: .label))

                Text(message ?? (required
                    ? "A newer version of Kinematic is required to continue. Please update to keep using the app."
                    : "A newer version of Kinematic is available with the latest fixes and improvements."))
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)

                Button {
                    if let url = URL(string: storeURL) { openURL(url) }
                } label: {
                    Text("Update now")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(Brand.red)
                        .foregroundColor(.white)
                        .cornerRadius(14)
                }

                if !required {
                    Button("Later") { checker.dismissOptional() }
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }
            }
            .padding(24)
            .background(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(Color(uiColor: .systemBackground))
            )
            .padding(.horizontal, 32)
        }
    }
}

// MARK: - Availability helpers

extension View {
    /// iOS 26's auto-hiding tab bar (`.tabBarMinimizeBehavior(.onScrollDown)`)
    /// applied only where the OS supports it. The app's deployment target is
    /// iOS 18, so this iOS 26 API must be gated; on iOS 18–25 it's a no-op and
    /// the tab bar simply stays visible.
    @ViewBuilder
    func tabBarMinimizeOnScrollIfAvailable() -> some View {
        if #available(iOS 26.0, *) {
            self.tabBarMinimizeBehavior(.onScrollDown)
        } else {
            self
        }
    }
}

/// One tab for `AdaptiveTabView`. The content is captured once so both the
/// iOS 18 `Tab { }` API and the iOS 17 `.tabItem`/`.tag` fallback render the
/// same screen. `value` is the Int selection tag.
struct AdaptiveTabSpec: Identifiable {
    let title: String
    let systemImage: String
    let value: Int
    let content: AnyView
    var id: Int { value }

    init<Content: View>(title: String, systemImage: String, value: Int, @ViewBuilder content: () -> Content) {
        self.title = title
        self.systemImage = systemImage
        self.value = value
        self.content = AnyView(content())
    }
}

/// A `TabView` that uses the native iOS 18 `Tab { }` API where available — so
/// iOS 26 still gets the Liquid Glass tab bar and minimize-on-scroll — and the
/// classic `.tabItem`/`.tag` API on iOS 17. This lets the app's deployment
/// target be iOS 17 while newer devices keep the newer tab bar. Int selection.
struct AdaptiveTabView: View {
    @Binding var selection: Int
    let tabs: [AdaptiveTabSpec]

    var body: some View {
        if #available(iOS 18.0, *) {
            TabView(selection: $selection) {
                ForEach(tabs) { tab in
                    Tab(tab.title, systemImage: tab.systemImage, value: tab.value) {
                        tab.content
                    }
                }
            }
            .tabBarMinimizeOnScrollIfAvailable()
        } else {
            TabView(selection: $selection) {
                ForEach(tabs) { tab in
                    tab.content
                        .tabItem { Label(tab.title, systemImage: tab.systemImage) }
                        .tag(tab.value)
                }
            }
        }
    }
}
