import SwiftUI

struct ContactCreateView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var firstName = ""
    @State private var lastName  = ""
    @State private var email = ""
    @State private var phone = ""
    @State private var accountId = ""
    @State private var isB2C = false

    // B2B
    @State private var title = ""

    // B2C
    @State private var dateOfBirth = Date()
    @State private var hasDOB = false
    @State private var gender = "prefer_not_to_say"
    @State private var preferredChannel = "email"
    @State private var referralSource = ""
    @State private var addressLine1 = ""
    @State private var addressLine2 = ""
    @State private var city = ""
    @State private var state = ""
    @State private var postalCode = ""
    @State private var country = "India"
    @State private var marketingConsent = false
    @State private var whatsappConsent = false
    // DPDP §5/§6 — primary consent for the contact's personal data.
    @State private var dataConsent = false
    /// Built-in field overrides (hide / relabel / require) for contact
    /// columns, scoped by the contact's B2B/B2C mode like the lead form.
    @StateObject private var fieldOverrides = LeadFieldOverridesModel()
    /// Spark & Ray: the account picked for this contact (the picker replaces the free-text account id).
    @State private var selectedAccount: CRMAccount? = nil
    @State private var showAccountPicker = false

    /// Account to link the contact to from the start (launched from an account's "Add contact"). It is
    /// shown but cannot be changed, and is always sent as `account_id`.
    let prefillAccount: CRMAccount?
    let onSubmit: ([String: Any]) async -> Void

    /// Explicit init so `prefillAccount` stays optional at every call site.
    init(prefillAccount: CRMAccount? = nil, onSubmit: @escaping ([String: Any]) async -> Void) {
        self.prefillAccount = prefillAccount
        self.onSubmit = onSubmit
    }

    private var isSpark: Bool { SparkJourney.isActive }

    /// The account the contact is created under: the locked prefill, else (Spark) the picked account,
    /// else the typed id (other clients, unchanged).
    private var effectiveAccountId: String? {
        if let prefillAccount { return prefillAccount.id }
        if isSpark { return selectedAccount?.id }
        return accountId.isEmpty ? nil : accountId
    }

    @ViewBuilder
    private var accountSection: some View {
        if !fieldOverrides.isHidden(entity: "contact", "account_id", isB2C: isB2C) {
            // Spark & Ray call the link "Company" everywhere; every other client keeps "Account".
            let companyWord = SparkContactCompany.label(spark: isSpark)
            let label = fieldOverrides.labelFor(entity: "contact", "account_id", companyWord, isB2C: isB2C)
            if let locked = prefillAccount {
                Section(companyWord) {
                    HStack {
                        Text(label)
                        Spacer()
                        Text(locked.name).foregroundColor(.secondary).lineLimit(1)
                        Image(systemName: "lock.fill").font(.caption).foregroundColor(.secondary)
                    }
                }
            } else if isSpark {
                Section(companyWord) {
                    sparkAccountPickerRow(label)
                }
            } else {
                Section("Account") {
                    TextField(fieldOverrides.labelFor(entity: "contact", "account_id", "Account ID (optional)", isB2C: isB2C), text: $accountId)
                }
            }
        }
    }

    @ViewBuilder
    private func sparkAccountPickerRow(_ label: String) -> some View {
        Button {
            showAccountPicker = true
        } label: {
            HStack {
                Text(label).foregroundColor(.primary)
                Spacer()
                Text(selectedAccount?.name ?? "Select")
                    .foregroundColor(selectedAccount == nil ? .secondary : .primary)
                    .lineLimit(1)
                Image(systemName: "chevron.right").font(.caption).foregroundColor(.secondary)
            }
        }
        if selectedAccount != nil {
            Button("Remove company", role: .destructive) { selectedAccount = nil }
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Contact type", selection: $isB2C) {
                        Text("B2B (Business)").tag(false)
                        Text("B2C (Consumer)").tag(true)
                    }.pickerStyle(.segmented)
                }

                Section("Identity") {
                    if !fieldOverrides.isHidden(entity: "contact", "first_name", isB2C: isB2C) {
                        TextField(fieldOverrides.labelFor(entity: "contact", "first_name", "First name", isB2C: isB2C), text: $firstName)
                    }
                    if !fieldOverrides.isHidden(entity: "contact", "last_name", isB2C: isB2C) {
                        TextField(fieldOverrides.labelFor(entity: "contact", "last_name", "Last name", isB2C: isB2C), text: $lastName)
                    }
                }
                Section("Contact") {
                    if !fieldOverrides.isHidden(entity: "contact", "email", isB2C: isB2C) {
                        TextField(fieldOverrides.labelFor(entity: "contact", "email", "Email", isB2C: isB2C), text: $email).keyboardType(.emailAddress).autocapitalization(.none)
                    }
                    if !fieldOverrides.isHidden(entity: "contact", "phone", isB2C: isB2C) {
                        TextField(fieldOverrides.labelFor(entity: "contact", "phone", "Phone", isB2C: isB2C), text: $phone).keyboardType(.phonePad)
                    }
                }
                accountSection

                if !isB2C {
                    if !fieldOverrides.isHidden(entity: "contact", "title", isB2C: isB2C) {
                        Section("Business") {
                            TextField(fieldOverrides.labelFor(entity: "contact", "title", "Job title", isB2C: isB2C), text: $title)
                        }
                    }
                } else {
                    Section("Customer Details") {
                        Toggle("Set date of birth", isOn: $hasDOB)
                        if hasDOB {
                            DatePicker("Date of birth", selection: $dateOfBirth, displayedComponents: .date)
                        }
                        Picker("Gender", selection: $gender) {
                            Text("Male").tag("male"); Text("Female").tag("female"); Text("Other").tag("other"); Text("Prefer not to say").tag("prefer_not_to_say")
                        }
                        Picker("Preferred channel", selection: $preferredChannel) {
                            ForEach(["email","phone","whatsapp","sms"], id: \.self) { Text($0.capitalized).tag($0) }
                        }
                        TextField("Referral source", text: $referralSource)
                    }
                    Section("Address") {
                        TextField("Address line 1", text: $addressLine1)
                        TextField("Address line 2", text: $addressLine2)
                        if !fieldOverrides.isHidden(entity: "contact", "city", isB2C: isB2C) {
                            TextField(fieldOverrides.labelFor(entity: "contact", "city", "City", isB2C: isB2C), text: $city)
                        }
                        if !fieldOverrides.isHidden(entity: "contact", "state", isB2C: isB2C) {
                            TextField(fieldOverrides.labelFor(entity: "contact", "state", "State", isB2C: isB2C), text: $state)
                        }
                        TextField("Postal code", text: $postalCode).keyboardType(.numberPad)
                        if !fieldOverrides.isHidden(entity: "contact", "country", isB2C: isB2C) {
                            TextField(fieldOverrides.labelFor(entity: "contact", "country", "Country", isB2C: isB2C), text: $country)
                        }
                    }
                    if !fieldOverrides.isHidden(entity: "contact", "marketing_consent", isB2C: isB2C) || !fieldOverrides.isHidden(entity: "contact", "whatsapp_consent", isB2C: isB2C) {
                        Section("Consent") {
                            if !fieldOverrides.isHidden(entity: "contact", "marketing_consent", isB2C: isB2C) {
                                Toggle(fieldOverrides.labelFor(entity: "contact", "marketing_consent", "Marketing emails", isB2C: isB2C), isOn: $marketingConsent)
                            }
                            if !fieldOverrides.isHidden(entity: "contact", "whatsapp_consent", isB2C: isB2C) {
                                Toggle(fieldOverrides.labelFor(entity: "contact", "whatsapp_consent", "WhatsApp messages", isB2C: isB2C), isOn: $whatsappConsent)
                            }
                        }
                    }
                    // DPDP §5/§6 — at-collection notice + primary consent. Gated like every other built-in field:
                    // the admin can hide or relabel it (`contact.data_consent`), so it waits for the overrides.
                    if fieldOverrides.didLoad && !fieldOverrides.isHidden(entity: "contact", "data_consent", isB2C: isB2C) {
                        Section(fieldOverrides.labelFor(entity: "contact", "data_consent", "Data Collection & Consent", isB2C: isB2C)) {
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
            }
            .task { await fieldOverrides.load() }
            .sheet(isPresented: $showAccountPicker) {
                SparkAccountPickerSheet { account in selectedAccount = account }
            }
            .navigationTitle("New Contact")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Task {
                            await onSubmit(buildBody())
                            dismiss()
                        }
                    }
                    .disabled(firstName.isEmpty && lastName.isEmpty && email.isEmpty)
                }
            }
        }
    }

    private func buildBody() -> [String: Any] {
        var body: [String: Any] = [
            "first_name": firstName,
            "last_name":  lastName,
            "email":      email,
            "phone":      phone,
            "is_b2c":     isB2C,
        ]
        if let linkedAccountId = effectiveAccountId { body["account_id"] = linkedAccountId }
        if !isB2C {
            body["title"] = title
        } else {
            if hasDOB {
                let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
                body["date_of_birth"] = f.string(from: dateOfBirth)
            }
            body["gender"] = gender
            body["preferred_contact_method"] = preferredChannel
            body["referral_source"] = referralSource
            body["address_line1"] = addressLine1
            body["address_line2"] = addressLine2
            // A blank city is left out: the server rejects an empty string ("City is required"), and the field may be hidden.
            let trimmedCity = city.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedCity.isEmpty { body["city"] = trimmedCity }
            body["state"] = state
            body["postal_code"] = postalCode
            body["country"] = country
            body["marketing_consent"] = marketingConsent
            body["whatsapp_consent"]  = whatsappConsent
        }
        // DPDP §6 — capture consent at collection (recorded in crm_consents). Not sent when the admin hid the
        // block (`contact.data_consent`): there is no toggle on screen to have consented with.
        if !fieldOverrides.isHidden(entity: "contact", "data_consent", isB2C: isB2C) {
            body["_consent"] = [
                "consented": dataConsent,
                "method": "in_app",
                "notice_version": "2026-07-22",
            ]
        }
        return body
    }
}
