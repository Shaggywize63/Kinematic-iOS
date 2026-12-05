import Foundation
import Combine
import SwiftUI

/// One entry in a tenant's custom lead-status set, parsed from
/// `config.lead_statuses` on `/api/v1/crm/settings`. A tenant without a
/// custom set yields an empty `leadStatuses`, and each picker falls back
/// to its existing hardcoded array via `statusOptions(default:)`.
struct LeadStatusOption: Identifiable, Hashable {
    let value: String
    let label: String
    let color: String?   // hex, e.g. "#3B82F6"
    let isWon: Bool
    let isLost: Bool
    var id: String { value }
}

extension Color {
    /// Parse a CSS-style hex string ("#RGB", "#RRGGBB", "#RRGGBBAA") into a
    /// `Color`. Returns nil for anything it can't parse so callers can fall
    /// back to their existing palette. Used to colour custom lead statuses
    /// from the admin-configured hex; the project had no hex initialiser.
    init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        guard let int = UInt64(s, radix: 16) else { return nil }
        let r, g, b, a: Double
        switch s.count {
        case 3: // RGB (4-bit each)
            r = Double((int >> 8) & 0xF) / 15.0
            g = Double((int >> 4) & 0xF) / 15.0
            b = Double(int & 0xF) / 15.0
            a = 1.0
        case 6: // RRGGBB
            r = Double((int >> 16) & 0xFF) / 255.0
            g = Double((int >> 8) & 0xFF) / 255.0
            b = Double(int & 0xFF) / 255.0
            a = 1.0
        case 8: // RRGGBBAA
            r = Double((int >> 24) & 0xFF) / 255.0
            g = Double((int >> 16) & 0xFF) / 255.0
            b = Double((int >> 8) & 0xFF) / 255.0
            a = Double(int & 0xFF) / 255.0
        default:
            return nil
        }
        self.init(.sRGB, red: r, green: g, blue: b, opacity: a)
    }
}

/// iOS counterpart of `kinematic-dashboard/src/lib/crmFieldOverrides.ts`.
/// Loads the admin's built-in field overrides from
/// `/api/v1/crm/settings` once and exposes the same `isHidden(key)` /
/// `labelFor(key, default)` / `requiredFor(key, default)` helpers the
/// dashboard uses, so the create / edit forms surface the same
/// "hidden / required / relabel" decisions the admin configured on the
/// web console.
///
/// Perf note: SwiftUI re-runs the form body on every keystroke. Reps
/// reported "too much lag" while typing into the lead form because
/// each render triggered ~45 lookups (15 fields × 3 helper calls),
/// each one doing 2 dict reads + a FieldOverride struct allocation +
/// per-property merge. We now pre-compute the merged (scoped over
/// universal) result for both B2C and B2B scopes once at `load()`
/// time and stash it in two flat dicts. Per-render calls are then a
/// single dict lookup.
@MainActor
final class LeadFieldOverridesModel: ObservableObject {
    @Published private(set) var overrides: [String: FieldOverride] = [:]
    @Published private(set) var businessType: String = "both"
    // Pre-merged per-scope snapshots — see perf note above.
    @Published private(set) var b2cMerged: [String: FieldOverride] = [:]
    @Published private(set) var b2bMerged: [String: FieldOverride] = [:]
    /// Tenant's custom lead-status set parsed from `config.lead_statuses`.
    /// Empty when the tenant has no custom set configured — callers then
    /// fall back to their existing hardcoded arrays via `statusOptions`.
    @Published private(set) var leadStatuses: [LeadStatusOption] = []
    /// Tenant's lead-form presentation (`config.lead_form`): lead-type names ("Dealer" / "Farmers"),
    /// address on B2B, schedule-visit. Defaults are the legacy behaviour, so a tenant without it is unchanged.
    @Published private(set) var leadForm = LeadFormConfig()
    /// True once the /api/v1/crm/settings request has completed (success
    /// or empty). The lead form defers rendering admin-gated rows until
    /// this flips so it doesn't race the network and briefly show fields
    /// (and default labels) the admin had hidden.
    @Published private(set) var didLoad: Bool = false

