// Help & Support — the models behind /api/v1/support.
//
// A customer raises a ticket about the product and follows it here; the same ticket is visible on the web
// dashboard and answerable over WhatsApp, because all three talk to one API. The taxonomy below is the
// server's (services/support/supportTickets.service.ts) and the labels are the web client's
// (kinematic-dashboard/src/lib/supportApi.ts) word for word — if they drift, the same ticket reads
// differently depending on where you opened it, which is worse than either wording alone.
//
// Times render in IST throughout: it is the clock every Kinematic customer works to, and a support thread
// is read against "when did I report this".

import Foundation

// MARK: - Taxonomy

enum TicketStatus: String, Codable, CaseIterable {
    case open, triaged, in_progress, waiting_on_customer, release_pending, resolved, closed, rejected

    /// Unknown values decode rather than throw: a server that gains a status must not blank the list.
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = TicketStatus(rawValue: raw) ?? .open
    }

    /// The customer's wording. The operator's console says "Triaged" / "Waiting on customer" / "Release
    /// pending" / "Rejected"; to the person who raised it those read as the app's own voice instead.
    var label: String {
        switch self {
        case .open:                return "Open"
        case .triaged:             return "Logged"
        case .in_progress:         return "In progress"
        case .waiting_on_customer: return "Waiting on you"
        case .release_pending:     return "Fix ready"
        case .resolved:            return "Resolved"
        case .closed:              return "Closed"
        case .rejected:            return "Not planned"
        }
    }

    /// Still being worked — what the "Open" tab shows.
    var isActive: Bool {
        switch self {
        case .open, .triaged, .in_progress, .waiting_on_customer, .release_pending: return true
        case .resolved, .closed, .rejected: return false
        }
    }

    /// Finished, so the rating ask makes sense.
    var isFinished: Bool { self == .resolved || self == .closed }
}

enum TicketPriority: String, Codable, CaseIterable {
    case low, normal, high, urgent

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = TicketPriority(rawValue: raw) ?? .normal
    }

    var label: String {
        switch self {
        case .low: return "Low"
        case .normal: return "Normal"
        case .high: return "High"
        case .urgent: return "Urgent"
        }
    }
}

/// What the customer is asking for. Order is the form's: what people pick most, first.
enum TicketCategory: String, Codable, CaseIterable {
    case issue, bug, how_to, change_request, new_module, data_correction, access_request, billing, training, other

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = TicketCategory(rawValue: raw) ?? .other
    }

    /// The form's wording — a sentence, so nobody has to guess what a category covers.
    var label: String {
        switch self {
        case .issue:           return "Something isn't working"
        case .bug:             return "Bug (a defect in the product)"
        case .how_to:          return "How-to question"
        case .change_request:  return "Change request (change how something works)"
        case .new_module:      return "New module / feature request"
        case .data_correction: return "Data looks wrong"
        case .access_request:  return "Access / user request"
        case .billing:         return "Billing"
        case .training:        return "Training"
        case .other:           return "Other"
        }
    }

    /// The list row's wording, where the full sentence would not fit.
    var shortLabel: String {
        switch self {
        case .issue:           return "Issue"
        case .bug:             return "Bug"
        case .how_to:          return "How-to"
        case .change_request:  return "Change request"
        case .new_module:      return "New module"
        case .data_correction: return "Data"
        case .access_request:  return "Access"
        case .billing:         return "Billing"
        case .training:        return "Training"
        case .other:           return "Other"
        }
    }

    /// The categories that are about the product itself, so the form asks where they hit it.
    var asksPlatform: Bool {
        switch self {
        case .issue, .bug, .change_request, .new_module, .data_correction: return true
        default: return false
        }
    }
}

/// Where the customer hit it. A ticket may name more than one.
enum TicketPlatform: String, Codable, CaseIterable {
    case web, android, ios, whatsapp, other

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = TicketPlatform(rawValue: raw) ?? .other
    }

    var label: String {
        switch self {
        case .web: return "Web"
        case .android: return "Android"
        case .ios: return "iOS"
        case .whatsapp: return "WhatsApp"
        case .other: return "Other"
        }
    }

    /// What the form offers: a person on the iPhone app is not reporting an Android screen, and WhatsApp is
    /// how KINI raises a ticket, never something someone picks here.
    static let selectable: [TicketPlatform] = [.ios, .android, .web, .other]
}

