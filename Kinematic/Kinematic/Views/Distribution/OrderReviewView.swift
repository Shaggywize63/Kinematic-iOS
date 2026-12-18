import SwiftUI

struct OrderReviewView: View {
    let outletId: String
    let outletName: String?
    let visitId: String?
    /// The picked outlet's distributor ("Choose another outlet" / Book Order); nil on the route-plan path.
    var distributorId: String? = nil
    /// Called once the order is placed or saved, to close the whole order flow (this sheet and the cart).
    var onFinished: (() -> Void)? = nil
    @ObservedObject var vm: DistributionViewModel
    @Environment(\.dismiss) private var dismiss

    // ONE Idempotency-Key per confirmation, reused by every retry of it; a refused order spends it (a new one is made).
    @State private var draftKey: String = DistributionQueuePolicy.newKey(prefix: DistributionQueuePolicy.orderKeyPrefix)
    @State private var doneMessage: String = ""
    @State private var showDone = false
    /// The photographed paper order slip, uploaded as soon as it is taken. A rep
    /// keys most orders in from a hand-written slip the dealer signs; the photo
    /// is what an approver checks the keyed order against, so it travels with
    /// the order rather than being filed somewhere else afterwards.
    @State private var orderCopyUrl: String?

    var body: some View {
        VStack(spacing: 0) {
            content
            Divider()
            footer
        }
        .navigationTitle("Confirm Order")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .navigationBarLeading) { Button("Close") { dismiss() } } }
        .alert("Order", isPresented: $showDone) {
            Button("OK") {
                if let finish = onFinished { finish() } else { dismiss() }
            }
        } message: {
            Text(doneMessage)
        }
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let p = vm.preview {
                    sectionTitle("Items")
                    ForEach(p.lines) { line in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text("\(line.qty) × \(line.sku_name ?? line.sku_id)").font(.subheadline)
                                if line.is_free_good == true { freeBadge }
                                Spacer()
                                Text("₹\(fmt(line.total))").font(.subheadline).bold()
                            }
                            // PKG · QTY in kg · RATE per kg, so the rep can check the
                            // line against the slip's own columns before submitting.
                            if let slip = OrderShare.slipDetail(line) {
                                Text(slip).font(.caption2).foregroundColor(.secondary)
                            }
                        }
                    }
                    Divider().padding(.vertical, 8)
                    totals(p.totals)
                    appliedOffers(p.applied_schemes)
                    if let credit = p.credit { creditBanner(credit) }
                }

                Divider().padding(.vertical, 4)
                sectionTitle(L10n.t("Order copy"))
                DistributionPhotoRow(
                    kind: "order_copy",
                    attachedTitle: "Order copy attached",
                    missingTitle: "Photograph the order copy",
                    hint: "Optional. The dealer's signed slip, so the office can check this order against it.",
                    url: $orderCopyUrl)
                if let err = vm.submitError {
                    Text(err).foregroundColor(.red).font(.caption).padding(.top, 8)
                }
            }
            .padding()
        }
    }

    private func sectionTitle(_ s: String) -> some View {
        Text(s).font(.caption).foregroundColor(.secondary)
    }

    private func totals(_ t: OrderTotals) -> some View {
        VStack(spacing: 6) {
            if t.discount_total > 0 { discountRow(t.discount_total) }
            row("Taxable", t.taxable_value)
            row("CGST",    t.cgst)
            row("SGST",    t.sgst)
            if t.igst > 0 { row("IGST", t.igst) }
            if t.cess > 0 { row("Cess", t.cess) }
            HStack {
                Text("Grand total").font(.headline)
                Spacer()
                Text("₹\(fmt(t.grand_total))").font(.headline)
            }.padding(.top, 4)
        }
    }

    /// The offers the pricing engine applied, named.
    ///
    /// The engine has always auto-applied them — a discount simply appeared on
    /// the total and a FREE line in the items, with nothing saying which scheme
    /// did it. A rep cannot defend a figure they cannot name, so the applied
    /// offers are listed here under the totals they produced. Nothing is shown
    /// when none applied, rather than an empty "Offers" heading.
    @ViewBuilder
    private func appliedOffers(_ schemes: [AppliedSchemeRef]?) -> some View {
        let labels = (schemes ?? []).compactMap { $0.label }
        if !labels.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "tag.fill").font(.caption).foregroundColor(.green)
                    Text(labels.count == 1 ? L10n.t("Offer applied") : L10n.t("Offers applied"))
                        .font(.subheadline).bold().foregroundColor(.green)
                }
                ForEach(Array(labels.enumerated()), id: \.offset) { _, label in
                    Text(label).font(.subheadline).foregroundColor(.primary)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.green.opacity(0.1)))
            .padding(.top, 8)
        }
    }

    private func row(_ k: String, _ v: Double) -> some View {
        HStack { Text(k).foregroundColor(.secondary).font(.subheadline); Spacer(); Text("₹\(fmt(v))").font(.subheadline) }
    }

    /// Applied scheme/discount total, rendered as a green subtraction so the
    /// saving reads distinctly from the tax rows above the grand total.
    private func discountRow(_ v: Double) -> some View {
        HStack {
            Text("Discount").foregroundColor(.secondary).font(.subheadline)
            Spacer()
            Text("−₹\(fmt(v))").font(.subheadline).foregroundColor(.green)
        }
    }

    /// FREE badge for scheme free-goods lines. Mirrors the capsule badge idiom
    /// used elsewhere (e.g. PlanogramComplianceView.badge).
    private var freeBadge: some View {
        Text("FREE")
            .font(.system(size: 10, weight: .bold))
            .foregroundColor(.green)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.green.opacity(0.18))
            .clipShape(Capsule())
    }

    // MARK: - Credit banner
    //
    // Read-only order-time credit snapshot from the preview response. Never
    // blocks placement — informational only. Hidden entirely when the outlet
    // has no limit set (status "na").

    @ViewBuilder
    private func creditBanner(_ c: Credit) -> some View {
        let status = c.statusValue
        if status != "na" {
            let tint = creditTint(status)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: creditIcon(status)).font(.caption)
                    Text(creditHeadline(c)).font(.subheadline).bold()
                    Spacer()
                }
                .foregroundColor(tint)
                HStack {
                    creditStat("Limit", c.credit_limit)
                    Spacer()
                    creditStat("Balance", c.current_balance)
                    Spacer()
                    creditStat("After order", c.projected_balance)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12).fill(tint.opacity(0.1)))
        }
    }

    private func creditStat(_ label: String, _ value: Double?) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.caption2).foregroundColor(.secondary)
            Text(value.map { "₹\(fmt($0))" } ?? "—").font(.caption).foregroundColor(.primary)
        }
    }

    private func creditTint(_ status: String) -> Color {
        switch status {
        case "ok":       return .green
        case "warning":  return .orange
        case "exceeded": return .red
        default:         return .secondary
        }
    }

    private func creditIcon(_ status: String) -> String {
        switch status {
        case "ok":       return "checkmark.seal.fill"
        case "warning":  return "exclamationmark.triangle.fill"
        case "exceeded": return "xmark.octagon.fill"
        default:         return "creditcard"
        }
    }

    private func creditHeadline(_ c: Credit) -> String {
        switch c.statusValue {
        case "warning":
            return "Nearing credit limit · ₹\(fmt(c.available ?? 0)) left"
        case "exceeded":
            let over = max(0, (c.projected_balance ?? 0) - (c.credit_limit ?? 0))
            return "Over credit limit by ₹\(fmt(over))"
        default:
            return "Within credit limit"
        }
    }

    /// Places the order: saved on the phone, sent, and the rep is told honestly what happened — placed (with the order
    /// number), saved to upload when online, or refused (the server's reason stays on screen and the cart is kept).
    private func placeOrder() {
        let key = draftKey
        Task {
            let attempted = await vm.submit(outletId: outletId, outletName: outletName, visitId: visitId,
                                            distributorId: distributorId, idempotencyKey: key,
                                            orderCopyUrl: orderCopyUrl)
            guard let outcome = attempted else { return }
            switch outcome {
            case .synced(_, let reference, _):
                doneMessage = reference.map { "Order placed · " + $0 } ?? "Order placed"
                showDone = true
            case .queued:
                doneMessage = DistributionQueuePolicy.savedMessage
                showDone = true
            case .rejected:
                // The server refused it: that key is spent, so a corrected order goes out under a new one.
                draftKey = DistributionQueuePolicy.newKey(prefix: DistributionQueuePolicy.orderKeyPrefix)
            }
        }
    }

    private var footer: some View {
        Button {
            placeOrder()
        } label: {
            Text(vm.submitting ? "Placing…" : "Place Order")
                .frame(maxWidth: .infinity).font(.headline).padding(.vertical, 14)
                .background(Color(red: 208/255, green: 30/255, blue: 44/255))
                .foregroundColor(.white).cornerRadius(12)
        }
        .disabled(vm.preview == nil || vm.submitting)
        .padding()
    }

    private func fmt(_ v: Double) -> String {
        let f = NumberFormatter(); f.numberStyle = .decimal; f.maximumFractionDigits = 2
        return f.string(from: NSNumber(value: v)) ?? "0"
    }
}
