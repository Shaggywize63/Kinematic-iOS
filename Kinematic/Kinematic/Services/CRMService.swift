//
//  CRMService.swift
//  Kinematic CRM
//
//  URLSession client for /api/v1/crm/*. Same auth/header conventions as
//  PlanogramService and DistributionAPI: bearer Session.sharedToken plus
//  X-Org-Id header. Uses APIEnvelope<T> for response decoding (matches the
//  backend's `{ success, data, error, message }` shape).
//

import Foundation
#if canImport(WidgetKit)
import WidgetKit
#endif

enum CRMServiceError: LocalizedError {
    case missingAuth
    case badResponse(Int)
    case decodeFailed(String)
    case server(String)
    /// Server error that also carries the HTTP status, so callers can branch
    /// on the code (e.g. KINI's 403 v2→v1 fallback) while still surfacing the
    /// backend message. Behaves like `.server` for display purposes.
    case serverStatus(Int, String)
    /// `POST /crm/accounts` 409: an account with this name already exists. Carries the existing account so the
    /// create form can surface an inline notice (and offer to open it) instead of a generic error.
    case duplicateAccount(AccountDuplicateInfo)

    var errorDescription: String? {
        switch self {
        case .missingAuth:               return "Please sign in again."
        case .badResponse(let s):        return "Server returned status \(s)."
        case .decodeFailed(let m):       return "Could not read server response: \(m)"
        case .server(let msg):           return msg
        case .serverStatus(_, let msg):  return msg
        case .duplicateAccount(let info): return AccountDuplicate.message(for: info, fallbackName: info.name)
        }
    }
}

final class CRMService {
    static let shared = CRMService()

    private let baseHost: URL = URL(string: "https://api.kinematicapp.com")!
    private let session: URLSession
    private let decoder = JSONDecoder()
    private let encoder = JSONEncoder()

    init(session: URLSession = .shared) {
        self.session = session
    }

    // MARK: Leads
    func listLeads(status: String? = nil, search: String? = nil, city: String? = nil, state: String? = nil,
                   from: String? = nil, to: String? = nil,
                   scoreGrade: String? = nil, scoreGte: Int? = nil,
                   lifecycle: String? = nil, isConverted: Bool? = nil,
                   limit: Int? = nil) async throws -> [Lead] {
        var q: [String: String] = [:]
        if let status { q["status"] = status }
        if let search { q["q"] = search }
        if let city { q["city"] = city }
        if let state { q["state"] = state }
        if let from { q["from"] = from }
        if let to { q["to"] = to }
        if let scoreGrade { q["score_grade"] = scoreGrade }
        if let scoreGte { q["score_gte"] = String(scoreGte) }
        if let lifecycle { q["lifecycle_stage"] = lifecycle }
        if let isConverted { q["is_converted"] = isConverted ? "true" : "false" }
        if let limit { q["limit"] = String(limit) }
        return try await get("/api/v1/crm/leads", query: q)
    }
    func getLead(id: String) async throws -> Lead { try await get("/api/v1/crm/leads/\(id)") }
    /// What was spent on this lead (expense claims linked to it) — connected-B2B only.
    func leadExpenses(id: String) async throws -> ExpenseRollup { try await get("/api/v1/crm/leads/\(id)/expenses") }
    /// Contacts captured on a lead — the B2B contact-persons and each one's
    /// `requirement`. Org-scoped (not owner-filtered) so a revisit shows everyone
    /// logged on the lead, including contacts another rep added on an earlier visit.
    func leadContacts(id: String) async throws -> [Contact] {
        try await get("/api/v1/crm/leads/\(id)/contacts")
    }

    /// The customer people linked to a lead (crm_lead_contacts), primary (nodal) first — connected-B2B.
    func leadPeople(id: String) async throws -> [LeadContactLink] {
        try await get("/api/v1/crm/leads/\(id)/people")
    }

    /// Re-point the primary (nodal) flag to a different linked person; returns the refreshed list.
    func setLeadPrimaryContact(leadId: String, linkId: String) async throws -> [LeadContactLink] {
        try await postJSON("/api/v1/crm/leads/\(leadId)/people/\(linkId)/primary", body: [:])
    }

    /// Co-owners (additional owners) of a record. `entity` ∈ leads|accounts|contacts|deals.
    func coOwners(entity: String, id: String) async throws -> [CoOwner] {
        try await get("/api/v1/crm/\(entity)/\(id)/co-owners")
    }

    /// Replace a record's co-owner set (the server drops the primary owner and validates org membership).
    func setCoOwners(entity: String, id: String, userIds: [String]) async throws -> [CoOwner] {
        try await sendJSON("/api/v1/crm/\(entity)/\(id)/co-owners", method: "PUT", body: ["user_ids": userIds])
    }

    // MARK: Proposals
    /// Generate an AI-tailored, branded proposal PDF from the products a lead is
    /// interested in. `items` are [{ product_id, name, sku, unit, unit_price,
    /// quantity, discount_pct, tax_rate_pct }]. Returns the proposal incl. a
    /// signed `pdf_url` the caller downloads to share / save to the phone.
    func createProposal(leadId: String, title: String, items: [[String: Any]]) async throws -> Proposal {
        try await postJSON("/api/v1/crm/leads/\(leadId)/proposals", body: ["title": title, "items": items])
    }
    /// Lightweight geo points for the map — every geo-tagged lead (up to
    /// 5000), bypassing the 200-row list cap. Decodes into Lead (the geo
    /// payload is a subset of Lead's fields). Honours the city/state scope.
    /// Also drives the More → Nearest Leads view, which sorts by haversine
    /// distance on-device.
    /// Home aggregator — composes today's target + near-to-close leads
    /// + top-3 next actions (with rules-based reasoning) + today's
    /// activity stats + productivity tips into a single payload. One
    /// round-trip per Home tab focus.
    func crmHome() async throws -> HomePayload {
        try await get("/api/v1/crm/home")
    }

    func listLeadsGeo(city: String? = nil, state: String? = nil, industry: String? = nil) async throws -> [Lead] {
        var q: [String: String] = [:]
        if let city, !city.isEmpty { q["city"] = city }
        if let state, !state.isEmpty { q["state"] = state }
        // Spark & Ray: exact (case-insensitive) industry, or `__none__` for leads without one.
        if let industry, !industry.isEmpty { q["industry"] = industry }
        return try await get("/api/v1/crm/leads/geo", query: q)
    }
    /// Outcome of an offline-aware lead create.
    enum CreateLeadOutcome {
        case success(Lead)
        case queued(localId: String)
        case error(message: String)
    }

    /**
     * Offline-aware lead create. Tries the network first. On
     * URLError.notConnectedToInternet / .timedOut / .cannotConnectToHost
     * or a 5xx server transient, persists the payload via
     * OfflineLeadQueue and returns `.queued`. On permanent 4xx
     * (validation / auth), returns `.error` so the form can surface
     * the message and let the rep fix the input.
     */
    func createLeadOfflineAware(body: [String: Any], clientId: String?) async -> CreateLeadOutcome {
        do {
            let lead: Lead = try await postJSON("/api/v1/crm/leads", body: body)
            return .success(lead)
        } catch let err as URLError where [.notConnectedToInternet, .timedOut, .cannotConnectToHost, .networkConnectionLost, .dataNotAllowed].contains(err.code) {
            let id = OfflineLeadQueue.shared.enqueue(payload: body, clientId: clientId, lastError: err.localizedDescription)
            return .queued(localId: id)
        } catch CRMServiceError.badResponse(let code) where [408, 429, 500, 502, 503, 504].contains(code) {
            let id = OfflineLeadQueue.shared.enqueue(payload: body, clientId: clientId, lastError: "HTTP \(code)")
            return .queued(localId: id)
        } catch {
            return .error(message: error.localizedDescription)
        }
    }

    /// Direct path kept for callers that bypass the offline queue (and
    /// for the queue's own replay function, which adds the idempotency
    /// header so the server doesn't double-insert).
    func createLead(_ body: [String: Any]) async throws -> Lead {
        try await postJSON("/api/v1/crm/leads", body: body)
    }

    /// Place a recorded IVR click-to-call to [to] (module `ivr_call`). The backend resolves the agent's own
    /// number from their profile and the virtual number from the org's telephony config, so we send only `to`.
    /// Throws CRMServiceError with the backend's message (e.g. "IVR calling is not enabled for your account").
    @discardableResult
    func placeIvrCall(to: String) async throws -> IvrCallAck {
        try await postJSON("/api/v1/crm/telephony/click-to-call", body: ["to": to])
    }

    // MARK: Upsells (extra revenue logged on an existing deal/lead)
    func listUpsells(dealId: String? = nil, leadId: String? = nil) async throws -> [Upsell] {
        var q: [String: String] = [:]
        if let d = dealId, !d.isEmpty { q["deal_id"] = d }
        if let l = leadId, !l.isEmpty { q["lead_id"] = l }
        return try await get("/api/v1/crm/upsells", query: q)
    }
    func createUpsell(_ body: [String: Any]) async throws -> Upsell {
        try await postJSON("/api/v1/crm/upsells", body: body)
    }
    func deleteUpsell(id: String) async throws {
        let _: EmptyAck = try await delete("/api/v1/crm/upsells/\(id)")
    }

