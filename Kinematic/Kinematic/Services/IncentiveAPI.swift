// IncentiveAPI — thin async wrapper over /api/v1/incentives/sales (daily unit-slab incentive).
//
// Mirrors SupportAPI / ExpensesAPI: its own client, structured errors carrying the server's own
// message, and the project / org headers the backend reads. Client scoping is by the authenticated
// user (JWT), so no X-Client-Id header is needed.
//
// What the rep sees is DERIVED on the server from the deals won on a date — there is no stored
// accrual. So a package cancelled after the fact simply stops counting, and a figure here always
// matches what the deals currently say. It also means the number can go DOWN during the day if a
// deal is reopened or cancelled, which the screen says out loud rather than hiding.
//
// A note on the payload's casing, because it is not uniform and this is the place that has to cope
// with it: the daily figure is camelCase (`unitLabel`, `ratePerUnit`, `zeroReason`) because the
// server returns its computed object directly, while the plan rows are snake_case (`unit_label`,
// `applies_to_me`) because they are shaped from database columns. The slab objects inside a plan are
// camelCase (`minQty` / `maxQty` / `ratePerUnit`) because that is how they are stored in jsonb.
// CodingKeys below pin each one; do not "tidy" them without changing the server and the web
// dashboard in the same breath.

import Foundation

enum IncentiveAPIError: Error, LocalizedError {
    case http(Int, String?)
    case noResponse
    /// The request never got an answer (offline, timed out, host unreachable).
    case network(String)
    /// The server answered 2xx but the reply is not the shape the app reads.
    case unreadable

    var errorDescription: String? {
        switch self {
        case .http(let status, let message):
            if let m = message, !m.isEmpty { return m }
            if status == 401 || status == 403 { return "You are not signed in any more. Sign in and try again." }
            return "Could not load your incentive (\(status)). Please try again."
        case .noResponse: return "No response"
        case .network(let text): return text
        case .unreadable: return "The server's reply could not be read. Please try again."
        }
    }
}

// MARK: - Payloads

/// Why a figure is zero, so the screen can explain instead of showing a bare 0.
enum IncentiveZeroReason: String, Decodable {
    case noSales = "no_sales"
    case belowFirstSlab = "below_first_slab"
    case noPlan = "no_plan"
}

struct IncentiveOutcome: Decodable {
    let qty: Int
    /// The rate that applies to ALL `qty` units — 0 when nothing is earned.
    let ratePerUnit: Double
    let amount: Double
    let zeroReason: IncentiveZeroReason?
    /// Present on the top-level `direct` block only.
    let planName: String?
}

/// One team member's contribution to a manager's referral.
struct IncentiveReferralLine: Decodable, Identifiable {
    let userId: String
    let name: String?
    let qty: Int
    let ratePerUnit: Double
    let amount: Double
    let zeroReason: IncentiveZeroReason?

    var id: String { userId }
}

struct IncentiveReferral: Decodable {
    let planName: String
    let lines: [IncentiveReferralLine]
    let total: Double
}

struct DailyIncentive: Decodable {
    let date: String
    let unitLabel: String
    let direct: IncentiveOutcome
    /// Nil unless a referral plan covers this person's tier (ASMs, not the Operation Head).
    let referral: IncentiveReferral?
    let total: Double
    /// Won deals with no close date: they cannot be placed on a day, so the screen warns rather
    /// than quietly under-reporting.
    let undatedWonDeals: Int
    /// True when this client has no incentive plan at all — a different thing from earning nothing.
    let noPlan: Bool
}

struct IncentiveSlab: Decodable, Identifiable {
    let minQty: Int
    /// Nil = "and above" (the open-ended top slab).
    let maxQty: Int?
    let ratePerUnit: Double

    var id: String { "\(minQty)-\(maxQty.map(String.init) ?? "up")" }

    /// "2–4", "10+"
    var rangeLabel: String {
        guard let maxQty else { return "\(minQty)+" }
        return minQty == maxQty ? "\(minQty)" : "\(minQty)–\(maxQty)"
    }
}

struct IncentivePlanInfo: Decodable {
    let id: String
    let name: String
    /// "direct" | "referral"
    let kind: String
    let unitLabel: String
    let slabs: [IncentiveSlab]
    let effectiveFrom: String
    /// Whether the signed-in person's tier is paid by this plan.
    let appliesToMe: Bool

    enum CodingKeys: String, CodingKey {
        case id, name, kind, slabs
        case unitLabel = "unit_label"
        case effectiveFrom = "effective_from"
        case appliesToMe = "applies_to_me"
    }
}

