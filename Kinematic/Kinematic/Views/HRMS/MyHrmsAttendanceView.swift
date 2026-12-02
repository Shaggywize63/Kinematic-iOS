// MY HRMS — my month: the figures HR has ACCEPTED, beside my own check-ins day by day.
//
// WHY BOTH, SIDE BY SIDE. These are two different things and people conflate them, expensively:
//
//   `payroll`  — the monthly figures HR has accepted. This is what I will be PAID on. Absent until somebody
//                accepts a month, which is normal mid-month.
//   `days`     — my own check-ins from the field-force module, as they stand right now.
//
// Showing only the accepted figure leaves somebody unable to see why it is what it is. Showing only the check-ins
// lets them believe a day they punched is already counted. The point of the pair is that a person can see the gap
// themselves and raise it BEFORE payday rather than after.
//
// WHAT THIS SCREEN NEVER DOES: recompute, correct or second-guess the accepted figure. HR's number is shown as
// given, with the server's own note about whether it can still change. The app's only addition is a count of days
// with NOTHING recorded — because a day nobody recorded is not evidence of absence, the payroll bridge counts it
// neither way until a human decides, and that is exactly the thing worth raising.
//
// It also never writes. Attendance belongs to the field-force module; this is a read.

import SwiftUI

struct MyHrmsAttendanceView: View {
    let startMonth: String

    @State private var month: String = ""
    @State private var data: HrmsSelfMonth?
    @State private var loading = true
    @State private var notLinked: String?
    @State private var failure: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                monthStepper

