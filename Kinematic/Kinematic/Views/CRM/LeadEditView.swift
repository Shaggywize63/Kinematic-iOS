import SwiftUI

// Categorized lead edit screen — mirrors the web LeadEditModal's section
// taxonomy (Contact / Business / Personal / Address / Lifecycle / Consent /
// Custom Fields / Notes) so the same fields exist on every platform.
// SwiftUI Form + Section is the most native categorized form on iOS; the
// section headers handle the grouping the user asked for without inventing
// custom card chrome.
struct LeadEditView: View {
    let lead: Lead
    let onSaved: (Lead) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var firstName: String
    @State private var lastName: String
    @State private var email: String
    @State private var phone: String
    /// Extra reach numbers beyond the primary mobile — seeded from
    /// `lead.alternateMobiles`. Multi-value add/remove editor, gated on
    /// the same override contract as every other built-in field.
    @State private var alternateMobiles: [String]
    /// Free-text tags — full replace on save (an empty list clears all tags).
    @State private var tags: [String]
    /// When to next follow up with this lead. `hasFollowUp` seeds from
    /// whether the lead already carries one; turning it off sends an
    /// explicit null on save, which cancels the linked reminder server-side.
    @State private var hasFollowUp: Bool
    @State private var nextFollowUpAt: Date
    @State private var status: String
    /// Spark & Ray lead type; nil = None. Seeded from `lead.leadType`; only sent when changed.
    @State private var leadType: LeadType?
    @State private var sourceId: String
    @State private var ownerId: String
    @State private var company: String
    @State private var title: String
    @State private var industry: String
    @State private var isB2C: Bool
    @State private var dateOfBirth: String
    @State private var gender: String
    @State private var addressLine1: String
    @State private var addressLine2: String
    @State private var city: String
    @State private var state: String
    @State private var postalCode: String
    @State private var country: String
    @State private var preferredContactMethod: String
    @State private var marketingConsent: Bool
    @State private var whatsappConsent: Bool
    @State private var notes: String

    @State private var owners: [AssignableUser] = []
    @State private var sources: [CRMLeadSource] = []
    /// Admin-defined custom fields scoped to the rep's org role. Loaded
    /// (and hydrated from `lead.customFields`) inside `.task`.
    @StateObject private var customFields = CustomFieldsModel()
    /// Spark & Ray: the tenant's industries (names, colours, sub-industries) from `config.industries`.
    @ObservedObject private var industries = IndustriesStore.shared
    @StateObject private var productLines = ProductLinesModel()
    /// Admin-defined per-tenant overrides — visibility / label / required
    /// for built-in lead fields. Mirrors LeadCreateView so editing honours
    /// the same admin policy as creation.
    @StateObject private var fieldOverrides = LeadFieldOverridesModel()
    /// Tata Tiscon affordance — mirrors the create form. Lets the rep
    /// log a follow-up site visit while editing. Default off so saving
    /// the form doesn't accidentally spawn duplicate visits.
    @State private var logAsSiteVisit = false
    @State private var saving = false
    @State private var errorMessage: String?

    // Connected-B2B (Spark & Ray): company→account link + contacts-with-
    // requirements captured on a revisit.
    @State private var selectedAccountId: String? = nil
    @State private var leadContacts: [LeadContactDraft] = []
    private var isSparkClient: Bool {
        SparkJourney.isActive
    }
    /// Company-centric lead: person fields dropped, name from Company. B2B Spark only.
    private var companyLead: Bool { isSparkClient && !isB2C }
    /// Spark & Ray: coordinates of a Google address picked in this edit session. Editing the address through the
    /// search moves the lead's pin to the new address (nil = coordinates untouched).
    @State private var pickedAddressCoordinate: LeadCoordinate? = nil

    /// See LeadCreateView for why we also OR in business_type=="b2c":
    /// Session.currentUser.clientId can be stale on iOS so the Tata-only
    /// affordances (Products of Interest section + site-visit toggle)
    /// disappeared even though Android kept them.
    /// Server-side business_type ("b2c" / "b2b"). Nil until /crm/settings
    /// responds. We use this to flip the form into B2C-only mode without
    /// flashing the B2B/B2C picker first — see the gating below.
    @State private var businessType: String?
    /// True once /crm/settings has responded so the type-toggle section
    /// can defer rendering. Without this the picker briefly appeared
    /// and then disappeared on Tata-equivalent tenants (businessType
    /// loaded a beat after the form did), which the rep perceived as
    /// "it asked me, then switched".
    @State private var settingsLoaded: Bool = false
    private var isTata: Bool {
        ClientFeatures.isTataTiscon || (businessType?.lowercased() == "b2c")
    }

