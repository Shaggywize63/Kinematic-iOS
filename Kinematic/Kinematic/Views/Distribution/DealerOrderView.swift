import SwiftUI
import UIKit

/// Dealer-direct order entry (the dealer is the customer; no outlet).
///
/// Solar Seeds reps sell straight to dealers, so this flow targets a dealer
/// (distributor) instead of a retail outlet: pick an assigned dealer, browse its
/// priced catalogue, build the cart, preview server pricing, and place. The order
/// carries `distributor_id` and a nil `outlet_id` (see
/// `DistributionViewModel.submitDealer`). Companion to `OrderCartView` (the
/// outlet/beat flow); kept self-contained so it can't destabilise it.
///
/// Custom-order clients (Vanrakshak, `ClientFeatures.isVanrakshak`) additionally
/// get: ad-hoc **custom line items** (a typed product name + manual price + qty +
/// GST%) that sit alongside — or instead of — catalogue lines, and the option to
/// **type a dealer by name** instead of picking one. Both are gated off for every
/// other tenant, whose catalogue-only flow is unchanged.
struct DealerOrderView: View {
    @StateObject private var vm = DistributionViewModel()
    @Environment(\.dismiss) private var dismiss

    @State private var dealerId: String?
    @State private var dealerName: String?
    @State private var dealerQuery: String = ""
    @State private var query: String = ""
    // Custom-order state (Vanrakshak only).
    @State private var usingTypedDealer = false
    @State private var typedDealerName: String = ""
    @State private var customLines: [CustomLineDraft] = []
    // One Idempotency-Key per confirmation; a refused order spends it (new key below).
    @State private var draftKey = DistributionQueuePolicy.newKey(prefix: DistributionQueuePolicy.orderKeyPrefix)
    /// The photographed paper order slip, uploaded as soon as it is taken. Book
    /// Order is where a rep keys in a hand-written slip, so this is the screen
    /// the client asked for the camera on.
    @State private var orderCopyUrl: String?

    private var customEnabled: Bool { ClientFeatures.isVanrakshak }

    var body: some View {
        Group {
            if dealerId != nil || usingTypedDealer {
                orderView
            } else {
                dealerPicker
            }
        }
        .navigationTitle(ClientFeatures.labelFor("menu", "dealer_order", default: "Book Order"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await vm.loadMyDealers() }
    }

    // ── Dealer picker ──────────────────────────────────────────────────────
    private var shownDealers: [DistributorLite] {
        let q = dealerQuery.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return vm.dealers }
        return vm.dealers.filter {
            ($0.name ?? "").localizedCaseInsensitiveContains(q) ||
            ($0.code ?? "").localizedCaseInsensitiveContains(q)
        }
    }

