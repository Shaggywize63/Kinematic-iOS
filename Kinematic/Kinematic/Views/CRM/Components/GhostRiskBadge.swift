import SwiftUI

/// Cold-lead / ghosting-risk prediction (Module 3) — mirrors the dashboard's
/// `GhostRiskChip` (`kinematic-dashboard/src/components/crm/lead-detail/LeadHero.tsx`):
/// same 0-100 bands (High ≥70, Medium ≥40, else Low), same persisted
/// `lead.ghost_risk_score` / `ghost_risk_reason`. Read-only here — recalculation
/// is a web-only affordance for now.
struct GhostRiskBadge: View {
    let score: Int
    let reason: String?

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "wind").font(.system(size: 9))
            Text("Ghost risk: \(band) · \(score)")
                .font(.system(size: 11, weight: .black))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(color.opacity(0.15))
        .foregroundColor(color)
        .cornerRadius(6)
        .accessibilityLabel("Ghost risk: \(band), \(score) out of 100" + (reason.map { ". \($0)" } ?? ""))
    }

    private var band: String {
        if score >= 70 { return "High" }
        if score >= 40 { return "Medium" }
        return "Low"
    }

    private var color: Color {
        if score >= 70 { return Brand.red }
        if score >= 40 { return Brand.red.opacity(0.75) }
        return .secondary
    }
}