    init(lead: Lead, onSaved: @escaping (Lead) -> Void) {
        self.lead = lead
        self.onSaved = onSaved
        _firstName = State(initialValue: lead.firstName ?? "")
        _lastName = State(initialValue: lead.lastName ?? "")
        _email = State(initialValue: lead.email ?? "")
        _phone = State(initialValue: lead.phone ?? "")
        _alternateMobiles = State(initialValue: lead.alternateMobiles ?? [])
        _tags = State(initialValue: lead.tags ?? [])
        let followUpDate = LeadEditView.parseISO(lead.nextFollowUpAt)
        _hasFollowUp = State(initialValue: followUpDate != nil)
        _nextFollowUpAt = State(initialValue: followUpDate ?? Date().addingTimeInterval(86400))
        _status = State(initialValue: lead.status ?? "new")
        _leadType = State(initialValue: LeadType(raw: lead.leadType))
        _sourceId = State(initialValue: lead.source ?? "")
        _ownerId = State(initialValue: lead.ownerId ?? "")
        _company = State(initialValue: lead.company ?? "")
        _title = State(initialValue: lead.title ?? "")
        // Spark & Ray shows Industry as a dropdown seeded from the lead; every other
        // tenant's free-text field starts blank as before.
        _industry = State(initialValue:
            (SparkJourney.isActive && !(lead.isB2c ?? false))
                ? (lead.industry ?? "") : "")
        _isB2C = State(initialValue: lead.isB2c ?? false)
        _dateOfBirth = State(initialValue: lead.dateOfBirth ?? "")
        _gender = State(initialValue: lead.gender ?? "")
        _addressLine1 = State(initialValue: lead.addressLine1 ?? "")
        _addressLine2 = State(initialValue: lead.addressLine2 ?? "")
        _city = State(initialValue: lead.city ?? "")
        _state = State(initialValue: lead.state ?? "")
        _postalCode = State(initialValue: lead.postalCode ?? "")
        _country = State(initialValue: lead.country ?? "India")
        _preferredContactMethod = State(initialValue: lead.preferredContactMethod ?? "")
        _marketingConsent = State(initialValue: lead.marketingConsent ?? false)
        _whatsappConsent = State(initialValue: lead.whatsappConsent ?? false)
        _notes = State(initialValue: lead.notes ?? "")
    }

    /// Tata Tiscon is consumer-only — never offer the B2B option. Forced
    /// `isB2C = true` on appear so existing records stay consistent.
    /// (`isTata` is declared higher up alongside the @State fields.)

