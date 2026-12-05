import Foundation

/// Structured activity fields returned by `POST /api/v1/crm/ai/extract-activity` —
/// the Smart Fill / "Fill with voice" backend for Log Activity. Mirrors the
/// backend's `ExtractedActivity` (extractActivity.service.ts) and the
/// dashboard's `ExtractedActivity` in crmApi.ts field-for-field.
struct ExtractedActivity: Codable {
    let type: String?           // call | meeting | email | note | task | sms | whatsapp
    let subject: String?
    let body: String?
    let dueAt: String?          // ISO date-time; only set when status == "open"
    let status: String?         // open | completed
    let outcome: String?        // only set when status == "completed"
    let priority: String?       // low | normal | medium | high | urgent
    let source: String?         // "ai" | "heuristic" — heuristic means KINI didn't respond

    enum CodingKeys: String, CodingKey {
        case type, subject, body
        case dueAt = "due_at"
        case status, outcome, priority, source
    }
}
