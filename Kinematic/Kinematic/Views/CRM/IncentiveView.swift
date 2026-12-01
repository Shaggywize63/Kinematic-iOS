// IncentiveView — "Daily Incentive": what the signed-in person earned on a day under a
// unit-slab plan. Distinct from the distribution module's flat-percentage incentive surface.
//
// A rep opens this to answer one question — "what have I made today?" — so the day's payable figure
// is the first and largest thing on the screen, and everything below it explains that number.
//
// Three things this screen takes trouble over, because each is a question the rep would otherwise
// ask a manager:
//
//   1. A zero says WHY. "1 package so far — the incentive starts at 2" is the single most common
//      case on any given morning, and a bare ₹0 reads as a broken app.
//   2. The slab reached is stated with the rate, and the next slab shows what one more sale is
//      worth. Under a retrospective plan that jump is large and non-obvious: going from 4 to 5
//      packages is worth ₹2,000, not ₹800, because every package re-prices.
//   3. An ASM's referral is broken down per report, because the rate is set by each report's own
//      count — the total is impossible to check by hand otherwise.
//
// Figures are derived server-side from deals won on the date, so this number can go DOWN if a deal
// is cancelled or reopened. That is correct, and the footer says so rather than letting it look
// like a glitch.

import SwiftUI

struct IncentiveView: View {
    /// Day shown, IST. Defaults to today; the rep can step back to check yesterday.
    @State private var date: Date = Date()
    @State private var day: DailyIncentive?
    @State private var plans: IncentivePlans?
    @State private var loading = true
    @State private var errorText: String?

