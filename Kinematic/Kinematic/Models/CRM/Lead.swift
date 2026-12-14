//
//  Lead.swift
//  Kinematic CRM
//
//  Mirrors /api/v1/crm/leads JSON shape from the kinematic backend.
//

import Foundation

/// Response of `POST /api/v1/crm/leads/{id}/convert`. The endpoint does NOT
/// return a `Lead` — it returns the ids of the records the conversion created
/// (`{ lead_id, account_id, contact_id, deal_id }`). Decoding it as a `Lead`
/// was the cause of the "DecodingError.keyNotFound: Key 'id'" alert on convert,
/// even though the conversion itself had already succeeded server-side.
struct LeadConvertResult: Codable {
    let leadId: String?
    let accountId: String?
    let contactId: String?
    let dealId: String?

    enum CodingKeys: String, CodingKey {
        case leadId = "lead_id"
        case accountId = "account_id"
        case contactId = "contact_id"
        case dealId = "deal_id"
    }
}

struct Lead: Codable, Identifiable, Hashable {
    let id: String
    let orgId: String?
    let firstName: String?
    let lastName: String?
    let email: String?
    let phone: String?
    /// Extra reach numbers beyond the primary `phone`. Persisted as a
    /// `text[]` column (`alternate_mobiles`) on crm_leads — mirrors the
    /// web chip-list editor. Optional so legacy rows decode cleanly.
    let alternateMobiles: [String]?
    let company: String?
    let title: String?
    /// Free-text industry persisted on the lead (`industry` column). Only the
    /// Spark & Ray edit form reads it, to seed its Industry dropdown.
    let industry: String?
    let source: String?
    let status: String?
    let score: Double?
    let ownerId: String?
    let ownerName: String?
    let assignedTo: String?
    /// User id that originally captured this lead — drives the edit
    /// gate (only the creator + CRM admins may PATCH). Surfaced from
    /// the backend's stamped `created_by` column.
    let createdBy: String?
    let convertedAt: String?
    let convertedContactId: String?
    let convertedAccountId: String?
    let convertedDealId: String?
    let lastActivityAt: String?
    let nextFollowUpAt: String?
    let tags: [String]?
    /// Cold-lead / ghosting-risk prediction (Module 3). `ghostRiskScore` is
    /// 0-100, kept fresh by a periodic backend sweep
    /// (`coldLeadRisk.service.ts`); `ghostRiskReason` is the model's short
    /// explanation, `ghostRiskUpdatedAt` when it was last computed. All nil
    /// until the sweep has scored this lead.
    let ghostRiskScore: Int?
    let ghostRiskReason: String?
    let ghostRiskUpdatedAt: String?
    /// Informational timestamps surfaced on the lead detail screen.
    /// `lastContactedAt` — the most recent outbound touch; `firstResponseAt`
    /// — when the lead first replied (drives the first-response SLA).
    let lastContactedAt: String?
    let firstResponseAt: String?
    let customFields: [String: AnyCodable]?
    let notes: String?
    /// Lead photo (uploaded on capture where the tenant supports it).
    /// Optional — absent from most rows; the share card falls back to an
    /// initials circle when nil.
    let photoUrl: String?
    let createdAt: String?
    let updatedAt: String?
    /// Server-assigned, read-only lead number (e.g. "SR/LD/2627-12"). Shown for Spark & Ray only;
    /// never sent back. Nil on older rows / other clients.
    let refNo: String?
    /// "requirement" | "discussion" | nil. A built-in field (gated by the field overrides).
    let leadType: String?
    /// The lead's own free-text requirement (Spark & Ray). Shown on the detail screen.
    let requirement: String?
    /// Server-computed display name (B2B: "Account · Plant · Department — Requirement").
    /// Preferred for the title so the lead name matches the web exactly.
    let serverDisplayName: String?
    /// Server `full_name` — used as a fallback before first/last, mirroring the web.
    let fullName: String?

    // B2C / consumer fields
    let isB2c: Bool?
    let dateOfBirth: String?
    let gender: String?
    let addressLine1: String?
    let addressLine2: String?
    let city: String?
    let state: String?
    let postalCode: String?
    let country: String?
    let preferredContactMethod: String?
    let marketingConsent: Bool?
    let whatsappConsent: Bool?

    // Geo coordinates — captured on add via device GPS / manual entry, or
    // backfilled from the dashboard. Plotted on the web map; shown read-only
    // on the lead detail here. Optional: most legacy leads have no fix.
    let latitude: Double?
    let longitude: Double?

    // Lifecycle (disqualify / reopen). Populated by the backend whenever
    // status flips to "unqualified" or "lost" via PATCH /leads/:id, and
    // cleared again by POST /leads/:id/reopen. Used by the lead detail
    // banner so the rep can see *why* a lead was disqualified inline.
    let lostReason: String?
    let disqualifiedAt: String?

