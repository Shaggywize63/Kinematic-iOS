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
    /// The artwork a rep tapped, shown full-screen so a dealer across the
    /// counter can actually read the pack and the rate off it.
    @State private var zoomed: ZoomedOffer?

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
        .sheet(item: $zoomed) { item in
            NavigationStack {
                ScrollView {
                    SignedAsyncImage(urlString: item.url) { phase in
                        switch phase {
                        case .success(let image): image.resizable().scaledToFit()
                        case .failure: artworkFailed
                        default: ProgressView().frame(height: 240)
                        }
                    }
                    .padding()
                }
                .navigationTitle(item.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button(L10n.t("Done")) { zoomed = nil }
                    }
                }
            }
        }
    }

    /// Identifiable so the artwork can be presented as a sheet by itself.
    private struct ZoomedOffer: Identifiable {
        let id = UUID()
        let name: String
        let url: String
    }

    // ── One offer ────────────────────────────────────────────────────────────
    @ViewBuilder
    private func offerCard(_ s: DistScheme) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let art = s.image_url, !art.isEmpty { artwork(art, name: s.name) }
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

    /// The offer card the office circulates, above the sentence the server
    /// derives. The two are not alternatives: the picture carries the pack shot
    /// and the launch wording, the sentence carries what the order will honour.
    ///
    /// Capped in height so one offer cannot push the rest of the day's list off
    /// screen, and tappable because a capped card is not readable at arm's
    /// length. The distribution bucket is PRIVATE — an offer card sits beside
    /// cheque and KYC photos, so it is never world-readable — hence
    /// `SignedAsyncImage`, which exchanges the stored URL for a short-lived
    /// signed one. A plain `AsyncImage` here renders nothing at all.
    private func artwork(_ url: String, name: String) -> some View {
        Button { zoomed = ZoomedOffer(name: name, url: url) } label: {
            SignedAsyncImage(urlString: url) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().scaledToFill()
                case .failure:
                    artworkFailed
                default:
                    ProgressView().frame(maxWidth: .infinity).frame(height: 160)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 180)
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(L10n.t("Offer photo") + " · " + name))
    }

    private var artworkFailed: some View {
        VStack(spacing: 4) {
            Image(systemName: "photo").font(.system(size: 22)).foregroundColor(.secondary)
            Text(L10n.t("Photo didn't load")).font(.system(size: 11)).foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity).frame(height: 160)
        .background(Color(.tertiarySystemBackground))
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
