// MY HRMS — one payslip, with its lines.
//
// FOUR GROUPS, AND THE DIFFERENCE BETWEEN THEM IS THE WHOLE POINT:
//
//   Earnings        add up to gross.
//   Deductions      come off gross to leave net. Net is the figure that reaches a bank account.
//   Reimbursements  are money back, not pay.
//   What the company pays  (PF / ESI employer share) is the company's cost, NOT part of net. It is on the payslip
//                   format people are shown anyway, and leaving it out invites "where did my PF go?" — but it is
//                   labelled so nobody reads it as money they were paid and did not receive.
//
// The totals come from the server, which computed them; this screen adds nothing up and must not, because a number
// the app worked out could disagree with the payslip the company issued.

import SwiftUI

struct MyHrmsPayslipDetailView: View {
    let id: String
    /// Shown in the title while the detail loads, so the screen is never a blank one.
    let month: String

    @State private var slip: HrmsPayslipDetail?
    @State private var loading = true
    @State private var failure: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if loading && slip == nil {
                    HStack { Spacer(); ProgressView().padding(.top, 50); Spacer() }
                } else if let s = slip {
                    header(s)
                    lines("Earnings", s.earnings, total: ("Gross", s.gross))
                    lines("Deductions", s.deductions, total: ("Total deductions", s.total_deductions))
                    if !s.reimbursements.isEmpty {
                        lines("Reimbursements", s.reimbursements, total: nil)
                    }
                    if !s.employer.isEmpty {
                        lines("What the company pays on top", s.employer, total: ("Company cost", s.employer_cost))
                        Text("The company's own PF and ESI share. It is not part of your net pay and does not reach your account — it is shown so your full cost to the company is on the record.")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                            .padding(.horizontal, 2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    netCard(s)
                } else if let failure = failure {
                    VStack(spacing: 10) {
                        Image(systemName: "doc.questionmark").font(.system(size: 36)).foregroundColor(.secondary)
                        Text(failure)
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
            .padding()
        }
        .navigationTitle(MyHrmsFacts.monthLabel(slip?.month ?? month))
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
    }

    private func load() async {
        loading = true
        failure = nil
        do {
            slip = try await HrmsSelfAPI.shared.payslip(id: id)
        } catch is CancellationError {
            // Left the screen mid-load.
        } catch {
            // The same sentence covers a colleague's id and a run still being computed — by design, so neither
            // leaks. It is shown as the server wrote it.
            failure = (error as? LocalizedError)?.errorDescription ?? "That payslip was not found."
        }
        loading = false
    }

    private func header(_ s: HrmsPayslipDetail) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let e = s.employee {
                Text(e.name).font(.system(size: 16, weight: .semibold))
                if !e.code.isEmpty {
                    Text(e.code).font(.system(size: 12)).foregroundColor(.secondary)
                }
            }
            HStack(spacing: 0) {
                figure("Paid days", MyHrmsFacts.days(s.paid_days))
                figure("Of", MyHrmsFacts.days(s.days_in_month))
                figure("Loss of pay", MyHrmsFacts.days(s.lop_days), tint: s.lop_days > 0 ? Brand.caution : .primary)
                figure("Overtime", "\(MyHrmsFacts.days(s.overtime_hours)) h")
            }
            if let run = s.run {
                Text("\(run.type == "regular" ? "Regular payroll" : run.type.replacingOccurrences(of: "_", with: " ").capitalized) · \(run.status == "paid" ? "paid" : "finalised")")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color(uiColor: .secondarySystemBackground))
        .cornerRadius(14)
    }

    @ViewBuilder
    private func lines(_ title: String, _ rows: [HrmsPayslipLine], total: (String, Double)?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundColor(.secondary)
            VStack(spacing: 0) {
                // A payslip can carry two lines with the same code in odd configurations, so the row identity is
                // the position as well as the code — never the code alone.
                ForEach(Array(rows.enumerated()), id: \.offset) { idx, line in
                    HStack {
                        Text(line.name.isEmpty ? line.code : line.name)
                            .font(.system(size: 13))
                        Spacer()
                        Text(MyHrmsFacts.rupees(line.amount))
                            .font(.system(size: 13, weight: .medium))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    if idx < rows.count - 1 { Divider().padding(.leading, 12) }
                }
                if let total = total {
                    Divider().padding(.leading, 12)
                    HStack {
                        Text(total.0).font(.system(size: 13, weight: .semibold))
                        Spacer()
                        Text(MyHrmsFacts.rupees(total.1)).font(.system(size: 14, weight: .bold))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                }
            }
            .background(Color(uiColor: .secondarySystemBackground))
            .cornerRadius(12)
        }
    }

    private func netCard(_ s: HrmsPayslipDetail) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Net pay").font(.system(size: 12, weight: .semibold)).foregroundColor(.secondary)
            Text(MyHrmsFacts.rupees(s.net))
                .font(.system(size: 30, weight: .bold))
                .foregroundColor(Brand.success)
            Text("Gross \(MyHrmsFacts.rupees(s.gross)) less deductions \(MyHrmsFacts.rupees(s.total_deductions))")
                .font(.system(size: 12))
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Brand.success.opacity(0.08))
        .cornerRadius(14)
    }

    private func figure(_ label: String, _ value: String, tint: Color = .primary) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(size: 17, weight: .bold)).foregroundColor(tint)
            Text(label).font(.system(size: 10)).foregroundColor(.secondary).lineLimit(1).minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