    /// Replay-only entry point used by OfflineLeadQueue. Adds the
    /// Idempotency-Key header so the server returns the original
    /// response if the queued POST already landed once.
    func createLeadDirect(body: [String: Any], idempotencyKey: String, clientId: String?) async throws -> Lead {
        let data = body.isEmpty
            ? Data("{}".utf8)
            : try JSONSerialization.data(withJSONObject: body, options: [])
        var req = try makeRequest(path: "/api/v1/crm/leads", method: "POST", body: data)
        req.setValue(idempotencyKey, forHTTPHeaderField: "Idempotency-Key")
        if let cid = clientId, !cid.isEmpty { req.setValue(cid, forHTTPHeaderField: "X-Client-Id") }
        return try await perform(req)
    }

    /// Generic authenticated mutation runner used by OfflineMutationQueue
    /// to replay any (method, path, body) tuple captured offline. Returns
    /// the HTTP status code so the queue can decide transient-vs-fatal,
    /// without forcing the queue to know how to decode every endpoint's
    /// response shape. Throws on transport failure (queue treats as
    /// transient — retry on next path-satisfied callback).
    func sendRawMutation(method: String, path: String, body: [String: Any], idempotencyKey: String, clientId: String?) async throws -> Int {
        let data = body.isEmpty
            ? Data("{}".utf8)
            : try JSONSerialization.data(withJSONObject: body, options: [])
        var req = try makeRequest(path: path, method: method, body: data)
        req.setValue(idempotencyKey, forHTTPHeaderField: "Idempotency-Key")
        if let cid = clientId, !cid.isEmpty { req.setValue(cid, forHTTPHeaderField: "X-Client-Id") }
        let (_, resp) = try await URLSession.shared.data(for: req)
        return (resp as? HTTPURLResponse)?.statusCode ?? 0
    }
    func updateLead(id: String, body: [String: Any]) async throws -> Lead {
        try await sendJSON("/api/v1/crm/leads/\(id)", method: "PATCH", body: body)
    }
    func deleteLead(id: String) async throws {
        let _: EmptyAck = try await delete("/api/v1/crm/leads/\(id)")
    }
    func scoreLead(id: String) async throws -> LeadScore {
        try await postJSON("/api/v1/crm/leads/\(id)/score", body: [:])
    }
    func leadScoreHistory(id: String) async throws -> [LeadScoreHistoryEntry] {
        try await get("/api/v1/crm/leads/\(id)/score-history")
    }
    func leadActivities(id: String) async throws -> [Activity] {
        try await get("/api/v1/crm/leads/\(id)/activities")
    }
    /// Backend exposes `/leads/{id}/deals` to fetch every deal linked to a
    /// lead (the converted deal plus any later opportunities seeded from
    /// it). Mirrors `crmLeads.deals(id)` in the web client.
    func leadDeals(id: String) async throws -> [Deal] {
        try await get("/api/v1/crm/leads/\(id)/deals")
    }
    /// Convert returns the ids of the created records
    /// (`{ lead_id, account_id, contact_id, deal_id }`), NOT a `Lead` — callers
    /// re-fetch the lead afterward to refresh the detail screen.
    @discardableResult
    func convertLead(id: String, body: [String: Any]) async throws -> LeadConvertResult {
        try await postJSON("/api/v1/crm/leads/\(id)/convert", body: body)
    }

    /// Backend `/users` endpoint is gated by admin/supervisor/hr roles. Client-
    /// role users (CRM-only deployments) will get a 403; we treat that as an
    /// empty list so the assign button hides quietly instead of erroring.
    func listAssignableUsers() async -> [AssignableUser] {
        do {
            // scope=assignable restricts the picker to the caller's org-role
            // subtree on hierarchy-RBAC tenants (self + descendants for a team
            // manager, self for a frontline rep, everyone for an admin) so a
            // manager never sees peers/managers outside their team. No-op for
            // tenants without hierarchy RBAC — the backend returns the full
            // scoped list unchanged.
            let list: [AssignableUser] = try await get("/api/v1/users", query: ["scope": "assignable"])
            return list
        } catch {
            return []
        }
    }

    /// Lead sources for the leads-list source filter. Mirrors the web
    /// `crmLeadSources.list()` (`GET /api/v1/crm/lead-sources`). Best-effort —
    /// returns empty on any error so the filter just shows no options.
    func listLeadSources() async -> [CRMLeadSource] {
        (try? await get("/api/v1/crm/lead-sources")) ?? []
    }

    /// Per-tenant CRM settings — business_type + the free-form `config`
    /// blob the web Settings → Custom Fields page writes
    /// (field_overrides, etc.). Best-effort; returns nil on any error so
    /// the lead form falls back to its built-in defaults.
    struct CRMSettingsRaw: Codable {
        let business_type: String?
        let config: AnyJSON?
    }
    func getCRMSettings() async -> CRMSettingsRaw? {
        try? await get("/api/v1/crm/settings")
    }

    // MARK: Marketing Visits (ad-hoc GPS Start → End tied to a lead)
    // Rajkamal's ad-hoc field visit. A visit is a crm_activities row carrying
    // metadata.kind='marketing_visit'; the backend returns raw JSON (NOT the
    // {success,data} envelope) from these routes, which `perform` / the active
    // decode below both tolerate (envelope-first, then raw).

    /// Start a visit. Provide EITHER `leadId` (existing lead) OR `lead` (a
    /// new-lead body in the same shape the lead-create form posts, incl.
    /// `custom_fields`). Returns the created visit + its lead.
    func startVisit(leadId: String?, lead: [String: Any]?, latitude: Double?, longitude: Double?, purpose: String?) async throws -> MarketingVisitResult {
        var body: [String: Any] = [:]
        if let leadId, !leadId.isEmpty { body["lead_id"] = leadId }
        if let lead, !lead.isEmpty { body["lead"] = lead }
        if let latitude { body["latitude"] = latitude }
        if let longitude { body["longitude"] = longitude }
        if let purpose, !purpose.isEmpty { body["purpose"] = purpose }
        return try await postJSON("/api/v1/crm/marketing-visits/start", body: body)
    }

    /// End an in-progress visit. Optionally records end GPS, free-text
    /// outcome/notes, moves the lead's status, and sets a next follow-up.
    func endVisit(id: String, latitude: Double?, longitude: Double?, outcome: String?, notes: String?, nextStatus: String?, nextFollowupAt: String?) async throws -> MarketingVisitResult {
        var body: [String: Any] = [:]
        if let latitude { body["latitude"] = latitude }
        if let longitude { body["longitude"] = longitude }
        if let outcome, !outcome.isEmpty { body["outcome"] = outcome }
        if let notes, !notes.isEmpty { body["notes"] = notes }
        if let nextStatus, !nextStatus.isEmpty { body["next_status"] = nextStatus }
        if let nextFollowupAt, !nextFollowupAt.isEmpty { body["next_followup_at"] = nextFollowupAt }
        return try await postJSON("/api/v1/crm/marketing-visits/\(id)/end", body: body)
    }

    /// The signed-in rep's marketing visits (newest first). `status` filters
    /// to "planned" (in progress) or "completed" when set.
    func listMarketingVisits(mine: Bool = true, status: String? = nil) async throws -> [MarketingVisit] {
        var q: [String: String] = [:]
        if mine { q["mine"] = "true" }
        if let status, !status.isEmpty { q["status"] = status }
        return try await get("/api/v1/crm/marketing-visits", query: q)
    }

    /// The rep's currently-open visit, or nil. The endpoint returns the visit
    /// object OR a literal `null`, so we decode by hand (envelope-first, then
    /// raw) and map an un-decodable/null body to nil rather than throwing.
    func activeVisit() async throws -> MarketingVisit? {
        let req = try makeRequest(path: "/api/v1/crm/marketing-visits/active", method: "GET", body: nil)
        let data = try await fetchData(req)
        if let env = try? decoder.decode(APIEnvelope<MarketingVisit>.self, from: data), let v = env.data {
            return v
        }
        if let v = try? decoder.decode(MarketingVisit.self, from: data) {
            return v
        }
        return nil
    }

    // MARK: Contacts
    func listContacts(search: String? = nil) async throws -> [Contact] {
        var q: [String: String] = [:]
        if let search { q["q"] = search }
        return try await get("/api/v1/crm/contacts", query: q)
    }
    func getContact(id: String) async throws -> Contact { try await get("/api/v1/crm/contacts/\(id)") }
    func createContact(_ body: [String: Any]) async throws -> Contact {
        try await postJSON("/api/v1/crm/contacts", body: body)
    }
    func updateContact(id: String, body: [String: Any]) async throws -> Contact {
        try await sendJSON("/api/v1/crm/contacts/\(id)", method: "PATCH", body: body)
    }
    /// Soft-delete a contact (`DELETE /crm/contacts/:id` answers 204 with no body, so the response is not
    /// decoded). A refusal surfaces as `CRMServiceError.server` with the server's own text.
    func deleteContact(id: String) async throws {
        let req = try makeRequest(path: "/api/v1/crm/contacts/\(id)", method: "DELETE", body: nil)
        _ = try await fetchData(req)
    }
    func contactDeals(id: String) async throws -> [Deal] {
        try await get("/api/v1/crm/contacts/\(id)/deals")
    }
    func contactActivities(id: String) async throws -> [Activity] {
        try await get("/api/v1/crm/contacts/\(id)/activities")
    }