/// Which part of the product it is about. Generic Kinematic modules only — a client's own taxonomy belongs
/// in custom fields, not here.
enum TicketArea: String, Codable, CaseIterable {
    case crm, attendance, distribution, orders, hrms, payroll, reports, dashboard
    case mobile_app, whatsapp_kini, admin_settings, integrations, billing, other

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = TicketArea(rawValue: raw) ?? .other
    }

    var label: String {
        switch self {
        case .crm: return "CRM"
        case .attendance: return "Attendance"
        case .distribution: return "Distribution"
        case .orders: return "Orders"
        case .hrms: return "HRMS"
        case .payroll: return "Payroll"
        case .reports: return "Reports"
        case .dashboard: return "Dashboard"
        case .mobile_app: return "Mobile app"
        case .whatsapp_kini: return "WhatsApp / KINI"
        case .admin_settings: return "Admin & settings"
        case .integrations: return "Integrations"
        case .billing: return "Billing"
        case .other: return "Other"
        }
    }
}

enum TicketChannel: String, Codable {
    case whatsapp, dashboard, app

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = TicketChannel(rawValue: raw) ?? .app
    }

    var label: String {
        switch self {
        case .whatsapp: return "WhatsApp"
        case .dashboard: return "Dashboard"
        case .app: return "App"
        }
    }
}

// MARK: - Attachments

/// A screenshot on a ticket. `url` is a short-lived signed link the detail response fills in; the bucket is
/// private, so a nil url means the object has gone and the name shows without a link.
struct SupportAttachment: Codable, Identifiable, Equatable {
    let path: String
    let bucket: String
    let name: String
    let size: Int
    let contentType: String
    let uploadedAt: String?
    let url: String?

    var id: String { path }

    enum CodingKeys: String, CodingKey {
        case path, bucket, name, size, url
        case contentType = "content_type"
        case uploadedAt = "uploaded_at"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        path = try c.decodeIfPresent(String.self, forKey: .path) ?? ""
        bucket = try c.decodeIfPresent(String.self, forKey: .bucket) ?? ""
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "screenshot"
        size = try c.decodeIfPresent(Int.self, forKey: .size) ?? 0
        contentType = try c.decodeIfPresent(String.self, forKey: .contentType) ?? "image/jpeg"
        uploadedAt = try c.decodeIfPresent(String.self, forKey: .uploadedAt)
        url = try c.decodeIfPresent(String.self, forKey: .url)
    }
}

/// Limits mirrored from the server (services/support/supportAttachments.ts) so the form can say what is
/// wrong before a byte is uploaded.
enum SupportAttachmentLimits {
    static let maxCount = 5
    static let maxBytes = 8 * 1024 * 1024
    /// What a phone produces. JPEG covers the camera and the library; the others the server also accepts.
    static let allowedTypes: [String] = ["image/png", "image/jpeg", "image/webp", "image/heic"]

    /// "248 KB" / "1.4 MB" — for a file list, where exact bytes help nobody.
    static func sizeText(_ bytes: Int) -> String {
        guard bytes > 0 else { return "" }
        if bytes < 1024 { return "\(bytes) B" }
        if bytes < 1024 * 1024 { return "\(Int((Double(bytes) / 1024).rounded())) KB" }
        return String(format: "%.1f MB", Double(bytes) / (1024 * 1024))
    }
}

// MARK: - Ticket

struct SupportTicket: Codable, Identifiable, Equatable {
    let id: String
    /// Human reference, e.g. "KM-5007" — what a customer quotes back.
    let ref: String
    let status: TicketStatus
    let priority: TicketPriority
    let category: TicketCategory
    let platforms: [TicketPlatform]
    let area: TicketArea?
    let subject: String
    let description: String
    let channel: TicketChannel
    let orgName: String?
    let contactName: String?
    let resolutionNote: String?
    let createdAt: String?
    let updatedAt: String?
    let resolvedAt: String?
    let firstResponseAt: String?
    let csatRating: Int?
    let csatComment: String?
    let csatAt: String?
    let attachments: [SupportAttachment]