    /// Parses both fractional-second and plain internet-datetime ISO strings (mirrors
    /// `MarketingVisitDate`), falling back to nil on anything unreadable so a stray server
    /// format never crashes the form — the toggle just starts off.
    private static func parseISO(_ iso: String?) -> Date? {
        guard let iso, !iso.isEmpty else { return nil }
        let frac = ISO8601DateFormatter()
        frac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = frac.date(from: iso) { return d }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: iso)
    }

    var body: some View {
        NavigationStack {
            Form {
                // ── Type toggle (hidden for Tata Tiscon) ───────────
                // Defer until /crm/settings has responded so the picker
                // doesn't flash on Tata-equivalent tenants before the
                // business_type override flips `isTata` true.
                if settingsLoaded && !isTata {
                    Section {
                        Picker("Type", selection: $isB2C) {
                            // The client's own names ("Dealer" / "Farmers") when it set them; the original wording otherwise.
                            Text(fieldOverrides.leadForm.hasCustomName(isB2C: false) ? fieldOverrides.leadForm.segmentName(isB2C: false) : "Business (B2B)").tag(false)
                            Text(fieldOverrides.leadForm.hasCustomName(isB2C: true) ? fieldOverrides.leadForm.segmentName(isB2C: true) : "Consumer (B2C)").tag(true)
                        }
                        .pickerStyle(.segmented)
                    }
                }

                // ── Contact ────────────────────────────────────────
                // Each row is guarded by fieldOverrides.isHidden so the
                // tenant's admin can hide a built-in field for the rep's
                // org-role — same policy the create form honours.
                // Company-centric Spark & Ray B2B lead: the people live in
                // "Contacts & requirements", so the lead's own person fields are
                // dropped (existing values are preserved on save).
                if !companyLead {
                Section("Contact") {
                    if !fieldOverrides.isHidden("first_name", isB2C: isB2C) {
                        TextField(fieldOverrides.labelFor("first_name", defaultLabel: "First name", isB2C: isB2C), text: $firstName)
                            .textContentType(.givenName)
                    }
                    if !fieldOverrides.isHidden("last_name", isB2C: isB2C) {
                        TextField(fieldOverrides.labelFor("last_name", defaultLabel: "Last name", isB2C: isB2C), text: $lastName)
                            .textContentType(.familyName)
                    }
                    if !ClientFeatures.isTataTiscon && !fieldOverrides.isHidden("email", isB2C: isB2C) {
                        TextField(fieldOverrides.labelFor("email", defaultLabel: "Email", isB2C: isB2C), text: $email)
                            .keyboardType(.emailAddress)
                            .textContentType(.emailAddress)
                            .autocapitalization(.none)
                    }
                    if !fieldOverrides.isHidden("phone", isB2C: isB2C) {
                        // Strip non-digits + clamp to 10 at input time so the rep
                        // can't type/paste spaces. Mirrors LeadCreateView.
                        TextField(fieldOverrides.labelFor("phone", defaultLabel: "Phone", isB2C: isB2C), text: Binding(
                            get: { phone },
                            set: { raw in phone = normalizeIndianMobileInput(raw) }
                        ))
                        .keyboardType(.phonePad)
                        .textContentType(.telephoneNumber)
                    }
                    // Alternate numbers — parallel multi-value list to the
                    // primary mobile (mirrors the web AlternateMobiles chip
                    // editor). Gated on the same override contract.
                    if !fieldOverrides.isHidden("alternate_mobiles", isB2C: isB2C) {
                        alternateNumbersEditor(
                            label: fieldOverrides.labelFor("alternate_mobiles", defaultLabel: "Alternate Number", isB2C: isB2C),
                            required: fieldOverrides.requiredFor("alternate_mobiles", defaultRequired: false, isB2C: isB2C)
                        )
                    }
                    if isB2C && fieldOverrides.didLoad && !fieldOverrides.isHidden("preferred_contact_method", isB2C: isB2C) {
                        Picker(fieldOverrides.labelFor("preferred_contact_method", defaultLabel: "Preferred channel", isB2C: isB2C), selection: $preferredContactMethod) {
                            ForEach(["", "email", "phone", "whatsapp", "sms"], id: \.self) {
                                Text($0.isEmpty ? "—" : $0.capitalized).tag($0)
                            }
                        }
                    }
                }
                }

                // ── Business (B2B only) ────────────────────────────
                if !isB2C {
                    Section("Business Details") {
                        if !fieldOverrides.isHidden("company", isB2C: false) {
                            if isSparkClient {
                                // Typeahead: link an existing customer account + reveal its contacts.
                                CompanyPickerField(
                                    company: $company,
                                    selectedAccountId: $selectedAccountId,
                                    label: fieldOverrides.labelFor("company", defaultLabel: "Company", isB2C: false),
                                )
                            } else {
                                TextField(fieldOverrides.labelFor("company", defaultLabel: "Company", isB2C: false), text: $company)
                                    .textContentType(.organizationName)
                            }
                        }
                        if !fieldOverrides.isHidden("title", isB2C: false) {
                            TextField(fieldOverrides.labelFor("title", defaultLabel: "Job title", isB2C: false), text: $title)
                                .textContentType(.jobTitle)
                        }
                        // Industry: a fixed dropdown for Spark & Ray (deferred until the
                        // admin overrides have loaded); every other tenant keeps the
                        // free-text field.
                        if isSparkClient {
                            if fieldOverrides.didLoad && !fieldOverrides.isHidden("industry", isB2C: false) {
                                Picker(fieldOverrides.labelFor("industry", defaultLabel: "Industry", isB2C: false), selection: sparkIndustryBinding) {
                                    Text("— Select —").tag("")
                                    ForEach(SparkIndustries.pickerOptions(including: industry), id: \.self) { opt in
                                        sparkIndustryOption(opt).tag(opt)
                                    }
                                }
                            }
                            // Sub-industry (the `industry_category` custom field) right after Industry.
                            sparkSubIndustryRow
                        } else if !fieldOverrides.isHidden("industry", isB2C: false) {
                            TextField(fieldOverrides.labelFor("industry", defaultLabel: "Industry", isB2C: false), text: $industry)
                        }
                    }
                    // Contacts & requirements captured on this revisit (Spark & Ray).
                    // Resolved to crm_contacts
                    // under the lead's account on save.
                    if isSparkClient {
                        LeadContactsSection(contacts: $leadContacts)
                    }
                }

                // ── Business on a B2C lead (opt-in) ────────────────
                // Only when an admin explicitly un-hid company/title/
                // industry (persisted hidden:false). Keeps the B2B-only
                // default for tenants that never touched these keys.
                if isB2C && fieldOverrides.didLoad && (
                    fieldOverrides.explicitlyShownOnB2C("company")
                    || fieldOverrides.explicitlyShownOnB2C("title")
                    || fieldOverrides.explicitlyShownOnB2C("industry")
                ) {
                    Section("Business Details") {
                        if fieldOverrides.explicitlyShownOnB2C("company") {
                            TextField(fieldOverrides.labelFor("company", defaultLabel: "Company", isB2C: true), text: $company)
                                .textContentType(.organizationName)
                        }
                        if fieldOverrides.explicitlyShownOnB2C("title") {
                            TextField(fieldOverrides.labelFor("title", defaultLabel: "Job title", isB2C: true), text: $title)
                                .textContentType(.jobTitle)
                        }
                        if fieldOverrides.explicitlyShownOnB2C("industry") {
                            TextField(fieldOverrides.labelFor("industry", defaultLabel: "Industry", isB2C: true), text: $industry)
                        }
                    }
                }

                // ── Personal (B2C only) ────────────────────────────
                // Defer rendering admin-gated rows until the override
                // map has loaded so the form doesn't briefly show fields
                // the admin had hidden.
                if isB2C && fieldOverrides.didLoad {
                    Section("Personal") {
                        if !fieldOverrides.isHidden("date_of_birth", isB2C: true) {
                            TextField(fieldOverrides.labelFor("date_of_birth", defaultLabel: "Date of birth (YYYY-MM-DD)", isB2C: true), text: $dateOfBirth)
                        }
                        if !fieldOverrides.isHidden("gender", isB2C: true) {
                            Picker(fieldOverrides.labelFor("gender", defaultLabel: "Gender", isB2C: true), selection: $gender) {
                                ForEach(["", "male", "female", "other", "prefer_not_to_say"], id: \.self) {
                                    Text($0.isEmpty ? "—" : $0.replacingOccurrences(of: "_", with: " ").capitalized).tag($0)
                                }
                            }
                        }
                    }
                }

                // ── Address — shown for both B2B and B2C so reps can
                //    geo-target every lead.
                Section("Address") {
                    // Spark & Ray: pick the address from Google; its coordinates become the lead's pin.
                    if isSparkClient && fieldOverrides.didLoad && showsAddressSearch {
                        AddressSearchField(
                            addressLine1: $addressLine1, city: $city, state: $state, postalCode: $postalCode,
                            onPicked: { addressPicked($0) }
                        )
                    }
                    if !fieldOverrides.isHidden("address_line1", isB2C: isB2C) {
                        TextField(fieldOverrides.labelFor("address_line1", defaultLabel: "Line 1", isB2C: isB2C), text: $addressLine1)
                    }
                    if !fieldOverrides.isHidden("address_line2", isB2C: isB2C) {
                        TextField(fieldOverrides.labelFor("address_line2", defaultLabel: "Line 2", isB2C: isB2C), text: $addressLine2)
                    }
                    // State + City are gated INDEPENDENTLY (matching the web and
                    // the Create form) so hiding one never drops the other. The
                    // picker renders whichever field(s) are visible.
                    if !fieldOverrides.isHidden("city", isB2C: isB2C) || !fieldOverrides.isHidden("state", isB2C: isB2C) {
                        LocationPicker(
                            state: $state,
                            city: $city,
                            showState: !fieldOverrides.isHidden("state", isB2C: isB2C),
                            showCity: !fieldOverrides.isHidden("city", isB2C: isB2C),
                            stateLabel: fieldOverrides.labelFor("state", defaultLabel: "State", isB2C: isB2C),
                            cityLabel: fieldOverrides.labelFor("city", defaultLabel: "City", isB2C: isB2C),
                        )
                    }
                    if !fieldOverrides.isHidden("postal_code", isB2C: isB2C) {
                        TextField(fieldOverrides.labelFor("postal_code", defaultLabel: "Postal code", isB2C: isB2C), text: $postalCode)
                            .keyboardType(.numberPad)
                    }
                    if !fieldOverrides.isHidden("country", isB2C: isB2C) {
                        TextField(fieldOverrides.labelFor("country", defaultLabel: "Country", isB2C: isB2C), text: $country)
                    }
                    if let coords = shownCoordinates {
                        HStack {
                            Text("Coordinates")
                            Spacer()
                            Text(String(format: "%.4f, %.4f", coords.latitude, coords.longitude))
                                .font(.system(.footnote, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                // ── Lifecycle & Assignment ─────────────────────────
                // Every built-in row goes through fieldOverrides.isHidden
                // so hiding any of these on the admin Settings page
                // actually drops them from the form.
                Section("Lifecycle & Assignment") {
                    if !fieldOverrides.isHidden("status", isB2C: isB2C) {
                        // Resolve the tenant's custom set (or the hardcoded
                        // defaults). If the lead's stored status isn't in the
                        // resolved set, append it so the picker can still show
                        // (and preserve) the existing value instead of
                        // silently snapping to the first option.
                        let resolvedStatuses = fieldOverrides.statusOptions(default: ["new", "working", "qualified", "unqualified", "converted", "lost"])
                        let statusChoices: [LeadStatusOption] = (!status.isEmpty && !resolvedStatuses.contains(where: { $0.value == status }))
                            ? resolvedStatuses + [LeadStatusOption(value: status, label: LeadStatusDisplay.prettify(status), color: nil, isWon: false, isLost: false)]
                            : resolvedStatuses
                        Picker(fieldOverrides.labelFor("status", defaultLabel: "Status", isB2C: isB2C), selection: $status) {
                            ForEach(statusChoices) { opt in
                                Text(opt.label).tag(opt.value)
                            }
                        }
                    }
                    // Lead type (Spark & Ray): Requirement / Discussion / None. Built-in field -> held until the
                    // overrides have loaded, dropped when the admin hid it, relabelled / required from the same settings.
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
                    if !fieldOverrides.isHidden("source_id", isB2C: isB2C) {
                        Picker(fieldOverrides.labelFor("source_id", defaultLabel: "Source", isB2C: isB2C), selection: $sourceId) {
                            Text("—").tag("")
                            ForEach(sources, id: \.id) { src in
                                Text(src.name).tag(src.id)
                            }
                        }
                    }
                    // Reps with data_scope='own' (e.g. Consumer Champion)
                    // would lose visibility of the lead by reassigning it.
                    // Explicitly gate Consumer Champion too in case the
                    // backend's data_scope returns looser than 'own'.
                    // A client that reserves owner assignment for admins
                    // (`lead_form.owner_assignment`) also takes the picker
                    // away from everyone else.
                    if ClientFeatures.canReassignLeads && !ClientFeatures.isConsumerChampion
                        && !fieldOverrides.isHidden("owner_id", isB2C: isB2C)
                        && fieldOverrides.mayChooseLeadOwner {
                        Picker(fieldOverrides.labelFor("owner_id", defaultLabel: "Owner", isB2C: isB2C), selection: $ownerId) {
                            Text("Unassigned").tag("")
                            ForEach(owners, id: \.id) { u in
                                Text(u.name ?? u.email ?? "User").tag(u.id)
                            }
                        }
                    } else if fieldOverrides.leadOwnerLocked && !ClientFeatures.isConsumerChampion
                                && !fieldOverrides.isHidden("owner_id", isB2C: isB2C),
                              let ownerName = lead.ownerName?.trimmingCharacters(in: .whitespacesAndNewlines), !ownerName.isEmpty {
                        // Locked: the owner is information only — shown, not chosen.
                        HStack {
                            Text(fieldOverrides.labelFor("owner_id", defaultLabel: "Owner", isB2C: isB2C))
                            Spacer()
                            Text(ownerName).foregroundStyle(.secondary)
                        }
                    }
                }

                // ── Consent (B2C only) ─────────────────────────────
                // Same loaded-gate as the Personal block above.
                if isB2C && fieldOverrides.didLoad {
                    let showMarketing = !fieldOverrides.isHidden("marketing_consent", isB2C: true)
                    let showWhatsapp = !fieldOverrides.isHidden("whatsapp_consent", isB2C: true)
                    if showMarketing || showWhatsapp {
                        Section("Consent & Preferences") {
                            if showMarketing {
                                Toggle(fieldOverrides.labelFor("marketing_consent", defaultLabel: "Marketing consent", isB2C: true), isOn: $marketingConsent)
                            }
                            if showWhatsapp {
                                Toggle(fieldOverrides.labelFor("whatsapp_consent", defaultLabel: "WhatsApp consent", isB2C: true), isOn: $whatsappConsent)
                            }
                        }
                    }
                }

                // ── Custom Fields — admin-defined per-tenant fields ──
                //     (e.g. Tata Tiscon's "First Visit Date", "Brand").
                //     Hidden when no defs apply to the rep's role.
                CustomFieldsSection(model: customFields, excludingKeys: genericCustomFieldExclusions)

                // ── Products of Interest — multi-row picker that drives
                //     custom_fields.product_lines plus the four legacy
                //     mirror keys. Hidden for Kaiyo/Tata, who capture the
                //     basket in the Convert dialog now; every other tenant
                //     keeps it (empty baskets stay empty).
                if !ClientFeatures.isTataTiscon {
                    ProductLinesSection(model: productLines)
                }

                // ── Steel-dealer: site-visit affordance on edit too ──
                // Gated strictly on the steel-dealer tenant (Tata / BMW), NOT
                // on any B2C lead, so the parent Kinematic tenant never sees it.
                if ClientFeatures.isTataTiscon {
                    Section {
                        Toggle("Also log a Site Visit", isOn: $logAsSiteVisit)
                    } footer: {
                        Text("Creates a completed Site Visit on this lead's timeline. When the First Visit Date custom field is filled in, the activity is recorded as a First Site Visit instead.")
                    }
                }

                // ── Tags & follow-up ──────────────────────────────
                // Both built-in fields — deferred, gated and relabelled like every row above.
                if fieldOverrides.didLoad && (!fieldOverrides.isHidden("tags", isB2C: isB2C) || !fieldOverrides.isHidden("next_follow_up_at", isB2C: isB2C)) {
                    Section("Tags & Follow-up") {
                        if !fieldOverrides.isHidden("tags", isB2C: isB2C) {
                            tagsEditor(
                                label: fieldOverrides.labelFor("tags", defaultLabel: "Tags", isB2C: isB2C),
                                required: fieldOverrides.requiredFor("tags", defaultRequired: false, isB2C: isB2C)
                            )
                        }
                        if !fieldOverrides.isHidden("next_follow_up_at", isB2C: isB2C) {
                            Toggle(fieldOverrides.labelFor("next_follow_up_at", defaultLabel: "Set a follow-up date", isB2C: isB2C), isOn: $hasFollowUp.animation())
                            if hasFollowUp {
                                DatePicker("Follow-up date", selection: $nextFollowUpAt, displayedComponents: [.date, .hourAndMinute])
                            }
                        }
                    }
                }

                // ── Notes ──────────────────────────────────────────
                Section("Notes") {
                    TextField("Internal notes", text: $notes, axis: .vertical)
                        .lineLimit(3...8)
                }
            }
            .navigationTitle("Edit Lead")
            .navigationBarTitleDisplayMode(.inline)
            .task { await loadPickerOptions() }
            .task { await industries.loadIfNeeded() }
            // Scope the custom-field section to the current lead segment (B2C
            // farmer vs B2B distributor). initial:true seeds it; it re-filters
            // if the rep flips the type picker.
            .onChange(of: isB2C, initial: true) { customFields.segmentIsB2c = isB2C }
            .onAppear {
                // Tata Tiscon is consumer-only — lock the toggle even if a
                // legacy record was somehow saved with is_b2c=false.
                if isTata { isB2C = true }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        Task { await save() }
                    } label: {
                        if saving { ProgressView() } else { Text("Save").fontWeight(.semibold) }
                    }
                    .disabled(saving)
                }
            }
            .alert("Update failed", isPresented: .init(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(errorMessage ?? "") }
        }
    }

    /// The coordinates shown read-only: the freshly picked address's, else the lead's stored ones.
    private var shownCoordinates: LeadCoordinate? {
        if let c = pickedAddressCoordinate { return c }
        if let lat = lead.latitude, let lng = lead.longitude { return LeadCoordinate(latitude: lat, longitude: lng) }
        return nil
    }

    /// The Google address search fills address line 1 / city / state, so it is offered only when one is visible.
    private var showsAddressSearch: Bool {
        !fieldOverrides.isHidden("address_line1", isB2C: isB2C)
            || !fieldOverrides.isHidden("city", isB2C: isB2C)
            || !fieldOverrides.isHidden("state", isB2C: isB2C)
    }

    /// A Google address was picked: its coordinates replace the lead's pin on save.
    private func addressPicked(_ detail: CRMPlaceDetail) {
        guard isSparkClient else { return }
        pickedAddressCoordinate = LeadAddressCoordinates.coordinate(from: detail)
        // The State picker clears City when State changes (the cascade), which would wipe the city the search
        // just filled: put it back once that has run.
        if let pickedCity = detail.city, !pickedCity.isEmpty {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 600_000_000)
                city = pickedCity
            }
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

    /// Multi-value editor for `alternate_mobiles`: a header row carrying the
    /// (override-aware) label + an "Add number" button, then one text field
    /// per number with a remove button. Whitespace is stripped at input time
    /// to match the web's `normalise`.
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
                    }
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

    private func loadPickerOptions() async {
        // Fire all six lookups in parallel — they're independent and
        // the form is usable without any of them while they load.
        async let ownersTask   = CRMService.shared.listAssignableUsers()
        async let sourcesTask  = CRMService.shared.listLeadSources()
        async let cfTask: Void = customFields.load(entity: "lead")
        async let plTask: Void = productLines.load()
        async let foTask: Void = fieldOverrides.load()
        async let settingsTask = CRMService.shared.getCRMSettings()
        owners  = await ownersTask
        sources = await sourcesTask
        _ = await cfTask
        _ = await plTask
        _ = await foTask
        businessType = (await settingsTask)?.business_type
        // Force B2C immediately for Tata-equivalent tenants so the form
        // body sees the correct value the moment settingsLoaded flips.
        if (businessType?.lowercased() == "b2c") { isB2C = true }
        settingsLoaded = true
        // Hydrate the form with the lead's existing custom-field values
        // after the defs land, so each value lands in the right type
        // bucket (text / bool / multi).
        customFields.hydrate(from: lead.customFields)
        productLines.hydrate(from: lead.customFields)
    }

    /// Is the Lead Type picker on screen (Spark & Ray, overrides loaded, not hidden by the admin)? A hidden or
    /// absent picker never sends `lead_type`.
    private var showsLeadType: Bool {
        LeadNumberAndType.isShown(isSpark: isSparkClient, didLoad: fieldOverrides.didLoad,
                                  hidden: fieldOverrides.isHidden("lead_type", isB2C: isB2C))
    }

    private func save() async {
        if let problem = LeadNumberAndType.requiredProblem(
            shown: showsLeadType,
            required: fieldOverrides.explicitlyRequired("lead_type", isB2C: isB2C),
            label: fieldOverrides.labelFor("lead_type", defaultLabel: LeadNumberAndType.defaultLabel, isB2C: isB2C),
            selection: leadType
        ) {
            errorMessage = problem
            return
        }
        saving = true
        defer { saving = false }
        // alternate_mobiles is a text[]; we always send the (trimmed,
        // non-empty) array so an empty list persists as "the rep cleared
        // all extras" — matching the web LeadEditModal semantics.
        let altMobiles = alternateMobiles
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        var body: [String: Any] = [
            "first_name": firstName.isEmpty ? NSNull() : firstName,
            "last_name":  lastName.isEmpty  ? NSNull() : lastName,
            "email":      email.isEmpty     ? NSNull() : email,
            "phone":      phone.isEmpty     ? NSNull() : phone,
            "alternate_mobiles": altMobiles,
            "status":     status,
            "is_b2c":     isB2C,
            "source_id":  sourceId.isEmpty  ? NSNull() : sourceId,
            "notes":      notes.isEmpty     ? NSNull() : notes,
            "address_line1": addressLine1.isEmpty ? NSNull() : addressLine1,
            "address_line2": addressLine2.isEmpty ? NSNull() : addressLine2,
            "city":          city.isEmpty         ? NSNull() : city,
            "state":         state.isEmpty        ? NSNull() : state,
            "postal_code":   postalCode.isEmpty   ? NSNull() : postalCode,
            "country":       country.isEmpty      ? NSNull() : country,
            // Admin-defined custom fields plus the product-lines block.
            // Merge productLines.jsonValues last so its product_lines /
            // mirror keys overwrite any stale values left in the generic
            // bag — same shape the create form sends.
            "custom_fields": ({
                var merged = customFields.jsonValues
                for (k, v) in productLines.jsonValues { merged[k] = v }
                return merged
            })(),
        ]
        // lead_type: omitted when untouched, the new value when changed, explicit null when set back to None.
        body.merge(LeadNumberAndType.editFields(original: lead.leadType, selection: leadType, shown: showsLeadType)) { _, new in new }
        // tags — full replace, like alternate_mobiles: an empty list clears every tag. Omitted entirely
        // when the admin hid the field, so a hidden row can never silently wipe the lead's tags.
        if !fieldOverrides.isHidden("tags", isB2C: isB2C) {
            body["tags"] = tags.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        }
        // next_follow_up_at — the ISO value while the toggle is on, explicit null (cancelling the linked
        // reminder server-side) when the rep turns it off. Omitted when the admin hid the field.
        if !fieldOverrides.isHidden("next_follow_up_at", isB2C: isB2C) {
            body["next_follow_up_at"] = hasFollowUp ? ScheduleVisitRules.iso(nextFollowUpAt) : NSNull()
        }
        // Spark & Ray: a picked address moves the pin with it.
        if let c = LeadAddressCoordinates.pickedOverride(isSpark: isSparkClient, picked: pickedAddressCoordinate) {
            body["latitude"] = c.latitude
            body["longitude"] = c.longitude
        }
        // owner_id is sent as always — except by a non-admin of a client that reserves owner assignment for
        // admins (`lead_form.owner_assignment`): their edit carries no owner at all, so the server can never
        // see a change (it answers 403 OWNER_ASSIGN_FORBIDDEN to one).
        if !fieldOverrides.leadOwnerLocked {
            body["owner_id"] = ownerId.isEmpty ? NSNull() : ownerId
        }
        // Steel-dealer: backend pops this flag and spawns a fresh site_visit
        // activity tied to the lead. Guard mirrors the toggle's render gate
        // (steel-dealer tenant only) so it can never be sent for a Kinematic
        // B2C lead where the toggle isn't shown.
        if ClientFeatures.isTataTiscon && logAsSiteVisit {
            body["_auto_log_site_visit"] = true
        }
        if !isB2C {
            body["company"] = company.isEmpty ? NSNull() : company
            body["title"]   = title.isEmpty   ? NSNull() : title
            if !industry.isEmpty { body["industry"] = industry }
            // Connected-B2B (Spark & Ray): link the picked account and the people
            // captured on this revisit (each with its optional connected form).
            // The backend PATCH resolves contacts[] to crm_contacts under the
            // lead's account (same path as create).
            if isSparkClient {
                if let accId = selectedAccountId { body["account_id"] = accId }
                let contactPayloads = leadContacts.compactMap { $0.asPayload }
                if !contactPayloads.isEmpty { body["contacts"] = contactPayloads }
                // A company-centric lead has no person fields — keep a name by
                // falling back to the Company when both name parts are empty.
                if companyLead,
                   firstName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                   lastName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                   !company.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    body["last_name"] = company
                }
            }
        } else {
            // Business fields persist on B2C only when an admin has
            // explicitly un-hidden them (so the value the rep typed saves).
            if fieldOverrides.explicitlyShownOnB2C("company") { body["company"] = company.isEmpty ? NSNull() : company }
            if fieldOverrides.explicitlyShownOnB2C("title")   { body["title"]   = title.isEmpty   ? NSNull() : title }
            if fieldOverrides.explicitlyShownOnB2C("industry"), !industry.isEmpty { body["industry"] = industry }
            body["date_of_birth"] = dateOfBirth.isEmpty ? NSNull() : dateOfBirth
            body["gender"]        = gender.isEmpty ? NSNull() : gender
            body["preferred_contact_method"] = preferredContactMethod.isEmpty ? NSNull() : preferredContactMethod
            // The toggles are only on screen when the admin hasn't hidden them; a hidden one is not sent.
            if !fieldOverrides.isHidden("marketing_consent", isB2C: true) { body["marketing_consent"] = marketingConsent }
            if !fieldOverrides.isHidden("whatsapp_consent",  isB2C: true) { body["whatsapp_consent"]  = whatsappConsent }
        }
        do {
            let updated = try await CRMService.shared.patchLead(id: lead.id, body: body)
            onSaved(updated)
            dismiss()
        } catch let urlError as URLError where [
            .notConnectedToInternet, .timedOut, .cannotConnectToHost,
            .networkConnectionLost, .dataNotAllowed,
        ].contains(urlError.code) {
            // Offline / weak signal — queue the PATCH so the rep's
            // edits don't vanish between the form and the wire. The
            // header chip surfaces the pending count.
            let label = "Lead edit · " + (firstName.isEmpty ? lastName : firstName)
            OfflineMutationQueue.shared.enqueue(
                method: "PATCH",
                path: "/api/v1/crm/leads/\(lead.id)",
                body: body,
                displayLabel: label.isEmpty ? "Lead edit" : label,
                clientId: Session.currentUser?.clientId,
                lastError: urlError.localizedDescription,
            )
            // Dismiss as if saved — the optimistic onSaved(lead) keeps
            // the parent screen in sync with the typed values until
            // the canonical server row arrives on next refresh.
            onSaved(lead)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