    // MARK: - Section overrides (whole cards)

    /// One card's setting: switched off, or renamed, for this client.
    ///
    /// `field_overrides` decides which built-in FIELDS a form shows; this is the same idea one level up —
    /// Next best action, Product of interest, Score, Related deals and the rest, configured by the operator in
    /// Client Management → Pages & Sections and carried on the same `/api/v1/crm/settings` payload.
    struct SectionOverride {
        var hidden: Bool?
        var label: String?
        var order: Int?
    }

    /// `<surface>.<section>` → setting. Empty means every card shows, which is every client nobody has
    /// configured yet.
    @Published private(set) var sections: [String: SectionOverride] = [:]

    /// Cards the screen cannot do without. The lead header may be RENAMED but never hidden: hiding it would
    /// leave a detail screen with no indication of whose record it is. The server refuses to store a hide on
    /// these too, so this covers a row written before that rule.
    static let lockedSections: Set<String> = ["lead_detail.header"]

    /// Every section key this build knows how to gate — the contract shared with the backend allowlist, the
    /// web registry and the Android resolver. A key present in only some of them is a switch that silently
    /// does nothing on the others, which is why `LeadSectionOverridesTests` pins this list.
    static let leadDetailSectionKeys: [String] = [
        "lead_detail.header", "lead_detail.lifecycle", "lead_detail.actions", "lead_detail.share",
        "lead_detail.converted_to", "lead_detail.next_best_action", "lead_detail.score", "lead_detail.suggest",
        "lead_detail.products", "lead_detail.related_deals", "lead_detail.spark_deals", "lead_detail.deals_rollup",
        "lead_detail.sample_invoices", "lead_detail.b2c_profile", "lead_detail.contacts", "lead_detail.people",
        "lead_detail.alternate_numbers", "lead_detail.address", "lead_detail.location", "lead_detail.record",
        "lead_detail.recent_updates", "lead_detail.activities", "lead_detail.conversations",
    ]

    /// Set form of `leadDetailSectionKeys`, for the membership check in `showSection`.
    static let leadDetailSectionKeySet: Set<String> = Set(leadDetailSectionKeys)

    /// Should this card render?
    ///
    /// False until the settings are back — the same deferral the gated field rows make through `didLoad`. That
    /// is the whole reason a view asks this and never reads `sections` itself: a card the admin switched off
    /// would otherwise appear for one frame and then vanish.
    ///
    /// A locked section and an unknown key always show, so a stale or mistyped setting can never blank out
    /// part of a screen.
    func showSection(_ key: String) -> Bool {
        guard didLoad else { return false }
        if Self.lockedSections.contains(key) { return true }
        // A key this build does not know always shows, and that is deliberate rather than defensive: the web
        // resolver (buildSectionHelpers in lib/crmSections.ts) does the same, and if one platform honoured a
        // stored hide on an unrecognised key while another ignored it, the same configuration would render
        // differently per device. The server refuses to store an unknown key, so reaching this needs a
        // hand-written row or a key renamed between releases.
        guard Self.leadDetailSectionKeySet.contains(key) else { return true }
        return sections[key]?.hidden != true
    }

    /// The client's own name for a card, else the built-in one passed in.
    func sectionLabel(_ key: String, _ defaultLabel: String) -> String {
        if let l = sections[key]?.label, !l.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return l.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return defaultLabel
    }

    /// Walk `section_overrides` explicitly rather than casting it wholesale: one entry of an unexpected shape
    /// must skip itself, not empty the map.
    static func parseSectionOverrides(_ raw: [String: AnyJSON]) -> [String: SectionOverride] {
        var out: [String: SectionOverride] = [:]
        for (key, val) in raw {
            guard case let .object(props) = val else { continue }
            var hidden: Bool?
            var label: String?
            var order: Int?
            if case let .bool(b)? = props["hidden"] { hidden = b }
            if case let .string(s)? = props["label"],
               !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { label = s }
            // JSON numbers decode as .number(Double); the stored value is an integer.
            if case let .number(n)? = props["order"] { order = Int(n) }
            out[key] = SectionOverride(hidden: hidden, label: label, order: order)
        }
        return out
    }

