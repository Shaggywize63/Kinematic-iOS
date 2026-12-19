import SwiftUI
import Combine
import CoreLocation

class SOSViewModel: ObservableObject {
    @Published var countdown = 5
    func start() {
        Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { t in
            if self.countdown > 1 { self.countdown -= 1 } else { t.invalidate() }
        }
    }
}

class HomeViewModel: ObservableObject {
    @Published var data: MobileHomeResponse?
    @Published var isLoading = false
    @Published var showSubmissionSuccess = false
    
    var uniqueOutlets: [RouteOutlet] {
        let raw = data?.routePlan?.flatMap { $0.outlets ?? [] } ?? []
        var unique: [RouteOutlet] = []
        var seenIds = Set<String>()
        for o in raw {
            let oid = o.id
            if !seenIds.contains(oid) {
                unique.append(o)
                seenIds.insert(oid)
            }
        }
        return unique
    }
    
    var totalStoreCount: Int {
        uniqueOutlets.count
    }
    
    var visitedStoreCount: Int {
        uniqueOutlets.filter { $0.status == "visited" }.count
    }
    
    private var lastRefreshTime: Date?
    
    func refresh() async {
        // --- PERFORMANCE: Throttling (Parity with high-end Android) ---
        // Avoid redundant calls if refreshed in last 30 seconds
        if let last = lastRefreshTime, Date().timeIntervalSince(last) < 30 {
            print("🕒 [HomeVM] Throttled. Using fresh KiniAppState.")
            return
        }
        
        await MainActor.run { isLoading = true }
        let newData = await KinematicRepository.shared.getMobileHome()
        await MainActor.run { 
            self.data = newData
            self.isLoading = false
            self.lastRefreshTime = Date()
            
            // Centralized State Sync (Android Parity)
            if let today = newData?.today {
                // With what this phone knows laid over it (a punch still waiting to sync, the travel mode); untouched
                // for a client that has neither.
                KiniAppState.shared.today = KiniAppState.shared.attendanceVM.mergedToday(today)
            }
            
            if let summ = newData?.summary {
                KiniAppState.shared.summary = summ
            }
            if let q = newData?.quote {
                KiniAppState.shared.quote = q
            }
        }
    }
    
    func submitBroadcastAnswer(id: String, selectedIndex: Int) async {
        // Optimistic UI update: instantly mark as answered and force local refresh
        await MainActor.run {
            if var broadcast = data?.broadcast, broadcast.id == id {
                broadcast.alreadyAnswered = true
                self.data?.broadcast = broadcast
                self.data?.alreadyAnswered = true // Critical Sync: Update top-level flag too
                self.showSubmissionSuccess = true
            }
        }
        
        _ = await KinematicRepository.shared.sendBroadcastAnswer(id: id, selectedIndex: selectedIndex)
        
        // Keep success message for 3 seconds
        try? await Task.sleep(nanoseconds: 3_000_000_000)
        await MainActor.run { self.showSubmissionSuccess = false }
        
        // Refresh from server to get final consistent state
        await refresh()
    }
}

class ActivityFeedViewModel: ObservableObject {
    @Published var items: [ActivityFeedItem] = []
    @Published var isLoading = false
    
    func refresh() async {
        await MainActor.run { isLoading = true }
        let newItems = await KinematicRepository.shared.getFeed()
        await MainActor.run { 
            self.items = newItems
            self.isLoading = false
        }
    }
}

class RoutePlansViewModel: ObservableObject {
    @Published var plans: [RoutePlan] = []
    @Published var isLoading = false
    @Published var optimizing = false
    @Published var optimizeMessage: String?

    func refresh() async {
        await MainActor.run { isLoading = true }
        let newPlans = await KinematicRepository.shared.fetchMyRoutePlan()
        await MainActor.run {
            self.plans = newPlans
            self.isLoading = false
        }
    }