    // MARK: Accounts
    func listAccounts(search: String? = nil) async throws -> [CRMAccount] {
        var q: [String: String] = [:]
        if let search { q["q"] = search }
        return try await get("/api/v1/crm/accounts", query: q)
    }
    func getAccount(id: String) async throws -> CRMAccount { try await get("/api/v1/crm/accounts/\(id)") }
    /// Create an account. A 409 `{ code:"DUPLICATE_ACCOUNT", existing }` is surfaced as
    /// `CRMServiceError.duplicateAccount` (the form keeps open + links to the existing account) rather than a
    /// generic error, so this uses its own send path instead of the shared `postJSON`.
    func createAccount(_ body: [String: Any]) async throws -> CRMAccount {
        let data = body.isEmpty
            ? Data("{}".utf8)
            : try JSONSerialization.data(withJSONObject: body, options: [])
        let req = try makeRequest(path: "/api/v1/crm/accounts", method: "POST", body: data)
        return try await performAccountCreate(req)
    }

    /// Like `perform`, but a 409 duplicate is mapped to `CRMServiceError.duplicateAccount` before the generic
    /// error path, and the 401-refresh-and-replay behaviour is preserved.
    private func performAccountCreate(_ req: URLRequest, retryAfterRefresh: Bool = true) async throws -> CRMAccount {
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw CRMServiceError.badResponse(0) }
        if http.statusCode == 401, retryAfterRefresh {
            let refreshed = await KinematicRepository.shared.refreshAccessToken()
            if refreshed {
                var retry = req
                retry.setValue("Bearer \(Session.sharedToken)", forHTTPHeaderField: "Authorization")
                return try await performAccountCreate(retry, retryAfterRefresh: false)
            }
        }
        if http.statusCode == 409, let dup = AccountDuplicate.parse(data) {
            throw CRMServiceError.duplicateAccount(dup)
        }
        if !(200..<300).contains(http.statusCode) {
            if let env = try? decoder.decode(APIEnvelope<EmptyAck>.self, from: data),
               let msg = env.error ?? env.message {
                throw CRMServiceError.server(msg)
            }
            throw CRMServiceError.badResponse(http.statusCode)
        }
        if let env = try? decoder.decode(APIEnvelope<CRMAccount>.self, from: data), let payload = env.data {
            return payload
        }
        do { return try decoder.decode(CRMAccount.self, from: data) }
        catch { throw CRMServiceError.decodeFailed(String(describing: error)) }
    }

    func accountContacts(id: String) async throws -> [Contact] {
        try await get("/api/v1/crm/accounts/\(id)/contacts")
    }
    /// Leads whose `account_id` is this account (`GET /crm/accounts/:id/leads`). Backend #676.
    func accountLeads(id: String) async throws -> [Lead] {
        try await get("/api/v1/crm/accounts/\(id)/leads")
    }

    // MARK: - Visit bridge (plant visit → account/site/contacts/deals)

    /// Everything the app pre-fills from when a rep opens an existing company:
    /// the account + its plants/sites, contacts and open deals.
    func accountBundle(id: String) async throws -> AccountBundle {
        try await get("/api/v1/crm/accounts/\(id)/bundle")
    }

    /// Resolve (find-or-create, de-duped) customer + plant + people met and open
    /// a visit; returns the ids to stamp onto each product-form submission.
    /// Encoded via JSONEncoder (which omits nil optionals) so an id-only branch
    /// reuses an existing record and a fields branch find-or-creates it.
    func visitIntake(_ request: VisitIntakeRequest) async throws -> VisitIntakeResult {
        let data = try JSONEncoder().encode(request)
        let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        return try await postJSON("/api/v1/crm/visit-intake", body: dict)
    }
    // MARK: Account addresses (sites)
    func accountSites(id: String) async throws -> [AccountSite] {
        try await get("/api/v1/crm/accounts/\(id)/sites")
    }
    func createSite(_ body: [String: Any]) async throws -> AccountSite {
        try await postJSON("/api/v1/crm/sites", body: body)
    }
    func updateSite(id: String, body: [String: Any]) async throws -> AccountSite {
        try await sendJSON("/api/v1/crm/sites/\(id)", method: "PATCH", body: body)
    }
    func deleteSite(id: String) async throws {
        let _: EmptyAck = try await delete("/api/v1/crm/sites/\(id)")
    }
    func accountDeals(id: String) async throws -> [Deal] {
        try await get("/api/v1/crm/accounts/\(id)/deals")
    }
    func accountActivities(id: String) async throws -> [Activity] {
        try await get("/api/v1/crm/accounts/\(id)/activities")
    }

    // MARK: Deals
    func listDeals(pipelineId: String? = nil, status: String? = nil, from: String? = nil, to: String? = nil) async throws -> [Deal] {
        var q: [String: String] = [:]
        if let pipelineId { q["pipeline_id"] = pipelineId }
        if let status { q["status"] = status }
        if let from { q["from"] = from }
        if let to { q["to"] = to }
        return try await get("/api/v1/crm/deals", query: q)
    }
    func getDeal(id: String) async throws -> Deal { try await get("/api/v1/crm/deals/\(id)") }
    /// What was spent on this deal (expense claims linked to it) — connected-B2B only.
    func dealExpenses(id: String) async throws -> ExpenseRollup { try await get("/api/v1/crm/deals/\(id)/expenses") }
    func createDeal(_ body: [String: Any]) async throws -> Deal {
        try await postJSON("/api/v1/crm/deals", body: body)
    }
    /// Update one deal line (connected-B2B): `make_id`, `brand_id`, `funnel_ref`, `order_value`. A null clears
    /// the value. The reply is not read: on any 2xx the change is saved, so callers re-fetch the lines.
    func updateLineItem(id: String, body: [String: Any]) async throws {
        let _: EmptyAck = try await sendJSON("/api/v1/crm/line-items/\(id)", method: "PATCH", body: body)
    }
    func moveDealStage(id: String, stageId: String) async throws -> Deal {
        try await postJSON("/api/v1/crm/deals/\(id)/move-stage", body: ["stage_id": stageId])
    }
    /// Close a deal as won. `amount` is the closed (realised) amount — when
    /// omitted the backend computes it from closed quantities / falls back
    /// to the deal amount. On a partial close (won < deal amount) pass
    /// `createBalanceDeal: true` to have the backend spin up an open
    /// "<name> (Balance)" deal for the remainder.
    func winDeal(id: String, amount: Double? = nil, reason: String? = nil, createBalanceDeal: Bool? = nil) async throws -> Deal {
        var body: [String: Any] = [:]
        if let amount { body["amount"] = amount }
        if let reason, !reason.isEmpty { body["reason"] = reason }
        if let createBalanceDeal { body["create_balance_deal"] = createBalanceDeal }
        return try await postJSON("/api/v1/crm/deals/\(id)/win", body: body)
    }
    func loseDeal(id: String, reason: String) async throws -> Deal {
        try await postJSON("/api/v1/crm/deals/\(id)/lose", body: ["reason": reason])
    }
    func setWinProbability(id: String, probability: Double) async throws -> Deal {
        try await postJSON("/api/v1/crm/deals/\(id)/win-probability", body: ["probability": probability])
    }
    func setNextAction(id: String, label: String, dueAt: String?) async throws -> Deal {
        var body: [String: Any] = ["label": label]
        if let dueAt { body["due_at"] = dueAt }
        return try await postJSON("/api/v1/crm/deals/\(id)/next-action", body: body)
    }
    /// Audit trail for a deal — stage transitions, amount edits, and
    /// create/update events. Returns up to 50 rows (newest first) so the
    /// History section on DealDetailView stays responsive even on
    /// long-lived deals.
    func dealHistory(dealId: String) async throws -> [DealHistoryEvent] {
        try await get("/api/v1/crm/deals/\(dealId)/history")
    }

    // MARK: Pipelines / Stages
    func listPipelines() async throws -> [Pipeline] { try await get("/api/v1/crm/pipelines") }
    func listStages(pipelineId: String) async throws -> [Stage] {
        try await get("/api/v1/crm/stages", query: ["pipeline_id": pipelineId])
    }

    // MARK: Activities / Notes / Tasks
    /// Upcoming/overdue activities for the NotificationBell.
    /// `from`/`to` are ISO-8601 timestamps; defaults match dashboard (±7 days).
    func activitiesCalendar(from: String? = nil, to: String? = nil) async throws -> [Activity] {
        var q: [String: String] = [:]
        if let from { q["from"] = from }
        if let to { q["to"] = to }
        return try await get("/api/v1/crm/activities/calendar", query: q)
    }

    func listActivities(dealId: String? = nil, leadId: String? = nil, ownerId: String? = nil, accountId: String? = nil, city: String? = nil, state: String? = nil, from: String? = nil, to: String? = nil) async throws -> [Activity] {
        // `owner_id` matches owner OR assignee OR co-assignee, `account_id` the account or any of its leads.
        let q = ActivityQuery.params(
            dealId: dealId, leadId: leadId, ownerId: ownerId, accountId: accountId,
            city: city, state: state, from: from, to: to
        )
        return try await get("/api/v1/crm/activities", query: q)
    }
    /// The org's activity types — built-ins (`builtin:<slug>`) plus custom ones from Settings. nil on any failure
    /// (the caller keeps its built-in fallback).
    func listActivityTypes() async -> [ActivityTypeDef]? {
        try? await get("/api/v1/crm/activity-types")
    }
    func createActivity(_ body: [String: Any]) async throws -> Activity {
        try await postJSON("/api/v1/crm/activities", body: body)
    }
    /// Head-count of the signed-in user's activities of `type` within an ISO
    /// window — reads the `total` of `/api/v1/crm/activities/summary` (which the
    /// backend auto owner-scopes). Used by the telecaller Targets tab's "Calls
    /// this month" tile. Best-effort: any failure reads as 0 so the tile never
    /// blocks the screen. Not city-aware, so the global picker is never appended.
    func activityCount(type: String, from: String, to: String) async -> Int {
        struct SummaryData: Codable { let total: Int? }
        let q = ["type": type, "from": from, "to": to]
        let s: SummaryData? = try? await get("/api/v1/crm/activities/summary", query: q)
        return s?.total ?? 0
    }
    /// Update an existing activity (used by the auto-log-then-edit path on
    /// the call button: tap dials + creates a minimal activity, composer
    /// opens to optionally add notes/duration, save PATCHes the same row).
    func updateActivity(id: String, body: [String: Any]) async throws -> Activity {
        try await sendJSON("/api/v1/crm/activities/\(id)", method: "PATCH", body: body)
    }
    /// "Mark complete" / "Reopen" on an activity card. Complete sends
    /// `status=completed` + `completed_at=<now>`; reopen sends `status=open` +
    /// an explicit `completed_at: null` (see `ActivityCompletion.body`) — the
    /// body goes through `sendJSON`'s `JSONSerialization`, so the `NSNull`
    /// reaches the server as a real JSON null. The backend enforces row access
    /// (assignee / owner / manager); its message is thrown as
    /// `CRMServiceError.server` so callers can show `error.localizedDescription`.
    /// The PATCH response is not enriched with lead/contact/deal names — merge it
    /// with `Activity.applyingCompletion(from:)` / `[Activity].applyCompletion(_:)`
    /// rather than swapping the row.
    func setActivityCompleted(id: String, completed: Bool) async throws -> Activity {
        try await updateActivity(id: id, body: ActivityCompletion.body(completed: completed, now: Date()))
    }
    /// Soft-delete an activity. Used by the long-press → Delete flow
    /// on the activities timeline. Backend handles the deleted_at
    /// stamp; we just need to remove the row from the local cache
    /// after the call returns.
    func deleteActivity(id: String) async throws {
        let _: EmptyAck = try await delete("/api/v1/crm/activities/\(id)")
    }
    func listNotes(leadId: String? = nil, dealId: String? = nil) async throws -> [CRMNote] {
        var q: [String: String] = [:]
        if let leadId { q["lead_id"] = leadId }
        if let dealId { q["deal_id"] = dealId }
        return try await get("/api/v1/crm/notes", query: q)
    }
    func createNote(_ body: [String: Any]) async throws -> CRMNote {
        try await postJSON("/api/v1/crm/notes", body: body)
    }
    func listTasks(status: String? = nil) async throws -> [CRMTask] {
        var q: [String: String] = [:]
        if let status { q["status"] = status }
        return try await get("/api/v1/crm/tasks", query: q)
    }
    func createTask(_ body: [String: Any]) async throws -> CRMTask {
        try await postJSON("/api/v1/crm/tasks", body: body)
    }
    func completeTask(id: String) async throws -> CRMTask {
        try await sendJSON("/api/v1/crm/tasks/\(id)", method: "PATCH", body: ["status": "done"])
    }
    /// Flip a task between done and open. Backend stamps completed_at when
    /// status flips to 'done'.
    func setTaskStatus(id: String, status: String) async throws -> CRMTask {
        try await sendJSON("/api/v1/crm/tasks/\(id)", method: "PATCH", body: ["status": status])
    }

    // MARK: My Tasks (the caller's own assigned tasks + who assigned each)
    /// `GET /api/v1/crm/my-tasks` — only the signed-in user's own tasks
    /// (default view = actionable: open/upcoming). Unlike the activities list
    /// this denormalises `assigned_by` / `assigned_by_name`, so the screen can
    /// show "Assigned by …". Decodes `data` + `pagination` from the envelope
    /// (via `fetchData`, like `listLeadsPage`, so the page meta survives). All
    /// params optional; the query is built by the test-covered
    /// `MyTasksLogic.queryParams`.
    func myTasks(status: String? = nil, overdue: Bool = false,
                 from: String? = nil, to: String? = nil,
                 page: Int? = nil, limit: Int? = nil) async throws -> (tasks: [MyTask], pagination: PageMeta?) {
        let q = MyTasksLogic.queryParams(status: status, overdue: overdue, from: from, to: to, page: page, limit: limit)
        let req = try makeRequest(path: "/api/v1/crm/my-tasks", method: "GET", body: nil, query: q)
        let data = try await fetchData(req)
        let env = try decoder.decode(APIEnvelope<[MyTask]>.self, from: data)
        return (env.data ?? [], env.pagination)
    }

    // MARK: Email
    func listEmailTemplates() async throws -> [EmailTemplate] {
        try await get("/api/v1/crm/email-templates")
    }
    func sendEmail(_ body: [String: Any]) async throws -> EmailLog {
        try await postJSON("/api/v1/crm/emails", body: body)
    }
    func listEmails(leadId: String? = nil, dealId: String? = nil) async throws -> [EmailLog] {
        var q: [String: String] = [:]
        if let leadId { q["lead_id"] = leadId }
        if let dealId { q["deal_id"] = dealId }
        return try await get("/api/v1/crm/emails", query: q)
    }

    // MARK: Assignment / Territories / Custom Fields (read-mostly)
    func listAssignmentRules() async throws -> [AssignmentRule] {
        try await get("/api/v1/crm/assignment-rules")
    }

    // MARK: Import
    func importPreview(rows: [[String: Any]], entity: String) async throws -> [String: AnyCodable] {
        try await postJSON("/api/v1/crm/import/preview", body: ["entity": entity, "rows": rows])
    }
    func importCommit(jobId: String) async throws -> [String: AnyCodable] {
        try await postJSON("/api/v1/crm/import/commit", body: ["job_id": jobId])
    }
    func importJob(id: String) async throws -> [String: AnyCodable] {
        try await get("/api/v1/crm/import/jobs/\(id)")
    }

    // MARK: Multi-tenant client picker (org-level admins only)
    /// Lists the clients an org-level admin can scope into, mirroring the web
    /// `GET /api/v1/misc/clients` used by `ClientSelect`. Client-pinned users
    /// never call this — their scope is fixed by the JWT `client_id` claim.
    func listClients() async throws -> [CRMClientOption] {
        try await get("/api/v1/misc/clients")
    }

    // MARK: Targets
    /// The signed-in FE's daily lead target + today's achievement. Best-effort —
    /// returns nil when no target is set or the call fails.
    func myTarget() async -> CRMTarget? {
        try? await get("/api/v1/crm/targets/me")
    }

    /// Manager: org hierarchy tiers (Consumer Champion, Area Sales Officer, …).
    func listHierarchyLevels() async -> [CRMHierarchyLevel] {
        (try? await get("/api/v1/crm/targets/levels")) ?? []
    }
    /// Manager: currently configured per-level targets + fallback default.
    func listTargetsAdmin() async -> CRMTargetsAdmin? {
        try? await get("/api/v1/crm/targets")
    }
    /// Manager: set the daily target for everyone at a hierarchy level.
    @discardableResult
    func setLevelTarget(levelId: String, value: Int) async -> Bool {
        struct Ack: Codable { let id: String? }
        let r: Ack? = try? await sendJSON("/api/v1/crm/targets", method: "PUT",
                                          body: ["hierarchy_level_id": levelId, "target_value": value])
        return r != nil
    }

    /// Active custom-field definitions for all entities (best-effort).
    /// The form filters by entity + the caller's org role.
    func listCustomFields() async -> [CRMCustomFieldDef] {
        (try? await get("/api/v1/crm/custom-fields")) ?? []
    }
    /// Searches an admin-configured lookup target table. Used by the
    /// lookup-typed custom field picker so every target — not just
    /// crm_products — populates a real dropdown. `filter` should be a
    /// JSON-encoded list of clauses (`[{ field, op, value }]`) the admin
    /// attached to the field def.
    /// `ids` resolves specific rows (comma-joined UUIDs) in one call —
    /// used by the lead share card to turn stored lookup UUIDs into labels.
    func lookupSearch(target: String, q: String? = nil, filter: String? = nil, ids: [String]? = nil) async -> [CRMLookupOption] {
        var qs: [String: String] = ["target": target]
        if let q, !q.isEmpty { qs["q"] = q }
        if let filter, !filter.isEmpty { qs["filter"] = filter }
        if let ids, !ids.isEmpty { qs["ids"] = ids.joined(separator: ",") }
        return (try? await get("/api/v1/crm/lookup/search", query: qs)) ?? []
    }
    /// Google Places address autocomplete via the backend proxy. Empty on
    /// failure / no key configured server-side.
    func placesAutocomplete(_ q: String) async -> [CRMPlacePrediction] {
        (try? await get("/api/v1/crm/places/autocomplete", query: ["q": q])) ?? []
    }
    /// Resolve a picked place id to address parts + coordinates.
    func placeDetails(_ placeId: String) async -> CRMPlaceDetail? {
        try? await get("/api/v1/crm/places/details", query: ["place_id": placeId])
    }

    /// The signed-in user's org role id (from /auth/me), used to filter which
    /// custom fields they see. nil when the user has no role / call fails.
    func myOrgRoleId() async -> String? {
        struct Me: Codable { let orgRoleId: String?; enum CodingKeys: String, CodingKey { case orgRoleId = "org_role_id" } }
        let me: Me? = try? await get("/api/v1/auth/me")
        return me?.orgRoleId
    }

    // MARK: - Custom Objects (user-defined record types)
    func listCustomObjects() async throws -> [CRMCustomObject] {
        try await get("/api/v1/crm/custom-objects")
    }
    func getCustomObject(key: String) async throws -> CRMCustomObject {
        try await get("/api/v1/crm/custom-objects/\(key)")
    }
    func listCustomRecords(objectKey: String, search: String? = nil) async throws -> [CRMCustomRecord] {
        var q: [String: String] = ["limit": "100"]
        if let search, !search.isEmpty { q["q"] = search }
        let page: CRMCustomRecordsPage = try await get("/api/v1/crm/custom-objects/\(objectKey)/records", query: q)
        return page.rows ?? []
    }
    func createCustomRecord(objectKey: String, body: [String: Any]) async throws -> CRMCustomRecord {
        try await postJSON("/api/v1/crm/custom-objects/\(objectKey)/records", body: body)
    }
    func updateCustomRecord(objectKey: String, id: String, body: [String: Any]) async throws -> CRMCustomRecord {
        try await sendJSON("/api/v1/crm/custom-objects/\(objectKey)/records/\(id)", method: "PATCH", body: body)
    }
    func deleteCustomRecord(objectKey: String, id: String) async throws {
        let _: EmptyAck = try await delete("/api/v1/crm/custom-objects/\(objectKey)/records/\(id)")
    }

    /// Manager: leaderboard for the chosen window (today | week | month).
    func leaderboard(period: String) async -> CRMLeaderboard? {
        try? await get("/api/v1/crm/targets/leaderboard", query: ["period": period])
    }
    /// Manager: one salesperson's SALES-target drill-down for an IST month
    /// (default: current). Target / achieved / pending, contributing customers,
    /// daily & weekly progress, and 6-month target-vs-achieved history.
    /// Manager-gated server-side — a non-manager gets 403 (thrown).
    func salespersonTarget(userId: String, month: String? = nil) async throws -> SalespersonTargetDetail {
        var q: [String: String] = [:]
        if let month, !month.isEmpty { q["month"] = month }
        return try await get("/api/v1/crm/targets/salesperson/\(userId)", query: q)
    }
    /// Manager: the hierarchy role the leaderboard is scoped to (nil = all).
    func getLeaderboardRole() async -> String? {
        struct R: Codable { let roleId: String?; enum CodingKeys: String, CodingKey { case roleId = "role_id" } }
        let r: R? = try? await get("/api/v1/crm/targets/leaderboard-role")
        return r?.roleId
    }
    /// Manager: set the leaderboard's hierarchy role (nil clears it).
    @discardableResult
    func setLeaderboardRole(_ roleId: String?) async -> Bool {
        struct Ack: Codable { let roleId: String?; enum CodingKeys: String, CodingKey { case roleId = "role_id" } }
        let r: Ack? = try? await sendJSON("/api/v1/crm/targets/leaderboard-role", method: "PUT",
                                          body: ["role_id": roleId ?? NSNull()])
        return r != nil
    }

    // MARK: Analytics
    /// Admin-curated activity subject presets. GET is open to every
    /// CRM user so the picker renders on the activity compose screen.
    /// Returns the names only (already sorted by position on the
    /// backend, so "Meeting" lands first).
    func listActivitySubjects() async -> [String] {
        // Codable (Encodable + Decodable) because the project's
        // generic `get<T: Codable>` requires both — even though we
        // only ever decode the response, the constraint enforces it.
        struct SubjectRow: Codable { let name: String; let is_active: Bool? }
        struct Wrap: Codable { let success: Bool?; let data: [SubjectRow]? }
        do {
            let r: Wrap = try await get("/api/v1/crm/activity-subjects")
            return (r.data ?? [])
                .filter { ($0.is_active ?? true) }
                .map(\.name)
        } catch {
            return []
        }
    }

    /// Wire-shape of `/api/v1/crm/analytics/widget-summary`. Kept local
    /// to the service because only the home-screen widget refresh
    /// consumes it; everywhere else uses CRMAnalyticsSummary.
    struct CRMWidgetSummary: Codable {
        let total_leads: Int?
        let total_conversions: Int?
        let conversion_rate: Double?
        let leads_today: Int?
        let leads_week: Int?
        let trend_7d: [Int]?
        let open_deals: Int?
        let won_deals_30d: Int?
        let open_deal_value: Double?
        let refreshed_at: String?
    }

    /// Fetch the widget snapshot and push it into the App Group cache
    /// so the WidgetKit timeline provider repaints with fresh data.
    /// Best-effort; silent on failure (the widget falls back to its
    /// previous cached snapshot until the next call lands).
    ///
    /// Writes the JSON payload directly to the App Group UserDefaults
    /// using the same key + schema the widget extension's
    /// KinematicSharedCache.read() consumes. Inlined here (instead of
    /// calling KinematicSharedCache.write from the widget bundle) so
    /// the host target doesn't need shared target membership on that
    /// type — the App Group is the only contract the two ends share.
    func refreshWidgetCache() async {
        guard !Session.sharedToken.isEmpty else { return }
        do {
            let s: CRMWidgetSummary = try await get("/api/v1/crm/analytics/widget-summary")
            let payload: [String: Any] = [
                "total_leads":       s.total_leads ?? 0,
                "total_conversions": s.total_conversions ?? 0,
                "conversion_rate":   s.conversion_rate ?? 0,
                "leads_today":       s.leads_today ?? 0,
                "leads_week":        s.leads_week ?? 0,
                "trend_7d":          s.trend_7d ?? Array(repeating: 0, count: 7),
                "open_deals":        s.open_deals ?? 0,
                "won_deals_30d":     s.won_deals_30d ?? 0,
                "open_deal_value":   s.open_deal_value ?? 0,
                "refreshed_at":      Date().timeIntervalSince1970,
            ]
            guard let data = try? JSONSerialization.data(withJSONObject: payload),
                  let store = UserDefaults(suiteName: "group.com.shaggywize63.kinematic") else {
                return
            }
            store.set(data, forKey: "kinematic_widget_summary_v1")
            // Force the widget timeline to repaint immediately instead
            // of waiting for the 30-minute refresh policy.
            #if canImport(WidgetKit)
            WidgetCenter.shared.reloadAllTimelines()
            #endif
        } catch {
            // Best-effort — leave the previous cached snapshot in place.
        }
    }

    // MARK: - Lead & Field-Force widget caches

    private static let widgetAppGroup = "group.com.shaggywize63.kinematic"

    private func writeWidgetPayload(_ payload: [String: Any], key: String) {
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let store = UserDefaults(suiteName: CRMService.widgetAppGroup) else { return }
        store.set(data, forKey: key)
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }

    /// Wire-shape of `/api/v1/crm/widgets/lead-summary`.
    private struct CRMLeadWidgetSummary: Codable {
        struct Recent: Codable { let id: String?; let name: String?; let status: String? }
        let new_count: Int?
        let open_count: Int?
        let followups_due_today: Int?
        let recent: [Recent]?
    }

    /// Refresh the "Leads" widget's App Group cache. Best-effort; silent on
    /// failure so the widget keeps its previous snapshot.
    func refreshLeadWidgetCache() async {
        guard !Session.sharedToken.isEmpty else { return }
        do {
            let s: CRMLeadWidgetSummary = try await get("/api/v1/crm/widgets/lead-summary")
            let recent = (s.recent ?? []).prefix(5).map { r -> [String: Any] in
                ["id": r.id ?? "", "name": r.name ?? "Lead", "status": r.status ?? ""]
            }
            writeWidgetPayload([
                "new_count":            s.new_count ?? 0,
                "open_count":           s.open_count ?? 0,
                "followups_due_today":  s.followups_due_today ?? 0,
                "recent":               Array(recent),
                "refreshed_at":         Date().timeIntervalSince1970,
            ], key: "kinematic_widget_lead_v1")
        } catch {
            // Best-effort.
        }
    }

    private struct MobileHomePayload: Codable {
        struct Today: Codable { let status: String?; let checkin_at: String?; let working_minutes: Int? }
        struct Outlet: Codable { let status: String? }
        struct Plan: Codable { let outlets: [Outlet]? }
        let today: Today?
        let routePlan: [Plan]?
    }
    private struct MiscDashboardSummary: Codable {
        let executives_checked_in: Int?
        let executives_active: Int?
        let total_tff: Int?
        let active_sos_alerts: Int?
    }

    /// Refresh the "Field Force" widget cache. Fetches the FE "my day" view
    /// (mobile-home) for every user and additionally the manager team snapshot
    /// (misc/dashboard-summary) — the latter is role-gated, so a 403 for a
    /// plain FE is caught and the widget simply stays in FE mode. Best-effort.
    func refreshFieldForceWidgetCache() async {
        guard !Session.sharedToken.isEmpty else { return }
        var payload: [String: Any] = ["is_manager": false, "refreshed_at": Date().timeIntervalSince1970]

        // FE "my day"
        if let home: MobileHomePayload = try? await get("/api/v1/analytics/mobile-home") {
            let outlets = home.routePlan?.first?.outlets ?? []
            let visited = outlets.filter { ["visited", "completed", "done"].contains(($0.status ?? "").lowercased()) }.count
            let checkedIn = (home.today?.checkin_at?.isEmpty == false)
                || (home.today?.status ?? "").lowercased().contains("check")
            payload["checked_in"]      = checkedIn
            payload["working_minutes"] = home.today?.working_minutes ?? 0
            payload["visited"]         = visited
            payload["planned"]         = outlets.count
        }

        // Manager team snapshot (role-gated — ignored for plain FEs).
        if let team: MiscDashboardSummary = try? await get("/api/v1/misc/dashboard-summary") {
            payload["is_manager"]      = true
            payload["team_checked_in"] = team.executives_checked_in ?? 0
            payload["team_active"]     = team.executives_active ?? 0
            payload["team_tff"]        = team.total_tff ?? 0
            payload["sos_alerts"]      = team.active_sos_alerts ?? 0
        }

        writeWidgetPayload(payload, key: "kinematic_widget_ff_v1")
    }

    /// Refresh EVERY home-screen widget cache (CRM summary, Leads, Field Force)
    /// in one call. Previously these were only refreshed from the CRM analytics
    /// dashboard's view model, so the widgets stayed on their empty/zero state
    /// until the user happened to open that one screen — and a field executive
    /// who never opens the manager dashboard would never see any values. Call
    /// this from app lifecycle points (cold launch, login, foreground) so the
    /// widgets populate regardless of which screen is open. Best-effort: each
    /// writer self-guards on the auth token and is silent on failure. The three
    /// fetches run concurrently.
    func refreshHomeWidgets() async {
        guard !Session.sharedToken.isEmpty else { return }
        async let summary: Void = refreshWidgetCache()
        async let leads: Void = refreshLeadWidgetCache()
        async let fieldForce: Void = refreshFieldForceWidgetCache()
        _ = await (summary, leads, fieldForce)
    }

    func dashboardSummary(from: String? = nil, to: String? = nil) async throws -> CRMAnalyticsSummary {
        var q: [String: String] = [:]
        if let from { q["from"] = from }
        if let to { q["to"] = to }
        // Attach the global city picker so the Champion KPI tiles narrow
        // to the picked region — backend's analyticsScope reads ?city=
        // and intersects it with the caller's assigned set.
        if let c = CRMLocationStore.shared.city, !c.isEmpty { q["city"] = c }
        return try await get("/api/v1/crm/analytics/dashboard-summary", query: q)
    }
    func funnel(pipelineId: String? = nil, from: String? = nil, to: String? = nil) async throws -> [FunnelStageMetric] {
        var q: [String: String] = [:]
        if let pipelineId { q["pipeline_id"] = pipelineId }
        if let from { q["from"] = from }
        if let to { q["to"] = to }
        return try await get("/api/v1/crm/analytics/funnel", query: q)
    }
    func winRate(period: String = "month", from: String? = nil, to: String? = nil) async throws -> [WinRateBucket] {
        var q: [String: String] = ["period": period]
        if let from { q["from"] = from }
        if let to { q["to"] = to }
        return try await get("/api/v1/crm/analytics/win-rate", query: q)
    }
    func forecast(from: String? = nil, to: String? = nil) async throws -> [ForecastPoint] {
        var q: [String: String] = [:]
        if let from { q["from"] = from }
        if let to { q["to"] = to }
        return try await get("/api/v1/crm/analytics/forecast", query: q)
    }

    // MARK: AI shortcuts (other than chat — chat lives in AIChatService)
    func aiScoreLead(id: String) async throws -> LeadScore {
        try await postJSON("/api/v1/crm/ai/score-lead/\(id)", body: [:])
    }
    func aiNextBestAction(dealId: String) async throws -> NextBestAction {
        try await postJSON("/api/v1/crm/ai/next-best-action/\(dealId)", body: [:])
    }
    /// Lead-scoped NBA — works for any lead, converted or not. Decodes into the
    /// same NextBestAction model (the lead payload mirrors the deal one:
    /// action / reason / priority / suggested_when / methodology).
    func aiNextBestActionLead(leadId: String) async throws -> NextBestAction {
        try await postJSON("/api/v1/crm/ai/next-best-action/lead/\(leadId)", body: [:])
    }
    func aiWinProbability(dealId: String) async throws -> WinProbability {
        try await postJSON("/api/v1/crm/ai/win-probability/\(dealId)", body: [:])
    }
    func aiDraftReply(leadId: String?, dealId: String?, contextNote: String?) async throws -> AIDraftReplyResponse {
        var body: [String: Any] = [:]
        if let leadId { body["lead_id"] = leadId }
        if let dealId { body["deal_id"] = dealId }
        if let contextNote { body["context"] = contextNote }
        return try await postJSON("/api/v1/crm/ai/draft-reply", body: body)
    }
    /// "Fill with voice" — send a dictated transcript, get back structured lead
    /// fields to pre-fill the create form. Single-shot Haiku helper; does not
    /// consume the KINI chat quota.
    func extractLead(transcript: String, isB2C: Bool) async throws -> ExtractedLead {
        try await postJSON("/api/v1/crm/ai/extract-lead", body: ["transcript": transcript, "is_b2c": isB2C])
    }
    /// "Fill with voice" / "Smart Fill" for Log Activity — send a dictated or
    /// pasted transcript, get back structured activity fields to pre-fill the
    /// compose form. Same single-shot Haiku helper shape as `extractLead`;
    /// degrades to a heuristic guess server-side rather than ever failing hard.
    func extractActivity(transcript: String) async throws -> ExtractedActivity {
        try await postJSON("/api/v1/crm/ai/extract-activity", body: ["transcript": transcript])
    }
    /// Deterministic "what should I do next" worklist for the Tasks screen —
    /// overdue-ness, hot-lead score, deal value, explicit priority. No AI
    /// call, so it never fails to degrade; `team: true` asks for the whole
    /// team's worklist instead of just the signed-in user's (admin-only UI).
    func activitiesNextBest(team: Bool = false, limit: Int = 5) async throws -> [RankedActivity] {
        try await get("/api/v1/crm/activities/next-best", query: ["team": team ? "true" : "false", "limit": "\(limit)"])
    }

    // MARK: - Media signing (private-bucket images → short-lived signed URLs)

    /// Response of `GET /api/v1/media/sign`. Backend ships `{ url, expiresIn }`.
    struct SignedMediaResponse: Codable {
        let url: String
        let expiresIn: Int?
    }

    /// Exchange a stored private-bucket object URL (attendance selfie, form
    /// photo, avatar, …) for a short-lived signed URL so the buckets can stay
    /// PRIVATE — SECURITY_AUDIT_2026-07.md PR-1. Reuses the authenticated
    /// request path, so it inherits the Bearer token, tenant headers and the
    /// 401-refresh-and-replay behaviour for free.
    func signMediaURL(_ storedURL: String) async throws -> String {
        let resp: SignedMediaResponse = try await get("/api/v1/media/sign",
                                                       query: ["url": storedURL])
        return resp.url
    }

    // MARK: Internals

    private var authToken: String? {
        let token = Session.sharedToken
        if !token.isEmpty { return token }
        let raw = UserDefaults.standard.string(forKey: "auth_token") ?? ""
        return raw.isEmpty ? nil : raw
    }

    private var orgId: String? { Session.currentUser?.orgId }

    private func get<T: Codable>(_ path: String, query: [String: String] = [:]) async throws -> T {
        let req = try makeRequest(path: path, method: "GET", body: nil, query: query)
        return try await perform(req)
    }

    /// Whitelist of API surfaces that honour `?city=` on the backend.
    /// Matches the dashboard's `CITY_AWARE_CRM_PREFIXES` in api.ts so
    /// every report consistently narrows when the picker changes.
    static func isCityAwareAnalyticsPath(_ path: String) -> Bool {
        return path.hasPrefix("/api/v1/crm/analytics")
            || path.hasPrefix("/api/v1/crm/dashboard")
            || path.hasPrefix("/api/v1/crm/lead-analytics")
            || path.hasPrefix("/api/v1/crm/reports")
            || path == "/api/v1/crm/leaderboard"
            // The lead-count targets narrow by city; the rupee targets and one
            // salesperson's month-scoped drill-down are per-person figures and do not.
            || (path.hasPrefix("/api/v1/crm/targets")
                && !RupeeTargets.isRupeeTargetsPath(path)
                && !path.hasPrefix("/api/v1/crm/targets/salesperson"))
    }

    // MARK: - Consent (DPDP §5/§6 — crm_consents ledger)

    /// A row of the `crm_consents` ledger for one subject (lead or contact).
    /// Defensive decode (see `getConsent`) — every field but `id` is optional
    /// so an unexpected shape never drops the whole response.
    struct CRMConsentRecord: Codable, Identifiable {
        let id: String
        let consented: Bool?
        let method: String?
        let noticeVersion: String?
        let withdrawnAt: String?
        let createdAt: String?

        enum CodingKeys: String, CodingKey {
            case id, consented, method
            case noticeVersion = "notice_version"
            case withdrawnAt = "withdrawn_at"
            case createdAt = "created_at"
        }
    }

    /// GET /api/v1/crm/consent?subject_type=&subject_id= — every consent record
    /// recorded for this lead/contact (purpose `lead_pii`), newest first if the
    /// backend orders them that way. Tries an array payload first (the normal
    /// shape — a subject can be consented, withdrawn and re-consented over
    /// time) and falls back to a single object so one unexpected shape doesn't
    /// read as "no consent on record".
    func getConsent(subjectType: String, subjectId: String) async throws -> [CRMConsentRecord] {
        let req = try makeRequest(path: "/api/v1/crm/consent", method: "GET", body: nil,
                                   query: ["subject_type": subjectType, "subject_id": subjectId])
        let data = try await fetchData(req)
        if let env = try? decoder.decode(APIEnvelope<[CRMConsentRecord]>.self, from: data), let rows = env.data {
            return rows
        }
        if let env = try? decoder.decode(APIEnvelope<CRMConsentRecord>.self, from: data), let row = env.data {
            return [row]
        }
        return []
    }

    /// POST /api/v1/crm/consent/withdraw { id } — withdraws one consent record.
    func withdrawConsent(id: String) async throws {
        let _: EmptyAck = try await sendJSON("/api/v1/crm/consent/withdraw", method: "POST", body: ["id": id])
    }

    // MARK: - Lead Updates (Recent Updates timeline)

    func listLeadUpdates(leadId: String) async throws -> [LeadUpdate] {
        try await get("/api/v1/crm/leads/\(leadId)/updates", query: ["limit": "50"])
    }

    @discardableResult
    func addLeadUpdate(leadId: String, body: String) async throws -> LeadUpdate {
        try await postJSON("/api/v1/crm/leads/\(leadId)/updates", body: ["body": body])
    }

    /// Edit an existing update's body. Backend is author-only (non-author
    /// gets 403). Returns the refreshed row so the caller can swap it into
    /// the in-memory timeline.
    @discardableResult
    func editLeadUpdate(leadId: String, updateId: String, body: String) async throws -> LeadUpdate {
        try await sendJSON("/api/v1/crm/leads/\(leadId)/updates/\(updateId)", method: "PATCH", body: ["body": body])
    }

    /// Delete an update. Backend allows the author or an admin (else 403).
    /// The `{ deleted: true }` payload is discarded — callers just remove
    /// the row from the local timeline on success.
    func deleteLeadUpdate(leadId: String, updateId: String) async throws {
        let _: EmptyAck = try await delete("/api/v1/crm/leads/\(leadId)/updates/\(updateId)")
    }

    // MARK: - Account Updates (Spark & Ray "Recent updates" on an account)
    // Backend: /crm/accounts/:id/updates — Spark accounts only. Newest first;
    // each row can name one of the account's contacts.

    func listAccountUpdates(accountId: String) async throws -> [AccountUpdate] {
        try await get("/api/v1/crm/accounts/\(accountId)/updates")
    }

    /// Post a note on an account. `contactId` (optional) must be a contact of the
    /// account — the backend rejects anything else with a readable message.
    @discardableResult
    func addAccountUpdate(accountId: String, body: String, contactId: String? = nil) async throws -> AccountUpdate {
        var payload: [String: Any] = ["body": body]
        if let contactId, !contactId.isEmpty { payload["contact_id"] = contactId }
        return try await postJSON("/api/v1/crm/accounts/\(accountId)/updates", body: payload)
    }

    /// Delete a note. Backend allows the author or an admin (else 403).
    func deleteAccountUpdate(accountId: String, updateId: String) async throws {
        let _: EmptyAck = try await delete("/api/v1/crm/accounts/\(accountId)/updates/\(updateId)")
    }

    // MARK: - Spark activity extras (assignees / products / form serial)

    /// Create an activity carrying the Spark extras (`assignee_ids`, `product_ids`,
    /// `form_serial`). A bad serial comes back as a thrown `CRMServiceError.server`
    /// with the backend's readable message.
    func createActivity(_ body: [String: Any], spark: SparkActivityExtras) async throws -> Activity {
        var merged = body
        spark.apply(to: &merged)
        return try await createActivity(merged)
    }

    /// PATCH an activity with the Spark extras. Pass `previous` (the values it had
    /// before editing) so only changed extras are sent.
    func updateActivity(id: String, body: [String: Any], spark: SparkActivityExtras, previous: SparkActivityExtras?) async throws -> Activity {
        var merged = body
        spark.apply(to: &merged, previous: previous)
        return try await updateActivity(id: id, body: merged)
    }

    /// ✨ Suggest — asks KINI to read a draft Update and propose the next CRM
    /// action (an activity to log, a follow-up to draft, quick next steps).
    /// Lightweight single-shot helper that does NOT touch the monthly KINI
    /// chat quota. Returns an `UpdateSuggestion` whose three slots may each be
    /// nil/empty when there's nothing useful to suggest.
    func suggestFromUpdate(leadId: String, draft: String) async throws -> UpdateSuggestion {
        try await postJSON(
            "/api/v1/crm/ai/suggest-from-update",
            body: ["lead_id": leadId, "draft": draft]
        )
    }

    // MARK: - Lead Analytics layout (per-user, synced with web)

    struct AnalyticsLayoutWidget: Codable {
        let id: String
        let widget_type: String
        let chart_type: String?
    }
    private struct AnalyticsLayout: Codable { let widgets: [AnalyticsLayoutWidget]? }

    /// The user's saved Lead Analytics widget layout — the same per-user config
    /// the web "customisable Lead Analytics" page writes to. Empty = not yet
    /// customised.
    func getAnalyticsLayout() async throws -> [AnalyticsLayoutWidget] {
        let layout: AnalyticsLayout = try await get("/api/v1/crm/dashboard-layouts/analytics")
        return layout.widgets ?? []
    }

    /// Persist the chosen widgets (by type, in order). Round-trips to web.
    func saveAnalyticsLayout(types: [String]) async {
        let widgets: [[String: Any]] = types.map {
            ["id": "w_\($0)", "widget_type": $0, "chart_type": "bar", "config": [:]]
        }
        struct Ack: Codable { let widgets: [AnalyticsLayoutWidget]? }
        _ = try? await (sendJSON("/api/v1/crm/dashboard-layouts/analytics", method: "PUT",
                                 body: ["widgets": widgets, "layouts": [:]]) as Ack)
    }

    // MARK: - Notifications (in-app center)

    /// Backend notification feed (stagnant leads, deals closing, tasks overdue,
    /// broadcasts). Detailed title/body + a `data` payload for deep-linking.
    func listNotifications(limit: Int = 50) async throws -> [CRMNotification] {
        try await get("/api/v1/notifications", query: ["limit": String(limit)])
    }

    /// Mark a single notification read. Best-effort: the PATCH is sent before
    /// any decode, so a decode mismatch on the (empty) ack doesn't matter.
    func markNotificationRead(id: String) async {
        struct Ack: Codable { let success: Bool? }
        _ = try? await (sendJSON("/api/v1/notifications/\(id)/read", method: "PATCH", body: [:]) as Ack)
    }

    /// Mark every notification read.
    func markAllNotificationsRead() async {
        struct Ack: Codable { let success: Bool? }
        _ = try? await (sendJSON("/api/v1/notifications/read", method: "PATCH", body: [:]) as Ack)
    }

    /// Permanently delete every notification for the signed-in user (the
    /// "Clear all" action empties the list, not just marks read).
    func clearNotifications() async {
        struct Ack: Codable { let success: Bool? }
        _ = try? await (sendJSON("/api/v1/notifications/clear", method: "DELETE", body: [:]) as Ack)
    }

    private func postJSON<T: Codable>(_ path: String, body: [String: Any]) async throws -> T {
        let data = body.isEmpty
            ? Data("{}".utf8)
            : try JSONSerialization.data(withJSONObject: body, options: [])
        let req = try makeRequest(path: path, method: "POST", body: data)
        return try await perform(req)
    }

    private func sendJSON<T: Codable>(_ path: String, method: String, body: [String: Any]) async throws -> T {
        let data = body.isEmpty
            ? Data("{}".utf8)
            : try JSONSerialization.data(withJSONObject: body, options: [])
        let req = try makeRequest(path: path, method: method, body: data)
        return try await perform(req)
    }

    private func delete<T: Codable>(_ path: String) async throws -> T {
        let req = try makeRequest(path: path, method: "DELETE", body: nil)
        return try await perform(req)
    }

    private func makeRequest(path: String, method: String, body: Data?, query: [String: String] = [:]) throws -> URLRequest {
        guard let token = authToken else { throw CRMServiceError.missingAuth }
        // Read-only "View as User" session: refuse writes locally (the backend
        // also 403s them) so the master sees a clean message, not a server error.
        if ImpersonationState.readOnly, ["POST", "PUT", "PATCH", "DELETE"].contains(method.uppercased()) {
            throw CRMServiceError.server("You're viewing as another user (read-only). You can't make changes in this mode.")
        }
        // Auto-attach the global CRM city picker to GETs on the
        // analytics / dashboard surfaces so every chart, summary, and
        // report respects the picker the same way it does on web.
        // Callers that already set `city` keep priority (e.g. the
        // generic Reports Hub forwards the spec's explicit city).
        var effectiveQuery = query
        if method == "GET",
           effectiveQuery["city"] == nil,
           let pickedCity = CRMLocationStore.shared.city, !pickedCity.isEmpty,
           Self.isCityAwareAnalyticsPath(path) {
            effectiveQuery["city"] = pickedCity
        }
        var components = URLComponents(url: baseHost.appendingPathComponent(path), resolvingAgainstBaseURL: false)
        if !effectiveQuery.isEmpty {
            components?.queryItems = effectiveQuery.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        guard let url = components?.url else { throw CRMServiceError.server("Bad URL") }
        var req = URLRequest(url: url)
        req.httpMethod = method
        // Always ask the server. The shared URL cache keys an entry by URL alone (not by who is signed in), so a
        // stored or revalidated entry — the settings, the lists — must never answer for the current person.
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let orgId { req.setValue(orgId, forHTTPHeaderField: "X-Org-Id") }
        // Org-level admins who picked a client on the dashboard scope every CRM
        // call to that tenant (mirrors the dashboard's X-Client-Id header).
        // Client-pinned users leave this nil → backend uses their JWT claim.
        if let cid = CRMClientScope.selectedClientId(), !cid.isEmpty {
            req.setValue(cid, forHTTPHeaderField: "X-Client-Id")
        }
        // Multi-project routing — target the Supabase project resolved from the
        // user's email at login. Absent for Tata (default) → unchanged.
        if let proj = Session.project, !proj.isEmpty {
            req.setValue(proj, forHTTPHeaderField: "X-Kinematic-Project")
        }
        req.httpBody = body
        req.timeoutInterval = 30
        return req
    }

    /// Page of leads + the server's total count, so the list can show the real
    /// total and load every lead (the API caps each page at 200).
    func listLeadsPage(page: Int, status: String? = nil, search: String? = nil, city: String? = nil, state: String? = nil,
                       from: String? = nil, to: String? = nil, scoreGrade: String? = nil, scoreGte: Int? = nil,
                       lifecycle: String? = nil, isConverted: Bool? = nil, ownerId: String? = nil,
                       sourceId: String? = nil, sort: String? = nil, order: String? = nil,
                       campaign: String? = nil, leadType: String? = nil) async throws -> (leads: [Lead], total: Int) {
        var q: [String: String] = ["page": String(page), "limit": "200"]
        if let status { q["status"] = status }
        if let search { q["q"] = search }
        if let city { q["city"] = city }
        if let state { q["state"] = state }
        if let from { q["from"] = from }
        if let to { q["to"] = to }
        if let scoreGrade { q["score_grade"] = scoreGrade }
        if let scoreGte { q["score_gte"] = String(scoreGte) }
        if let lifecycle { q["lifecycle_stage"] = lifecycle }
        if let isConverted { q["is_converted"] = isConverted ? "true" : "false" }
        if let ownerId { q["owner_id"] = ownerId }
        if let sourceId { q["source_id"] = sourceId }
        if let sort { q["sort"] = sort }
        if let order { q["order"] = order }
        // Per-campaign telecaller sections — the backend filters leads by
        // `custom_fields->>campaign` (exact match). Value is one of
        // "General Calls" / "App & DigiGold" / "After-Sales"; omit for "All".
        if let campaign, !campaign.isEmpty { q["campaign"] = campaign }
        // Spark & Ray lead-type filter ("requirement" | "discussion"); omitted for everyone else.
        if let leadType, !leadType.isEmpty { q["lead_type"] = leadType }
        let req = try makeRequest(path: "/api/v1/crm/leads", method: "GET", body: nil, query: q)
        let data = try await fetchData(req)
        let env = try decoder.decode(APIEnvelope<[Lead]>.self, from: data)
        let rows = env.data ?? []
        return (rows, env.pagination?.total ?? rows.count)
    }

    /// Shared HTTP + 401-refresh-and-replay + error-mapping. Returns the raw
    /// body so callers can decode the full envelope (e.g. to read pagination).
    private func fetchData(_ req: URLRequest, retryAfterRefresh: Bool = true) async throws -> Data {
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw CRMServiceError.badResponse(0)
        }
        if http.statusCode == 401, retryAfterRefresh {
            let refreshed = await KinematicRepository.shared.refreshAccessToken()
            if refreshed {
                var retry = req
                retry.setValue("Bearer \(Session.sharedToken)", forHTTPHeaderField: "Authorization")
                return try await fetchData(retry, retryAfterRefresh: false)
            }
        }
        if !(200..<300).contains(http.statusCode) {
            if let env = try? decoder.decode(APIEnvelope<EmptyAck>.self, from: data),
               let msg = env.error ?? env.message {
                throw CRMServiceError.server(msg)
            }
            throw CRMServiceError.badResponse(http.statusCode)
        }
        return data
    }

    private func perform<T: Codable>(_ req: URLRequest, retryAfterRefresh: Bool = true) async throws -> T {
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw CRMServiceError.badResponse(0)
        }
        // 401 → silently refresh the access token and replay once, so the
        // user stays signed in across the ~1h Supabase access-token expiry
        // without ever seeing a re-login prompt. We never auto-logout from
        // here — that only happens when the user explicitly hits Sign Out.
        if http.statusCode == 401, retryAfterRefresh {
            let refreshed = await KinematicRepository.shared.refreshAccessToken()
            if refreshed {
                // Rebuild the request with the freshly-rotated Bearer token.
                var retry = req
                retry.setValue("Bearer \(Session.sharedToken)", forHTTPHeaderField: "Authorization")
                return try await perform(retry, retryAfterRefresh: false)
            }
        }
        if !(200..<300).contains(http.statusCode) {
            if let env = try? decoder.decode(APIEnvelope<EmptyAck>.self, from: data),
               let msg = env.error ?? env.message {
                throw CRMServiceError.server(msg)
            }
            throw CRMServiceError.badResponse(http.statusCode)
        }
        // DELETE endpoints (and any other 2xx with no body) answer 204 with
        // zero bytes. Handing JSONDecoder empty Data always throws
        // dataCorrupted("Unexpected end of file") — decode "{}" instead so
        // EmptyAck (and any all-optional T) comes back clean.
        let decodable = data.isEmpty ? Data("{}".utf8) : data
        // Try envelope first.
        if let env = try? decoder.decode(APIEnvelope<T>.self, from: decodable), let payload = env.data {
            return payload
        }
        // Try raw decode.
        do {
            return try decoder.decode(T.self, from: decodable)
        } catch {
            throw CRMServiceError.decodeFailed(String(describing: error))
        }
    }
}

