// MY HRMS — the home screen. One call (`/my/hrms/bootstrap`), four cards, and a way into each one in full.
//
// WHAT THIS SCREEN IS FOR. A person on a phone wants four answers: am I on record correctly, what is this month
// looking like, what was I paid, and what leave do I have. Those are the four cards, in that order of how often
// somebody asks.
//
// THE THINGS IT WILL NOT DO, and they are the design:
//
//   * IT NEVER SHOWS A FULL PAN OR BANK ACCOUNT. The server sends masked values and nothing else, and the card
//     prints the server's own sentence about why. Nothing here can be tapped to reveal more.
//   * IT NEVER SHOWS A DRAFT PAYSLIP. The server lists only finalised runs, so every figure on this screen is one
//     the company has decided.
//   * IT NEVER ARGUES WITH THE ACCEPTED PAYROLL FIGURE. HR's accepted figure is shown as given, with the server's
//     note about whether it can still change. What the app adds is the one thing a person can act on: how many days
//     of the month have NOTHING recorded — because a day nobody recorded is not evidence of absence, and raising it
//     before payday is easier than after.
//   * IT NEVER PRETENDS A MISSING LINK IS AN EMPTY RECORD. An unlinked login gets the server's sentence, not a
//     screen of zeroes.

import SwiftUI