    /// Test seam: seed the section map without touching the network, mirroring what `load()` does.
    func ingestSections(_ raw: [String: SectionOverride]) {
        sections = raw
        didLoad = true
    }

    struct FieldOverride {
        let label: String?
        let required: Bool?
        let hidden: Bool?
        /// Place of this field in the entity's ONE form order, shared with the custom
        /// fields (their `position`). Written by the web Settings -> Custom Fields
        /// whenever an admin reorders; every built-in and custom field is renumbered
        /// together, so the numbers are directly comparable. Only universal
        /// (`lead.key`) entries carry it. Nil = the admin never placed this field.
        let order: Int?

        /// Explicit init so the three existing call sites (and the unit tests) keep
        /// compiling unchanged now that a fourth property exists.
        init(label: String? = nil, required: Bool? = nil, hidden: Bool? = nil, order: Int? = nil) {
            self.label = label
            self.required = required
            self.hidden = hidden
            self.order = order
        }
    }

    /// Order given to a form row the admin never placed: after everything they
    /// did place. Mirrors the web `UNORDERED_LAST`.
    static let formOrderLast = 100_000

    /// Pull the per-tenant overrides + business_type once. Routes through
    /// CRMService.getCRMSettings() so we reuse the project's auth +
    /// transport instead of poking at private state on the service.
    ///
    /// `fetch` and `defaults` are test seams (production passes neither): the settings request, and where the
    /// last-known owner-assignment value is remembered.
    func load(
        using fetch: () async -> CRMService.CRMSettingsRaw? = { await CRMService.shared.getCRMSettings() },
        defaults: UserDefaults = .standard
    ) async {
        // Start from scratch: nothing from an earlier load (or an earlier user of this object) may linger. `didLoad`
        // goes back to false with it, so a non-admin's owner controls wait for this load like they wait for the first.
        leadForm = LeadFormConfig()
        sections = [:]
        didLoad = false
        // Who is asking, fixed BEFORE the request: the answer belongs to this user and client, even if the session
        // changes while it is in flight.
        let me = Session.currentUser
        let cacheKey = OwnerAssignmentCache.key(userId: me?.id, clientId: me?.clientId ?? CRMClientScope.selectedClientId())
        let isAdmin = LeadOwnerRules.isAdmin(role: me?.role, dataScope: me?.orgRoleDataScope)
        // The `owner_assignment` flag this load carried; stays nil when the load fails (see below).
        var loadedAdminOnly: Bool? = nil
        // Always flip didLoad=true at the end so the form un-blocks
        // even if the tenant has no overrides configured.
        defer {
            // Fail closed: a load that failed (no reply, or a reply without the config object) keeps the value this
            // user last loaded successfully, and with none a non-admin is treated as restricted. A load that
            // succeeded decides by itself — and is remembered for next time.
            if let loadedAdminOnly { OwnerAssignmentCache.write(loadedAdminOnly, key: cacheKey, in: defaults) }
            leadForm.ownerAdminOnly = LeadOwnerRules.effectiveAdminOnly(
                loaded: loadedAdminOnly,
                cached: OwnerAssignmentCache.read(key: cacheKey, in: defaults),
                isAdmin: isAdmin)
            didLoad = true
        }
        guard let raw = await fetch() else { return }
        if let bt = raw.business_type { businessType = bt }
        guard case let .object(cfg)? = raw.config else { return }
        // Sibling key of `field_overrides`; parsed first so it applies even when no overrides are configured.
        leadForm = LeadFormConfig.parse(cfg)
        loadedAdminOnly = leadForm.ownerAdminOnly
        // Custom lead statuses — sibling key of `field_overrides`. Parsed
        // independently so a tenant can configure one without the other;
        // stays empty (→ hardcoded fallback) when the key is absent/empty.
        if case let .array(statusArr)? = cfg["lead_statuses"] {
            leadStatuses = Self.parseStatusOptions(statusArr)
        }
        // Per-client SECTION overrides — whole CARDS on a detail screen, not fields inside one. Parsed HERE,
        // above the `field_overrides` guard, and not below it: that guard RETURNS when a client has no field
        // overrides, and a client can perfectly well have sections configured and no fields. Parsed after it,
        // their section settings would be silently dropped.
        if case let .object(so)? = cfg["section_overrides"] {
            sections = Self.parseSectionOverrides(so)
        }
        guard case let .object(fo)? = cfg["field_overrides"] else { return }
        var out: [String: FieldOverride] = [:]
        for (key, val) in fo {
            guard case let .object(props) = val else { continue }
            var label: String?
            var required: Bool?
            var hidden: Bool?
            var order: Int?
            if case let .string(s)? = props["label"]    { label = s }
            if case let .bool(b)?   = props["required"] { required = b }
            if case let .bool(b)?   = props["hidden"]   { hidden = b }
            // JSON numbers decode as .number(Double); the stored value is an integer.
            if case let .number(n)? = props["order"]    { order = Int(n) }
            out[key] = FieldOverride(label: label, required: required, hidden: hidden, order: order)
        }
        overrides = out
        b2cMerged = buildMerged(for: true, from: out)
        b2bMerged = buildMerged(for: false, from: out)
    }