// MARK: - Rupee targets (Sales / Collection)

/// GET/POST/DELETE /api/v1/crm/targets/{types,progress,entries}. Opt-in per client: the fetches throw on any failure
/// and the caller treats that — like an empty type list — as "show nothing". See RupeeTargets.
extension CRMService {
    /// The target types this client has configured (`data.types`); [] when none.
    func rupeeTargetTypes() async throws -> [RupeeTargetType] {
        let payload: RupeeTargetTypesPayload = try await get("/api/v1/crm/targets/types")
        return payload.types
    }

    /// The caller's own standing for the current month.
    func rupeeTargetProgress() async throws -> RupeeTargetProgress {
        try await get("/api/v1/crm/targets/progress")
    }

    /// Log a sale / collection. On any 2xx the entry is saved — if the reply can't be read the call still
    /// succeeds (nil), so the person is never invited to log it a second time. A refusal throws with the server's
    /// own message (TARGET_TYPE_NOT_ENABLED, TARGET_ENTRIES_NOT_ENABLED, validation errors).
    @discardableResult
    func createRupeeTargetEntry(kind: String, amount: Double, leadId: String?, note: String?,
                                idempotencyKey: String? = nil) async throws -> RupeeTargetEntry? {
        var body: [String: Any] = ["kind": kind, "amount": amount]
        if let leadId, !leadId.isEmpty { body["lead_id"] = leadId }
        if let note, !note.isEmpty { body["note"] = note }
        let data = try JSONSerialization.data(withJSONObject: body, options: [])
        var req = try makeRequest(path: "/api/v1/crm/targets/entries", method: "POST", body: data)
        if let idempotencyKey { req.setValue(idempotencyKey, forHTTPHeaderField: "Idempotency-Key") }
        let raw = try await fetchData(req)
        return (try? decoder.decode(APIEnvelope<RupeeTargetEntry>.self, from: raw))?.data
    }

