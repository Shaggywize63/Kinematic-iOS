// MY HRMS — my leave balances, and which module they came from.
//
// WHY THIS SCREEN SAYS WHERE THE NUMBERS CAME FROM. Leave currently lives in BOTH modules: the field app has its own
// leave requests and balances, and HRMS has its own. They are being unified onto HRMS, and until that is done a zero
// here means one of two very different things:
//
//   * "you have no leave left", or
//   * "no HRMS balance has been set up for you, and the field app's balance is the one in use".
//
// Showing a bare zero would let somebody plan around the wrong one. So the screen prints the server's own note, and
// a type with no HRMS row is drawn as "not set up" rather than as a zero balance. That is the honest reading until
// the two are one.
//
// Applying for leave still happens in the field app's own Leave screen, which this does not duplicate — there is no
// "apply" button here precisely because there would then be two places to apply and two balances to argue about.

import SwiftUI

struct MyHrmsLeaveView: View {
    /// Handed in by the home screen, which already loaded it; the screen can also refresh on its own.
    let leave: HrmsSelfLeave

    @State private var current: HrmsSelfLeave?
    @State private var failure: String?

    private var shown: HrmsSelfLeave { current ?? leave }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Balances").font(.system(size: 12, weight: .semibold)).foregroundColor(.secondary)
                    Spacer()
                    Text(String(shown.year)).font(.system(size: 12)).foregroundColor(.secondary)
                }

                if shown.balances.isEmpty {
                    Text(shown.note ?? "No leave types have been set up for your organisation in HRMS yet.")
                        .font(.system(size: 13))
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 20)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(shown.balances.enumerated()), id: \.element.id) { idx, b in
                            balanceRow(b)
                            if idx < shown.balances.count - 1 { Divider().padding(.leading, 12) }
                        }
                    }
                    .background(Color(uiColor: .secondarySystemBackground))
                    .cornerRadius(12)
                }

                // The server's own note: why a zero might not mean what it looks like.
                if let note = shown.note, !note.isEmpty {
                    HStack(alignment: .top, spacing: 7) {
                        Image(systemName: "info.circle").font(.system(size: 12)).foregroundColor(Brand.info)
                        Text(note)
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.top, 2)
                }

                Text("These are the HRMS balances\(shown.source.map { " (source: \($0))" } ?? ""). To apply for leave, use the Leave screen in the app.")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 2)
                    .fixedSize(horizontal: false, vertical: true)

                if let failure = failure {
                    Text(failure).font(.system(size: 12)).foregroundColor(Brand.caution)
                }
            }
            .padding()
        }
        .navigationTitle("My leave")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
    }

    private func load() async {
        failure = nil
        do { current = try await HrmsSelfAPI.shared.leave() }
        catch is CancellationError { }
        catch { failure = (error as? LocalizedError)?.errorDescription ?? "Couldn't refresh your balances." }
    }

    private func balanceRow(_ b: HrmsLeaveBalance) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(b.name.isEmpty ? b.code : b.name)
                    .font(.system(size: 14, weight: .medium))
                HStack(spacing: 6) {
                    if !b.code.isEmpty {
                        Text(b.code).font(.system(size: 10, weight: .medium)).foregroundColor(.secondary)
                    }
                    Text(b.paid ? "paid" : "unpaid").font(.system(size: 10)).foregroundColor(.secondary)
                }
                if b.on_file {
                    Text("Opened \(MyHrmsFacts.days(b.opening)) · accrued \(MyHrmsFacts.days(b.accrued)) · used \(MyHrmsFacts.days(b.used))")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                }
            }
            Spacer()
            // A type with no HRMS row is NOT a zero balance — it is a balance nobody has set up, and the two must
            // not look the same on a screen somebody plans their year around.
            if b.on_file {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(MyHrmsFacts.days(b.balance))
                        .font(.system(size: 18, weight: .bold))
                        .foregroundColor(b.balance > 0 ? .primary : .secondary)
                    Text("days left").font(.system(size: 10)).foregroundColor(.secondary)
                }
            } else {
                Text("not set up")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(Color(uiColor: .tertiarySystemBackground))
                    .cornerRadius(6)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
    }
}