    var displayName: String {
        // Match the web precedence exactly: the server display_name (B2B only),
        // then full_name, then first + last, then email, then a placeholder.
        if isB2c != true, let n = serverDisplayName?.trimmingCharacters(in: .whitespaces), !n.isEmpty { return n }
        if let fn = fullName?.trimmingCharacters(in: .whitespaces), !fn.isEmpty { return fn }
        let f = firstName ?? ""
        let l = lastName ?? ""
        let combined = "\(f) \(l)".trimmingCharacters(in: .whitespaces)
        return combined.isEmpty ? (email ?? "Unnamed Lead") : combined
    }

    var fullAddress: String? {
        let parts = [addressLine1, addressLine2, city, state, postalCode, country].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    enum CodingKeys: String, CodingKey {
        case id
        case orgId = "org_id"
        case firstName = "first_name"
        case lastName = "last_name"
        case email
        case phone
        case alternateMobiles = "alternate_mobiles"
        case company
        case title
        case industry
        case source
        case status
        case score
        case ownerId = "owner_id"
        case ownerName = "owner_name"
        case assignedTo = "assigned_to"
        case createdBy = "created_by"
        case convertedAt = "converted_at"
        case convertedContactId = "converted_contact_id"
        case convertedAccountId = "converted_account_id"
        case convertedDealId = "converted_deal_id"
        case lastActivityAt = "last_activity_at"
        case nextFollowUpAt = "next_follow_up_at"
        case tags
        case ghostRiskScore = "ghost_risk_score"
        case ghostRiskReason = "ghost_risk_reason"
        case ghostRiskUpdatedAt = "ghost_risk_updated_at"
        case lastContactedAt = "last_contacted_at"
        case firstResponseAt = "first_response_at"
        case customFields = "custom_fields"
        case notes
        case photoUrl = "photo_url"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case refNo = "ref_no"
        case leadType = "lead_type"
        case requirement
        case serverDisplayName = "display_name"
        case fullName = "full_name"
        case isB2c = "is_b2c"
        case dateOfBirth = "date_of_birth"
        case gender
        case addressLine1 = "address_line1"
        case addressLine2 = "address_line2"
        case city
        case state
        case postalCode = "postal_code"
        case country
        case preferredContactMethod = "preferred_contact_method"
        case marketingConsent = "marketing_consent"
        case whatsappConsent = "whatsapp_consent"
        case latitude
        case longitude
        case lostReason = "lost_reason"
        case disqualifiedAt = "disqualified_at"
    }
}

/// A loose container for arbitrary JSON values (custom_fields, etc.).
/// Loose JSON box. `value` stays a `String?` for back-compat — callers that
/// only need a scalar string keep working unchanged. `raw` is the typed
/// underlying value (nested arrays / dicts included) so the Products card
/// can decode `product_lines` (array of dicts) and `closed_quantities`
/// (dict of numbers) without ditching the Codable model.
struct AnyCodable: Codable, Hashable {
    let value: String?
    let raw: AnyJSON?

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let s = try? c.decode(String.self) { value = s; raw = .string(s); return }
        if let i = try? c.decode(Int.self)    { value = String(i); raw = .number(Double(i)); return }
        if let d = try? c.decode(Double.self) { value = String(d); raw = .number(d); return }
        if let b = try? c.decode(Bool.self)   { value = String(b); raw = .bool(b); return }
        if let arr = try? c.decode([AnyJSON].self) { value = nil; raw = .array(arr); return }
        if let obj = try? c.decode([String: AnyJSON].self) { value = nil; raw = .object(obj); return }
        value = nil
        raw = nil
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        if let r = raw { try c.encode(r); return }
        try c.encode(value)
    }
}

/// Typed JSON value — replaces the older string-only AnyCodable so we can
/// round-trip nested arrays + objects (product_lines, closed_quantities).
indirect enum AnyJSON: Codable, Hashable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([AnyJSON])
    case object([String: AnyJSON])

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null; return }
        if let b = try? c.decode(Bool.self) { self = .bool(b); return }
        if let i = try? c.decode(Int.self) { self = .number(Double(i)); return }
        if let d = try? c.decode(Double.self) { self = .number(d); return }
        if let s = try? c.decode(String.self) { self = .string(s); return }
        if let a = try? c.decode([AnyJSON].self) { self = .array(a); return }
        if let o = try? c.decode([String: AnyJSON].self) { self = .object(o); return }
        self = .null
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let b): try c.encode(b)
        case .number(let n): try c.encode(n)
        case .string(let s): try c.encode(s)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }

    /// Convert back to a plain `Any` graph (matching the JSONSerialization
    /// world) so the Products card can read it through subscripts.
    var any: Any {
        switch self {
        case .null: return NSNull()
        case .bool(let b): return b
        case .number(let n):
            // Preserve ints when possible so subscript `as? Int` keeps working.
            if n == n.rounded(), abs(n) < Double(Int.max) { return Int(n) }
            return n
        case .string(let s): return s
        case .array(let a): return a.map { $0.any }
        case .object(let o): return o.mapValues { $0.any }
        }
    }
}