    /// The caller's own entries, newest first. `from` / `to` are "YYYY-MM-DD" and left off when nil.
    func listRupeeTargetEntries(kind: String? = nil, from: String? = nil, to: String? = nil, limit: Int = 50) async throws -> [RupeeTargetEntry] {
        var q: [String: String] = ["limit": String(limit)]
        if let kind, !kind.isEmpty { q["kind"] = kind }
        if let from, !from.isEmpty { q["from"] = from }
        if let to, !to.isEmpty { q["to"] = to }
        return try await get("/api/v1/crm/targets/entries", query: q)
    }

    /// Delete an entry (the owner, within 24 hours of logging it — the server answers 403 otherwise).
    func deleteRupeeTargetEntry(id: String) async throws {
        let req = try makeRequest(path: "/api/v1/crm/targets/entries/\(id)", method: "DELETE", body: nil)
        _ = try await fetchData(req)
    }
}

/// Used as a placeholder when we don't care about the response payload.
struct EmptyAck: Codable {}

/// Shared authenticated URLSession call used by every CRM HTTP path
/// (CRMService + its extensions). Handles silent refresh-on-401 once so
/// CRM screens never get kicked out mid-session — mirrors what the main
/// `KinematicRepository.performRequest` does for field-ops endpoints.
enum CRMHTTP {
    static func send(_ req: URLRequest) async throws -> (Data, URLResponse) {
        let (data, response) = try await URLSession.shared.data(for: req)
        if let http = response as? HTTPURLResponse, http.statusCode == 401 {
            let refreshed = await KinematicRepository.shared.refreshAccessToken()
            if refreshed {
                var retry = req
                retry.setValue("Bearer \(Session.sharedToken)", forHTTPHeaderField: "Authorization")
                return try await URLSession.shared.data(for: retry)
            }
        }
        return (data, response)
    }
}
