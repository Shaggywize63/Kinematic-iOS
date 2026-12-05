import Foundation

/// Pure mapping rules behind "Smart Fill" / "Fill with voice" on Log Activity
/// — what `POST /crm/ai/extract-activity`'s structured draft does to the
/// compose form's fields. Kept free of SwiftUI so it's unit-tested directly
/// (mirrors `ActivityCompletion`, `MyTasksLogic`).
enum ActivitySmartFill {
    /// What to change on the form. Every field is "only overwrite when
    /// non-nil" — the caller skips an untouched field rather than clearing it,
    /// so a partial transcript never wipes what the rep already typed.
    struct Patch: Equatable {
        var type: String?
        var subject: String?
        var body: String?
        var dueAt: Date?
        var outcome: String?
    }

    /// `validTypeSlugs` is the composer's current type choices (built-ins +
    /// custom) — an extracted type outside that set is dropped rather than
    /// silently switching the form to a type it never offered.
    static func patch(for e: ExtractedActivity, validTypeSlugs: Set<String>, currentType: String) -> Patch {
        func clean(_ v: String?) -> String? {
            let t = v?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (t?.isEmpty == false) ? t : nil
        }
        var out = Patch()
        if let t = clean(e.type)?.lowercased(), validTypeSlugs.contains(t) {
            out.type = t
        }
        out.subject = clean(e.subject)
        out.body = clean(e.body)
        // A still-open draft's due date only applies once the type is (or
        // becomes) "task" — the only type this composer ever leaves open;
        // every other type always logs completed at `when`, so there is no
        // "due" to set for it.
        let resolvedType = out.type ?? currentType
        if e.status == "open", resolvedType == "task", let due = clean(e.dueAt) {
            out.dueAt = SparkJourney.parseISO(due)
        }
        // A "completed" draft's outcome only ever applies to a completed one
        // — never carried onto a form that is actually left open.
        if e.status == "completed" {
            out.outcome = clean(e.outcome)
        }
        return out
    }
}
