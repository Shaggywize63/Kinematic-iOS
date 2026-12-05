import SwiftUI

/// "Suggested next" — a short, ranked worklist from `GET /crm/activities/next-best`
/// (overdue-ness, hot-lead score, deal value, explicit priority; deterministic,
/// no AI call). Sits above the Tasks list so a rep sees the highest-priority
/// open item without having to sort/filter for it themselves. Renders nothing
/// once loaded with an empty list — no empty-card noise.
struct SuggestedNextCard: View {
    /// Re-fetches whenever this changes (e.g. the host's own list just refreshed
    /// after a completion, so the suggestion should drop a just-closed activity).
    var refreshToken: Int = 0
    /// When the host already opens activities some other way (e.g. ActivitiesView's
    /// own edit sheet), it passes this instead of the default lead/deal NavigationLink.
    var onSelect: ((Activity) -> Void)? = nil

    @State private var items: [RankedActivity] = []
    @State private var teamMode = false

    private var canSeeTeam: Bool { RecordOwnerRules.currentUserCanChange }

    var body: some View {
        Group {
            if !items.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("Suggested next", systemImage: "sparkles")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(Brand.red)
                        Spacer()
                        if canSeeTeam {
                            Picker("", selection: $teamMode) {
                                Text("My list").tag(false)
                                Text("Team").tag(true)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(width: 160)
                        }
                    }
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, ranked in
                        SuggestedNextRow(ranked: ranked, onSelect: onSelect, onChanged: { await load(force: true) })
                        if index < items.count - 1 { Divider() }
                    }
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(uiColor: .secondarySystemBackground)))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color(uiColor: .separator).opacity(0.25), lineWidth: 0.5))
                .padding(.horizontal)
                .padding(.top, 8)
            }
        }
        .task(id: teamMode) { await load() }
        .task(id: refreshToken) { await load(force: true) }
    }

    private func load(force: Bool = false) async {
        if let fetched = try? await CRMService.shared.activitiesNextBest(team: teamMode, limit: 5) {
            items = fetched
        } else if !force {
            items = []
        }
    }
}

private struct SuggestedNextRow: View {
    let ranked: RankedActivity
    var onSelect: ((Activity) -> Void)?
    let onChanged: () async -> Void

    @ObservedObject private var typeStore = ActivityTypesStore.shared

    private var activity: Activity { ranked.activity }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let onSelect {
                Button { onSelect(activity) } label: { rowBody }
                    .buttonStyle(.plain)
            } else if let leadId = activity.leadId, !leadId.isEmpty {
                NavigationLink(destination: LeadDetailView(leadId: leadId)) { rowBody }
            } else if let dealId = activity.dealId, !dealId.isEmpty {
                NavigationLink(destination: DealDetailView(dealId: dealId)) { rowBody }
            } else {
                rowBody
            }

            if let kind = ActivityCompletion.action(for: activity) {
                SparkAwareCompletionButton(activity: activity, kind: kind) { _, completed in
                    _ = try? await CRMService.shared.setActivityCompleted(id: activity.id, completed: completed)
                    await onChanged()
                }
                .padding(.leading, 30)
            }
        }
    }

    private var rowBody: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: Self.systemImage(for: activity.type))
                .foregroundColor(Brand.red)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 3) {
                Text(activity.subject ?? typeStore.name(for: activity.type))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.primary)
                    .lineLimit(1)
                Text(ranked.reason)
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }

    /// Small built-in-slug → SF Symbol map. `ActivityTypeDef.icon` is an emoji
    /// (the backend stores no SF Symbol names), so this stays local rather
    /// than reading it. Unknown / custom slugs fall back to a generic dot.
    private static func systemImage(for slug: String?) -> String {
        switch slug?.lowercased() {
        case "call": return "phone.fill"
        case "meeting": return "person.2.fill"
        case "email": return "envelope.fill"
        case "sms", "whatsapp": return "message.fill"
        case "task": return "checkmark.circle"
        case "note": return "note.text"
        case "site_visit": return "mappin.and.ellipse"
        default: return "circle.fill"
        }
    }
}
