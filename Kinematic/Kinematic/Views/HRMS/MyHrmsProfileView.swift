// MY HRMS — my employment record, in full.
//
// WHAT "IN FULL" MEANS HERE, because it does not mean what it usually means: every identity document on this screen
// is MASKED, and there is no way to unmask one. The server never sends this app a full PAN or bank account, so there
// is nothing on the device to reveal. The person already knows their own numbers; sending them to a phone only adds
// places for them to leak — a screenshot in a support chat, a logged response body, a phone passed around a depot.
// The only route to a full value is an admin reveal on the web, which writes an access-log row naming who asked and
// why. This screen says so, in the server's own sentence.
//
// WHAT IS NOT HERE, also deliberately: salary structure and CTC. A person's own pay belongs on their payslip, where
// it arrives with the month it applied to, not as a number floating on a profile screen with no date on it.
//
// `pan_on_file` / `bank_on_file` matter separately from the masked values: "nothing on file" is a different fact
// from "on file, shown masked", and only the first is something to go and fix.

import SwiftUI

struct MyHrmsProfileView: View {
    let profile: HrmsSelfProfile

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                section("Me") {
                    field("Name", profile.name)
                    field("Employee code", profile.code)
                    field("Status", MyHrmsFacts.statusLabel(profile.status))
                    field("Employment", MyHrmsFacts.statusLabel(profile.employment_type))
                    field("Email", profile.email)
                    field("Mobile", profile.mobile)
                }

                section("Where I work") {
                    field("Company", profile.entity ?? "")
                    field("Location", profile.location ?? "")
                    field("Department", profile.department ?? "")
                    field("Designation", profile.designation ?? "")
                    if let m = profile.reporting_to {
                        field("Reports to", m.code.isEmpty ? m.name : "\(m.name) (\(m.code))")
                    }
                }

                section("Dates") {
                    field("Joined", MyHrmsFacts.dayLabel(profile.join_date))
                    if let c = profile.confirmation_date, !c.isEmpty { field("Confirmed", MyHrmsFacts.dayLabel(c)) }
                    if let l = profile.last_working_date, !l.isEmpty { field("Last working day", MyHrmsFacts.dayLabel(l)) }
                }

                section("On file") {
                    field("PAN", profile.pan_masked ?? (profile.pan_on_file ? "On file" : "Not on file"))
                    field("Aadhaar", profile.aadhaar_shown ?? "Not on file")
                    field("Bank account", profile.bank_account_masked ?? (profile.bank_on_file ? "On file" : "Not on file"))
                    field("Bank", [profile.bank_name, profile.bank_ifsc].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                    field("UAN", profile.uan ?? "Not on file")
                    field("PF member", profile.pf_member ? "Yes" : "No")
                }

                // The server's sentence about the masking, verbatim.
                if let notice = profile.masked_notice, !notice.isEmpty {
                    HStack(alignment: .top, spacing: 7) {
                        Image(systemName: "lock.shield").font(.system(size: 12)).foregroundColor(.secondary)
                        Text(notice)
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 2)
                }

                Text("Only the last four digits of an Aadhaar are ever stored, so only those can be shown.")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding()
        }
        .navigationTitle("My record")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func section<Content: View>(_ title: String, @ViewBuilder _ rows: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundColor(.secondary)
            VStack(spacing: 0) { rows() }
                .background(Color(uiColor: .secondarySystemBackground))
                .cornerRadius(12)
        }
    }

    /// One label / value row. An empty value is drawn as "—" rather than left blank, so a gap reads as a gap.
    private func field(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(label)
                .font(.system(size: 13))
                .foregroundColor(.secondary)
                .frame(width: 128, alignment: .leading)
            Text(value.isEmpty ? "—" : value)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(value.isEmpty ? .secondary : .primary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color(uiColor: .separator).opacity(0.35)).frame(height: 0.5).padding(.leading, 12)
        }
    }
}