    /// Test seam: seed the merged snapshots from a raw override map without
    /// touching the network, mirroring exactly what `load()` does after
    /// decoding `/api/v1/crm/settings`. Kept `internal` (not `private`) so
    /// unit tests can exercise the merge/lookup logic deterministically.
    /// Production code paths are unchanged — `load()` still performs the
    /// real network fetch and calls the same `buildMerged`.
    func ingest(rawOverrides: [String: FieldOverride], businessType bt: String? = nil, leadForm form: LeadFormConfig? = nil) {
        if let bt { businessType = bt }
        if let form { leadForm = form }
        overrides = rawOverrides
        b2cMerged = buildMerged(for: true, from: rawOverrides)
        b2bMerged = buildMerged(for: false, from: rawOverrides)
        didLoad = true
    }

    /// Walk the raw `lead.<key>` and `lead.<key>@scope` entries and emit a
    /// flat `key → mergedOverride` dict for the requested scope. The
    /// merge rule is "scoped wins per-property" — same as the web's
    /// `buildFieldHelpers`.
    private func buildMerged(for isB2C: Bool, from raw: [String: FieldOverride]) -> [String: FieldOverride] {
        let suffix = "@" + (isB2C ? "b2c" : "b2b")
        var keys = Set<String>()
        for k in raw.keys {
            guard k.hasPrefix("lead.") else { continue }
            // Strip the optional scope tail so universal + scoped keys
            // collapse to the same field name in the merged dict.
            let bare = k.split(separator: "@").first.map(String.init) ?? k
            // Drop the "lead." prefix to match how callers index us
            // (`isHidden("first_name")`, not `isHidden("lead.first_name")`).
            let field = String(bare.dropFirst("lead.".count))
            keys.insert(field)
        }
        var out: [String: FieldOverride] = [:]
        out.reserveCapacity(keys.count)
        for field in keys {
            let uni = raw["lead.\(field)"]
            let scoped = raw["lead.\(field)\(suffix)"]
            if uni == nil && scoped == nil { continue }
            out[field] = FieldOverride(
                label: scoped?.label ?? uni?.label,
                required: scoped?.required ?? uni?.required,
                hidden: scoped?.hidden ?? uni?.hidden,
                order: scoped?.order ?? uni?.order,
            )
        }
        return out
    }

    /// O(1) lookup against the pre-merged scope snapshot.
    private func lookup(_ key: String, isB2C: Bool) -> FieldOverride? {
        (isB2C ? b2cMerged : b2bMerged)[key]
    }