struct MyHrmsHomeView: View {
    @State private var data: HrmsSelfBootstrap?
    @State private var loading = true
    /// The server's sentence when this login has no employment record yet. Not an error state — a normal one.
    @State private var notLinked: String?
    @State private var failure: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if loading && data == nil {
                    HStack { Spacer(); ProgressView().padding(.top, 60); Spacer() }
                } else if let sentence = notLinked {
                    notLinkedCard(sentence)
                } else if let d = data {
                    profileCard(d.profile)
                    monthCard(d.attendance)
                    payCard(d.payslips)
                    leaveCard(d.leave)
                    footer(d)
                } else if let failure = failure {
                    errorCard(failure)
                }
            }
            .padding()
        }
        .navigationTitle("My HRMS")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
    }

    private func load() async {
        loading = true
        notLinked = nil
        failure = nil
        do {
            data = try await HrmsSelfAPI.shared.bootstrap()
            // This load IS an answer about linked-ness, so the menu gate gets it for free — no second request, and
            // a pull-to-refresh here is the person's own way of asking the question again.
            HrmsLinkStore.shared.record(linked: true)
        } catch let e as HrmsSelfAPIError where e.isNotLinked {
            data = nil
            notLinked = e.errorDescription ?? HrmsSelfAPI.notLinkedFallback
            HrmsLinkStore.shared.record(linked: false)
        } catch is CancellationError {
            // Left the screen mid-load; nothing to say.
        } catch {
            failure = (error as? LocalizedError)?.errorDescription ?? "Couldn't load your record."
        }
        loading = false
    }

    // ── my record ─────────────────────────────────────────────────────────────
    @ViewBuilder
    private func profileCard(_ p: HrmsSelfProfile) -> some View {
        NavigationLink(destination: MyHrmsProfileView(profile: p)) {
            card {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(p.name.isEmpty ? "My record" : p.name)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundColor(.primary)
                        Text([p.designation, p.department].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.system(size: 13))
                            .foregroundColor(.secondary)
                        HStack(spacing: 6) {
                            if !p.code.isEmpty { chip(p.code) }
                            chip(MyHrmsFacts.statusLabel(p.status))
                        }
                        .padding(.top, 2)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundColor(.secondary)
                }
            }
        }
        .buttonStyle(.plain)
    }

    // ── this month ────────────────────────────────────────────────────────────
    @ViewBuilder
    private func monthCard(_ m: HrmsSelfMonth) -> some View {
        let facts = MyHrmsFacts.facts(m)
        NavigationLink(destination: MyHrmsAttendanceView(startMonth: m.month)) {
            card {
                VStack(alignment: .leading, spacing: 10) {
                    rowHeader("This month", MyHrmsFacts.monthLabel(m.month))
                    if let f = m.payroll {
                        HStack(spacing: 0) {
                            figure("Present", MyHrmsFacts.days(f.present_days))
                            figure("Paid leave", MyHrmsFacts.days(f.paid_leave_days))
                            figure("Loss of pay", MyHrmsFacts.days(f.lop_days), tint: f.lop_days > 0 ? Brand.caution : .primary)
                        }
                    } else {
                        Text("No figure accepted yet")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(.secondary)
                    }
                    // The server's own words about what the figures above mean today — whether they are final,
                    // provisional, or not there at all.
                    Text(m.payroll_note)
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    if facts.nothingRecorded > 0 {
                        note(
                            icon: "questionmark.circle",
                            tint: Brand.caution,
                            text: facts.nothingRecorded == 1
                                ? "1 day this month has nothing recorded. A day nobody recorded isn't counted either way — raise it with HR before payroll runs."
                                : "\(facts.nothingRecorded) days this month have nothing recorded. A day nobody recorded isn't counted either way — raise it with HR before payroll runs."
                        )
                    }
                    if facts.openCheckIns > 0 {
                        note(
                            icon: "clock.badge.exclamationmark",
                            tint: Brand.caution,
                            text: facts.openCheckIns == 1
                                ? "1 day has a check-in with no check-out."
                                : "\(facts.openCheckIns) days have a check-in with no check-out."
                        )
                    }
                }
            }
        }
        .buttonStyle(.plain)
    }

    // ── pay ───────────────────────────────────────────────────────────────────
    @ViewBuilder
    private func payCard(_ slips: [HrmsPayslipRow]) -> some View {
        NavigationLink(destination: MyHrmsPayslipsView()) {
            card {
                VStack(alignment: .leading, spacing: 10) {
                    rowHeader("Pay", slips.isEmpty ? "" : "\(slips.count) payslip\(slips.count == 1 ? "" : "s")")
                    if let latest = slips.first {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(MyHrmsFacts.rupees(latest.net))
                                .font(.system(size: 24, weight: .bold))
                                .foregroundColor(.primary)
                            Text("net · \(MyHrmsFacts.monthLabel(latest.month))")
                                .font(.system(size: 13))
                                .foregroundColor(.secondary)
                        }
                        Text("Gross \(MyHrmsFacts.rupees(latest.gross)) · deductions \(MyHrmsFacts.rupees(latest.total_deductions))")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                    } else {
                        Text("No payslip has been finalised for you yet.")
                            .font(.system(size: 13))
                            .foregroundColor(.secondary)
                    }
                }
            }
        }
        .buttonStyle(.plain)
    }

    // ── leave ─────────────────────────────────────────────────────────────────
    @ViewBuilder
    private func leaveCard(_ lv: HrmsSelfLeave?) -> some View {
        if let lv = lv {
            NavigationLink(destination: MyHrmsLeaveView(leave: lv)) {
                card {
                    VStack(alignment: .leading, spacing: 10) {
                        rowHeader("Leave", String(lv.year))
                        let withBalance = lv.balances.filter { $0.on_file }
                        if withBalance.isEmpty {
                            Text(lv.note ?? "No HRMS leave balance has been set up for you yet.")
                                .font(.system(size: 12))
                                .foregroundColor(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        } else {
                            HStack(spacing: 0) {
                                ForEach(withBalance.prefix(3)) { b in
                                    figure(b.code.isEmpty ? b.name : b.code, MyHrmsFacts.days(b.balance))
                                }
                            }
                        }
                    }
                }
            }
            .buttonStyle(.plain)
        }
    }

    // ── chrome ────────────────────────────────────────────────────────────────
    @ViewBuilder
    private func footer(_ d: HrmsSelfBootstrap) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let notice = d.profile.masked_notice, !notice.isEmpty {
                Text(notice)
            }
            if let src = d.attendance.source {
                Text("Day-by-day attendance comes from \(src.module)\(src.read_only ? ", and is not changed here" : "").")
            }
        }
        .font(.system(size: 11))
        .foregroundColor(.secondary)
        .padding(.top, 2)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func notLinkedCard(_ sentence: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "person.badge.key")
                .font(.system(size: 46))
                .foregroundColor(.secondary)
            Text("Not linked yet")
                .font(.system(size: 17, weight: .semibold))
            // The server's sentence, verbatim: it tells the person what to do.
            Text(sentence)
                .font(.system(size: 13))
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 50)
        .padding(.horizontal, 24)
    }

    private func errorCard(_ message: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 36))
                .foregroundColor(Brand.caution)
            Text(message)
                .font(.system(size: 13))
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Text("Pull to refresh.")
                .font(.system(size: 12))
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 44)
        .padding(.horizontal, 24)
    }

    @ViewBuilder
    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(Color(uiColor: .secondarySystemBackground))
            .cornerRadius(14)
    }

    private func rowHeader(_ title: String, _ trailing: String) -> some View {
        HStack {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundColor(.secondary)
            Spacer()
            if !trailing.isEmpty {
                Text(trailing).font(.system(size: 12)).foregroundColor(.secondary)
            }
            Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundColor(.secondary)
        }
    }

    private func figure(_ label: String, _ value: String, tint: Color = .primary) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(size: 20, weight: .bold)).foregroundColor(tint)
            Text(label).font(.system(size: 11)).foregroundColor(.secondary).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func chip(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundColor(.secondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Color(uiColor: .tertiarySystemBackground))
            .cornerRadius(6)
    }

    private func note(icon: String, tint: Color, text: String) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: icon).font(.system(size: 12)).foregroundColor(tint)
            Text(text)
                .font(.system(size: 12))
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 2)
    }
}
