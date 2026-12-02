// SupportAPI — thin async wrapper over /api/v1/support (Help & Support).
//
// Mirrors ExpensesAPI: its own client, structured errors carrying the server's own message, and the
// project / org headers the backend reads. Client scoping is by the authenticated user (JWT), so no
// X-Client-Id header is needed.
//
// One thing worth knowing about this API: tickets always live in the Kinematic project regardless of which
// tenant raised them (SUPPORT_PROJECT on the server), but the caller still sends its own project header —
// the server decides, not the app.
//
// Failures never hide. A non-2xx throws with the server's text, which is written for the person
// ("Describe the issue in a little more detail (at least 10 characters)."), and the screens show it.

import Foundation

enum SupportAPIError: Error, LocalizedError {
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
            if status == 404 { return "That ticket could not be found." }
            if status == 429 { return "Too many tickets raised in the last hour. Try again shortly." }
            return "Something went wrong (\(status)). Please try again."
        case .noResponse: return "No response"
        case .network(let text): return text
        case .unreadable: return "The server's reply could not be read. Please try again."
        }
    }
}

struct SupportAPI {
    static let shared = SupportAPI()
    private let baseURL = "https://api.kinematicapp.com/api/v1"

    /// Internal (not private) so a test can pin the headers and cache policy of the request it builds.
    func makeRequest(_ path: String, method: String) throws -> URLRequest {
        guard let url = URL(string: "\(baseURL)\(path)") else { throw SupportAPIError.noResponse }
        var req = URLRequest(url: url)
        req.httpMethod = method
        // Always ask the server: the shared URL cache keys an entry by URL alone, not by who is signed in,
        // so a stored reply could otherwise show one person another's tickets.
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.timeoutInterval = 30
        req.setValue("Bearer \(Session.sharedToken)", forHTTPHeaderField: "Authorization")
        if let proj = Session.project, !proj.isEmpty { req.setValue(proj, forHTTPHeaderField: "X-Kinematic-Project") }
        if let orgId = Session.currentUser?.orgId { req.setValue(orgId, forHTTPHeaderField: "X-Org-Id") }
        return req
    }

    private func send(_ req: URLRequest) async throws -> Data {
        let data: Data
        let response: URLResponse
        do { (data, response) = try await URLSession.shared.data(for: req) }
        catch let e as URLError where e.code != .cancelled {
            throw SupportAPIError.network(Self.transportMessage(e.code))
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if !(200..<300).contains(status) {
            throw SupportAPIError.http(status, Self.serverMessage(in: data))
        }
        return data
    }

    /// The server's own `error` / `message`, so the person reads the real reason and not a status code.
    static func serverMessage(in data: Data) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        for key in ["error", "message"] {
            if let s = obj[key] as? String, !s.isEmpty { return s }
        }
        return nil
    }

    static func transportMessage(_ code: URLError.Code) -> String {
        switch code {
        case .notConnectedToInternet, .networkConnectionLost:
            return "You appear to be offline. Your ticket has not been sent."
        case .timedOut:
            return "That took too long. Check your connection and try again."
        default:
            return "Could not reach Kinematic. Check your connection and try again."
        }
    }

    private struct Envelope<U: Decodable>: Decodable { let success: Bool; let data: U }

    private func decode<T: Decodable>(_ data: Data) throws -> T {
        let decoder = JSONDecoder()
        do { return try decoder.decode(Envelope<T>.self, from: data).data }
        catch {
            do { return try decoder.decode(T.self, from: data) }
            catch { throw SupportAPIError.unreadable }
        }
    }

