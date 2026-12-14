import SwiftUI

/// Offers — the trade schemes running today.
///
/// Client feedback item 4: "active promotional schemes and trade offers must be
/// regularly updated." Keeping them current is only half of it; the other half
/// is that a field executive standing in front of a dealer could not see them
/// at all. There was no screen and no endpoint that answered "what is on right
/// now", so a rep either remembered an offer or quoted one that had lapsed.
///
/// Everything shown is built server-side by GET /distribution/schemes/active:
/// only live schemes come back, each with a plain-language `summary` of what it
/// gives and an `audience` for who it applies to. Passing an outlet narrows the
/// list to what THAT dealer qualifies for, using the same targeting test the
/// pricing engine applies — so an offer on this screen is one the order will
/// actually honour.
///
/// Gated on the `distribution_schemes` module.
struct OffersView: View {
    /// When set, only the offers this dealer's outlet qualifies for.
    var outletId: String? = nil
    var outletName: String? = nil

    @State private var offers: [DistScheme] = []
    @State private var loading = true
    @State private var failed = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let name = outletName, !name.isEmpty {
                    Text(L10n.t("Offers this dealer qualifies for"))
                        .font(.system(size: 12)).foregroundColor(.secondary)
                    Text(name).font(.system(size: 15, weight: .semibold))
                }

                if loading {
                    HStack { Spacer(); ProgressView().padding(.top, 40); Spacer() }
                } else if failed {
                    emptyState("couldn't-load", L10n.t("Couldn't load the offers."),
                               L10n.t("Pull to refresh, or try again in a moment."))
                } else if offers.isEmpty {
                    emptyState("none", L10n.t("No offers are running today."),
                               L10n.t("Your head office sets these. Check again after the next scheme goes out."))
                } else {
                    ForEach(offers) { offerCard($0) }
                }
            }
            .padding()
        }
        .navigationTitle("Offers")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
    }

    // ── One offer ────────────────────────────────────────────────────────────
    @ViewBuilder
    private func offerCard(_ s: DistScheme) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(s.name).font(.system(size: 15, weight: .semibold))
                Spacer(minLength: 8)
                Text(OffersLogic.typeLabel(s.type))
                    .font(.system(size: 10, weight: .semibold))
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(Color.blue.opacity(0.15))
                    .foregroundColor(.blue)
                    .clipShape(Capsule())
            }

            // The sentence the server built — what the dealer actually gets.
            Text(s.summary).font(.system(size: 14))

            HStack(spacing: 6) {
                Image(systemName: "calendar")
                    .font(.system(size: 11)).foregroundColor(.secondary)
                Text(OffersLogic.validityText(s))
                    .font(.system(size: 12))
                    .foregroundColor(s.ending_soon ? Brand.red : .secondary)
            }

            HStack(spacing: 6) {
                Image(systemName: "person.2")
                    .font(.system(size: 11)).foregroundColor(.secondary)
                Text(s.audience).font(.system(size: 12)).foregroundColor(.secondary)
            }

            if s.stackable {
                Text(L10n.t("Can be combined with other offers"))
                    .font(.system(size: 11)).foregroundColor(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private func emptyState(_ kind: String, _ title: String, _ sub: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: kind == "none" ? "tag.slash" : "exclamationmark.triangle")
                .font(.system(size: 40)).foregroundColor(.secondary)
            Text(title).font(.system(size: 14, weight: .semibold))
            Text(sub).font(.system(size: 12)).foregroundColor(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 28)
    }

    private func load() async {
        loading = offers.isEmpty
        failed = false
        if let rows = await DistributionAPI.shared.activeSchemes(outletId: outletId) {
            offers = OffersLogic.ordered(rows)
        } else {
            failed = true
        }
        loading = false
    }
}