    enum CodingKeys: String, CodingKey {
        case id, ref, status, priority, category, platforms, area, subject, description, channel, attachments
        case orgName = "org_name"
        case contactName = "contact_name"
        case resolutionNote = "resolution_note"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case resolvedAt = "resolved_at"
        case firstResponseAt = "first_response_at"
        case csatRating = "csat_rating"
        case csatComment = "csat_comment"
        case csatAt = "csat_at"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
        ref = try c.decodeIfPresent(String.self, forKey: .ref) ?? ""
        status = try c.decodeIfPresent(TicketStatus.self, forKey: .status) ?? .open
        priority = try c.decodeIfPresent(TicketPriority.self, forKey: .priority) ?? .normal
        category = try c.decodeIfPresent(TicketCategory.self, forKey: .category) ?? .other
        platforms = try c.decodeIfPresent([TicketPlatform].self, forKey: .platforms) ?? []
        area = try c.decodeIfPresent(TicketArea.self, forKey: .area)
        subject = try c.decodeIfPresent(String.self, forKey: .subject) ?? ""
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        channel = try c.decodeIfPresent(TicketChannel.self, forKey: .channel) ?? .app
        orgName = try c.decodeIfPresent(String.self, forKey: .orgName)
        contactName = try c.decodeIfPresent(String.self, forKey: .contactName)
        resolutionNote = try c.decodeIfPresent(String.self, forKey: .resolutionNote)
        createdAt = try c.decodeIfPresent(String.self, forKey: .createdAt)
        updatedAt = try c.decodeIfPresent(String.self, forKey: .updatedAt)
        resolvedAt = try c.decodeIfPresent(String.self, forKey: .resolvedAt)
        firstResponseAt = try c.decodeIfPresent(String.self, forKey: .firstResponseAt)
        csatRating = try c.decodeIfPresent(Int.self, forKey: .csatRating)
        csatComment = try c.decodeIfPresent(String.self, forKey: .csatComment)
        csatAt = try c.decodeIfPresent(String.self, forKey: .csatAt)
        attachments = try c.decodeIfPresent([SupportAttachment].self, forKey: .attachments) ?? []
    }

    /// Whether to ask for a rating: finished, and not already rated.
    var awaitsRating: Bool { status.isFinished && (csatRating ?? 0) == 0 }
}

/// One entry in the ticket's timeline.
struct SupportTicketEvent: Codable, Identifiable, Equatable {
    let id: String
    let kind: String          // created · status · comment · feedback
    let authorType: String?   // team · customer
    let authorName: String?
    let fromStatus: TicketStatus?
    let toStatus: TicketStatus?
    let body: String?
    let createdAt: String?

    enum CodingKeys: String, CodingKey {
        case id, kind, body
        case authorType = "author_type"
        case authorName = "author_name"
        case fromStatus = "from_status"
        case toStatus = "to_status"
        case createdAt = "created_at"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        kind = try c.decodeIfPresent(String.self, forKey: .kind) ?? "comment"
        authorType = try c.decodeIfPresent(String.self, forKey: .authorType)
        authorName = try c.decodeIfPresent(String.self, forKey: .authorName)
        fromStatus = try c.decodeIfPresent(TicketStatus.self, forKey: .fromStatus)
        toStatus = try c.decodeIfPresent(TicketStatus.self, forKey: .toStatus)
        body = try c.decodeIfPresent(String.self, forKey: .body)
        createdAt = try c.decodeIfPresent(String.self, forKey: .createdAt)
    }

    var isTeam: Bool { (authorType ?? "") == "team" }

    /// The line above the body, e.g. "Kinematic support · In progress".
    var headline: String {
        let who = isTeam ? (authorName?.isEmpty == false ? authorName! : "Kinematic support") : (authorName ?? "You")
        if kind == "status", let to = toStatus { return "\(who) · \(to.label)" }
        if kind == "created" { return "\(who) · Raised" }
        if kind == "feedback" { return "\(who) · Rating" }
        return who
    }
}

