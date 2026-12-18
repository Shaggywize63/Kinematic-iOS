import Foundation

/// Pure presentation rules for the Offers screen, kept out of the view so they
/// can be tested without SwiftUI.
///
/// The wording of WHAT an offer gives is deliberately NOT here: the server
/// builds that sentence (`summary`) so iOS, Android and the web dashboard quote
/// a scheme identically and a new rule shape does not have to be re-implemented
/// three times. What is here is only how the app arranges and dates them.
enum OffersLogic {

    /// Short, rep-readable name for a scheme type. The raw value is a database
    /// enum ("SLAB_DISCOUNT"), which no rep should ever be shown.
    static func typeLabel(_ type: String) -> String {
        switch type.uppercased() {
        case "QPS":            return L10n.t("Free goods")
        case "SLAB_DISCOUNT":  return L10n.t("Quantity discount")
        case "BXGY":           return L10n.t("Buy X get Y")
        case "VALUE_DISCOUNT": return L10n.t("Bill discount")
        // An offer card with no rule — a launch, a price change, "stock
        // available". It is shown and never priced into an order.
        case "ANNOUNCEMENT":   return L10n.t("Announcement")
        default:               return type
        }
    }

    /// "Ends today" / "3 days left" / "No end date".
    ///
    /// A rep needs the urgency, not the date: "ends 18 Dec" means counting on
    /// your fingers in front of a dealer. The count comes from the server so
    /// that a phone with a wrong clock cannot disagree with the order pricing.
    static func validityText(_ s: DistScheme) -> String {
        guard let d = s.days_left else { return L10n.t("No end date") }
        if d < 0 { return L10n.t("Ended") }
        if d == 0 { return L10n.t("Ends today") }
        if d == 1 { return L10n.t("1 day left") }
        return "\(d) " + L10n.t("days left")
    }

    /// Soonest-to-end first, so what a rep should push today is at the top; an
    /// offer with no end date sorts last, and ties fall back to the name so the
    /// order is stable between loads rather than however the server listed them.
    static func ordered(_ rows: [DistScheme]) -> [DistScheme] {
        rows.sorted { a, b in
            let x = a.days_left ?? Int.max
            let y = b.days_left ?? Int.max
            if x != y { return x < y }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }
}
