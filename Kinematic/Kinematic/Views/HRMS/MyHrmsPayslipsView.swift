// MY HRMS — my payslips.
//
// ONLY A FINAL PAYSLIP IS EVER HERE, and this is the rule worth understanding rather than working around. A payslip
// from a run still being computed can be replaced wholesale by the next recompute. Showing one would have somebody
// arguing about a number the company has not decided, and would make a later correction look like a pay cut. The
// server lists only `frozen` and `paid` runs, so every figure on this screen is a decided one.
//
// A payslip id that is not mine, and an id from a run still being worked on, both answer with the SAME sentence —
// "That payslip was not found." — so neither a colleague's existence nor a run's state leaks through a 404.
//
// The list is the summary; the detail screen carries the lines. Nothing is cached to disk: a payslip must not
// survive on a phone that gets passed around, and the responses are no-store for the same reason.

import SwiftUI

struct MyHrmsPayslipsView: View {
    @State private var list: HrmsPayslipList?
    @State private var loading = true
    @State private var notLinked: String?
    @State private var failure: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if loading && list == nil {
                    HStack { Spacer(); ProgressView().padding(.top, 50); Spacer() }
                } else if let sentence = notLinked {
                    message(icon: "person.badge.key", sentence)
                } else if let l = list {
                    if l.payslips.isEmpty {
                        message(icon: "doc.text", l.note ?? "No payslip has been finalised for you yet.")
                    } else {
                        ForEach(l.payslips) { slip in
                            NavigationLink(destination: MyHrmsPayslipDetailView(id: slip.id, month: slip.month)) {
                                slipRow(slip)
                            }
                            .buttonStyle(.plain)
                        }
                        Text("Only payslips from a finalised payroll run are listed. A month still being worked on isn't shown, so nothing here can change under you.")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                            .padding(.horizontal, 2)
                            .padding(.top, 4)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else if let failure = failure {
                    message(icon: "exclamationmark.triangle", failure)
                }
            }
            .padding()
        }
        .navigationTitle("My payslips")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
    }

    private func load() async {
        loading = true
        notLinked = nil
        failure = nil
        do {
            list = try await HrmsSelfAPI.shared.payslips()
        } catch let e as HrmsSelfAPIError where e.isNotLinked {
            list = nil
            notLinked = e.errorDescription ?? HrmsSelfAPI.notLinkedFallback
        } catch is CancellationError {
            // Left the screen mid-load.
        } catch {
            failure = (error as? LocalizedError)?.errorDescription ?? "Couldn't load your payslips."
        }
        loading = false
    }

    private func slipRow(_ s: HrmsPayslipRow) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(MyHrmsFacts.monthLabel(s.month))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.primary)
                Text("Paid \(MyHrmsFacts.days(s.paid_days)) of \(MyHrmsFacts.days(s.days_in_month)) days\(s.lop_days > 0 ? " · \(MyHrmsFacts.days(s.lop_days)) loss of pay" : "")")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(MyHrmsFacts.rupees(s.net))
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(.primary)
                Text("net").font(.system(size: 10)).foregroundColor(.secondary)
            }
            Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundColor(.secondary)
        }
        .padding(14)
        .background(Color(uiColor: .secondarySystemBackground))
        .cornerRadius(12)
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