    /// Optimize the rep's beat for today (module route_optimization) and refresh
    /// the reordered stops. Best-effort — a failure just surfaces a message.
    func optimize() async {
        await MainActor.run { optimizing = true; optimizeMessage = nil }
        // Best route from where the rep is now: grab a fresh one-shot fix (nil if
        // permission's off / no fix in time — the server then uses the last known
        // location). Then optimize + persist from that start.
        let start = await CurrentLocationProvider.oneShot()
        let r = await KinematicRepository.shared.optimizeMyRoute(start: start)
        let fresh = r.ok ? await KinematicRepository.shared.fetchMyRoutePlan() : nil
        await MainActor.run {
            if let fresh { self.plans = fresh }
            optimizing = false
            if r.ok {
                let km = r.savedKm ?? 0
                optimizeMessage = km > 0.01 ? String(format: "Route optimized — saved %.1f km", km) : "Your route is already optimal"
            } else {
                optimizeMessage = r.error ?? "Couldn't optimize route"
            }
        }
    }
}

import Combine

extension Notification.Name {
    static let triggerCamera = Notification.Name("TriggerSelfieCamera")
}

class AttendanceViewModel: ObservableObject {
    @Published var today: AttendanceRecord?
    @Published var isLoading = false
    @Published var message = ""
    @Published var isOnBreak: Bool = false
    @Published var breakBusy: Bool = false

    // MARK: Attendance rules (opt-in per client BY DATA — AttendanceRules.swift; the logic is in
    // AttendanceViewModel+Punch.swift). All of this stays idle for a client that configured nothing.
    /// The answer to "How are you travelling today?" for the Clock-In in progress, and when it was given.
    var transportChoice: String? = nil
    var transportChoiceAt: Date? = nil
    /// Non-nil while the "How are you travelling today?" step is on screen (it is hosted by `ClockInTransportHost`).
    @Published var transportRequest: TransportPickRequest? = nil
    /// What to do once the rep has answered: re-enter the flow that was interrupted.
    var afterTransportChoice: (() -> Void)? = nil
    /// True while a change of today's mode of transport is being sent.
    @Published var transportBusy: Bool = false
    /// What happened to the last change of the travel mode ("Travel mode updated" / why it failed); shown once.
    @Published var transportMessage: String? = nil
    /// True while a GPS-only punch is finding a fix.
    @Published var gpsPunching: Bool = false
    /// IST date (`yyyy-MM-dd`) of a shift whose check-out has JUST reached the server (online). A state, not an event:
    /// whoever acts on it ("Add today's travel to expenses?") reads it and calls `consumeFreshCheckout()`.
    @Published var freshCheckoutDate: String? = nil
    /// The travel mode this phone knows for a day (what the Home payload leaves out), laid over every read of today.
    var knownTransport: KnownTransportMode? = nil

    @MainActor
    func toggleBreak() async {
        guard !breakBusy else { return }
        breakBusy = true; message = ""
        let (ok, err) = isOnBreak
            ? await KinematicRepository.shared.endBreak()
            : await KinematicRepository.shared.startBreak()
        if ok {
            isOnBreak.toggle()
            message = isOnBreak ? "Break started" : "Back to work"
        } else {
            message = err ?? "Break action failed"
        }
        breakBusy = false
    }
    /// Locally persisted check-in location stamp (lat,lng string) shown when the
    /// server does not return location coordinates in the AttendanceRecord.
    @Published var checkinLocationStamp: String? = UserDefaults.standard.string(forKey: "checkin_location_stamp")
    @Published var selfie: UIImage?
    private var autoSubmitScheduled = false
    private var cancellables = Set<AnyCancellable>()
    
    func processCapturedSelfie(image: UIImage) {
        self.selfie = image
        self.autoSubmitScheduled = true
        checkLocationAndSubmit()
    }
    