    private func request(_ path: String, method: String = "GET", body: Encodable? = nil) async throws -> Data {
        var req = try makeRequest(path, method: method)
        if let body = body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONEncoder().encode(SupportAnyEncodable(body))
        }
        return try await send(req)
    }

    // MARK: - Reads

    /// The caller's own tickets. `status` is "active" (the default), "all", or one status value; the server
    /// narrows the rows AND the counts by the same filters, so the tabs can never disagree with the list.
    func tickets(status: String = "active", query: String = "") async throws -> SupportTicketList {
        var path = "/support/tickets?status=\(status.addingPercentEncoding(withAllowedCharacters: .supportQueryValueAllowed) ?? status)"
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !q.isEmpty { path += "&q=" + (q.addingPercentEncoding(withAllowedCharacters: .supportQueryValueAllowed) ?? q) }
        return try decode(try await request(path))
    }

    /// One ticket with its timeline and its screenshots' signed links (valid about ten minutes).
    func thread(_ id: String) async throws -> SupportTicketThread {
        let safe = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        return try decode(try await request("/support/tickets/\(safe)"))
    }

    // MARK: - Writes

    struct NewTicket: Encodable {
        let subject: String
        let description: String
        let category: String
        let priority: String
        let platforms: [String]
        let area: String?
        /// Descriptors from `upload(screenshots:)`, not the images themselves.
        let attachments: [UploadedAttachment]
    }

    /// What the upload endpoint hands back and the create call sends on: the server re-validates every one
    /// against the caller's own storage prefix, so a descriptor cannot point at another tenant's file.
    struct UploadedAttachment: Codable, Equatable {
        let path: String
        let bucket: String
        let name: String
        let size: Int
        let contentType: String
        let uploadedAt: String?

        enum CodingKeys: String, CodingKey {
            case path, bucket, name, size
            case contentType = "content_type"
            case uploadedAt = "uploaded_at"
        }
    }

    private struct UploadResult: Decodable {
        let attachments: [UploadedAttachment]
        let max: Int?
    }

    func raise(_ ticket: NewTicket) async throws -> SupportTicket {
        try decode(try await request("/support/tickets", method: "POST", body: ticket))
    }

    private struct CommentBody: Encodable { let body: String }

    /// A reply from the customer. On a ticket the team had marked "waiting on you" this also moves it back
    /// into progress, and on a resolved one it reopens it — the server does that, not the app.
    func reply(_ id: String, body: String) async throws -> SupportTicketThread {
        let safe = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        return try decode(try await request("/support/tickets/\(safe)/comments", method: "POST", body: CommentBody(body: body)))
    }

    private struct FeedbackBody: Encodable { let rating: Int; let comment: String? }

    /// How the customer rates a finished ticket. Re-submittable: they may change their mind.
    func rate(_ id: String, rating: Int, comment: String?) async throws -> SupportTicketThread {
        let safe = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        let trimmed = comment?.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = FeedbackBody(rating: rating, comment: (trimmed?.isEmpty == false) ? trimmed : nil)
        return try decode(try await request("/support/tickets/\(safe)/feedback", method: "POST", body: body))
    }

    // MARK: - Screenshots

    /// Upload screenshots BEFORE the ticket exists — the form needs to show a thumbnail while the person is
    /// still typing, and a ticket should carry its screenshots from the moment it is created rather than
    /// being patched afterwards. Multipart field name is `photos`, which is what the shared upload
    /// middleware reads; up to five images in one call.
    ///
    /// Everything goes up as JPEG: that is what a camera or library image re-encodes to here, it is on the
    /// server's allow-list, and it keeps a 12-megapixel photo inside the 8 MB cap.
    func upload(screenshots: [Data], filenamePrefix: String = "screenshot") async throws -> [UploadedAttachment] {
        guard !screenshots.isEmpty else { return [] }
        var req = try makeRequest("/support/tickets/attachments", method: "POST")
        req.timeoutInterval = 120   // several photos on a field connection
        let boundary = "kinematic-\(UUID().uuidString)"
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        var body = Data()
        func add(_ s: String) { body.append(Data(s.utf8)) }
        for (index, data) in screenshots.prefix(SupportAttachmentLimits.maxCount).enumerated() {
            add("--\(boundary)\r\n")
            add("Content-Disposition: form-data; name=\"photos\"; filename=\"\(filenamePrefix)-\(index + 1).jpg\"\r\n")
            add("Content-Type: image/jpeg\r\n\r\n")
            body.append(data)
            add("\r\n")
        }
        add("--\(boundary)--\r\n")
        req.httpBody = body
        let result: UploadResult = try decode(try await send(req))
        return result.attachments
    }
}

/// Type-erasing box so `request(body:)` can take any Encodable, exactly as ExpensesAPI does.
private struct SupportAnyEncodable: Encodable {
    let value: Encodable
    init(_ value: Encodable) { self.value = value }
    func encode(to encoder: Encoder) throws { try value.encode(to: encoder) }
}

/// ExpensesAPI has the same extension, but private to its own file — so this one needs its own copy. The
/// rules match, so a query value is escaped identically whichever service sends it.
private extension CharacterSet {
    static let supportQueryValueAllowed: CharacterSet = {
        var cs = CharacterSet.urlQueryAllowed
        cs.remove(charactersIn: ":/?#[]@!$&'()*+,;=")
        return cs
    }()
}