                if loading && data == nil {
                    HStack { Spacer(); ProgressView().padding(.top, 50); Spacer() }
                } else if let sentence = notLinked {
                    message(icon: "person.badge.key", sentence)
                } else if let m = data {
                    acceptedCard(m)
                    factsCard(m)
                    daysList(m)
                } else if let failure = failure {
                    message(icon: "exclamationmark.triangle", failure)
                }
            }
            .padding()
        }
        .navigationTitle("My attendance")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task {
            if month.isEmpty { month = startMonth }
            await load()
        }
    }

    private func load() async {
        loading = true
        notLinked = nil
        failure = nil
        do {
            data = try await HrmsSelfAPI.shared.attendance(month: month.isEmpty ? nil : month)
            if month.isEmpty { month = data?.month ?? "" }
        } catch let e as HrmsSelfAPIError where e.isNotLinked {
            data = nil
            notLinked = e.errorDescription ?? HrmsSelfAPI.notLinkedFallback
        } catch is CancellationError {
            // Left the screen mid-load.
        } catch {
            failure = (error as? LocalizedError)?.errorDescription ?? "Couldn't load this month."
        }
        loading = false
    }

    // ── the month stepper ─────────────────────────────────────────────────────
    private var monthStepper: some View {
        HStack {
            Button {
                month = MyHrmsFacts.shift(month: month, by: -1)
                Task { await load() }
            } label: {
                Image(systemName: "chevron.left").font(.system(size: 14, weight: .semibold))
            }
            Spacer()
            Text(MyHrmsFacts.monthLabel(month))
                .font(.system(size: 15, weight: .semibold))
            Spacer()
            Button {
                month = MyHrmsFacts.shift(month: month, by: 1)
                Task { await load() }
            } label: {
                Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold))
            }
            // A future month is reachable and simply has nothing in it; the server answers the same way, and
            // pretending the button is disabled would only invite guessing about why.
            .disabled(isAtOrBeyondCurrentMonth)
            .opacity(isAtOrBeyondCurrentMonth ? 0.3 : 1)
        }
        .padding(.horizontal, 4)
    }

    /// True when stepping forward would leave the month the server considers "now".
    private var isAtOrBeyondCurrentMonth: Bool {
        guard let today = data?.today, today.count >= 7 else { return false }
        return month >= String(today.prefix(7))
    }

    // ── what HR has accepted ──────────────────────────────────────────────────
    @ViewBuilder
    private func acceptedCard(_ m: HrmsSelfMonth) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("What payroll will use").font(.system(size: 12, weight: .semibold)).foregroundColor(.secondary)
                Spacer()
                if let f = m.payroll, f.locked {
                    Text("FINAL")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(Brand.success)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Brand.success.opacity(0.12))
                        .cornerRadius(5)
                }
            }
            if let f = m.payroll {
                let cols = [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())]
                LazyVGrid(columns: cols, spacing: 10) {
                    figure("Present", MyHrmsFacts.days(f.present_days))
                    figure("Paid leave", MyHrmsFacts.days(f.paid_leave_days))
                    figure("Loss of pay", MyHrmsFacts.days(f.lop_days), tint: f.lop_days > 0 ? Brand.caution : .primary)
                    figure("Weekly offs", MyHrmsFacts.days(f.weekly_offs))
                    figure("Holidays", MyHrmsFacts.days(f.holidays))
                    figure("Overtime", "\(MyHrmsFacts.days(f.overtime_hours)) h")
                }
            } else {
                Text("No figure accepted for this month yet.")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(.secondary)
            }
            // Verbatim from the server: whether these figures are final, provisional, or absent.
            Text(m.payroll_note)
                .font(.system(size: 12))
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color(uiColor: .secondarySystemBackground))
        .cornerRadius(14)
    }

    // ── what my own days add up to ────────────────────────────────────────────
    @ViewBuilder
    private func factsCard(_ m: HrmsSelfMonth) -> some View {
        let facts = MyHrmsFacts.facts(m)
        VStack(alignment: .leading, spacing: 10) {
            Text("My own check-ins").font(.system(size: 12, weight: .semibold)).foregroundColor(.secondary)
            HStack(spacing: 0) {
                figure("Days recorded", "\(facts.recordedDays)")
                figure("Days so far", "\(facts.daysSoFar)")
                figure("Nothing recorded", "\(facts.nothingRecorded)", tint: facts.nothingRecorded > 0 ? Brand.caution : .primary)
            }
            if !facts.byStatus.isEmpty {
                // An adaptive grid rather than a hand-written flow layout: two files in this app already carry a
                // private one each, and a third copy is not worth a chip row.
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 6)], alignment: .leading, spacing: 6) {
                    ForEach(facts.byStatus) { s in
                        Text("\(MyHrmsFacts.statusLabel(s.status)) · \(s.days)")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color(uiColor: .tertiarySystemBackground))
                            .cornerRadius(6)
                    }
                }
            }
            if facts.nothingRecorded > 0 {
                Text("A day with nothing recorded isn't counted as present or as absent. Payroll won't decide it for you — raise it with HR before the run.")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if facts.openCheckIns > 0 {
                Text(facts.openCheckIns == 1
                     ? "1 day has a check-in with no check-out."
                     : "\(facts.openCheckIns) days have a check-in with no check-out.")
                    .font(.system(size: 12))
                    .foregroundColor(Brand.caution)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color(uiColor: .secondarySystemBackground))
        .cornerRadius(14)
    }

    // ── day by day ────────────────────────────────────────────────────────────
    @ViewBuilder
    private func daysList(_ m: HrmsSelfMonth) -> some View {
        Text("Day by day").font(.system(size: 12, weight: .semibold)).foregroundColor(.secondary).padding(.top, 2)
        if m.days.isEmpty {
            Text("Nothing was recorded for you in \(MyHrmsFacts.monthLabel(m.month)).")
                .font(.system(size: 13))
                .foregroundColor(.secondary)
                .padding(.vertical, 20)
                .frame(maxWidth: .infinity, alignment: .center)
        } else {
            VStack(spacing: 0) {
                ForEach(Array(m.days.enumerated()), id: \.element.id) { idx, d in
                    dayRow(d)
                    if idx < m.days.count - 1 { Divider().padding(.leading, 12) }
                }
            }
            .background(Color(uiColor: .secondarySystemBackground))
            .cornerRadius(12)
        }
        if let src = m.source {
            Text("From \(src.module)\(src.read_only ? " — read-only here" : "").")
                .font(.system(size: 11))
                .foregroundColor(.secondary)
                .padding(.horizontal, 2)
        }
    }

    private func dayRow(_ d: HrmsAttendanceDay) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(MyHrmsFacts.dayLabel(d.date))
                    .font(.system(size: 14, weight: .medium))
                HStack(spacing: 6) {
                    Text(MyHrmsFacts.statusLabel(d.status))
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                    if d.regularised {
                        Text("regularised")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(Brand.info)
                    }
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                if let mins = d.working_minutes, mins > 0 {
                    Text("\(Int(mins) / 60)h \(Int(mins) % 60)m")
                        .font(.system(size: 13, weight: .semibold))
                }
                if d.checkin_at != nil && d.checkout_at == nil {
                    Text("no check-out")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(Brand.caution)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    // ── bits ──────────────────────────────────────────────────────────────────
    private func figure(_ label: String, _ value: String, tint: Color = .primary) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(size: 19, weight: .bold)).foregroundColor(tint)
            Text(label).font(.system(size: 11)).foregroundColor(.secondary).lineLimit(1).minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func message(icon: String, _ text: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 36)).foregroundColor(.secondary)
            Text(text)
                .font(.system(size: 13))
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 44)
        .padding(.horizontal, 24)
    }
}