    private func checkLocationAndSubmit() {
        if let loc = LocationTrackingService.shared.lastLocation {
            autoSubmitScheduled = false
            Task { await toggleAttendance(loc: loc) }
        } else {
            isLoading = true // Show progress while waiting
            message = "Waiting for high-precision GPS..."
            // One fix, not a session: this used to start continuous updates that
            // nothing ever stopped, so a single punch left the location arrow on
            // permanently. The hold is released the moment the fix lands.
            LocationTrackingService.shared.startTracking(for: .punch)

            // Listen for first valid location update to resume flow
            LocationTrackingService.shared.$lastLocation
                .compactMap { $0 }
                .first()
                .sink { [weak self] loc in
                    // The hold is NOT released here: the punch this fix was for runs
                    // next, and toggleAttendance gives it back on every exit. Releasing
                    // it here would stop and restart updates mid-punch. A fix that
                    // arrives after the punch was abandoned is covered by the hold's
                    // own expiry.
                    guard let self = self, self.autoSubmitScheduled else { return }
                    self.autoSubmitScheduled = false
                    Task { await self.toggleAttendance(loc: loc) }
                }
                .store(in: &cancellables)
        }
    }
    
    func useMockSelfie() {
        // Create a professional colored placeholder to represent a successful mock capture
        let rect = CGRect(x: 0, y: 0, width: 200, height: 200)
        UIGraphicsBeginImageContext(rect.size)
        if let context = UIGraphicsGetCurrentContext() {
            context.setFillColor(UIColor.systemRed.cgColor)
            context.fill(rect)
            
            // Draw a simple smiley or text
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 40, weight: .bold),
                .foregroundColor: UIColor.white
            ]
            let string = NSAttributedString(string: "☺", attributes: attributes)
            string.draw(in: CGRect(x: 80, y: 70, width: 60, height: 60))
        }
        let mockImage = UIGraphicsGetImageFromCurrentImageContext()
        UIGraphicsEndImageContext()
        
        KiniAppState.shared.attendanceVM.processCapturedSelfie(image: mockImage ?? UIImage())
        self.message = "SIMULATOR: Mock selfie captured."
    }
    
    func startFlow() {
        // Feature 3 gate: don't even open the selfie camera when location is
        // off — a check-in is geo-stamped. Block, prompt, and report the
        // off-state instead of walking the rep through a capture we can't stamp.
        let isCheckIn = KiniAppState.shared.today?.checkinAt == nil
        if let prompt = LocationGate.promptIfBlocked(verb: isCheckIn ? "check in" : "check out") {
            KiniAppState.shared.locationGatePrompt = prompt
            return
        }

        // DPDP §5 — one-time notice before this device's first GPS fix for
        // attendance. Shown once ever; the rep taps Check In again once they
        // dismiss it, the same "retry after resolving" shape as the location
        // gate above.
        if let notice = DutyConsent.noticeIfUnseen(.location) {
            KiniAppState.shared.dutyConsentNotice = notice
            return
        }

        // Attendance rules (opt-in per client BY DATA; both are no-ops for a client that configured nothing):
        // the REQUIRED "How are you travelling today?" step comes first (location is already checked, so the rep is
        // not asked and then blocked); a client whose rule says no selfie punches with GPS only — no camera.
        if askClockInQuestionIfNeeded(isCheckIn: isCheckIn, resume: { [weak self] in self?.startFlow() }) { return }
        if !AttendanceRulesStore.shared.currentRules().selfieRequired {
            Task { await self.punchGpsOnly() }
            return
        }

        // DPDP §5 — same one-time notice, this device's first selfie capture.
        if let notice = DutyConsent.noticeIfUnseen(.biometric) {
            KiniAppState.shared.dutyConsentNotice = notice
            return
        }

        print("🔥 [CRITICAL] BROADCASTING CAMERA SIGNAL")
        print("🚀 ATTEMPT: startFlow() signal broadcasted")
        print("📸 [AttendanceVM] startFlow() entered")
        self.autoSubmitScheduled = true
        
        // Drive presentation through shared state so the camera cover opens
        // even if a notification listener misses the event.
        KiniAppState.shared.triggerCamera()
        
        // Keep the broadcast as a fallback for legacy listeners.
        NotificationCenter.default.post(name: .triggerCamera, object: nil)
        
        // --- STABILITY: Defer GPS start by a few ms to allow UI to breathe ---
        Task {
            try? await Task.sleep(nanoseconds: 50_000_000) // 50ms
            await MainActor.run {
                // Warm GPS for the punch the rep is about to make. A punch hold, not
                // a shift one: a rep who opens the camera and backs out has not
                // started a shift, and this hold expires by itself if the flow is
                // abandoned, so the location arrow cannot be left on by a cancel.
                LocationTrackingService.shared.startTracking(for: .punch)
            }
        }
    }

    private var lastRefreshTime: Date?
    var lastAttendanceActionTime: Date? // Guard against stale server data
    private var isRefreshing = false

    func refresh(force: Bool = false) async {
        // --- STABILITY: Concurrency Guard ---
        guard !isRefreshing else { return }

        // --- PERFORMANCE: Throttling (Bypass with 'force') ---
        if !force {
            if let last = lastRefreshTime, Date().timeIntervalSince(last) < 30 {
                return
            }
        }
        
        isRefreshing = true
        defer { isRefreshing = false }

        // Attendance rules (selfie / travel question / offline check-in): asked at the same time as the Home payload,
        // at most every few minutes (a failure keeps what is held and never delays or fails the refresh).
        async let rulesAsked: Void = AttendanceRulesStore.shared.refresh()
        // The HRMS link, on the same beat: this runs after a sign-in too, and the side menu's own probe only fires
        // when that menu is opened — so without this a freshly signed-in person has to open the menu twice.
        await MainActor.run { HrmsLinkStore.shared.refreshIfStale() }
        let data = await KinematicRepository.shared.getMobileHome()
        await rulesAsked
        // The Home payload leaves out the mode of transport; when the client asks for it, read today's record too.
        let homeToday: AttendanceRecord? = await self.todayWithTransportMode(data?.today)
        await MainActor.run {
            self.lastRefreshTime = Date()
            // The server's record with what this phone knows laid over it (a punch still waiting to sync, the travel
            // mode). Untouched — exactly `data?.today` — for a client that has neither.
            let serverToday = self.mergedToday(homeToday)

            // ── STABILITY: Stale-State Guard (Extended 2m) ──────────
            if let lastAction = self.lastAttendanceActionTime, Date().timeIntervalSince(lastAction) < 120 {
                let localIsIn = KiniAppState.shared.today?.isIn ?? false
                let serverIsIn = serverToday?.isIn ?? false
                
                // ── SYMMETRIC PROTECTION ──
                if localIsIn != serverIsIn {
                    print("🛡️ [Attendance] Symmetric Protection: Ignoring stale server state (\(serverIsIn ? "In" : "Out")).")
                    return
                }
            }
            
            KiniAppState.shared.today = serverToday
            self.today = serverToday
            
            // Android Parity: Resume tracking if checked in — and, just as important,
            // LET IT GO once the shift is over. Without the release, a shift that ended
            // anywhere but this phone's own Check-out button (an admin check-out, a new
            // day) left iOS reading the rep's position, arrow and all, indefinitely.
            // A record with no status at all decides nothing: see ShiftTracking.
            if let live = ShiftTracking.holdChange(forStatus: serverToday?.status) {
                if live {
                    LocationTrackingService.shared.startTracking(for: .shift)
                } else {
                    LocationTrackingService.shared.stopTracking(for: .shift)
                }
            }
        }
    }
    
    // ── Security Check Helper ──────────────────────────────────
    //
    // Delegates to the shared SecurityCheck pre-flight, which runs
    // BOTH the VPN sniff (CFNetworkCopySystemProxySettings) and the
    // mock-location detection (CLLocation.sourceInformation on iOS
    // 15+, accuracy fallback below that). On detection it POSTs the
    // alert to /security/alert (which fires the manager push) and
    // returns false here so the caller refuses to mark attendance.
    private func checkSecurity(action: String, lat: Double? = nil, lng: Double? = nil, location: CLLocation? = nil) async -> Bool {
        // Prefer the exact captured fix (e.g. the attendance location) so the
        // mock check runs on it; fall back to the last known live-tracking fix.
        let loc = location ?? LocationTrackingService.shared.lastLocation
        let result = await SecurityCheck.preflight(action: action, location: loc)
        switch result {
        case .ok:
            return true
        case .blocked(let violation):
            await MainActor.run { message = violation.blockMessage }
            return false
        }
    }

    func toggleAttendance(loc: CLLocation) async {
        // --- CONCURRENCY LOCK (Anti-Double-Firing) ---
        guard !isLoading else { return }

        // GPS was warmed for THIS punch and nothing else (startFlow, or the
        // "Waiting for high-precision GPS" wait). However this ends below —
        // accepted, refused, queued offline, or an early return out of the
        // location or travel-mode gate — that hold goes back here, so the
        // location arrow never outlives the punch that asked for it. The shift
        // hold is decided separately, by the punch's direction.
        defer { Task { @MainActor in LocationTrackingService.shared.stopTracking(for: .punch) } }

        let currentSession = KiniAppState.shared.today
        // Sessions-aware: check in whenever not currently clocked in (first punch OR after a
        // check-out — multiple check-in/out per day). No single-cycle "day over" guard: the
        // backend reopens the day and records a new session.
        let isCheckIn = !(currentSession?.isClockedIn ?? false)

        // Feature 3 gate: never stamp an attendance punch when location is off.
        // Covers the direct-call paths (a lastLocation was already present) that
        // bypass startFlow(). Blocks, prompts, and reports the off-state.
        if let prompt = LocationGate.promptIfBlocked(verb: isCheckIn ? "check in" : "check out") {
            await MainActor.run { KiniAppState.shared.locationGatePrompt = prompt }
            return
        }

        // Attendance rules (opt-in per client BY DATA; a client that configured nothing passes straight through):
        // the REQUIRED "How are you travelling today?" step comes before a check-in goes anywhere.
        let rules = AttendanceRulesStore.shared.currentRules()
        if askClockInQuestionIfNeeded(isCheckIn: isCheckIn, resume: { [weak self] in
            guard let self = self else { return }
            Task { await self.toggleAttendance(loc: loc) }
        }) { return }
        // A check-in carries the answer only while the rule is on and the id is one of the offered choices.
        let modeToSend: String? = isCheckIn
            ? TransportMode.modeToSend(trackTransportMode: rules.trackTransportMode, options: rules.transportModes, chosen: transportChoice)
            : nil

        let action = isCheckIn ? "CHECK_IN" : "CHECK_OUT"

        guard await checkSecurity(action: action, lat: loc.coordinate.latitude, lng: loc.coordinate.longitude, location: loc) else { return }

        // A client that allows offline check-in / check-out keeps the punch with its real capture time and sends it
        // when it can (see OfflinePunch.swift). Everything below this block is the flow every other client has.
        if rules.allowOfflineCheckin {
            await performOfflineCapablePunch(loc: loc, isCheckIn: isCheckIn, rules: rules, modeToSend: modeToSend)
            return
        }

        // OPTIMISTIC UI — flip `today` to the new state immediately so the
        // user sees "Checked In" / "Checked Out" the moment they commit, even
        // while the selfie upload + markAttendance round-trip is in flight.
        // Saves the perceived 1.5–2 s wait on slow networks. We hold the
        // previous value so we can revert on failure.
        let previousToday = await MainActor.run { () -> AttendanceRecord? in
            return self.today
        }
        await MainActor.run {
            isLoading = true
            message = ""
            self.lastAttendanceActionTime = Date()

            let nowIso = ISO8601DateFormatter().string(from: Date())
            var optimistic = previousToday ?? AttendanceRecord(
                id: nil, date: nil, status: nil,
                checkinAt: nil, checkoutAt: nil,
                totalHours: 0, checkinSelfieUrl: nil, checkoutSelfieUrl: nil
            )
            // Drop the session list optimistically so isClockedIn falls back to the flat
            // pair below and reads right immediately; the server's real record (with
            // sessions[]) replaces it on success.
            optimistic.sessions = nil
            if isCheckIn {
                optimistic.status = "present"
                if optimistic.firstCheckinAt == nil { optimistic.firstCheckinAt = nowIso }
                optimistic.checkinAt = nowIso
                optimistic.checkoutAt = nil
                if let mode = modeToSend { optimistic.transportMode = mode; optimistic.transportLabel = nil }
            } else {
                optimistic.status = "checked_out"
                optimistic.checkoutAt = nowIso
                optimistic.lastCheckoutAt = nowIso
            }
            self.today = optimistic
            KiniAppState.shared.today = optimistic
        }

        // Integrate Battery Telemetry safely on MainActor
        let batteryLevel = await MainActor.run {
            UIDevice.current.isBatteryMonitoringEnabled = true
            return Int(UIDevice.current.batteryLevel * 100)
        }

        var selfieUrl: String? = nil
        if let img = selfie {
            selfieUrl = await KinematicRepository.shared.uploadImage(image: img, type: "selfie")
            if selfieUrl == nil {
                await MainActor.run {
                    self.today = previousToday                       // rollback
                    KiniAppState.shared.today = previousToday
                    isLoading = false
                    message = "Failed to upload selfie"
                    self.lastAttendanceActionTime = nil
                }
                return
            }
        } else {
            // Force the selfie — for every role, whatever their seat — unless the client's attendance rule says no
            // selfie (a GPS-only punch; the server agrees).
            if AttendancePunch.selfieDemanded(ruleRequired: rules.selfieRequired) {
                await MainActor.run {
                    self.today = previousToday                       // rollback
                    KiniAppState.shared.today = previousToday
                    isLoading = false
                    message = "Selfie is required to mark attendance"
                    self.lastAttendanceActionTime = nil
                }
                return
            }
        }
        
        // GPS-integrity signals from the exact captured fix (all field-force
        // tenants). A mocked fix is already blocked by checkSecurity above, so
        // on a successful check-in is_mock is normally false; accuracy always
        // rides along for the dashboard trust view.
        let isMock = SecurityCheck.isMockLocation(loc)
        let locationAccuracyM: Double? = loc.horizontalAccuracy >= 0 ? loc.horizontalAccuracy : nil

        // Persist the intent to disk BEFORE the network call, with a stable
        // Idempotency-Key. If the network is up, we sync inline and mark
        // synced. If the failure is only that we couldn't get through (no
        // network, timeout, server busy), the row stays queued for a
        // foreground/reachability flush — the user keeps the green "checked in"
        // state (already optimistic) and never has to retry. If the server
        // REFUSES the punch, the row is dropped and the optimistic state is
        // rolled back (see the failure branch below).
        let pending = await AttendanceCache.shared.enqueue(
            kind: isCheckIn ? "checkin" : "checkout",
            lat: loc.coordinate.latitude,
            lng: loc.coordinate.longitude,
            selfieUrl: selfieUrl,
            battery: batteryLevel >= 0 ? batteryLevel : nil,
            isMock: isMock,
            locationAccuracyM: locationAccuracyM,
            transportMode: modeToSend
        )
        // This call owns the row until it ends; the background flush leaves it alone meanwhile.
        await AttendanceCache.shared.beginInline(pending.id)

        // ── Face-recognition attendance (module face_attendance) ──────────────
        // On-device 1:1 match of the captured selfie against the enrolled
        // reference. BEST-EFFORT: a missing model / not-enrolled / low quality
        // never blocks check-in (the selfie still uploaded) — it only annotates
        // the record with {score, verified}. First check-in auto-enrols the
        // reference, so the feature works without a separate enrolment screen.
        var faceScore: Double? = nil
        var faceVerified: Bool? = nil
        var faceModelId: String? = nil
        if ClientFeatures.hasFaceAttendance, let img = selfie, await FaceRecognition.shared.isAvailable {
            if case .success(let vec, let mid) = await FaceRecognition.shared.embed(img) {
                faceModelId = mid
                if let ref = await KinematicRepository.shared.fetchFaceEnrollment(), ref.modelId == mid {
                    let sim = FaceRecognition.shared.similarity(vec, ref.embedding)
                    faceScore = Double(sim)
                    faceVerified = sim >= FACE_MATCH_THRESHOLD
                } else {
                    // Not enrolled (or model changed): enrol this trusted frame.
                    _ = await KinematicRepository.shared.enrollFace(embedding: vec, modelId: mid, selfieUrl: selfieUrl, quality: nil)
                    faceScore = 1.0
                    faceVerified = true
                }
            }
        }
        if faceScore != nil || faceVerified != nil || faceModelId != nil {
            // Keep the match on the queued row too, so a replay carries it.
            await AttendanceCache.shared.annotateFace(pending.id, score: faceScore, verified: faceVerified, modelId: faceModelId)
        }

        let result = await KinematicRepository.shared.markAttendance(
            isCheckIn: isCheckIn,
            lat: loc.coordinate.latitude,
            lng: loc.coordinate.longitude,
            selfieUrl: selfieUrl,
            battery: batteryLevel >= 0 ? batteryLevel : nil,
            faceScore: faceScore,
            faceVerified: faceVerified,
            faceModelId: faceModelId,
            isMock: isMock,
            locationAccuracyM: locationAccuracyM,
            idempotencyKey: pending.idempotencyKey,
            transportMode: modeToSend
        )
        let success = result.success
        let record = result.record

        // Server backstop: a strict tenant rejected this punch because it
        // arrived without a live fix (details.code == "LOCATION_REQUIRED").
        let locationRequired = (result.failure == .locationRequired)
        // Only a failure to get through (no network, timeout, 408/429/5xx) is worth keeping queued.
        let queuedForRetry = (result.failure == .transient)

        if success {
            await AttendanceCache.shared.markSynced(pending.id)
        } else if queuedForRetry {
            await AttendanceCache.shared.recordError(pending.id, error: result.message ?? "unknown")
        } else {
            // Refused (or the sign-in expired): replaying it can only fail again — drop it from the queue.
            await AttendanceCache.shared.markRejected(pending.id, error: result.message ?? "unknown")
        }
        await AttendanceCache.shared.endInline(pending.id)
        // The answer to "How are you travelling today?" belonged to this Clock-In; the next one asks again.
        if isCheckIn { clearTransportChoice() }

        await MainActor.run {
            if success {
                // ── ATOMIC STATE PROTECTION ─────────────────────────
                // Merge server response with local intent. We NEVER want 
                // to appear Offline immediately after a 200 OK Check-In.
                let nowIso = ISO8601DateFormatter().string(from: Date())
                var merged = record ?? KiniAppState.shared.today ?? AttendanceRecord(id: nil, date: nil, status: nil, checkinAt: nil, checkoutAt: nil, totalHours: 0, checkinSelfieUrl: nil, checkoutSelfieUrl: nil)
                
                if isCheckIn {
                    merged.status = "present"
                    // Preserve FIRST check-in ever, but update CURRENT check-in for the "Ongoing since" display
                    if merged.firstCheckinAt == nil { merged.firstCheckinAt = nowIso }
                    merged.checkinAt = nowIso
                    merged.checkoutAt = nil 
                } else {
                    merged.status = "checked_out"
                    // Update CURRENT checkout and LAST checkout
                    merged.checkoutAt = nowIso
                    merged.lastCheckoutAt = nowIso 
                }
                
                KiniAppState.shared.today = merged
                self.today = merged
                
                // Track completion time for final guard window
                self.lastAttendanceActionTime = Date()
                // Clear selfie
                self.selfie = nil
                message = isCheckIn ? "Checked in!" : "Checked out!"
                // Travel-mode bookkeeping (remember it, self-heal a mode the server lost) and the final-check-out
                // signal; both inert for a client that asks nothing.
                self.punchReachedServerOnline(isCheckIn: isCheckIn, modeSent: modeToSend, record: record, shiftBefore: previousToday)

                if isCheckIn {
                    let stamp = String(format: "%.4f, %.4f", loc.coordinate.latitude, loc.coordinate.longitude)
                    checkinLocationStamp = stamp
                    UserDefaults.standard.set(stamp, forKey: "checkin_location_stamp")
                    LocationTrackingService.shared.startTracking(for: .shift)
                } else {
                    LocationTrackingService.shared.stopTracking(for: .shift)
                }
            } else if locationRequired {
                // The fix was lost in flight and the server refused a
                // location-less punch. Roll back the optimistic check-in and
                // show the same "turn on location" gate (feature 3). The
                // force-refresh below reconciles with server ground truth.
                self.today = previousToday
                KiniAppState.shared.today = previousToday
                isLoading = false
                self.selfie = nil
                self.lastAttendanceActionTime = nil
                message = ""
                KiniAppState.shared.locationGatePrompt = LocationGatePrompt(verb: isCheckIn ? "check in" : "check out")
                LocationTrackingService.shared.reportLocationStatus()
            } else if queuedForRetry {
                // Genuinely couldn't get through (no network / timeout / server busy). Don't roll back — the row
                // is queued; the user's intent is captured and we'll sync on the next foreground / when the
                // network returns. Just surface a soft toast and clear the local lock.
                isLoading = false
                message = AttendanceSyncPolicy.savedOfflineMessage(httpStatus: result.httpStatus)
                self.selfie = nil
                self.lastAttendanceActionTime = Date()
                if isCheckIn {
                    let stamp = String(format: "%.4f, %.4f", loc.coordinate.latitude, loc.coordinate.longitude)
                    checkinLocationStamp = stamp
                    UserDefaults.standard.set(stamp, forKey: "checkin_location_stamp")
                }
            } else {
                // The server (or an expired sign-in) refused this punch. It is NOT saved, so don't say it is:
                // undo the optimistic check-in / check-out and show the real reason. The force-refresh below
                // reconciles with server ground truth.
                self.today = previousToday
                KiniAppState.shared.today = previousToday
                isLoading = false
                self.selfie = nil
                self.lastAttendanceActionTime = nil
                message = result.message ?? "Couldn't record your attendance. Please try again."
            }
        }
        
        // Force refresh to pull GROUND TRUTH bypassing throttles
        await refresh(force: true)
        
        // RELEASE LOADING STATE ONLY AFTER SYNC IS COMPLETE
        await MainActor.run { self.isLoading = false }
    }
}