    private static let istCalendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Kolkata") ?? .current
        return c
    }()

    private var ymd: String {
        let f = DateFormatter()
        f.calendar = Self.istCalendar
        f.timeZone = Self.istCalendar.timeZone
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    private var dayLabel: String {
        let f = DateFormatter()
        f.calendar = Self.istCalendar
        f.timeZone = Self.istCalendar.timeZone
        f.dateFormat = "EEE, d MMM"
        let today = Self.istCalendar.startOfDay(for: Date())
        let shown = Self.istCalendar.startOfDay(for: date)
        if shown == today { return "Today" }
        if let yesterday = Self.istCalendar.date(byAdding: .day, value: -1, to: today), shown == yesterday { return "Yesterday" }
        return f.string(from: date)
    }

    private var isToday: Bool {
        Self.istCalendar.startOfDay(for: date) == Self.istCalendar.startOfDay(for: Date())
    }

    /// The unit word the plan uses ("package"), so the copy follows the client's own wording.
    private var unit: String { day?.unitLabel ?? plans?.direct?.unitLabel ?? "package" }

    /// Where the direct plan's incentive begins — used to explain a zero honestly.
    private var firstSlabAt: Int? { plans?.direct?.slabs.map(\.minQty).min() }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                dayStepper

                if loading && day == nil {
                    ProgressView().padding(.top, 40)
                } else if let errorText {
                    errorCard(errorText)
                } else if let day, day.noPlan {
                    noPlanCard
                } else if let day {
                    payableCard(day)
                    if day.direct.planName != nil { directCard(day) }
                    if let referral = day.referral { referralCard(referral) }
                    if day.undatedWonDeals > 0 { undatedCard(day.undatedWonDeals) }
                    slabCards
                    footer
                }
            }
            .padding()
        }
        .navigationTitle(ClientFeatures.labelFor("crm_more", "incentive", default: "Daily Incentive"))
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task(id: ymd) { await load() }
    }

    // MARK: - Pieces

    private var dayStepper: some View {
        HStack {
            Button {
                if let d = Self.istCalendar.date(byAdding: .day, value: -1, to: date) { date = d }
            } label: {
                Image(systemName: "chevron.left").font(.system(size: 15, weight: .semibold))
            }
            .accessibilityLabel("Previous day")

            Spacer()
            Text(dayLabel).font(.system(size: 15, weight: .semibold))
            Spacer()

            Button {
                if let d = Self.istCalendar.date(byAdding: .day, value: 1, to: date) { date = d }
            } label: {
                Image(systemName: "chevron.right").font(.system(size: 15, weight: .semibold))
            }
            // A future day has no sales by definition, so stop at today.
            .disabled(isToday)
            .opacity(isToday ? 0.3 : 1)
            .accessibilityLabel("Next day")
        }
        .foregroundColor(Brand.red)
        .padding(.horizontal, 4)
    }

    private func payableCard(_ d: DailyIncentive) -> some View {
        VStack(spacing: 6) {
            Text(d.total > 0 ? "You earned" : "Earned so far")
                .font(.caption).foregroundColor(.secondary)
            Text(IncentiveFormat.inr(d.total))
                .font(.system(size: 40, weight: .bold, design: .rounded))
                .foregroundColor(d.total > 0 ? Brand.red : .secondary)
                .contentTransition(.numericText())
            if let note = IncentiveFormat.zeroExplanation(d.direct, unitLabel: unit, firstSlabAt: firstSlabAt),
               d.referral == nil || d.referral?.total == 0 {
                Text(note)
                    .font(.caption).foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 22)
        .background(Brand.stone)
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Brand.rule, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private func directCard(_ d: DailyIncentive) -> some View {
        card(title: "Your own sales", icon: "person.fill") {
            VStack(spacing: 10) {
                row(label: IncentiveFormat.units(d.direct.qty, unit),
                    value: IncentiveFormat.inr(d.direct.amount),
                    detail: d.direct.ratePerUnit > 0
                        ? "\(IncentiveFormat.inr(d.direct.ratePerUnit)) each"
                        : nil)

                // Under a retrospective plan the next slab is worth far more than one extra unit's
                // rate, so spell the actual jump out. This is the screen's one piece of nudging and
                // it is arithmetic, not marketing.
                if let next = nextSlab(after: d.direct.qty), let plan = plans?.direct {
                    let needed = next.minQty - d.direct.qty
                    let then = next.ratePerUnit * Double(next.minQty)
                    let gain = then - d.direct.amount
                    if needed > 0 && gain > 0 {
                        Divider()
                        HStack(spacing: 8) {
                            Image(systemName: "arrow.up.right.circle.fill")
                                .foregroundColor(Brand.red).font(.system(size: 14))
                            Text("\(IncentiveFormat.units(needed, unit)) more takes the day to \(IncentiveFormat.inr(then)) — \(IncentiveFormat.inr(gain)) more, because every \(plan.unitLabel) re-prices at \(IncentiveFormat.inr(next.ratePerUnit)).")
                                .font(.caption).foregroundColor(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }

    private func referralCard(_ r: IncentiveReferral) -> some View {
        card(title: "Your team", icon: "person.3.fill") {
            VStack(spacing: 10) {
                ForEach(r.lines) { line in
                    row(label: line.name ?? "—",
                        value: IncentiveFormat.inr(line.amount),
                        detail: line.ratePerUnit > 0
                            ? "\(IncentiveFormat.units(line.qty, unit)) · \(IncentiveFormat.inr(line.ratePerUnit)) each"
                            : IncentiveFormat.units(line.qty, unit))
                    if line.id != r.lines.last?.id { Divider() }
                }
                if r.lines.isEmpty {
                    Text("No one reports to you yet.").font(.caption).foregroundColor(.secondary)
                }
                Divider()
                HStack {
                    Text("Team total").font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Text(IncentiveFormat.inr(r.total)).font(.system(size: 15, weight: .bold))
                }
                Text("Each person's rate is set by their own day's count, not the team's combined total.")
                    .font(.caption2).foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func undatedCard(_ n: Int) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.orange)
            Text("\(n) won deal\(n == 1 ? " has" : "s have") no close date, so \(n == 1 ? "it is" : "they are") not counted on any day. Set the close date on the deal to include \(n == 1 ? "it" : "them").")
                .font(.caption).fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.1))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var noPlanCard: some View {
        VStack(spacing: 8) {
            Image(systemName: "indianrupeesign.circle").font(.system(size: 34)).foregroundColor(.secondary)
            Text("No incentive plan").font(.system(size: 15, weight: .semibold))
            Text("Your organisation has not set up an incentive plan yet.")
                .font(.caption).foregroundColor(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 36)
    }

    private func errorCard(_ text: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle").font(.system(size: 28)).foregroundColor(.orange)
            Text(text).font(.footnote).multilineTextAlignment(.center).foregroundColor(.secondary)
            Button("Try again") { Task { await load() } }
                .font(.system(size: 14, weight: .semibold)).foregroundColor(Brand.red)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 30)
    }

    @ViewBuilder
    private var slabCards: some View {
        // Rendered from the plan rows, so a rate revised in the database shows here without an app
        // release.
        if let direct = plans?.direct { slabCard(direct, heading: "Rates — your own sales") }
        if let referral = plans?.referral, referral.appliesToMe {
            slabCard(referral, heading: "Rates — your team")
        }
    }

    private func slabCard(_ plan: IncentivePlanInfo, heading: String) -> some View {
        // Hoisted: a trailing closure cannot sit inside an `if` condition, and sorting once per
        // row would be wasteful anyway.
        let rows = plan.slabs.sorted(by: { $0.minQty < $1.minQty })
        return card(title: heading, icon: "list.number") {
            VStack(spacing: 8) {
                ForEach(rows) { slab in
                    HStack {
                        // Pluralised on the slab's lower bound: "1 package", "2–4 packages".
                        Text("\(slab.rangeLabel) \(plan.unitLabel)\(slab.minQty == 1 && slab.maxQty == 1 ? "" : "s")")
                            .font(.system(size: 13, design: .monospaced))
                        Spacer()
                        Text("\(IncentiveFormat.inr(slab.ratePerUnit)) each")
                            .font(.system(size: 13, weight: .medium, design: .monospaced))
                        // The figure a person checks against their own total.
                        Text("· \(IncentiveFormat.inr(slab.ratePerUnit * Double(slab.minQty)))")
                            .font(.system(size: 12, design: .monospaced)).foregroundColor(.secondary)
                    }
                    if slab.id != rows.last?.id { Divider() }
                }
                Text("The slab you reach applies to every \(plan.unitLabel) that day, not just the last one.")
                    .font(.caption2).foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }
        }
    }

    private var footer: some View {
        Text("Counted from deals won on this date. A cancelled or refunded deal stops counting as soon as it leaves the Won stage, so this figure can change during the day.")
            .font(.caption2).foregroundColor(.secondary)
            .multilineTextAlignment(.center)
            .padding(.top, 2)
    }

    // MARK: - Helpers

    /// The lowest slab above `qty`, or nil when already in the top slab.
    private func nextSlab(after qty: Int) -> IncentiveSlab? {
        plans?.direct?.slabs.filter { $0.minQty > qty }.min { $0.minQty < $1.minQty }
    }

    private func card<Content: View>(title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 7) {
                Image(systemName: icon).font(.system(size: 13)).foregroundColor(Brand.red)
                Text(title).font(.system(size: 13, weight: .semibold))
                Spacer()
            }
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Brand.stone)
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Brand.rule, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private func row(label: String, value: String, detail: String?) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(.system(size: 14))
                if let detail { Text(detail).font(.caption2).foregroundColor(.secondary) }
            }
            Spacer()
            Text(value).font(.system(size: 15, weight: .semibold, design: .rounded))
        }
    }

    private func load() async {
        loading = true
        errorText = nil
        // The plan is needed to explain a zero and to show the next slab, so fetch both; a plan
        // failure alone must not blank the figure the rep came for.
        async let dayTask = IncentiveAPI.shared.myDay(date: ymd)
        async let planTask = IncentiveAPI.shared.plans(date: ymd)

        do {
            day = try await dayTask
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? "Could not load your incentive."
        }
        plans = try? await planTask
        loading = false
    }
}