    private var dealerPicker: some View {
        List {
            if customEnabled {
                Section {
                    HStack {
                        TextField("Type a dealer name", text: $typedDealerName)
                            .textInputAutocapitalization(.words)
                        Button("Start") { startTypedDealer() }
                            .disabled(typedDealerName.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                } header: {
                    Text("Custom order").textCase(nil)
                } footer: {
                    Text("For a dealer not in your list — add a custom order with typed products.")
                        .font(.caption2)
                }
            }
            if vm.loadingDealers && vm.dealers.isEmpty {
                Text("Loading dealers…").foregroundColor(.secondary)
            } else if vm.dealers.isEmpty {
                Text("No dealers assigned to you yet.").foregroundColor(.secondary)
            } else if shownDealers.isEmpty {
                Text("No dealers match “\(dealerQuery)”.").foregroundColor(.secondary)
            } else {
                Section(header: Text("Select a dealer")) {
                    ForEach(shownDealers) { d in
                        Button {
                            dealerId = d.id
                            dealerName = d.name ?? d.code ?? d.id
                            usingTypedDealer = false
                            vm.clearCart()
                            Task { await vm.loadDealerCatalogue(distributorId: d.id) }
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(d.name ?? d.code ?? d.id).foregroundColor(.primary)
                                    if let c = d.code, !c.isEmpty {
                                        Text(c).font(.caption).foregroundColor(.secondary)
                                    }
                                }
                                Spacer()
                                Image(systemName: "chevron.right").foregroundColor(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .searchable(text: $dealerQuery, prompt: "Search dealer by name or code")
    }

    private func startTypedDealer() {
        let n = typedDealerName.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { return }
        usingTypedDealer = true
        dealerId = nil
        dealerName = n
        vm.clearCart()
        if customLines.isEmpty { customLines = [CustomLineDraft()] }
    }

    // ── Catalogue + cart + custom lines + preview ──────────────────────────
    @ViewBuilder
    private var orderView: some View {
        VStack(spacing: 0) {
            if dealerId == nil {
                // Typed dealer: no catalogue — custom lines only.
                customOnlyList
            } else if let p = vm.preview {
                receiptList(p)
            } else {
                catalogueList
            }
            Divider()
            footer
        }
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                if vm.preview == nil {
                    Button("Change") { resetToPicker() }
                } else {
                    // Back from the order summary to the product list, quantities kept.
                    Button("Edit") { vm.preview = nil; vm.previewError = nil }
                }
            }
        }
    }

    private func resetToPicker() {
        dealerId = nil; dealerName = nil; query = ""
        usingTypedDealer = false; typedDealerName = ""
        customLines = []
        vm.clearCart()
    }

    private var cartIsEmpty: Bool { vm.cartQty.values.allSatisfy { $0 <= 0 } }
    private var validCustom: [CustomLineDraft] { customLines.filter { $0.isValid } }
    private var customTotal: Double { validCustom.reduce(0) { $0 + $1.lineTotal } }
    private var catalogueTotal: Double { vm.preview?.totals.grand_total ?? estTotal }
    private var grandDisplay: Double { ((catalogueTotal + customTotal) * 100).rounded() / 100 }
    private var displayDealerName: String? { dealerId != nil ? dealerName : (typedDealerName.isEmpty ? nil : typedDealerName) }

    // Live order value while the rep types: qty x dealer price from the loaded
    // catalogue. The server Preview stays the authority (schemes, GST, round-off).
    private var estTotal: Double {
        let price = Dictionary((vm.catalogue?.items ?? []).map { ($0.sku_id, $0.base_price) }, uniquingKeysWith: { a, _ in a })
        return vm.cartQty.reduce(0.0) { sum, kv in kv.value > 0 ? sum + Double(kv.value) * (price[kv.key] ?? 0) : sum }
    }
    private var cartLines: Int { vm.cartQty.values.filter { $0 > 0 }.count }
    private var cartUnits: Int { vm.cartQty.values.filter { $0 > 0 }.reduce(0, +) }

    // ── Custom-only list (typed dealer) ────────────────────────────────────
    private var customOnlyList: some View {
        List {
            Section {
                Text(displayDealerName ?? "Custom dealer").font(.subheadline).bold()
            } header: {
                Text("Dealer").textCase(nil)
            }
            customSection
            orderCopySection
        }
        .listStyle(.insetGrouped)
    }

    /// The order copy. Optional on purpose: a rep taking the order on the phone
    /// in front of the dealer has no paper to photograph, and refusing their
    /// order for a missing slip would be worse than having no photo at all.
    private var orderCopySection: some View {
        Section {
            DistributionPhotoRow(
                kind: "order_copy",
                attachedTitle: "Order copy attached",
                missingTitle: "Photograph the order copy",
                hint: "Optional. The dealer's signed slip, so the office can check this order against it.",
                url: $orderCopyUrl)
        } header: {
            Text(L10n.t("Order copy")).textCase(nil)
        }
    }

    // ── Editable custom-items section (Vanrakshak) ─────────────────────────
    @ViewBuilder
    private var customSection: some View {
        if customEnabled {
            Section {
                ForEach($customLines) { $line in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            TextField("Product name", text: $line.productName)
                                .textInputAutocapitalization(.words)
                            Button {
                                customLines.removeAll { $0.id == line.id }
                            } label: {
                                Image(systemName: "trash").foregroundColor(.red)
                            }
                            .buttonStyle(.borderless)
                        }
                        HStack(spacing: 8) {
                            customField("Qty", text: $line.qtyText, width: 56, keyboard: .numberPad)
                            customField("Price", text: $line.priceText, width: 84, keyboard: .decimalPad)
                            customField("GST %", text: $line.gstText, width: 64, keyboard: .decimalPad)
                            Spacer()
                            VStack(alignment: .trailing, spacing: 2) {
                                Text("Line total").font(.caption2).foregroundColor(.secondary)
                                Text(inr(line.lineTotal)).font(.subheadline).bold()
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
                Button {
                    customLines.append(CustomLineDraft())
                } label: {
                    Label("Add custom item", systemImage: "plus.circle.fill")
                }
            } header: {
                Text("Custom items").textCase(nil)
            } footer: {
                Text("Type any product, its price and GST%. Added to the order total; price is not from the catalogue.")
                    .font(.caption2)
            }
        }
    }

    private func customField(_ label: String, text: Binding<String>, width: CGFloat, keyboard: UIKeyboardType) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption2).foregroundColor(.secondary)
            TextField(label, text: text)
                .keyboardType(keyboard)
                .multilineTextAlignment(.center)
                .textFieldStyle(.roundedBorder)
                .frame(width: width)
        }
    }

    // ── Order summary (receipt) after Preview ─────────────────────────────
    private func receiptList(_ p: OrderPreview) -> some View {
        List {
            Section {
                ForEach(Array(p.lines.enumerated()), id: \.offset) { _, line in
                    receiptRow(line)
                }
            } header: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Order summary").font(.headline).foregroundColor(.primary)
                    Text([displayDealerName, "\(p.lines.count) line\(p.lines.count == 1 ? "" : "s")"].compactMap { $0 }.joined(separator: "  ·  "))
                        .font(.caption)
                }
                .textCase(nil)
            }
            // Custom lines are priced on the client (not by the server Preview),
            // so they stay editable here and are added to the grand total below.
            customSection
            Section {
                totals(p.totals)
                if customTotal > 0 {
                    HStack {
                        Text("Custom items").font(.caption).foregroundColor(.secondary)
                        Spacer()
                        Text(inr(customTotal)).font(.caption)
                    }
                }
                HStack {
                    Text("Grand total").bold()
                    Spacer()
                    Text(inr(grandDisplay)).bold()
                }
            }
            appliedOffersSection(p.applied_schemes)
            orderCopySection
        }
        .listStyle(.insetGrouped)
    }

    /// The offers the engine applied, named. Same reason as the Confirm Order
    /// screen: a discount on the total with no scheme against it is a figure a
    /// rep cannot explain to the dealer who is reading it upside down.
    @ViewBuilder
    private func appliedOffersSection(_ schemes: [AppliedSchemeRef]?) -> some View {
        let labels = (schemes ?? []).compactMap { $0.label }
        if !labels.isEmpty {
            Section {
                ForEach(Array(labels.enumerated()), id: \.offset) { _, label in
                    HStack(spacing: 8) {
                        Image(systemName: "tag.fill").font(.caption).foregroundColor(.green)
                        Text(label).font(.subheadline)
                    }
                }
            } header: {
                Text(labels.count == 1 ? L10n.t("Offer applied") : L10n.t("Offers applied")).textCase(nil)
            }
        }
    }

    private func receiptRow(_ line: PricedLine) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(line.sku_name ?? line.sku_code ?? line.sku_id).font(.subheadline).bold()
                    if line.is_free_good == true {
                        Text("FREE").font(.caption2).bold()
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color.green.opacity(0.2)).foregroundColor(.green)
                            .clipShape(Capsule())
                    }
                }
                Text("\(line.qty) × \(inr(line.unit_price))" + (line.gst_rate > 0 ? "  ·  GST \(Int(line.gst_rate))%" : ""))
                    .font(.caption).foregroundColor(.secondary)
            }
            Spacer()
            Text(inr(line.total)).font(.subheadline).bold()
        }
        .padding(.vertical, 2)
    }

    private var groupedItems: [(String, [CatalogueItem])] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let items = vm.catalogue?.items ?? []
        let filtered = q.isEmpty ? items : items.filter {
            ($0.sku_name ?? "").lowercased().contains(q) ||
            ($0.sku_code ?? "").lowercased().contains(q) ||
            ($0.category ?? "").lowercased().contains(q)
        }
        let groups = Dictionary(grouping: filtered) { ($0.category?.isEmpty == false ? $0.category! : "Other") }
        return groups.sorted { $0.key < $1.key }
    }

    private var catalogueList: some View {
        List {
            if let cc = vm.catalogue?.customer_class, !cc.isEmpty {
                Text("Price class: \(cc)").font(.caption).foregroundColor(.secondary)
            }
            if (vm.catalogue?.items ?? []).isEmpty {
                Text("No orderable SKUs for this dealer's price list.").foregroundColor(.secondary)
            } else {
                ForEach(groupedItems, id: \.0) { (category, rows) in
                    Section(header: Text(category.uppercased())) {
                        ForEach(rows) { item in
                            catalogueRow(item)
                        }
                    }
                }
            }
            // Ad-hoc custom lines can be added alongside catalogue items.
            customSection
        }
        .listStyle(.plain)
        .searchable(text: $query, prompt: "Search by name, code or category")
    }

    private func catalogueRow(_ item: CatalogueItem) -> some View {
        let qty = vm.cartQty[item.sku_id] ?? 0
        let minQ = Int(item.min_qty ?? 0)
        let maxQ = Int(item.max_qty ?? 0)
        return HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.sku_name ?? item.sku_code ?? item.sku_id).font(.subheadline).bold()
                Text(["\(item.uom)", "MRP \(inr(item.mrp))", inr(item.base_price),
                      OrderShare.catalogueSlip(item)].compactMap { $0 }.joined(separator: "  ·  "))
                    .font(.caption).foregroundColor(.secondary)
                if minQ > 0 || maxQ > 0 {
                    Text([(minQ > 0 ? "Min \(minQ)" : nil), (maxQ > 0 ? "Max \(maxQ)" : nil)]
                            .compactMap { $0 }.joined(separator: " · "))
                        .font(.caption2).foregroundColor(.orange)
                }
            }
            Spacer()
            qtyField(item: item, qty: qty)
        }
    }

    // Editable quantity box (replaces the +/- stepper): the rep types the quantity.
    // Empty box == 0 (line removed from cart).
    private func qtyField(item: CatalogueItem, qty: Int) -> some View {
        TextField("Qty", text: Binding(
            get: { qty > 0 ? String(qty) : "" },
            set: { newVal in
                let digits = String(newVal.filter { $0.isNumber }.prefix(6))
                vm.setQty(skuId: item.sku_id, qty: Int(digits) ?? 0)
            }
        ))
        .keyboardType(.numberPad)
        .multilineTextAlignment(.center)
        .frame(width: 72)
        .textFieldStyle(.roundedBorder)
    }

    // ── Footer: credit + totals + Preview/Place ────────────────────────────
    private var hasCatalogueCart: Bool { !cartIsEmpty }
    private var hasCustom: Bool { !validCustom.isEmpty }
    // A dealer with catalogue items must be priced (Preview) before placing.
    private var needsPreview: Bool { dealerId != nil && hasCatalogueCart && vm.preview == nil }

    @ViewBuilder
    private var footer: some View {
        VStack(spacing: 10) {
            if let c = vm.preview?.credit, c.statusValue != "na" {
                HStack {
                    Image(systemName: "creditcard")
                    Text(creditHeadline(c)).font(.caption).bold()
                    Spacer()
                }
                .foregroundColor(creditColor(c.statusValue))
            }
            if let err = vm.submitError ?? vm.previewError {
                Text(err).font(.caption).foregroundColor(.red).frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                VStack(alignment: .leading) {
                    if vm.preview != nil || hasCustom || hasCatalogueCart {
                        Text(grandLabel).font(.caption).foregroundColor(.secondary)
                        Text(inr(grandDisplay)).font(.title3).bold()
                    } else {
                        Text("Order value").font(.caption).foregroundColor(.secondary)
                        Text(inr(0)).font(.title3).bold()
                    }
                }
                Spacer()
                if needsPreview {
                    Button(vm.previewing ? "Pricing…" : "Preview") {
                        if let id = dealerId { Task { await vm.runPreviewDealer(distributorId: id) } }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(vm.previewing || !hasCatalogueCart)
                } else {
                    Button(vm.submitting ? "Placing…" : "Place order") { place() }
                        .buttonStyle(.borderedProminent)
                        .disabled(vm.submitting || grandDisplay <= 0 || (!hasCatalogueCart && !hasCustom))
                }
            }
        }
        .padding()
    }

    private var grandLabel: String {
        if vm.preview != nil { return "Grand total" }
        let parts = "\(cartLines) item\(cartLines == 1 ? "" : "s"), \(validCustom.count) custom"
        return "Order value · \(parts)"
    }

    private func place() {
        let custom = validCustom.map {
            CustomLineInput(product_name: $0.productName.trimmingCharacters(in: .whitespaces),
                            qty: $0.qty, unit_price: $0.price, gst_rate: $0.gst)
        }
        Task {
            guard let outcome = await vm.submitDealer(distributorId: dealerId, dealerName: displayDealerName,
                                                      customItems: custom, idempotencyKey: draftKey,
                                                      orderCopyUrl: orderCopyUrl) else { return }
            switch outcome {
            case .synced, .queued:
                dismiss()
            case .rejected:
                // That key is spent; a corrected order goes out under a new one.
                draftKey = DistributionQueuePolicy.newKey(prefix: DistributionQueuePolicy.orderKeyPrefix)
            }
        }
    }

    private func totals(_ t: OrderTotals) -> some View {
        VStack(spacing: 2) {
            totalRow("Taxable", t.taxable_value)
            if t.discount_total > 0 { totalRow("Discount", -t.discount_total) }
            totalRow("CGST", t.cgst)
            totalRow("SGST", t.sgst)
            if t.igst > 0 { totalRow("IGST", t.igst) }
            if t.cess > 0 { totalRow("Cess", t.cess) }
        }
    }

    private func totalRow(_ label: String, _ value: Double) -> some View {
        HStack {
            Text(label).font(.caption).foregroundColor(.secondary)
            Spacer()
            Text(inr(value)).font(.caption)
        }
    }

    private func creditHeadline(_ c: Credit) -> String {
        switch c.statusValue {
        case "exceeded":
            let over = max(0, (c.projected_balance ?? 0) - (c.credit_limit ?? 0))
            return "Over credit limit by \(inr(over))"
        case "warning":
            return "Nearing credit limit · \(inr(c.available ?? 0)) left"
        default:
            return "Within credit limit"
        }
    }

    private func creditColor(_ status: String) -> Color {
        switch status {
        case "exceeded": return .red
        case "warning":  return .orange
        default:         return .green
        }
    }

    private func inr(_ v: Double) -> String {
        let n = NSNumber(value: v)
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.minimumFractionDigits = 2
        f.maximumFractionDigits = 2
        f.groupingSeparator = ","
        f.usesGroupingSeparator = true
        return "₹" + (f.string(from: n) ?? String(format: "%.2f", v))
    }
}

/// One editable ad-hoc order line in the UI. Converted to `CustomLineInput` (the
/// wire model) at submit time. `isValid` lines (named + qty > 0) are the ones sent.
private struct CustomLineDraft: Identifiable {
    let id = UUID()
    var productName: String = ""
    var qtyText: String = ""
    var priceText: String = ""
    var gstText: String = ""

    var qty: Int { Int(qtyText.filter { $0.isNumber }) ?? 0 }
    var price: Double { Double(priceText) ?? 0 }
    var gst: Double { Double(gstText) ?? 0 }
    var isValid: Bool { !productName.trimmingCharacters(in: .whitespaces).isEmpty && qty > 0 }
    var lineTotal: Double {
        let raw = price * Double(qty) * (1 + gst / 100.0)
        return (raw * 100).rounded() / 100
    }
}
