// IntegrationsAPI — thin async wrapper over /api/v1/integrations/{google,outlook,gmail}
// (Phase 5 of the integrations plan: mobile parity for the per-rep Productivity &
// Email connections that already exist on the web dashboard — Google Calendar,
// Outlook Calendar, and Gmail).
//
// Mirrors SupportAPI: its own client, structured errors carrying the server's own
// message, and the project / org headers the backend reads. The OAuth consent
// itself happens in the system browser (there is no `/dashboard/...` to land on
// from a native app), so `authorize(provider:)` asks the backend for the Google/
// Microsoft consent URL and the CALLER opens it with `openURL` — see
// ProductivityIntegrationsView. The browser eventually redirects to this app's own
// `kinematic://integrations-connected` URL scheme (registered in Info.plist),
// which `KinematicApp.onOpenURL` hands to `IntegrationsDeepLink` so the view can
// refresh its status without polling.

import Foundation

enum IntegrationProvider: String, CaseIterable, Hashable {
    case google
    case outlook
    case gmail

    /// Path segment under /api/v1/integrations — identical to the raw value today,
    /// but kept distinct so a future rename of the enum case doesn't silently
    /// change the URL.
    var path: String { rawValue }
}

struct IntegrationStatus: Decodable {
    let connected: Bool
    let configured: Bool?
    let email: String?
}

struct IntegrationSyncResult: Decodable {
    let connected: Bool
    let configured: Bool?
    let imported: Int?
    let updated: Int?
    /// Only Google/Outlook Calendar's two-way sync can cancel a previously-mirrored
    /// event; Gmail's one-way sync never sets this.
    let cancelled: Int?
}

enum IntegrationsAPIError: Error, LocalizedError {
    case http(Int, String?)
    case noResponse
    case network(String)
    case unreadable

    var errorDescription: String? {
        switch self {
        case .http(let status, let message):
            if let m = message, !m.isEmpty { return m }
            if status == 401 || status == 403 { return "You are not signed in any more. Sign in and try again." }
            if status == 500 { return "This isn't set up yet. Ask your admin." }
            return "Something went wrong (\(status)). Please try again."
        case .noResponse: return "No response"
        case .network(let text): return text
        case .unreadable: return "The server's reply could not be read. Please try again."
        }
    }
}

struct IntegrationsAPI {
    static let shared = IntegrationsAPI()
    private let baseURL = "https://api.kinematicapp.com/api/v1"

    private func makeRequest(_ path: String, method: String) throws -> URLRequest {
        guard let url = URL(string: "\(baseURL)\(path)") else { throw IntegrationsAPIError.noResponse }
        var req = URLRequest(url: url)
        req.httpMethod = method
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
            throw IntegrationsAPIError.network(Self.transportMessage(e.code))
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if !(200..<300).contains(status) {
            throw IntegrationsAPIError.http(status, Self.serverMessage(in: data))
        }
        return data
    }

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
            return "You appear to be offline."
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
            catch { throw IntegrationsAPIError.unreadable }
        }
    }

    func status(_ provider: IntegrationProvider) async throws -> IntegrationStatus {
        try decode(try await send(try makeRequest("/integrations/\(provider.path)/status", method: "GET")))
    }

    private struct AuthorizeResult: Decodable { let url: String }

    /// Asks the backend for the Google/Microsoft consent URL. `return` is this
    /// app's own URL scheme — validated server-side against an exact allow-list
    /// (see safeReturnPath in the backend's integrations.routes.ts), so it can't
    /// be used to redirect anywhere else.
    func authorizeURL(_ provider: IntegrationProvider) async throws -> URL {
        let ret = "kinematic://integrations-connected?provider=\(provider.rawValue)"
            .addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        let data = try await send(try makeRequest("/integrations/\(provider.path)/authorize?return=\(ret)", method: "GET"))
        let result: AuthorizeResult = try decode(data)
        guard let url = URL(string: result.url) else { throw IntegrationsAPIError.unreadable }
        return url
    }

    func disconnect(_ provider: IntegrationProvider) async throws {
        _ = try await send(try makeRequest("/integrations/\(provider.path)", method: "DELETE"))
    }

    func sync(_ provider: IntegrationProvider) async throws -> IntegrationSyncResult {
        try decode(try await send(try makeRequest("/integrations/\(provider.path)/sync", method: "POST")))
    }
}
