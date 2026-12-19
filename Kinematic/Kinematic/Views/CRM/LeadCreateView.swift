import SwiftUI
import Combine
import CoreLocation

/// Seed values for the lead-create form. Used by the "Scan business card"
/// flow to land the rep on the normal create form pre-filled. Only the
/// plain text identity / contact / company fields are seeded — every row
/// still renders through the form's existing `fieldOverrides` gating, so
/// a value seeded here for an admin-hidden field simply never shows (and
/// `buildBody` won't persist it). All fields optional.
struct LeadCreatePrefill {
    var firstName: String? = nil
    var lastName: String? = nil
    var company: String? = nil
    var title: String? = nil
    var email: String? = nil
    var phone: String? = nil
}

/// One unit of the lead form paired with its place in the admin's order.
///
/// A struct rather than a tuple because `ForEach(_:)` needs an `Identifiable`
/// element — Swift has no key paths into tuple members.
private struct LeadFormRow: Identifiable {
    let id: String
    let order: Int
    let view: AnyView
}

struct LeadCreateView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var locator = OneShotLocationProvider()
    @State private var latitude = ""
    @State private var longitude = ""
    @State private var firstName = ""
    @State private var lastName = ""
    @State private var email = ""
    @State private var phone = ""
    /// Extra reach numbers beyond the primary mobile. Multi-value
    /// add/remove editor (mirrors the web AlternateMobiles chip list).
    /// Persisted to the `alternate_mobiles` text[] column.
    @State private var alternateMobiles: [String] = []
    /// Free-text tags (full replace on save — an empty list sends no key on
    /// create, since there is nothing to clear on a brand-new lead).
    @State private var tags: [String] = []
    /// When to next follow up with this lead. Off by default — most leads
    /// aren't given one at capture time.
    @State private var hasFollowUp = false
    @State private var nextFollowUpAt: Date = Date().addingTimeInterval(86400)
    @State private var source = "web"
    // Source picker — backed by /api/v1/crm/lead-sources (now scoped
    // by client_id so Tata reps only see Tata sources like Site Visit).
    @State private var sources: [CRMLeadSource] = []
    @State private var sourceId: String = ""
    // Lifecycle status + owner assignment — parity with the web create form
    // and the Edit form. `status` defaults to "new" (the resting state for a
    // freshly captured lead). Owners come from /crm assignable-users; the
    // picker is gated on canReassignLeads + the field override like on Edit.
    @State private var status: String = "new"
    @State private var ownerId: String = ""
    @State private var owners: [AssignableUser] = []
    /// Spark & Ray lead type (`lead_type`); nil = None. Only sent while the (gated) picker is on screen.
    @State private var leadType: LeadType? = nil
    // Default to B2C. Fail-safe: if the /crm/settings business_type hasn't
    // resolved yet, failed (401 on a dead session / offline), or the client_id
    // is missing so `isTata` reads false, we must NOT leak the B2B option or
    // silently save a B2B lead. Every configured tenant on this build is either
    // B2C-locked or explicitly "both"; a genuine "both" tenant gets the picker
    // (below) and can switch to B2B deliberately.
    @State private var isB2C = true
    /// Today's lead-target progress badge (achieved/target).
    @State private var target: CRMTarget?

    // B2B fields
    @State private var company = ""
    @State private var title = ""
    @State private var industry = ""

    // B2C fields
    @State private var dateOfBirth: Date = Date()
    @State private var hasDOB = false
    @State private var gender = "prefer_not_to_say"
    @State private var preferredChannel = "email"
    @State private var addressLine1 = ""
    @State private var addressLine2 = ""
    @State private var city = ""
    @State private var state = ""
    @State private var postalCode = ""
    @State private var country = "India"
    @State private var marketingConsent = false
    @State private var whatsappConsent = false
    // DPDP §5/§6 — at-collection notice + primary consent for the lead's
    // personal data. Recorded in the crm_consents ledger via the `_consent`
    // block on create. Distinct from the marketing/WhatsApp opt-ins above.
    @State private var dataConsent = false

    /// Admin-defined custom fields for leads, scoped to the user's org role.
    @StateObject private var customFields = CustomFieldsModel()
    /// Spark & Ray: the tenant's industries (names, colours, sub-industries) from `config.industries`.
    @ObservedObject private var industries = IndustriesStore.shared
    @StateObject private var productLines = ProductLinesModel()
    /// Built-in field overrides (hide / relabel / required) from
    /// /api/v1/crm/settings. Reads the same source the web form does
    /// so DOB / Gender / Preferred Channel disappear here when the
    /// admin has hidden them via Settings → Custom Fields.
    @StateObject private var fieldOverrides = LeadFieldOverridesModel()

    // B2B company typeahead + multiple contacts-with-requirements (Spark & Ray only —
    // the backend links lead contacts for that client).
    @State private var selectedAccountId: String? = nil
    @State private var leadContacts: [LeadContactDraft] = [LeadContactDraft()]
    private var isSparkClient: Bool {
        SparkJourney.isActive
    }
    /// A Spark & Ray B2B lead is company-centric: person fields dropped, name
    /// taken from the Company. Only for a B2B lead (not B2C) on the Spark client.
    private var companyLead: Bool { isSparkClient && !isB2C }
    /// Spark & Ray: coordinates of the Google address the rep PICKED. While set, the pin comes from it and the
    /// device GPS fix never overwrites it (the rep is not at the customer's plant when filling the form).
    @State private var pickedAddressCoordinate: LeadCoordinate? = nil
    /// The B2B address block: on when the client enabled it, and always for Spark & Ray.
    private var b2bAddressEnabled: Bool {
        LeadAddressCoordinates.b2bAddressShown(addressOnB2b: fieldOverrides.leadForm.addressOnB2b, isSpark: isSparkClient)
    }

    /// Tata Tiscon affordance — checkbox in the create form that asks
    /// the backend to echo back an `auto_log_site_visit_prefill` block
    /// (lead_id + suggested subject + type). The compose screen reads
    /// that block to land pre-filled, so the rep can attach notes +
    /// outcome before actually saving the activity. Default OFF —
    /// otherwise every Tata Champion would be bounced into the compose
    /// screen on every lead save, even when they didn't visit.
    @State private var logAsSiteVisit = false
    // Schedule visit (clients that enabled it for this lead type, e.g. a Dealer): the server adds a planned
    // meeting for the lead's owner and the activity reminder notifies ~30 min before. Create-only.
    @State private var hasVisit = false
    @State private var visitDate = Date().addingTimeInterval(3600)

    // Save flow state — surfaced so we can show a spinner on the toolbar
    // button and keep the sheet open if the server rejects the body.
    @State private var saving: Bool = false
    @State private var saveError: String?

    // MARK: - Inline "Fill with voice" (push-to-talk / walkie-talkie)
    //
    // Press and HOLD the mic to record, RELEASE to submit: on release we stop,
    // transcribe, call extract-lead and hand the result to `apply(_:)`, which
    // maps the fields onto this form (still gated by the field-override
    // contract). The live listening + processing animation renders INLINE as an
    // overlay layered on this same view (`voiceOverlay`) — there is NO separate
    // voice sheet, screen or navigation destination. Voice is input only.
    @StateObject private var voice = KiniVoiceRecognizer()
    @State private var voicePhase: VoicePhase = .idle
    @State private var voiceTranscript = ""
    /// True while a single press-and-hold is in flight — guards the press-down
    /// handler from re-firing on every drag-move callback.
    @State private var isHoldingMic = false
    /// Set when the finger has slid far off the mic; releasing then cancels
    /// instead of submitting.
    @State private var voiceWillCancel = false

    /// State machine for the inline push-to-talk mic control.
    private enum VoicePhase: Equatable {
        case idle           // nothing happening — collapsed
        case listening      // holding the mic, recording live
        case processing     // released with a transcript; calling extract-lead
        case success        // fields applied — brief tick before collapsing
        case error(String)  // friendly failure message
    }

    /// Local brand red (0xE0/0x1E/0x2C) for the voice surfaces — matches the
    /// voice orb and the removed voice sheet. `Brand.red` is a slightly darker
    /// 0xD0; the mic accent uses this brighter red.
    private let voiceBrandRed = Color(red: 0xE0/255, green: 0x1E/255, blue: 0x2C/255)

    /// Returns true when the lead was created (or queued offline); false
    /// when the parent's create call failed. The form keeps itself open
    /// on false so the rep can adjust + retry — the previous Void
    /// signature dismissed unconditionally and swallowed every backend
    /// error, which is the "leads not getting saved" symptom from users.
    let onSubmit: ([String: Any]) async -> Bool

    /// Default + prefill initializer. The `prefill` path seeds the @State
    /// fields for the "Scan business card" flow; it only sets plain text
    /// values and changes no other behavior. Seeding @State requires
    /// assigning the underlying State wrappers in init (a later .onAppear
    /// would clobber what the rep starts editing).
    init(prefill: LeadCreatePrefill? = nil, onSubmit: @escaping ([String: Any]) async -> Bool) {
        self.onSubmit = onSubmit
        if let p = prefill {
            if let v = p.firstName?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty {
                _firstName = State(initialValue: v)
            }
            if let v = p.lastName?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty {
                _lastName = State(initialValue: v)
            }
            if let v = p.company?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty {
                _company = State(initialValue: v)
            }
            if let v = p.title?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty {
                _title = State(initialValue: v)
            }
            if let v = p.email?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty {
                _email = State(initialValue: v)
            }
            // Match the phone field's input rule (digits only, max 10) so a
            // seeded number lines up with what the rep would have typed.
            if let raw = p.phone {
                let digits = normalizeIndianMobileInput(raw)
                if !digits.isEmpty { _phone = State(initialValue: digits) }
            }
        }
    }

    /// Server-side business_type ("b2c" / "b2b"). Loaded once when the form
    /// opens via /crm/settings. Used as a fallback for the Tata gate so the
    /// Products of Interest section + site-visit toggle still render when
    /// `Session.currentUser.clientId` is stale or missing (legacy sessions
    /// stored before the User decoder picked up `client_id` — Android reads
    /// it from a live DataStore Flow, iOS reads it from a one-shot
    /// UserDefaults blob, so iOS users on an old install saw the picker
    /// disappear while Android users on the same backend kept it).
    @State private var businessType: String?
    /// True once the /crm/settings fetch has resolved (success or failure).
    /// The B2B/B2C picker is deferred behind this so a b2c-locked tenant
    /// (e.g. BMW — not Tata, so `ClientFeatures.isTataTiscon` is false) never
    /// flashes the B2B option before business_type arrives. Mirrors the
    /// already-correct deferral in LeadEditView.
    @State private var settingsLoaded = false

    // Tata Tiscon requires the submission location to be captured automatically
    // and is non-editable + mandatory (parity with the web lead form). Other
    // clients keep the optional "Use current location" + manual entry flow.
    private var isTata: Bool {
        ClientFeatures.isTataTiscon || (businessType?.lowercased() == "b2c")
    }
    private var hasValidCoords: Bool {
        Double(latitude.trimmingCharacters(in: .whitespaces)) != nil &&
        Double(longitude.trimmingCharacters(in: .whitespaces)) != nil
    }
    /// Sticky-bottom Create button gate. Always tappable while not saving: what is wrong is explained by
    /// `firstProblem()` in the "Save failed" alert. It used to stay disabled while a required-by-default Last
    /// name was blank — even when the admin had hidden that field, leaving nothing to fill in.
    private var saveCtaEnabled: Bool { !saving }

    /// The visit the rep scheduled with this lead, if any (and only where the client offers it).
    private var visitAt: Date? {
        (hasVisit && fieldOverrides.leadForm.offersScheduleVisit(isB2C: isB2C)) ? visitDate : nil
    }

    /// What blocks Create right now (hidden Last name never blocks; mobile is exactly 10 digits; Shop Name /
    /// Location when the admin made them required), or nil. Pure rules live in `LeadCreateRules`.
    private func firstProblem() -> String? {
        LeadCreateRules.firstProblem(
            overrides: fieldOverrides, isB2C: isB2C, firstName: firstName, lastName: lastName, phone: phone,
            company: company, addressLine1: addressLine1, visitAt: visitAt, now: Date(),
            companyLead: companyLead
        ) ?? LeadNumberAndType.requiredProblem(
            shown: showsLeadType,
            required: fieldOverrides.explicitlyRequired("lead_type", isB2C: isB2C),
            label: fieldOverrides.labelFor("lead_type", defaultLabel: LeadNumberAndType.defaultLabel, isB2C: isB2C),
            selection: leadType
        )
    }

    /// Is the Lead Type picker on screen right now (Spark & Ray, overrides loaded, not hidden by the admin)?
    /// Mirrors the `if` around the picker, so what is sent always matches what the rep could see.
    private var showsLeadType: Bool {
        LeadNumberAndType.isShown(isSpark: isSparkClient, didLoad: fieldOverrides.didLoad,
                                  hidden: fieldOverrides.isHidden("lead_type", isB2C: isB2C))
    }

    var body: some View {
        NavigationStack {
            Form {
                // KINI "Fill with voice" — INLINE push-to-talk. Press and HOLD
                // the mic to record, release to fill. On release we stop,
                // transcribe, call extract-lead and apply() the fields onto the
                // form (fills only fields the admin hasn't hidden — apply()
                // writes @State; the override gating still controls render +
                // save). The live listening + processing animation renders
                // inline over this view (`voiceOverlay`) — no separate sheet or
                // screen. Voice is input only.
                Section {
                    HStack(spacing: 12) {
                        ZStack {
                            Circle()
                                .fill(LinearGradient(colors: [Color(red: 1, green: 0.30, blue: 0.30), voiceBrandRed],
                                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                                .frame(width: 40, height: 40)
                                .scaleEffect(voicePhase == .listening ? 1.14 : 1)
                                .shadow(color: voiceBrandRed.opacity(voicePhase == .listening ? 0.5 : 0),
                                        radius: 10, y: 3)
                            Image(systemName: "mic.fill")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundColor(.white)
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Fill with voice")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(.primary)
                            Text(micHintText)
                                .font(.system(size: 12))
                                .foregroundColor(voicePhase == .listening ? voiceBrandRed : .secondary)
                        }
                        Spacer()
                        Image(systemName: "sparkles").foregroundColor(voiceBrandRed)
                    }
                    // Not a Button — a plain row carrying the press-and-hold
                    // gesture, so the DragGesture's press-down / release drive
                    // recording directly without fighting a Button's tap.
                    //
                    // Deliberately NOT gated on `voice.isAvailable` here: that reads
                    // SFSpeechRecognizer.isAvailable directly, which is not @Published
                    // and commonly reports `false` for a moment right after the
                    // recognizer is created, with nothing in KiniVoiceRecognizer to
                    // refresh it — so `.disabled(!voice.isAvailable)` could silently
                    // eat every press for the whole session (no overlay, no error,
                    // the gesture simply never fires). `beginVoiceHold()` → `start()`
                    // already checks availability live and shows a friendly error via
                    // the overlay, so gating here is both redundant and unsafe.
                    .contentShape(Rectangle())
                    .animation(.spring(response: 0.3, dampingFraction: 0.7), value: voicePhase)
                    .gesture(micHoldGesture)
                    .accessibilityLabel("Fill with voice")
                    .accessibilityHint("Hold to speak, release to fill the form")
                } footer: {
                    Text("Hold the mic and describe the lead — release and KINI fills the form.")
                }

                if let t = target, t.hasTarget {
                    Section {
                        HStack(spacing: 10) {
                            Image(systemName: t.achieved >= t.target ? "checkmark.seal.fill" : "target")
                                .foregroundColor(t.achieved >= t.target ? Brand.success : Brand.red)
                            Text("Today's lead target")
                                .font(.system(size: 14, weight: .semibold))
                            Spacer()
                            Text("\(t.achieved)/\(t.target)")
                                .font(.system(size: 16, weight: .black))
                                .foregroundColor(t.achieved >= t.target ? Brand.success : Brand.red)
                        }
                    }
                }

                // B2B/B2C picker — shown ONLY for a tenant whose crm_settings
                // business_type is explicitly "both". Every other case is
                // locked: "b2c" / nil / Tata → B2C; "b2b" → B2B (see the .task
                // + isB2C default). Gating on == "both" (rather than !isTata)
                // means a dead-session or racing fetch — where business_type is
                // nil and the client_id (hence `isTata`) may be missing — can
                // never leak the B2B picker; it stays on the fail-safe B2C default.
                if settingsLoaded && businessType?.lowercased() == "both" {
                    Section {
                        Picker("Lead type", selection: $isB2C) {
                            Text(fieldOverrides.leadForm.segmentPickerLabel(isB2C: false)).tag(false)
                            Text(fieldOverrides.leadForm.segmentPickerLabel(isB2C: true)).tag(true)
                        }.pickerStyle(.segmented)
                    }
                }

                // The form renders in the order an admin set on the web (Settings ->
                // Custom Fields) when they set one, and in its built-in sequence
                // otherwise. Both paths render the SAME row properties below, so
                // every field keeps exactly one render site and its override gating.
                if fieldOverrides.hasFormOrder {
                    ForEach(orderedFormRows) { $0.view }
                } else {
                    legacyFormBody
                }
            }
            // Sticky Create button pinned to the bottom safe area so it
            // stays in reach no matter how far the rep has scrolled —
            // matches the Android Scaffold.bottomBar version. Toolbar
            // Save above is kept for power users + parity with the rest
            // of the app's confirm/cancel pattern.
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 0) {
                    Divider()
                    Button {
                        if !ClientFeatures.isKinematic && !hasValidCoords { locator.requestLocation() }
                        Task {
                            saving = true
                            // Admin-required custom fields (crm_custom_field_defs
                            // .required) block submit the same way built-in
                            // required fields do — the backend would accept
                            // the row without them otherwise.
                            let missingCustom = customFields.missingRequiredLabels
                            guard missingCustom.isEmpty else {
                                saving = false
                                saveError = "Please fill: \(missingCustom.joined(separator: ", "))"
                                return
                            }
                            if let problem = firstProblem() {
                                saving = false
                                saveError = problem
                                return
                            }
                            let body = buildBody()
                            guard !body.isEmpty else {
                                saving = false
                                saveError = "Fill in the required fields before saving."
                                return
                            }
                            let ok = await onSubmit(body)
                            saving = false
                            if ok {
                                dismiss()
                            } else {
                                saveError = "Couldn't save this lead. Check the details and try again."
                            }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            if saving { ProgressView().tint(.white) }
                            Text(saving ? "Saving…" : "Create lead")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundColor(.white)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(
                            RoundedRectangle(cornerRadius: 12)
                                .fill(saveCtaEnabled ? Brand.red : Color.gray.opacity(0.4))
                        )
                    }
                    .disabled(!saveCtaEnabled)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                }
                .background(.bar)
            }
            .navigationTitle("New Lead")
            .task { target = await CRMService.shared.myTarget() }
            .task { await customFields.load(entity: "lead") }
            // Keep the custom-field section scoped to the current lead segment
            // (B2C farmer vs B2B distributor). initial:true seeds it on open;
            // it re-filters whenever the rep flips the business-type picker.
            .onChange(of: isB2C, initial: true) { customFields.segmentIsB2c = isB2C }
            .task { await productLines.load() }
            .task { await fieldOverrides.load() }
            // A tenant with custom lead stages that do not include "new" must not start on a stage the picker
            // does not offer: once the settings land, move to its first open stage.
            .onChange(of: fieldOverrides.didLoad) { _, loaded in
                guard loaded else { return }
                status = LeadStatusDisplay.resolvedStatus(current: status, options: fieldOverrides.leadStatuses)
            }
            .task { await industries.loadIfNeeded() }
            .task { sources = await CRMService.shared.listLeadSources() }
            .task {
                // Only load the owner list when the Owner picker can appear —
                // saves a call for reps who can't reassign.
                if ClientFeatures.canReassignLeads && !ClientFeatures.isConsumerChampion {
                    owners = await CRMService.shared.listAssignableUsers()
                }
            }
            .task {
                // Resolve businessType so the Tata-equivalent gate works
                // even when Session.currentUser.clientId is stale.
                businessType = await CRMService.shared.getCRMSettings()?.business_type
                // Lock the lead type from the tenant's business_type: "b2c" →
                // consumer, "b2b" → business. "both" leaves the user's choice
                // (picker shown below); a nil / failed fetch stays on the
                // fail-safe B2C default so a racing or dead session can never
                // leak the B2B option or silently persist a B2B lead.
                switch businessType?.lowercased() ?? "" {
                case "b2c": isB2C = true
                case "b2b": isB2C = false
                default:    break
                }
                // Flip regardless of success/failure so the picker (deferred
                // above, and only shown for a "both" tenant) resolves.
                settingsLoaded = true
            }
            .onAppear {
                // Tata Tiscon only ever creates B2C (consumer) leads.
                if isTata { isB2C = true }
                // Auto-capture the submission location as soon as the form
                // opens so it's attached by the time the rep taps Save.
                // Kinematic doesn't geo-tag leads, so never request GPS there.
                if !ClientFeatures.isKinematic && !hasValidCoords && !locator.isLocating {
                    locator.requestLocation()
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        // Fetch the location on Save if we still don't have a
                        // fix (e.g. permission was just granted) — best effort.
                        if !ClientFeatures.isKinematic && !hasValidCoords { locator.requestLocation() }
                        Task {
                            saving = true
                            // Admin-required custom fields (crm_custom_field_defs
                            // .required) block submit the same way built-in
                            // required fields do — the backend would accept
                            // the row without them otherwise.
                            let missingCustom = customFields.missingRequiredLabels
                            guard missingCustom.isEmpty else {
                                saving = false
                                saveError = "Please fill: \(missingCustom.joined(separator: ", "))"
                                return
                            }
                            if let problem = firstProblem() {
                                saving = false
                                saveError = problem
                                return
                            }
                            let body = buildBody()
                            // Empty body means the require-gate caught a
                            // bad state (e.g. last_name required + blank);
                            // surface that to the rep instead of POSTing
                            // `{}` to the server and silently dismissing.
                            guard !body.isEmpty else {
                                saving = false
                                saveError = "Fill in the required fields before saving."
                                return
                            }
                            let ok = await onSubmit(body)
                            saving = false
                            if ok {
                                dismiss()
                            } else {
                                saveError = "Couldn't save this lead. Check the details and try again."
                            }
                        }
                    } label: {
                        if saving { ProgressView() } else { Text("Save") }
                    }
                    // Tappable while not saving: `firstProblem()` explains what is missing (a hidden Last name
                    // no longer leaves Save dead with nothing to fill in).
                    .disabled(saving)
                }
            }
            .alert("Save failed",
                   isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(saveError ?? "")
            }
            // Inline listening / processing animation layered over the form
            // (NOT a sheet). Placed after the sticky Create bar so it covers the
            // whole screen while active.
            .overlay { voiceOverlay }
            .onDisappear { voice.stop() }
        }
    }

    /// A Spark industry option with its colour dot.
    private func sparkIndustryOption(_ name: String) -> some View {
        HStack(spacing: 8) {
            SparkIndustryDot(industry: name)
            Text(name)
        }
    }

    /// Spark & Ray's sub-industry (`industry_category` custom field), drawn inline after Industry.
    /// When the chosen industry lists sub-industries (`config.industries`) the row is a dropdown of them (the
    /// stored value stays selectable); otherwise it is today's free-text field.
    private var sparkSubIndustryRow: some View {
        CustomFieldsSection(
            model: customFields,
            onlyKey: SparkIndustries.subIndustryFieldKey,
            labelOverrides: [SparkIndustries.subIndustryFieldKey: SparkIndustries.subIndustryLabel],
            optionOverrides: sparkSubIndustryOptions
        )
    }

    private var sparkSubIndustryOptions: [String: [String]] {
        let key = SparkIndustries.subIndustryFieldKey
        let choices = industries.config.subIndustryChoices(for: industry, current: customFields.text[key] ?? "")
        return choices.isEmpty ? [:] : [key: choices]
    }

    /// The Industry picker's binding: choosing an industry also clears a Sub-industry that does not belong to it.
    /// Done in the setter (a person's choice), not an onChange, so loading a stored industry never clears anything.
    private var sparkIndustryBinding: Binding<String> {
        Binding(
            get: { industry },
            set: { newValue in
                let old = industry
                industry = newValue
                let key = SparkIndustries.subIndustryFieldKey
                let current = customFields.text[key] ?? ""
                let next = industries.config.subIndustryAfterIndustryChange(current: current, from: old, to: newValue)
                if next != current { customFields.text[key] = next }
            }
        )
    }

    /// Custom fields the generic "Additional details" block must skip because the form draws them itself.
    private var genericCustomFieldExclusions: Set<String> {
        (isSparkClient && !isB2C) ? [SparkIndustries.subIndustryFieldKey] : []
    }

    /// The Google address search fills address line 1 / city / state, so it is offered only when at least one is visible.
    private var showsAddressSearch: Bool {
        !fieldOverrides.isHidden("address_line1", isB2C: isB2C)
            || !fieldOverrides.isHidden("city", isB2C: isB2C)
            || !fieldOverrides.isHidden("state", isB2C: isB2C)
    }

    /// A Google address was picked (Spark & Ray): the pin follows the address, not the rep's device. A place
    /// without usable coordinates clears the override so the device fix (existing behaviour) applies again.
    private func addressPicked(_ detail: CRMPlaceDetail) {
        guard isSparkClient else { return }
        guard let c = LeadAddressCoordinates.coordinate(from: detail) else {
            pickedAddressCoordinate = nil
            return
        }
        pickedAddressCoordinate = c
        let f = LeadAddressCoordinates.formFields(c)
        latitude = f.latitude
        longitude = f.longitude
    }

    /// The legacy layout: the built-in sequence, with its section headings, exactly
    /// as the form has always rendered. Used whenever the admin has not reordered.
    @ViewBuilder private var legacyFormBody: some View {
        // Company-centric Spark & Ray B2B lead: the lead IS the company and
        // the people live in "Contacts & requirements", so the lead's own
        // person fields (name / mobile / email) are dropped and its name is
        // taken from the Company on submit.
        if !companyLead {
            Section("Identity") {
                firstNameRow
                lastNameRow
            }
        }
        Section("Contact") {
            emailRow
            phoneRow
            alternateMobilesRow
            statusRow
            leadTypeRow
            sourceRow
            ownerRow
        }
        if !isB2C {
            businessDetailsSection
            sparkContactsRow
            b2bAddressRow
        } else {
            b2cDetailsSection
        }
        dataConsentRow
        // Admin-defined custom fields for this user's hierarchy role.
        CustomFieldsSection(model: customFields, excludingKeys: genericCustomFieldExclusions)
        tagsRow
        followUpRow
        scheduleVisitRow
        productLinesRow
        locationRow
        siteVisitRow
    }

    /// Every form unit paired with the place the admin gave it.
    ///
    /// Built-ins take their `order`; custom fields take their `position` — one
    /// shared scale, so a custom field can sit between two built-ins exactly as
    /// it does on the web. A unit that renders SEVERAL built-ins at once (the
    /// Business Details section, the address block) takes the earliest order
    /// among the ones actually visible, the rule the web form uses for its own
    /// multi-field blocks. Anything the admin never placed keeps its declaration
    /// order, after everything they did place.
    private var orderedFormRows: [LeadFormRow] {
        var out: [LeadFormRow] = []
        var seq = 0
        func add(_ key: String, _ explicitOrder: Int?, _ view: AnyView) {
            let n = explicitOrder ?? fieldOverrides.orderFor(key, isB2C: isB2C)
            out.append(LeadFormRow(id: key, order: n ?? (LeadFieldOverridesModel.formOrderLast + seq), view: view))
            seq += 1
        }
        add("first_name", nil, AnyView(Group { if !companyLead { firstNameRow } }))
        add("last_name", nil, AnyView(Group { if !companyLead { lastNameRow } }))
        add("email", nil, AnyView(emailRow))
        add("phone", nil, AnyView(phoneRow))
        add("alternate_mobiles", nil, AnyView(alternateMobilesRow))
        add("status", nil, AnyView(statusRow))
        add("lead_type", nil, AnyView(leadTypeRow))
        add("source_id", nil, AnyView(sourceRow))
        add("owner_id", nil, AnyView(ownerRow))
        add("company",
            fieldOverrides.earliestOrder(["company", "title", "industry"], isB2C: isB2C),
            AnyView(Group { if !isB2C { businessDetailsSection } }))
        add("__spark_contacts", nil, AnyView(Group { if !isB2C { sparkContactsRow } }))
        add("city",
            fieldOverrides.earliestOrder(["address_line1", "address_line2", "city", "state", "postal_code", "country"], isB2C: isB2C),
            AnyView(Group { if !isB2C { b2bAddressRow } }))
        add("__b2c_details", nil, AnyView(Group { if isB2C { b2cDetailsSection } }))
        add("location", nil, AnyView(locationRow))
        add("data_consent", nil, AnyView(dataConsentRow))
        add("tags", nil, AnyView(tagsRow))
        add("next_follow_up_at", nil, AnyView(followUpRow))
        add("__schedule_visit", nil, AnyView(scheduleVisitRow))
        add("__product_lines", nil, AnyView(productLinesRow))
        add("__site_visit", nil, AnyView(siteVisitRow))
        for d in customFields.visibleDefs where !genericCustomFieldExclusions.contains(d.fieldKey) {
            add("cf:" + d.fieldKey, d.position,
                AnyView(CustomFieldsSection(model: customFields, onlyKey: d.fieldKey)))
        }
        return out.sorted { $0.order < $1.order }
    }

    @ViewBuilder private var firstNameRow: some View {
        if !fieldOverrides.isHidden("first_name", isB2C: isB2C) {
            labelledField(
                label: fieldOverrides.labelFor("first_name", defaultLabel: "First name", isB2C: isB2C),
                // Match web default — first name is required.
                required: fieldOverrides.requiredFor("first_name", defaultRequired: true, isB2C: isB2C),
                text: $firstName,
            )
        }
    }
    @ViewBuilder private var lastNameRow: some View {
        if !fieldOverrides.isHidden("last_name", isB2C: isB2C) {
            labelledField(
                label: fieldOverrides.labelFor("last_name", defaultLabel: "Last name", isB2C: isB2C),
                required: fieldOverrides.requiredFor("last_name", defaultRequired: true, isB2C: isB2C),
                text: $lastName,
            )
        }
    }
    @ViewBuilder private var emailRow: some View {
        // Email field hidden for Tata Tiscon — their FE walk-in
        // flow doesn't collect email; prompting just to skip it
        // adds friction. Admin override stacks on top.
        if !companyLead && !ClientFeatures.isTataTiscon && !fieldOverrides.isHidden("email", isB2C: isB2C) {
            labelledField(
                label: fieldOverrides.labelFor("email", defaultLabel: "Email", isB2C: isB2C),
                required: fieldOverrides.requiredFor("email", defaultRequired: false, isB2C: isB2C),
                text: $email,
                keyboard: .emailAddress,
                autocapitalize: false,
            )
        }
    }
    @ViewBuilder private var phoneRow: some View {
        if !companyLead && !fieldOverrides.isHidden("phone", isB2C: isB2C) {
            labelledField(
                label: fieldOverrides.labelFor("phone", defaultLabel: "Primary Mobile", isB2C: isB2C),
                required: fieldOverrides.requiredFor("phone", defaultRequired: true, isB2C: isB2C),
                text: $phone,
                keyboard: .phonePad,
            )
        }
    }
    @ViewBuilder private var alternateMobilesRow: some View {
        // Alternate numbers — parallel multi-value list to the
        // primary mobile (mirrors the web AlternateMobiles chip
        // editor). Gated on the same override contract as every
        // other built-in field.
        if !companyLead && !fieldOverrides.isHidden("alternate_mobiles", isB2C: isB2C) {
            alternateNumbersEditor(
                label: fieldOverrides.labelFor("alternate_mobiles", defaultLabel: "Alternate Number", isB2C: isB2C),
                required: fieldOverrides.requiredFor("alternate_mobiles", defaultRequired: false, isB2C: isB2C),
            )
        }
    }
    @ViewBuilder private var statusRow: some View {
        // Status picker — parity with the web create form and the
        // Edit form. Built-in field, so gated + relabelled via the
        // override helper like every other row.
        if !fieldOverrides.isHidden("status", isB2C: isB2C) {
            Picker(fieldOverrides.labelFor("status", defaultLabel: "Status", isB2C: isB2C), selection: $status) {
                ForEach(fieldOverrides.statusOptions(default: ["new", "working", "qualified", "unqualified", "converted", "lost"])) { opt in
                    Text(opt.label).tag(opt.value)
                }
            }
        }
    }
    @ViewBuilder private var leadTypeRow: some View {
        // Lead type (Spark & Ray): Requirement / Discussion / None. A built-in lead field, so it is gated
        // like the rest — held until the overrides have loaded, dropped when the admin hid it, relabelled
        // and marked required from the same settings.
        if isSparkClient && fieldOverrides.didLoad && !fieldOverrides.isHidden("lead_type", isB2C: isB2C) {
            let leadTypeRequired = fieldOverrides.requiredFor("lead_type", defaultRequired: false, isB2C: isB2C)
            let leadTypeLabel = fieldOverrides.labelFor("lead_type", defaultLabel: LeadNumberAndType.defaultLabel, isB2C: isB2C)
                + (leadTypeRequired ? " *" : "")
            Picker(leadTypeLabel, selection: $leadType) {
                Text(LeadNumberAndType.noneLabel).tag(LeadType?.none)
                ForEach(LeadType.allCases) { t in
                    Text(t.label).tag(LeadType?.some(t))
                }
            }
        }
    }
    @ViewBuilder private var sourceRow: some View {
        // Source picker — bound to crm_lead_sources so reps see
        // the same options admins configure on the web console
        // (e.g. Site Visit on Tata Tiscon). Loaded async; falls
        // back to "Unspecified" while empty. Override-aware
        // (hide / relabel / require) like every other field.
        if !fieldOverrides.isHidden("source_id", isB2C: isB2C) {
            let req = fieldOverrides.requiredFor("source_id", defaultRequired: false, isB2C: isB2C)
            let lbl = fieldOverrides.labelFor("source_id", defaultLabel: "Source", isB2C: isB2C) + (req ? " *" : "")
            Picker(lbl, selection: $sourceId) {
                Text("— Unspecified —").tag("")
                ForEach(sources, id: \.id) { s in
                    Text(s.name).tag(s.id)
                }
            }
        }
    }
    @ViewBuilder private var ownerRow: some View {
        // Owner picker — parity with the web create form and the
        // Edit form. Same gate as Edit: only reps who may reassign
        // (and not Consumer Champions, who'd lose 'own'-scoped
        // visibility of the lead) see it, and the field override
        // can still hide it. A client that reserves owner
        // assignment for admins (`lead_form.owner_assignment`)
        // takes it away from everyone else — the new lead is then
        // simply owned by its creator.
        if ownerPickerAllowed {
            Picker(fieldOverrides.labelFor("owner_id", defaultLabel: "Owner", isB2C: isB2C), selection: $ownerId) {
                Text("Unassigned").tag("")
                ForEach(owners, id: \.id) { u in
                    Text(u.name ?? u.email ?? "User").tag(u.id)
                }
            }
        }
    }
    @ViewBuilder private var businessDetailsSection: some View {
        Section("Business Details") {
            if !fieldOverrides.isHidden("company", isB2C: false) {
                if isSparkClient {
                    // Typeahead: pick an existing customer to link + reveal its contacts.
                    CompanyPickerField(
                        company: $company,
                        selectedAccountId: $selectedAccountId,
                        label: fieldOverrides.labelFor("company", defaultLabel: "Company", isB2C: false),
                    )
                } else {
                    labelledField(
                        label: fieldOverrides.labelFor("company", defaultLabel: "Company", isB2C: false),
                        required: fieldOverrides.requiredFor("company", defaultRequired: false, isB2C: false),
                        text: $company,
                    )
                }
            }
            if !fieldOverrides.isHidden("title", isB2C: false) {
                labelledField(
                    label: fieldOverrides.labelFor("title", defaultLabel: "Job Title", isB2C: false),
                    required: fieldOverrides.requiredFor("title", defaultRequired: false, isB2C: false),
                    text: $title,
                )
            }
            // Industry: a fixed dropdown for Spark & Ray (deferred until
            // the admin overrides have loaded); every other tenant keeps
            // the free-text field.
            if isSparkClient {
                if fieldOverrides.didLoad && !fieldOverrides.isHidden("industry", isB2C: false) {
                    let industryLabel = fieldOverrides.labelFor("industry", defaultLabel: "Industry", isB2C: false)
                        + (fieldOverrides.requiredFor("industry", defaultRequired: false, isB2C: false) ? " *" : "")
                    Picker(industryLabel, selection: sparkIndustryBinding) {
                        Text("— Select —").tag("")
                        ForEach(SparkIndustries.pickerOptions(including: industry), id: \.self) { opt in
                            sparkIndustryOption(opt).tag(opt)
                        }
                    }
                }
                // Sub-industry (the `industry_category` custom field) right after Industry.
                sparkSubIndustryRow
            } else if !fieldOverrides.isHidden("industry", isB2C: false) {
                labelledField(
                    label: fieldOverrides.labelFor("industry", defaultLabel: "Industry", isB2C: false),
                    required: fieldOverrides.requiredFor("industry", defaultRequired: false, isB2C: false),
                    text: $industry,
                )
            }
        }
    }
    @ViewBuilder private var sparkContactsRow: some View {
        // Multiple contacts + requirements (Spark & Ray). Each becomes a
        // crm_contact linked to the lead's account; a picked existing company's
        // known contacts show under the company field above.
        if isSparkClient {
            LeadContactsSection(contacts: $leadContacts)
        }
    }
    @ViewBuilder private var b2bAddressRow: some View {
        // A Dealer's Location (address search + fields) — only for clients that turned it on
        // (`lead_form.address_on_b2b`). Deferred until the settings have loaded.
        if fieldOverrides.didLoad && b2bAddressEnabled {
            addressSection
        } else if fieldOverrides.didLoad {
            cityOnlySection
        }
    }
    @ViewBuilder private var b2cDetailsSection: some View {
        // Business Details on a B2C lead — only when an admin
        // explicitly un-hid company/title/industry (persisted
        // hidden:false). Keeps the B2B-only default for tenants
        // that never touched these keys. Mirrors the web forms.
        if fieldOverrides.didLoad && (
            fieldOverrides.explicitlyShownOnB2C("company")
            || fieldOverrides.explicitlyShownOnB2C("title")
            || fieldOverrides.explicitlyShownOnB2C("industry")
        ) {
            Section("Business Details") {
                if fieldOverrides.explicitlyShownOnB2C("company") {
                    labelledField(
                        label: fieldOverrides.labelFor("company", defaultLabel: "Company", isB2C: true),
                        required: fieldOverrides.requiredFor("company", defaultRequired: false, isB2C: true),
                        text: $company,
                    )
                }
                if fieldOverrides.explicitlyShownOnB2C("title") {
                    labelledField(
                        label: fieldOverrides.labelFor("title", defaultLabel: "Job Title", isB2C: true),
                        required: fieldOverrides.requiredFor("title", defaultRequired: false, isB2C: true),
                        text: $title,
                    )
                }
                if fieldOverrides.explicitlyShownOnB2C("industry") {
                    labelledField(
                        label: fieldOverrides.labelFor("industry", defaultLabel: "Industry", isB2C: true),
                        required: fieldOverrides.requiredFor("industry", defaultRequired: false, isB2C: true),
                        text: $industry,
                    )
                }
            }
        }
        // Customer Details section — each field individually
        // gated against the admin's hide flag so the form
        // matches what the rep sees on the web. The Section
        // header is skipped entirely when all three fields
        // are hidden so we don't render an empty bucket.
        // Defer rendering admin-gated rows until the override
        // map has loaded — otherwise the form races the network
        // and briefly shows fields (with default labels) the
        // admin had hidden in the web console.
        if fieldOverrides.didLoad && (
            !fieldOverrides.isHidden("date_of_birth", isB2C: isB2C)
            || !fieldOverrides.isHidden("gender", isB2C: isB2C)
            || !fieldOverrides.isHidden("preferred_contact_method", isB2C: isB2C)
        ) {
            Section("Customer Details") {
                if !fieldOverrides.isHidden("date_of_birth", isB2C: isB2C) {
                    Toggle("Set date of birth", isOn: $hasDOB)
                    if hasDOB {
                        DatePicker("Date of birth", selection: $dateOfBirth, displayedComponents: .date)
                    }
                }
                if !fieldOverrides.isHidden("gender", isB2C: isB2C) {
                    Picker("Gender", selection: $gender) {
                        Text("Male").tag("male")
                        Text("Female").tag("female")
                        Text("Other").tag("other")
                        Text("Prefer not to say").tag("prefer_not_to_say")
                    }
                }
                if !fieldOverrides.isHidden("preferred_contact_method", isB2C: isB2C) {
                    Picker("Preferred channel", selection: $preferredChannel) {
                        ForEach(["email", "phone", "whatsapp", "sms"], id: \.self) { Text($0.capitalized).tag($0) }
                    }
                }
            }
        }
        addressSection
        // Consent toggles only render when the admin hasn't
        // hidden BOTH. We drop the header too — an empty
        // "Consent" section reads as a bug, not a feature.
        // Deferred until the override map has loaded, like the rows above, so a toggle the admin
        // hid never flashes while /crm/settings is in flight.
        let showMarketing = fieldOverrides.didLoad && !fieldOverrides.isHidden("marketing_consent", isB2C: true)
        let showWhatsapp  = fieldOverrides.didLoad && !fieldOverrides.isHidden("whatsapp_consent", isB2C: true)
        if showMarketing || showWhatsapp {
            Section("Consent") {
                if showMarketing {
                    Toggle(fieldOverrides.labelFor("marketing_consent", defaultLabel: "Marketing emails", isB2C: true), isOn: $marketingConsent)
                }
                if showWhatsapp {
                    Toggle(fieldOverrides.labelFor("whatsapp_consent", defaultLabel: "WhatsApp messages", isB2C: true), isOn: $whatsappConsent)
                }
            }
        }
    }
    @ViewBuilder private var dataConsentRow: some View {
        // DPDP §5/§6 — at-collection notice + primary consent (B2B + B2C). A built-in field like any other:
        // the admin can hide or relabel it (`data_consent`), so it waits for the overrides to load.
        if fieldOverrides.didLoad && !fieldOverrides.isHidden("data_consent", isB2C: isB2C) {
            Section(fieldOverrides.labelFor("data_consent", defaultLabel: "Data Collection & Consent", isB2C: isB2C)) {
                Text("We collect this person’s name, contact details and the information entered here to create and manage their record and to contact them, as described in our Privacy Notice. They may access, correct or erase their data, or raise a grievance, at any time.")
                    .font(.caption)
                    .foregroundColor(.secondary)
                if let url = URL(string: "https://kinematicapp.com/privacy") {
                    Link("Read our Privacy Notice", destination: url)
                        .font(.caption)
                }
                Toggle("The individual has been shown this notice and consents to the collection and processing of their personal data.", isOn: $dataConsent)
            }
        }
    }
    @ViewBuilder private var scheduleVisitRow: some View {
        // Schedule visit — only for the lead types the client enabled it for (e.g. a Dealer). The visit
        // is created with the lead and the owner is reminded ~30 minutes before.
        if fieldOverrides.didLoad && fieldOverrides.leadForm.offersScheduleVisit(isB2C: isB2C) {
            Section {
                Toggle("Schedule a visit", isOn: $hasVisit.animation())
                if hasVisit {
                    DatePicker("Visit date & time", selection: $visitDate, in: Date()..., displayedComponents: [.date, .hourAndMinute])
                }
            } header: {
                Text("Schedule visit")
            } footer: {
                Text("Adds the visit to Activities and reminds the owner 30 minutes before.")
            }
        }
    }
    @ViewBuilder private var productLinesRow: some View {
        // Multi-row product picker — drives custom_fields.product_lines
        // and mirrors row 0 onto the legacy product_interested /
        // quantity / measuring_unit / estimated_amount keys.
        // Hidden for Kaiyo/Tata, who now capture the basket in the
        // Convert dialog instead of on the lead form; every other tenant
        // keeps it (empty by default, only persists picked rows).
        if !ClientFeatures.isTataTiscon {
            ProductLinesSection(model: productLines)
        }
    }
    @ViewBuilder private var locationRow: some View {
        // Geo-location is captured automatically — no button, no manual
        // entry. We start a one-shot GPS fix when the form opens so the
        // coordinates are ready by the time the rep taps Save.
        // Hidden for the Kinematic tenant (inside sales doesn't geo-tag).
        if !ClientFeatures.isKinematic {
        Section {
            HStack(spacing: 10) {
                Image(systemName: "location.fill").foregroundColor(.accentColor)
                if hasValidCoords {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(pickedAddressCoordinate != nil ? "Location set from address" : "Location captured").font(.subheadline)
                        Text("\(latitude), \(longitude)").font(.caption).foregroundColor(.secondary)
                    }
                    Spacer()
                    Image(systemName: "checkmark.circle.fill").foregroundColor(.green)
                } else if locator.isLocating {
                    Text("Capturing current location…")
                    Spacer()
                    ProgressView()
                } else {
                    Text("Location will be captured automatically")
                    Spacer()
                    Button("Retry") { locator.requestLocation() }
                }
            }
            if let msg = locator.errorMessage {
                Text(msg).font(.caption).foregroundColor(.secondary)
            }
        } header: {
            Text("Location")
        } footer: {
            Text("Your current location is captured automatically and saved with the lead.")
        }
        .onReceive(locator.$coordinate) { coord in
            guard let c = coord else { return }
            // Spark & Ray: a picked Google address owns the pin; the device fix must not move it.
            guard LeadAddressCoordinates.deviceFixMayApply(isSpark: isSparkClient, picked: pickedAddressCoordinate) else { return }
            latitude = String(format: "%.6f", c.latitude)
            longitude = String(format: "%.6f", c.longitude)
            // Auto-populate address / city / state / postal
            // from the GPS fix via CLGeocoder (built-in, free —
            // no Google API key needed on iOS). Only fills
            // fields the rep hasn't already touched so a value
            // they typed in wins over the geocode. Best-effort:
            // a geocode failure leaves the form blank for
            // manual entry, no toast.
            Task {
                let loc = CLLocation(latitude: c.latitude, longitude: c.longitude)
                if let placemark = try? await CLGeocoder().reverseGeocodeLocation(loc).first {
                    await MainActor.run {
                        let formattedLine = [placemark.subThoroughfare, placemark.thoroughfare]
                            .compactMap { $0 }
                            .joined(separator: " ")
                        if addressLine1.isEmpty, !formattedLine.isEmpty { addressLine1 = formattedLine }
                        if city.isEmpty, let v = placemark.locality { city = v }
                        if state.isEmpty, let v = placemark.administrativeArea { state = v }
                        if postalCode.isEmpty, let v = placemark.postalCode { postalCode = v }
                    }
                }
            }
        }
        }
    }
    @ViewBuilder private var siteVisitRow: some View {
        // Steel-dealer site-visit affordance — most leads are added
        // while the rep is physically at the consumer / dealer
        // counter, so we default it on. Backend spawns the
        // matching activity in the same round-trip. Gated strictly on
        // the steel-dealer tenant (Tata / BMW) — NOT on any B2C lead —
        // so the parent Kinematic tenant never sees it.
        if ClientFeatures.isTataTiscon {
            Section {
                Toggle("Also log this lead as a Site Visit activity", isOn: $logAsSiteVisit)
            } footer: {
                Text("Creates a completed Site Visit activity tied to this lead — visible on the lead detail timeline. When the First Visit Date custom field is filled in, the activity is recorded as a First Site Visit instead.")
            }
        }
    }
    /// City (and State) on their own, for a lead whose form has no address block —
    /// a B2B client that left `lead_form.address_on_b2b` off. City still belongs on
    /// every lead: the per-user city scope filters every lead row, B2B or B2C alike,
    /// and an admin can mark it required. Mirrors the web create form, which falls
    /// back to exactly this when the address block is off (crm/leads/new/page.tsx,
    /// the `!leadForm.addressOnB2b` Location section).
    @ViewBuilder
    private var cityOnlySection: some View {
        if !fieldOverrides.isHidden("city", isB2C: isB2C) || !fieldOverrides.isHidden("state", isB2C: isB2C) {
            Section("Location") {
                if !fieldOverrides.isHidden("city", isB2C: isB2C) {
                    labelledField(
                        label: fieldOverrides.labelFor("city", defaultLabel: "City", isB2C: isB2C),
                        required: fieldOverrides.requiredFor("city", defaultRequired: false, isB2C: isB2C),
                        text: $city,
                    )
                }
                if !fieldOverrides.isHidden("state", isB2C: isB2C) {
                    labelledField(
                        label: fieldOverrides.labelFor("state", defaultLabel: "State", isB2C: isB2C),
                        required: fieldOverrides.requiredFor("state", defaultRequired: false, isB2C: isB2C),
                        text: $state,
                    )
                }
            }
        }
    }

    /// Address search + address lines + city / state / postal code / country. B2C always had it; B2B gets it when
    /// the client turned it on (`lead_form.address_on_b2b` — e.g. a Dealer's Location).
    @ViewBuilder
    private var addressSection: some View {
        Section("Address") {
            // The search fills line 1 / city / state, so it shows only while one of them is not hidden by the admin.
            if showsAddressSearch {
                AddressSearchField(
                    addressLine1: $addressLine1, city: $city, state: $state, postalCode: $postalCode,
                    onPicked: { addressPicked($0) }
                )
            }
            if !fieldOverrides.isHidden("address_line1", isB2C: isB2C) {
                labelledField(
                    label: fieldOverrides.labelFor("address_line1", defaultLabel: "Address line 1", isB2C: isB2C),
                    required: fieldOverrides.requiredFor("address_line1", defaultRequired: false, isB2C: isB2C),
                    text: $addressLine1,
                )
            }
            if !fieldOverrides.isHidden("address_line2", isB2C: isB2C) {
                labelledField(
                    label: fieldOverrides.labelFor("address_line2", defaultLabel: "Address line 2", isB2C: isB2C),
                    required: false,
                    text: $addressLine2,
                )
            }
            if !fieldOverrides.isHidden("city", isB2C: isB2C) {
                labelledField(
                    label: fieldOverrides.labelFor("city", defaultLabel: "City", isB2C: isB2C),
                    required: fieldOverrides.requiredFor("city", defaultRequired: false, isB2C: isB2C),
                    text: $city,
                )
            }
            if !fieldOverrides.isHidden("state", isB2C: isB2C) {
                labelledField(
                    label: fieldOverrides.labelFor("state", defaultLabel: "State", isB2C: isB2C),
                    required: fieldOverrides.requiredFor("state", defaultRequired: false, isB2C: isB2C),
                    text: $state,
                )
            }
            if !fieldOverrides.isHidden("postal_code", isB2C: isB2C) {
                labelledField(
                    label: fieldOverrides.labelFor("postal_code", defaultLabel: "Postal code", isB2C: isB2C),
                    required: fieldOverrides.requiredFor("postal_code", defaultRequired: false, isB2C: isB2C),
                    text: $postalCode,
                    keyboard: .numberPad,
                )
            }
            if !fieldOverrides.isHidden("country", isB2C: isB2C) {
                labelledField(
                    label: fieldOverrides.labelFor("country", defaultLabel: "Country", isB2C: isB2C),
                    required: false,
                    text: $country,
                )
            }
        }
    }

    // MARK: - Inline voice (push-to-talk) plumbing

    /// Hint under the "Fill with voice" title, reflecting the current phase.
    private var micHintText: String {
        switch voicePhase {
        case .listening:  return "Listening… release to fill"
        case .processing: return "Reading…"
        case .success:    return "Filled from your voice"
        case .error:      return "Hold to try again"
        case .idle:       return "Hold to speak · release to fill"
        }
    }

    /// True only while actively recording — drives the orb's amplitude
    /// reactivity + the live transcript preview.
    private var isVoiceActive: Bool {
        if case .listening = voicePhase { return true }
        return false
    }

    /// Press-and-HOLD gesture. `minimumDistance: 0` makes `.onChanged` fire on
    /// touch-down; `.onEnded` fires on release. Sliding far off the mic before
    /// release cancels instead of submitting.
    private var micHoldGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if !isHoldingMic {
                    isHoldingMic = true
                    beginVoiceHold()
                }
                // Squared-distance compare (no sqrt) — slide > 140pt off the
                // mic to arm cancel-on-release.
                let dx = value.translation.width
                let dy = value.translation.height
                voiceWillCancel = (dx * dx + dy * dy) > 140 * 140
            }
            .onEnded { _ in
                guard isHoldingMic else { return }
                isHoldingMic = false
                let cancelled = voiceWillCancel
                voiceWillCancel = false
                endVoiceHold(cancelled: cancelled)
            }
    }

    /// Press-down: enter the listening state and start the recognizer, which
    /// requests speech + mic permission if needed.
    private func beginVoiceHold() {
        // Never interrupt an in-flight extraction with a fresh hold.
        if case .processing = voicePhase { return }
        voiceTranscript = ""
        withAnimation(.easeOut(duration: 0.2)) { voicePhase = .listening }
        voice.start { text in voiceTranscript = text }
    }

    /// Release: stop recording and, if we captured something usable, transcribe
    /// → extract-lead → apply(). Cancelled / empty / too-short holds collapse
    /// silently, keeping whatever the rep already typed.
    private func endVoiceHold(cancelled: Bool) {
        guard case .listening = voicePhase else { return }
        voice.stop()
        let t = voiceTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        if cancelled || t.count < 2 {
            withAnimation(.easeOut(duration: 0.2)) { voicePhase = .idle }
            voiceTranscript = ""
            return
        }
        withAnimation(.easeOut(duration: 0.2)) { voicePhase = .processing }
        Task { @MainActor in
            do {
                let e = try await CRMService.shared.extractLead(transcript: t, isB2C: isB2C)
                apply(e)
                withAnimation(.easeOut(duration: 0.2)) { voicePhase = .success }
                try? await Task.sleep(nanoseconds: 1_300_000_000)
                if case .success = voicePhase {
                    withAnimation(.easeOut(duration: 0.25)) { voicePhase = .idle }
                }
            } catch {
                withAnimation(.easeOut(duration: 0.2)) { voicePhase = .error(voiceFriendly(error)) }
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                if case .error = voicePhase {
                    withAnimation(.easeOut(duration: 0.25)) { voicePhase = .idle }
                }
            }
        }
    }

    /// Friendly failure text — mirrors the removed voice sheet, including the
    /// monthly-limit case.
    private func voiceFriendly(_ error: Error) -> String {
        let s = String(describing: error).lowercased()
        if s.contains("usage limit") || s.contains("monthly") {
            return "KINI has hit its monthly AI limit. Try again after it resets, or type the details in."
        }
        return "Couldn't read that — please try again, or type the details in."
    }

    private var voiceHeadline: String {
        switch voicePhase {
        case .listening:  return "LISTENING…"
        case .processing: return "READING…"
        case .success:    return "FILLED FROM VOICE"
        case .error:      return "COULDN'T READ THAT"
        case .idle:       return ""
        }
    }

    private var voiceHeadlineColor: Color {
        if case .success = voicePhase { return Brand.success }
        return voiceBrandRed
    }

    /// The inline listening / processing panel, layered over the form via
    /// `.overlay`. Non-interactive (`allowsHitTesting(false)`) so it never
    /// steals the in-flight press-and-hold touch from the mic underneath — the
    /// mic's DragGesture keeps receiving the release event.
    @ViewBuilder
    private var voiceOverlay: some View {
        if voicePhase != .idle {
            ZStack {
                Rectangle()
                    .fill(.ultraThinMaterial)
                    .ignoresSafeArea()
                VStack(spacing: 16) {
                    VoiceInputOrb(level: voice.level, active: isVoiceActive)
                        .frame(width: 200, height: 200)

                    Text(voiceHeadline)
                        .font(.system(size: 13, weight: .heavy))
                        .tracking(1.5)
                        .foregroundColor(voiceHeadlineColor)

                    if isVoiceActive {
                        Text(voiceTranscript.isEmpty
                             ? "Describe the lead — name, mobile, and what they need"
                             : voiceTranscript)
                            .font(.system(size: 16, weight: voiceTranscript.isEmpty ? .regular : .semibold))
                            .foregroundColor(voiceTranscript.isEmpty ? .secondary : .primary)
                            .multilineTextAlignment(.center)
                            .lineLimit(5)
                            .padding(.horizontal, 28)
                    }

                    switch voicePhase {
                    case .processing:
                        ProgressView().tint(voiceBrandRed)
                    case .success:
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 30))
                            .foregroundColor(Brand.success)
                    case .error(let msg):
                        Text(msg)
                            .font(.footnote)
                            .foregroundColor(voiceBrandRed)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 30)
                    default:
                        if let perr = voice.permissionError {
                            Text(perr)
                                .font(.footnote)
                                .foregroundColor(.secondary)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 30)
                        }
                    }
                }
                .padding(.vertical, 24)
            }
            .allowsHitTesting(false)
            .transition(.opacity)
        }
    }

    /// Map KINI-extracted fields onto the form's @State. Only non-empty values
    /// overwrite (so a partial transcript never wipes what the rep already
    /// typed). Hidden fields are harmless — the override gating still controls
    /// what renders and `buildBody` still strips admin-hidden keys on save.
    private func apply(_ e: ExtractedLead) {
        func clean(_ v: String?) -> String? {
            let t = v?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (t?.isEmpty == false) ? t : nil
        }
        if let v = clean(e.firstName) { firstName = v }
        if let v = clean(e.lastName) { lastName = v }
        if let v = clean(e.email) { email = v.lowercased() }
        if let raw = e.phone {
            let d = normalizeIndianMobileInput(raw)
            if !d.isEmpty { phone = d }
        }
        if let alts = e.alternateMobiles {
            let cleaned = alts.map { normalizeIndianMobileInput($0) }.filter { $0.count == 10 }
            if !cleaned.isEmpty { alternateMobiles = cleaned }
        }
        if let v = clean(e.company) { company = v }
        if let v = clean(e.title) { title = v }
        if let v = clean(e.industry) { industry = v }
        if let v = clean(e.addressLine1) { addressLine1 = v }
        if let v = clean(e.city) { city = v }
        if let v = clean(e.state) { state = v }
        if let v = clean(e.country) { country = v }
        if let g = clean(e.gender)?.lowercased(),
           ["male", "female", "other", "prefer_not_to_say"].contains(g) { gender = g }
        if let ch = clean(e.preferredContactMethod)?.lowercased(),
           ["email", "phone", "whatsapp", "sms"].contains(ch) { preferredChannel = ch }
        if let dob = clean(e.dateOfBirth) {
            let f = DateFormatter()
            f.dateFormat = "yyyy-MM-dd"
            f.timeZone = TimeZone(identifier: "UTC")
            if let d = f.date(from: dob) { dateOfBirth = d; hasDOB = true }
        }
        // Source hint → best-effort match against the tenant's source list.
        if let hint = clean(e.sourceHint)?.lowercased(),
           let match = sources.first(where: { $0.name.lowercased().contains(hint) || hint.contains($0.name.lowercased()) }) {
            sourceId = match.id
        }
    }

    /// Plain TextField with the label baked into the placeholder so the
    /// whole row stays tappable in a Form. LabeledContent / a separate
    /// Text label + Spacer both left the field zero-width and reps
    /// couldn't tap into First Name / Last Name / Primary Mobile at
    /// all. The required asterisk is appended to the placeholder
    /// ("First name *") — coloured via a thin overlay so it reads red
    /// without losing the tap target.
    @ViewBuilder
    private func labelledField(
        label: String,
        required: Bool,
        text: Binding<String>,
        keyboard: UIKeyboardType = .default,
        autocapitalize: Bool = true,
    ) -> some View {
        let placeholder = label + (required ? " *" : "")
        // 10-digit-only restriction on phone fields. The backend's
        // leadCreateSchema rejects anything other than exactly 10 digits
        // (it was previously a free-form max(40), which let reps paste
        // in country codes / spaces and break the city / source roll-
        // ups). Strip non-digits + clamp to 10 chars at input time so
        // the rep can't even type an invalid mobile.
        let isPhone = keyboard == .phonePad || keyboard == .numberPad
        return TextField(placeholder, text: Binding(
            get: { text.wrappedValue },
            set: { raw in
                if isPhone {
                    text.wrappedValue = normalizeIndianMobileInput(raw)
                } else {
                    text.wrappedValue = raw
                }
            },
        ))
        .keyboardType(keyboard)
        .autocapitalization(autocapitalize ? .sentences : .none)
    }

    /// Multi-value editor for `alternate_mobiles`: a header row carrying the
    /// (override-aware) label + an "Add number" button, then one text field
    /// per number with a remove button. Digits/phone keyboard; whitespace is
    /// stripped at input time to match the web's `normalise`.
    @ViewBuilder
    private func alternateNumbersEditor(label: String, required: Bool) -> some View {
        HStack {
            Text(label + (required ? " *" : ""))
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(.secondary)
            Spacer()
            Button {
                alternateMobiles.append("")
            } label: {
                Label("Add number", systemImage: "plus.circle.fill")
                    .font(.system(size: 13, weight: .semibold))
            }
            .buttonStyle(.borderless)
        }
        ForEach(alternateMobiles.indices, id: \.self) { idx in
            HStack(spacing: 8) {
                TextField("Alternate number", text: Binding(
                    get: { idx < alternateMobiles.count ? alternateMobiles[idx] : "" },
                    set: { raw in
                        guard idx < alternateMobiles.count else { return }
                        alternateMobiles[idx] = String(raw.filter { !$0.isWhitespace }.prefix(15))
                    },
                ))
                .keyboardType(.phonePad)
                Button(role: .destructive) {
                    guard idx < alternateMobiles.count else { return }
                    alternateMobiles.remove(at: idx)
                } label: {
                    Image(systemName: "minus.circle.fill").foregroundColor(Brand.red)
                }
                .buttonStyle(.borderless)
            }
        }
    }

    /// Tags — free-text labels (`tags` text[] column), gated + relabelled like every other built-in
    /// field. Deferred until the overrides have loaded so a tenant that hid this never flashes it.
    @ViewBuilder private var tagsRow: some View {
        if fieldOverrides.didLoad && !fieldOverrides.isHidden("tags", isB2C: isB2C) {
            Section {
                tagsEditor(
                    label: fieldOverrides.labelFor("tags", defaultLabel: "Tags", isB2C: isB2C),
                    required: fieldOverrides.requiredFor("tags", defaultRequired: false, isB2C: isB2C)
                )
            }
        }
    }

    /// Next follow-up — when the rep should next touch this lead (`next_follow_up_at`). A built-in field
    /// like any other: gated, relabelled, deferred until the overrides have loaded. Off by default; the
    /// DatePicker only appears (and only then is a value sent) once the rep turns it on.
    @ViewBuilder private var followUpRow: some View {
        if fieldOverrides.didLoad && !fieldOverrides.isHidden("next_follow_up_at", isB2C: isB2C) {
            Section {
                Toggle(fieldOverrides.labelFor("next_follow_up_at", defaultLabel: "Set a follow-up date", isB2C: isB2C), isOn: $hasFollowUp.animation())
                if hasFollowUp {
                    DatePicker("Follow-up date", selection: $nextFollowUpAt, in: Date()..., displayedComponents: [.date, .hourAndMinute])
                }
            }
        }
    }

    /// Multi-value editor for `tags`: a header row carrying the (override-aware) label + an "Add tag"
    /// button, then one text field per tag with a remove button. Mirrors `alternateNumbersEditor`.
    @ViewBuilder
    private func tagsEditor(label: String, required: Bool) -> some View {
        HStack {
            Text(label + (required ? " *" : ""))
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(.secondary)
            Spacer()
            Button {
                tags.append("")
            } label: {
                Label("Add tag", systemImage: "plus.circle.fill")
                    .font(.system(size: 13, weight: .semibold))
            }
            .buttonStyle(.borderless)
        }
        ForEach(tags.indices, id: \.self) { idx in
            HStack(spacing: 8) {
                TextField("Tag", text: Binding(
                    get: { idx < tags.count ? tags[idx] : "" },
                    set: { raw in
                        guard idx < tags.count else { return }
                        tags[idx] = raw
                    }
                ))
                Button(role: .destructive) {
                    guard idx < tags.count else { return }
                    tags.remove(at: idx)
                } label: {
                    Image(systemName: "minus.circle.fill").foregroundColor(Brand.red)
                }
                .buttonStyle(.borderless)
            }
        }
    }

    /// Whether the Owner picker is on the form (and so whether an owner may be sent): the long-standing gates
    /// plus `lead_form.owner_assignment` — a non-admin of an admin-only client gets neither.
    private var ownerPickerAllowed: Bool {
        ClientFeatures.canReassignLeads && !ClientFeatures.isConsumerChampion
            && !fieldOverrides.isHidden("owner_id", isB2C: isB2C)
            && fieldOverrides.mayChooseLeadOwner
    }

    private func buildBody() -> [String: Any] {
        // Helper — only include non-empty trimmed strings. Empty values
        // were tripping the backend's Zod validator (e.g. `email` with
        // `""` fails .email()), which surfaced as "leads not saving".
        func put(_ key: String, _ value: String?, into body: inout [String: Any]) {
            guard let v = value?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty else { return }
            body[key] = v
        }
        // last_name defaults to required (matches leadCreateSchema).
        // Admin override can flip it optional — keep the empty-body guard
        // in line with whatever requirement the form rendered.
        // A hidden Last name is never required (there is no field to fill in).
        // A company-centric Spark lead has no Last name field — it is named from
        // the Company below, so the empty-body guard never applies to it.
        let lastNameRequired = !companyLead
            && !fieldOverrides.isHidden("last_name", isB2C: isB2C)
            && fieldOverrides.requiredFor("last_name", defaultRequired: true, isB2C: isB2C)
        let trimmedLast = lastName.trimmingCharacters(in: .whitespacesAndNewlines)
        if lastNameRequired && trimmedLast.isEmpty { return [:] }

        // status — from the picker (defaults to "new"). When the admin has
        // hidden the Status field, fall back to "new" so a freshly captured
        // lead still lands in the right resting state.
        // A tenant whose custom stages do not include "new" starts on its first open stage instead.
        let statusValue = fieldOverrides.isHidden("status", isB2C: isB2C)
            ? LeadStatusDisplay.resolvedStatus(current: "new", options: fieldOverrides.leadStatuses)
            : status
        var body: [String: Any] = [
            "status": statusValue,
            "is_b2c": isB2C,
        ]
        // lead_type — only while the gated picker is on screen; None sends nothing on create.
        body.merge(LeadNumberAndType.createFields(selection: leadType, shown: showsLeadType)) { _, new in new }
        // owner_id — from the Owner picker, when the rep may reassign and the
        // field isn't hidden. Empty = leave unassigned (omit the key). Never
        // sent by a non-admin of a client that reserves owner assignment for
        // admins: the server then owns the lead to its creator.
        if ownerPickerAllowed && !ownerId.isEmpty {
            body["owner_id"] = ownerId
        }
        if !trimmedLast.isEmpty { body["last_name"] = trimmedLast }
        // Company-centric Spark lead: name the lead from the Company (person
        // fields are hidden, so first_name/phone/email aren't sent).
        if companyLead {
            let co = company.trimmingCharacters(in: .whitespacesAndNewlines)
            if !co.isEmpty { body["last_name"] = co }
        }
        put("first_name", firstName, into: &body)
        put("email",      email,     into: &body)
        put("phone",      phone,     into: &body)
        // alternate_mobiles — trimmed, non-empty numbers only. Omit the
        // key entirely when the list is empty (matches the web's
        // `form.alternate_mobiles.length ? … : undefined`). Honour the
        // admin's hide flag so a hidden field never silently persists.
        if !fieldOverrides.isHidden("alternate_mobiles", isB2C: isB2C) {
            let alts = alternateMobiles
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            if !alts.isEmpty { body["alternate_mobiles"] = alts }
        }
        // source_id — UUID from /api/v1/crm/lead-sources, picked by the
        // rep above. Old string-source path silently dropped on the
        // server; this is the canonical column.
        if !sourceId.isEmpty { body["source_id"] = sourceId }
        // tags — trimmed, non-empty tags only; omit the key when the list is empty (nothing to clear on a
        // brand-new lead). Honours the admin's hide flag like every other built-in field.
        if !fieldOverrides.isHidden("tags", isB2C: isB2C) {
            let cleanTags = tags.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            if !cleanTags.isEmpty { body["tags"] = cleanTags }
        }
        // next_follow_up_at — only sent while the rep has the toggle on; ISO 8601 so the backend's SLA /
        // reminder job can parse it directly.
        if !fieldOverrides.isHidden("next_follow_up_at", isB2C: isB2C) && hasFollowUp {
            body["next_follow_up_at"] = ScheduleVisitRules.iso(nextFollowUpAt)
        }
        if !isB2C {
            if !fieldOverrides.isHidden("company",  isB2C: false) { put("company",  company,  into: &body) }
            if !fieldOverrides.isHidden("title",    isB2C: false) { put("title",    title,    into: &body) }
            if !fieldOverrides.isHidden("industry", isB2C: false) { put("industry", industry, into: &body) }
            // B2B (Spark): the picked existing account + the contacts-with-requirements.
            // The backend de-dupes and links them; serialized into the offline queue too.
            if isSparkClient {
                if let accId = selectedAccountId { body["account_id"] = accId }
                let contactPayloads = leadContacts.compactMap { $0.asPayload }
                if !contactPayloads.isEmpty { body["contacts"] = contactPayloads }
            }
            // The address block shows on B2B when the client turned it on (`lead_form.address_on_b2b`) — it
            // used to be dropped for every B2B lead. Hidden built-ins are not sent.
            if b2bAddressEnabled {
                if !fieldOverrides.isHidden("address_line1", isB2C: false) { put("address_line1", addressLine1, into: &body) }
                if !fieldOverrides.isHidden("address_line2", isB2C: false) { put("address_line2", addressLine2, into: &body) }
                if !fieldOverrides.isHidden("postal_code",   isB2C: false) { put("postal_code",   postalCode,   into: &body) }
                if !fieldOverrides.isHidden("country",       isB2C: false) { put("country",       country,      into: &body) }
            }
            // City / State are offered whether or not the address block is on — the
            // form falls back to a standalone Location section (`cityOnlySection`),
            // like the web create form. So they are sent whenever the admin has not
            // hidden them; gating them on `b2bAddressEnabled` dropped a City the rep
            // had actually filled in.
            if !fieldOverrides.isHidden("city",  isB2C: false) { put("city",  city,  into: &body) }
            if !fieldOverrides.isHidden("state", isB2C: false) { put("state", state, into: &body) }
        } else {
            // Business fields persist on B2C only when an admin has
            // explicitly un-hidden them (so the value the rep typed saves).
            if fieldOverrides.explicitlyShownOnB2C("company")  { put("company",  company,  into: &body) }
            if fieldOverrides.explicitlyShownOnB2C("title")    { put("title",    title,    into: &body) }
            if fieldOverrides.explicitlyShownOnB2C("industry") { put("industry", industry, into: &body) }
            // Honour the admin's "hidden" flag — fields the rep can't
            // see shouldn't quietly persist a value.
            if hasDOB, !fieldOverrides.isHidden("date_of_birth", isB2C: true) {
                let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
                body["date_of_birth"] = f.string(from: dateOfBirth)
            }
            if !fieldOverrides.isHidden("gender", isB2C: true) {
                put("gender", gender, into: &body)
            }
            if !fieldOverrides.isHidden("preferred_contact_method", isB2C: true) {
                put("preferred_contact_method", preferredChannel, into: &body)
            }
            if !fieldOverrides.isHidden("address_line1", isB2C: true) { put("address_line1", addressLine1, into: &body) }
            if !fieldOverrides.isHidden("address_line2", isB2C: true) { put("address_line2", addressLine2, into: &body) }
            if !fieldOverrides.isHidden("city",          isB2C: true) { put("city",          city,         into: &body) }
            if !fieldOverrides.isHidden("state",         isB2C: true) { put("state",         state,        into: &body) }
            if !fieldOverrides.isHidden("postal_code",   isB2C: true) { put("postal_code",   postalCode,   into: &body) }
            if !fieldOverrides.isHidden("country",       isB2C: true) { put("country",       country,      into: &body) }
            if !fieldOverrides.isHidden("marketing_consent", isB2C: true) { body["marketing_consent"] = marketingConsent }
            if !fieldOverrides.isHidden("whatsapp_consent",  isB2C: true) { body["whatsapp_consent"]  = whatsappConsent }
        }
        // Geo coordinates (both B2B + B2C). Only sent when they parse as
        // valid numbers, so a half-typed value never reaches the API.
        if let lat = Double(latitude.trimmingCharacters(in: .whitespaces)) { body["latitude"] = lat }
        if let lon = Double(longitude.trimmingCharacters(in: .whitespaces)) { body["longitude"] = lon }
        // Spark & Ray: a picked address's coordinates always win over whatever the device fix left in the fields.
        if let c = LeadAddressCoordinates.pickedOverride(isSpark: isSparkClient, picked: pickedAddressCoordinate) {
            body["latitude"] = c.latitude
            body["longitude"] = c.longitude
        }
        // Admin-defined custom fields (scoped to the user's role) merged
        // with the product-lines block. ProductLinesModel.jsonValues
        // contains product_lines + the mirrored legacy keys; merging it
        // last lets it override any stale empty values left by the generic
        // form.
        var cf = customFields.jsonValues
        for (k, v) in productLines.jsonValues { cf[k] = v }
        if !cf.isEmpty { body["custom_fields"] = cf }
        // Schedule visit: the server adds a planned meeting for the lead's owner (same request, so it is
        // created even for a lead queued offline) and the activity reminder fires ~30 min before. The subject
        // comes from the Description field when the client has one ("Dealer Visit — Shop").
        if let v = visitAt {
            var visit: [String: Any] = ["due_at": ScheduleVisitRules.iso(v)]
            let who = company.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? [firstName, lastName].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: " ")
                : company
            if let subject = ScheduleVisitRules.subject(description: customFields.text["visit_description"], who: who) {
                visit["subject"] = subject
            }
            body["schedule_visit"] = visit
        }
        // Steel-dealer site-visit affordance — backend reads this flag,
        // strips it before persisting the lead, and atomically spawns a
        // completed `site_visit` activity tied to the new lead. Guard mirrors
        // the toggle's render gate (steel-dealer tenant only) so it can never
        // be sent for a Kinematic B2C lead where the toggle isn't shown.
        if ClientFeatures.isTataTiscon && logAsSiteVisit {
            body["_auto_log_site_visit"] = true
        }
        // DPDP §6 — capture consent at collection. Recorded in the crm_consents
        // ledger; the backend enforces any per-tenant hard gate. Not sent when the
        // admin hid the Data Collection & Consent block (`data_consent`) — there is
        // no toggle on screen, so there is nothing for the rep to have consented to.
        if !fieldOverrides.isHidden("data_consent", isB2C: isB2C) {
            body["_consent"] = [
                "consented": dataConsent,
                "method": "in_app",
                "notice_version": "2026-07-22",
            ]
        }
        return body
    }
}
