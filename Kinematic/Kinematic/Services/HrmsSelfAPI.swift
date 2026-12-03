// HrmsSelfAPI — thin async wrapper over /api/v1/my/hrms: a person's own employment record, attendance, payslips
// and leave. Mirrors ExpensesAPI (dedicated client, snake_case decoding, structured errors carrying the server's
// own sentence).
//
// WHY THIS IS A SEPARATE CLIENT FROM ANY HRMS ADMIN CALL, and why there is no admin call in this app at all:
// everything under /api/v1/hrms is master-admin only, because that surface holds PANs, bank accounts and salaries
// for a whole company. A field rep is not an admin and must never be made one to see their own payslip. This client
// speaks only to the self-service mount, which resolves the person FROM THE TOKEN. There is no employee id in any
// method here, so no call this app can make reaches a colleague's record.
//
// TWO ANSWERS THE UI MUST TELL APART:
//
//   * `.notLinked` — the login has no employment record attached yet. The server says so in a sentence somebody can
//     act on ("Ask HR to link it"), and the app must show that rather than a screen of zeroes, which would read as
//     "you have no attendance and no pay". It is a normal state for a new joiner, not an error.
//   * everything else — a real failure, shown with the server's own message.
//
// Responses are no-store on the server and asked for fresh here: a payslip must not sit in a shared phone's cache.

import Foundation

enum HrmsSelfAPIError: Error, LocalizedError {
    /// The login is not linked to an employment record yet. Carries the server's sentence.
    case notLinked(String)
    case http(Int, String?)
    /// The request never got an answer (offline, timed out, host unreachable).
    case network(String)
    /// The server answered 2xx but the reply is not the shape this app reads.
    case unreadable

    var errorDescription: String? {
        switch self {
        case .notLinked(let m): return m.isEmpty ? HrmsSelfAPI.notLinkedFallback : m
        case .http(_, let m):   return (m?.isEmpty == false ? m : nil) ?? "Something went wrong. Try again in a moment."
        case .network(let t):   return t
        case .unreadable:       return "The reply from the server wasn't in a shape this version of the app understands."
        }
    }

    var isNotLinked: Bool { if case .notLinked = self { return true }; return false }
}

struct HrmsSelfAPI {
    static let shared = HrmsSelfAPI()
    private let baseURL = "https://api.kinematicapp.com/api/v1/my/hrms"

    /// Used only if the server ever answers NOT_LINKED without a message; the server's own words are preferred.
    static let notLinkedFallback = "Your login is not linked to an employee record yet. Ask HR to link it."

    /// Internal (not private) so a test can pin the headers and the cache policy of the request it builds.
    func makeRequest(_ path: String) throws -> URLRequest {
        guard let url = URL(string: "\(baseURL)\(path)") else { throw HrmsSelfAPIError.unreadable }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        // Never a stored copy: the shared URL cache keys an entry by URL alone, not by who is signed in, so a
        // payslip could otherwise be served to the next person to use the phone.
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.timeoutInterval = 30
        req.setValue("Bearer \(Session.sharedToken)", forHTTPHeaderField: "Authorization")
        if let proj = Session.project, !proj.isEmpty { req.setValue(proj, forHTTPHeaderField: "X-Kinematic-Project") }
        if let orgId = Session.currentUser?.orgId { req.setValue(orgId, forHTTPHeaderField: "X-Org-Id") }
        return req
    }

    private struct Envelope<U: Decodable>: Decodable { let success: Bool; let data: U }
    private struct Failure: Decodable { let error: String?; let message: String?; let code: String? }

    /// Internal so a test can pin which status + code becomes `.notLinked` and which becomes a plain failure.
    static func failure(status: Int, body: Data) -> HrmsSelfAPIError {
        let parsed = try? JSONDecoder().decode(Failure.self, from: body)
        let message = parsed?.error ?? parsed?.message
        if status == 404 && parsed?.code == "NOT_LINKED" {
            return .notLinked(message ?? notLinkedFallback)
        }
        return .http(status, message)
    }

    private func get<T: Decodable>(_ path: String) async throws -> T {
        let req = try makeRequest(path)
        let data: Data
        let response: URLResponse
        do { (data, response) = try await URLSession.shared.data(for: req) }
        catch let e as URLError where e.code == .cancelled { throw CancellationError() }
        catch {
            throw HrmsSelfAPIError.network("Couldn't reach the server. Check your connection and try again.")
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if !(200..<300).contains(status) { throw Self.failure(status: status, body: data) }

        let decoder = JSONDecoder()
        if let wrapped = try? decoder.decode(Envelope<T>.self, from: data) { return wrapped.data }
        if let plain = try? decoder.decode(T.self, from: data) { return plain }
        throw HrmsSelfAPIError.unreadable
    }

    // ── one call for the home screen ──────────────────────────────────────────
    /// Everything the home screen needs. `month` defaults to the current IST month on the server.
    func bootstrap(month: String? = nil) async throws -> HrmsSelfBootstrap {
        try await get("/bootstrap\(month.map { "?month=\($0)" } ?? "")")
    }

    // ── the individual screens ────────────────────────────────────────────────
    func profile() async throws -> HrmsSelfProfile { try await get("/profile") }

    func attendance(month: String? = nil) async throws -> HrmsSelfMonth {
        try await get("/attendance\(month.map { "?month=\($0)" } ?? "")")
    }

    func payslips() async throws -> HrmsPayslipList { try await get("/payslips") }

    func payslip(id: String) async throws -> HrmsPayslipDetail {
        guard let safe = id.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-_"))) else {
            throw HrmsSelfAPIError.unreadable
        }
        return try await get("/payslips/\(safe)")
    }

    func leave() async throws -> HrmsSelfLeave { try await get("/leave") }
}