struct IncentivePlans: Decodable {
    let date: String
    let direct: IncentivePlanInfo?
    let referral: IncentivePlanInfo?
}

// MARK: - Client

struct IncentiveAPI {
    static let shared = IncentiveAPI()
    private let baseURL = "https://api.kinematicapp.com/api/v1"

    /// Internal (not private) so a test can pin the headers and cache policy of the request it builds.
    func makeRequest(_ path: String) throws -> URLRequest {
        guard let url = URL(string: "\(baseURL)\(path)") else { throw IncentiveAPIError.noResponse }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        // Always ask the server: the shared URL cache keys an entry by URL alone, not by who is
        // signed in, so a stored reply could otherwise show one person another's earnings.
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.timeoutInterval = 30
        req.setValue("Bearer \(Session.sharedToken)", forHTTPHeaderField: "Authorization")
        if let proj = Session.project, !proj.isEmpty { req.setValue(proj, forHTTPHeaderField: "X-Kinematic-Project") }
        if let orgId = Session.currentUser?.orgId { req.setValue(orgId, forHTTPHeaderField: "X-Org-Id") }
        return req
    }

    /// The signed-in person's own figure for `date` (YYYY-MM-DD, IST). Nil date = today on the server.
    func myDay(date: String? = nil) async throws -> DailyIncentive {
        let suffix = date.map { "?date=\($0)" } ?? ""
        return try decode(try await send(try makeRequest("/incentives/sales/me\(suffix)")))
    }

    /// The rate tables in force, so the screen renders them rather than embedding the numbers.
    func plans(date: String? = nil) async throws -> IncentivePlans {
        let suffix = date.map { "?date=\($0)" } ?? ""
        return try decode(try await send(try makeRequest("/incentives/sales/plans\(suffix)")))
    }

    private func send(_ req: URLRequest) async throws -> Data {
        let data: Data
        let response: URLResponse
        do { (data, response) = try await URLSession.shared.data(for: req) }
        catch let e as URLError where e.code != .cancelled {
            throw IncentiveAPIError.network(Self.transportMessage(e.code))
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if !(200..<300).contains(status) {
            throw IncentiveAPIError.http(status, Self.serverMessage(in: data))
        }
        return data
    }

    /// The server's own `error` / `message`, so the person reads the real reason and not a status code.
    static func serverMessage(in data: Data) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        for key in ["error", "message"] {
            if let s = obj[key] as? String, !s.isEmpty { return s }
            // `sanitiseError` can wrap it as {error: {code, message}}.
            if let nested = obj[key] as? [String: Any], let m = nested["message"] as? String, !m.isEmpty { return m }
        }
        return nil
    }

    static func transportMessage(_ code: URLError.Code) -> String {
        switch code {
        case .notConnectedToInternet, .networkConnectionLost:
            return "You appear to be offline. Your incentive could not be loaded."
        case .timedOut:
            return "That took too long. Check your connection and try again."
        default:
            return "Could not reach Kinematic. Check your connection and try again."
        }
    }

    private struct Envelope<U: Decodable>: Decodable { let success: Bool; let data: U }

    private func decode<T: Decodable>(_ data: Data) throws -> T {
        let decoder = JSONDecoder()
        // The CRM router wraps every reply as {success, data}; fall back to a bare body so a future
        // unwrapped route does not break the screen.
        if let env = try? decoder.decode(Envelope<T>.self, from: data) { return env.data }
        guard let bare = try? decoder.decode(T.self, from: data) else { throw IncentiveAPIError.unreadable }
        return bare
    }
}

// MARK: - Formatting

enum IncentiveFormat {
    /// Indian-grouped rupees with no paise — "₹12,000". Earnings here are always whole rupees.
    static func inr(_ amount: Double) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = Locale(identifier: "en_IN")
        f.maximumFractionDigits = 0
        return "₹" + (f.string(from: NSNumber(value: amount.rounded())) ?? "0")
    }

    /// "3 packages", "1 package"
    static func units(_ qty: Int, _ unitLabel: String) -> String {
        "\(qty) \(unitLabel)\(qty == 1 ? "" : "s")"
    }

    /// Why a zero is a zero, in the rep's own terms.
    static func zeroExplanation(_ outcome: IncentiveOutcome, unitLabel: String, firstSlabAt: Int?) -> String? {
        guard outcome.amount == 0 else { return nil }
        switch outcome.zeroReason {
        case .noSales:
            return "No \(unitLabel)s recorded yet today."
        case .belowFirstSlab:
            let threshold = firstSlabAt ?? 2
            return "\(units(outcome.qty, unitLabel)) so far — the incentive starts at \(threshold)."
        case .noPlan, .none:
            return nil
        }
    }
}