/// The ticket list, with the per-status counts the tabs show.
struct SupportTicketList: Codable {
    let tickets: [SupportTicket]
    let counts: [String: Int]
    let isOperator: Bool

    enum CodingKeys: String, CodingKey {
        case tickets, counts
        case isOperator = "is_operator"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tickets = try c.decodeIfPresent([SupportTicket].self, forKey: .tickets) ?? []
        counts = try c.decodeIfPresent([String: Int].self, forKey: .counts) ?? [:]
        isOperator = try c.decodeIfPresent(Bool.self, forKey: .isOperator) ?? false
    }
}

/// A ticket with its timeline and its screenshots' signed links.
struct SupportTicketThread: Codable {
    let ticket: SupportTicket
    let events: [SupportTicketEvent]
    let attachments: [SupportAttachment]

    enum CodingKeys: String, CodingKey { case ticket, events, attachments }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ticket = try c.decode(SupportTicket.self, forKey: .ticket)
        events = try c.decodeIfPresent([SupportTicketEvent].self, forKey: .events) ?? []
        attachments = try c.decodeIfPresent([SupportAttachment].self, forKey: .attachments) ?? []
    }
}

// MARK: - Ratings

enum SupportCSAT {
    static let max = 5
    static let commentMax = 2000

    /// What each star means, so a rating reads as words and not just a count.
    static func label(_ rating: Int) -> String {
        switch rating {
        case 1: return "Poor"
        case 2: return "Not great"
        case 3: return "Okay"
        case 4: return "Good"
        case 5: return "Excellent"
        default: return ""
        }
    }
}

// MARK: - Form limits

enum SupportForm {
    static let subjectMin = 3
    static let subjectMax = 150
    static let descriptionMin = 10
    static let descriptionMax = 5000

    /// The server applies the same floors; saying so here means a person is told before the round trip.
    static func subjectProblem(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.count < subjectMin { return "Give the ticket a subject (at least \(subjectMin) characters)." }
        if t.count > subjectMax { return "Keep the subject to \(subjectMax) characters." }
        return nil
    }

    static func descriptionProblem(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.count < descriptionMin { return "Describe the problem (at least \(descriptionMin) characters)." }
        if t.count > descriptionMax { return "Keep the description to \(descriptionMax) characters." }
        return nil
    }
}

// MARK: - IST

enum SupportTime {
    /// "30 Nov 2026, 6:35 pm IST" — the only clock a Kinematic customer cares about. Blank for an
    /// unparseable value rather than "Invalid Date".
    static func ist(_ iso: String?) -> String {
        guard let date = parse(iso) else { return "" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_IN")
        f.timeZone = TimeZone(identifier: "Asia/Kolkata")
        f.dateFormat = "d MMM yyyy, h:mm a"
        return f.string(from: date) + " IST"
    }

    /// "today, 6:35 pm IST" / "yesterday, …" / the full stamp — for a timeline read top to bottom.
    static func istRelative(_ iso: String?) -> String {
        guard let date = parse(iso) else { return "" }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Kolkata") ?? .current
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_IN")
        f.timeZone = TimeZone(identifier: "Asia/Kolkata")
        f.dateFormat = "h:mm a"
        let clock = f.string(from: date) + " IST"
        if cal.isDateInToday(date) { return "today, \(clock)" }
        if cal.isDateInYesterday(date) { return "yesterday, \(clock)" }
        return ist(iso)
    }

    static func parse(_ iso: String?) -> Date? {
        guard let iso = iso, !iso.isEmpty else { return nil }
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = withFraction.date(from: iso) { return d }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        if let d = plain.date(from: iso) { return d }
        // Postgres sometimes answers "2026-11-30 04:35:00+00" — space, no T.
        let fallback = DateFormatter()
        fallback.locale = Locale(identifier: "en_US_POSIX")
        fallback.timeZone = TimeZone(identifier: "UTC")
        for format in ["yyyy-MM-dd HH:mm:ssXXXXX", "yyyy-MM-dd'T'HH:mm:ss.SSSSSSXXXXX", "yyyy-MM-dd'T'HH:mm:ss"] {
            fallback.dateFormat = format
            if let d = fallback.date(from: iso) { return d }
        }
        return nil
    }
}