class BroadcastHubViewModel: ObservableObject {
    @Published var broadcasts: [BroadcastQuestion] = []
    @Published var isLoading = false
    
    func refresh() async {
        await MainActor.run { isLoading = true }
        let newBroadcasts = await KinematicRepository.shared.getBroadcastHistory()
        await MainActor.run {
            self.broadcasts = newBroadcasts
            self.isLoading = false
        }
    }
    
    func submitAnswer(id: String, selectedIndex: Int) async {
        await MainActor.run { isLoading = true }
        _ = await KinematicRepository.shared.sendBroadcastAnswer(id: id, selectedIndex: selectedIndex)
        await refresh()
    }
}

class LearningHubViewModel: ObservableObject {
    @Published var materials: [LearningMaterial] = []
    @Published var isLoading = false
    
    var categories: [String] {
        let cats = Set(materials.compactMap { $0.category })
        return ["All"] + Array(cats).sorted()
    }
    
    var completedMandatoryCount: Int {
        materials.filter { ($0.isMandatory ?? false) && ($0.myProgress?.isCompleted ?? false) }.count
    }
    
    var totalMandatoryCount: Int {
        materials.filter { $0.isMandatory ?? false }.count
    }
    
    var progressPercentage: Double {
        guard totalMandatoryCount > 0 else { return 100 }
        return Double(completedMandatoryCount) / Double(totalMandatoryCount)
    }
    
    func refresh() async {
        await MainActor.run { isLoading = true }
        let newMaterials = await KinematicRepository.shared.getLearningMaterials()
        await MainActor.run {
            self.materials = newMaterials
            self.isLoading = false
        }
    }
}