    func isHidden(_ key: String, isB2C: Bool) -> Bool {
        lookup(key, isB2C: isB2C)?.hidden == true
    }
    /// True only when an admin EXPLICITLY un-hid the field (persisted
    /// `hidden: false`), as opposed to it merely defaulting to visible.
    /// Business fields (company/title/industry) live on the B2B branch by
    /// default; the forms use this to decide whether to also surface them
    /// on a B2C lead, so tenants that never touched these keys keep the
    /// B2B-only behaviour untouched. Mirrors the web's
    /// `explicitlyShownOnB2C` in the lead create/edit forms.
    func explicitlyShownOnB2C(_ key: String) -> Bool {
        b2cMerged[key]?.hidden == false
    }
    func labelFor(_ key: String, defaultLabel: String, isB2C: Bool) -> String {
        lookup(key, isB2C: isB2C)?.label ?? defaultLabel
    }
    func requiredFor(_ key: String, defaultRequired: Bool, isB2C: Bool) -> Bool {
        lookup(key, isB2C: isB2C)?.required ?? defaultRequired
    }

    /// Has the admin put the lead form's fields in an explicit order? True once any
    /// universal `lead.<key>` entry carries a numeric `order`. Mirrors the web
    /// `hasFormOrder`: until it is true every form renders in its built-in sequence,
    /// so a tenant that never reordered is completely unchanged.
    var hasFormOrder: Bool {
        overrides.contains { key, value in
            key.hasPrefix("lead.") && !key.contains("@") && value.order != nil
        }
    }

    /// This field's place in the admin's form order, or nil when they never placed it.
    func orderFor(_ key: String, isB2C: Bool) -> Int? {
        lookup(key, isB2C: isB2C)?.order
    }

    /// Order for a block that renders SEVERAL built-ins (the B2B group, the address
    /// group): the earliest order among the ones actually visible. Mirrors the web
    /// `earliestOrder` helper in crm/leads/new/page.tsx.
    func earliestOrder(_ keys: [String], isB2C: Bool) -> Int? {
        keys.filter { !isHidden($0, isB2C: isB2C) }
            .compactMap { orderFor($0, isB2C: isB2C) }
            .min()
    }

    /// True only when an admin EXPLICITLY marked the field required (persisted `required: true`), as
    /// opposed to it merely defaulting to required. The create form enforces required-ness only for
    /// these, so a tenant that never configured it keeps the behaviour it had.
    func explicitlyRequired(_ key: String, isB2C: Bool) -> Bool {
        lookup(key, isB2C: isB2C)?.required == true
    }

    // ── Who may choose a lead's owner (`lead_form.owner_assignment`) ─
    // On top of — never instead of — the `owner_id` hidden / relabel gate and each screen's own gates
    // (`canReassignLeads`, Consumer Champion). Without the flag these change nothing for anyone.

    /// May the signed-in user be offered a control that chooses or changes a lead's owner? An admin always;
    /// anyone else only once the settings have loaded and the client has not reserved it for admins. Rows that
    /// use this wait for `didLoad` for non-admins, like every other admin-gated row.
    var mayChooseLeadOwner: Bool {
        // Settled without asking who is signed in (the session is decoded from disk on every read).
        if didLoad && !leadForm.ownerAdminOnly { return true }
        let u = Session.currentUser
        return LeadOwnerRules.mayChooseOwner(ownerAdminOnly: leadForm.ownerAdminOnly, didLoad: didLoad,
                                             role: u?.role, dataScope: u?.orgRoleDataScope)
    }

    /// True when the client reserves owner assignment for admins and the signed-in user is not one: the owner
    /// is shown as text only and an edit must not send `owner_id` at all.
    var leadOwnerLocked: Bool {
        guard leadForm.ownerAdminOnly else { return false }
        let u = Session.currentUser
        return LeadOwnerRules.isLocked(ownerAdminOnly: true, role: u?.role, dataScope: u?.orgRoleDataScope)
    }

    // ── Custom lead statuses ───────────────────────────────────────

    /// Returns the tenant's custom status options, or the supplied defaults
    /// mapped into `LeadStatusOption`s when none are configured. Keeps every
    /// picker a one-liner while preserving today's hardcoded behaviour for
    /// tenants without a custom set.
    func statusOptions(default defaults: [String]) -> [LeadStatusOption] {
        if !leadStatuses.isEmpty { return leadStatuses }
        return defaults.map {
            LeadStatusOption(
                value: $0,
                label: $0.capitalized,
                color: nil,
                isWon: $0 == "converted",
                isLost: $0 == "lost" || $0 == "unqualified"
            )
        }
    }

