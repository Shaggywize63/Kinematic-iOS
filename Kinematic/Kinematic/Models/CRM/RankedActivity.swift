import Foundation

/// One row of `GET /api/v1/crm/activities/next-best`'s deterministic worklist
/// (overdue-ness, hot-lead score, deal value, explicit priority — no AI call).
/// The activity is enriched the same way `/crm/activities` is, so it decodes
/// straight into the existing `Activity` model.
struct RankedActivity: Codable, Identifiable {
    let activity: Activity
    let score: Double
    let reason: String

    var id: String { activity.id }
}