    /// Resolve a per-option colour: the custom option's hex if one is
    /// configured and parseable, else the caller's existing fallback.
    func color(for value: String, fallback: Color) -> Color {
        guard
            let hex = leadStatuses.first(where: { $0.value == value })?.color,
            let parsed = Color(hex: hex)
        else { return fallback }
        return parsed
    }

    /// Map the raw `config.lead_statuses` array into sorted options.
    /// Skips entries whose `value` is missing or not a valid status slug
    /// (`^[a-z][a-z0-9_]{0,63}$`). Sorted by `position` (default 0), with
    /// original order as a stable tiebreaker.
    private static func parseStatusOptions(_ arr: [AnyJSON]) -> [LeadStatusOption] {
        var scored: [(option: LeadStatusOption, position: Int)] = []
        for item in arr {
            guard case let .object(obj) = item else { continue }
            guard case let .string(value)? = obj["value"], isValidStatusValue(value) else { continue }
            var label = prettify(value)
            if case let .string(l)? = obj["label"],
               !l.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                label = l
            }
            var color: String? = nil
            if case let .string(c)? = obj["color"],
               !c.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                color = c
            }
            var position = 0
            if case let .number(n)? = obj["position"] { position = Int(n) }
            var isWon = false
            if case let .bool(b)? = obj["is_won"] { isWon = b }
            var isLost = false
            if case let .bool(b)? = obj["is_lost"] { isLost = b }
            scored.append((
                LeadStatusOption(value: value, label: label, color: color, isWon: isWon, isLost: isLost),
                position
            ))
        }
        return scored.enumerated()
            .sorted { ($0.element.position, $0.offset) < ($1.element.position, $1.offset) }
            .map { $0.element.option }
    }

    /// Slug guard mirroring the backend's status-value constraint.
    private static func isValidStatusValue(_ s: String) -> Bool {
        s.range(of: "^[a-z][a-z0-9_]{0,63}$", options: .regularExpression) != nil
    }

    /// "visit_planned" -> "Visit Planned". Default label when none supplied.
    private static func prettify(_ value: String) -> String {
        value.split(separator: "_")
            .map { String($0).capitalized }
            .joined(separator: " ")
    }

    // ── Generic (any-entity) helpers ───────────────────────────────
    // The lead helpers above pre-merge into per-scope snapshots for
    // render-loop perf. Deal / contact / account forms render far fewer
    // rows and don't need that, so they use these on-demand lookups
    // straight off the full `overrides` map (which already holds every
    // entity's keys — only the lead snapshots are lead-filtered).
    //
    // `isB2C` is optional: pass it for B2B/B2C-scoped entities (contact),
    // omit (nil) for unscoped entities (deal, account). Mirrors the web's
    // buildFieldHelpers(map, entity, scope).
    private func lookupEntity(_ entity: String, _ key: String, isB2C: Bool?) -> FieldOverride? {
        let uni = overrides["\(entity).\(key)"]
        guard let scope = isB2C else { return uni }
        let scoped = overrides["\(entity).\(key)@\(scope ? "b2c" : "b2b")"]
        if uni == nil && scoped == nil { return nil }
        return FieldOverride(
            label: scoped?.label ?? uni?.label,
            required: scoped?.required ?? uni?.required,
            hidden: scoped?.hidden ?? uni?.hidden,
        )
    }
    func isHidden(entity: String, _ key: String, isB2C: Bool? = nil) -> Bool {
        lookupEntity(entity, key, isB2C: isB2C)?.hidden == true
    }
    func labelFor(entity: String, _ key: String, _ defaultLabel: String, isB2C: Bool? = nil) -> String {
        lookupEntity(entity, key, isB2C: isB2C)?.label ?? defaultLabel
    }
    func requiredFor(entity: String, _ key: String, _ defaultRequired: Bool, isB2C: Bool? = nil) -> Bool {
        lookupEntity(entity, key, isB2C: isB2C)?.required ?? defaultRequired
    }
}
