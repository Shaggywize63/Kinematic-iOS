// MY HRMS — the shapes the self-service API answers with, and the few facts the app works out from them.
//
// The server is `/api/v1/my/hrms` (backend repo: src/routes/hrmsSelf.routes.ts). Everything else under
// /api/v1/hrms is master-admin only, because that surface holds PANs, bank accounts and salaries for a whole
// company. This one is a person's own record, and its rules are tighter, not looser:
//
//   * THE PERSON COMES FROM THE TOKEN. There is no employee id in any path, body or model here. Nothing in this
//     file can be pointed at a colleague.
//   * PAN AND BANK ARRIVE MASKED AND STAY MASKED. The server never sends a full value to this app, so there is no
//     property here that could hold one. `pan_masked` is the whole truth the phone gets, and the screens show the
//     server's own sentence about why.
//   * ONLY A FINAL PAYSLIP EXISTS AS FAR AS THIS APP IS CONCERNED. A draft run can still be recomputed wholesale;
//     the server never lists one, so a number shown here is a number the company has decided.
//
// NOTE ON THE FIELD-OVERRIDE CONTRACT (see CLAUDE.md): it governs built-in LEAD / CONTACT / DEAL / ACCOUNT fields,
// which an admin can hide or relabel from the web Settings page. Nothing in My HRMS is one of those — these are a
// person's own employment record, attendance and pay, which no CRM field override describes. So there is no
// `LeadFieldOverridesModel` gate in this module, and that is deliberate rather than an omission.
//
// Property names are snake_case to match the wire exactly, as ExpensesAPI's models do: no key strategy, no mapping
// layer, nothing to drift.

import Foundation

// ───────────────────────────── my profile ─────────────────────────────
struct HrmsManagerRef: Decodable, Equatable {
    let name: String
    let code: String
}

struct HrmsSelfProfile: Decodable, Equatable {
    let id: String
    let code: String
    let name: String
    let email: String
    let mobile: String
    let status: String
    let employment_type: String
    let join_date: String
    let confirmation_date: String?
    let last_working_date: String?
    let entity: String?
    let location: String?
    let department: String?
    let designation: String?
    let reporting_to: HrmsManagerRef?

    /// Masked by the server and never anything else — see the header. e.g. "XXXXXX234F".
    let pan_masked: String?
    let pan_on_file: Bool
    let bank_account_masked: String?
    let bank_name: String?
    let bank_ifsc: String?
    let bank_on_file: Bool
    /// "XXXX XXXX 1234" — only ever the last four digits, because only the last four are stored at all.
    let aadhaar_shown: String?
    let uan: String?
    let pf_member: Bool
    /// The server's own sentence explaining the masking. Shown as written rather than reworded here.
    let masked_notice: String?
}

// ───────────────────────────── my attendance ─────────────────────────────
/// The monthly figures HR has ACCEPTED — what I will be paid on. Absent until somebody accepts a month, which is
/// normal mid-month and is why `HrmsSelfMonth.payroll` is optional.
struct HrmsPayrollFigures: Decodable, Equatable {
    // All Double, including days_in_month: the columns behind present/leave/lop are `numeric` (half days are real),
    // and a Double decodes a whole number too. An Int property would throw the day somebody's half day arrived.
    let days_in_month: Double
    let present_days: Double
    let paid_leave_days: Double
    let weekly_offs: Double
    let holidays: Double
    let lop_days: Double
    let overtime_hours: Double
    let locked: Bool
}

/// One day as the field-force module recorded it. Read-only here: My HRMS never writes attendance.
struct HrmsAttendanceDay: Decodable, Equatable, Identifiable {
    let date: String
    let status: String
    let checkin_at: String?
    let checkout_at: String?
    let working_minutes: Double?
    let regularised: Bool

    var id: String { date }
}

struct HrmsAttendanceSource: Decodable, Equatable {
    let module: String
    let read_only: Bool
}

struct HrmsSelfMonth: Decodable, Equatable {
    let month: String
    /// Nil until HR has accepted a figure for this month.
    let payroll: HrmsPayrollFigures?
    /// The server's sentence about what the figures above mean today. Always shown; never paraphrased.
    let payroll_note: String
    let days: [HrmsAttendanceDay]
    let source: HrmsAttendanceSource?
    let today: String
}

// ───────────────────────────── my payslips ─────────────────────────────
struct HrmsPayslipRow: Decodable, Equatable, Identifiable {
    let id: String
    let month: String
    let gross: Double
    let total_deductions: Double
    let net: Double
    let paid_days: Double
    let lop_days: Double
    let days_in_month: Double
    let overtime_hours: Double
}

struct HrmsPayslipList: Decodable, Equatable {
    let payslips: [HrmsPayslipRow]
    /// "No payslip has been finalised for you yet." — the server's words when there is nothing to show.
    let note: String?
}

struct HrmsPayslipLine: Decodable, Equatable, Identifiable {
    let code: String
    let name: String
    let amount: Double
    let taxable: Bool?

    var id: String { code }
}

struct HrmsPayslipRun: Decodable, Equatable {
    let status: String
    let type: String
}

struct HrmsPayslipEmployee: Decodable, Equatable {
    let code: String
    let name: String
}

struct HrmsPayslipDetail: Decodable, Equatable {
    let id: String
    let month: String
    let run: HrmsPayslipRun?
    let days_in_month: Double
    let paid_days: Double
    let lop_days: Double
    let overtime_hours: Double
    let earnings: [HrmsPayslipLine]
    let deductions: [HrmsPayslipLine]
    /// What the company pays on top (its PF / ESI share). Not part of net, and labelled as such on screen.
    let employer: [HrmsPayslipLine]
    let reimbursements: [HrmsPayslipLine]
    let gross: Double
    let total_deductions: Double
    let net: Double
    let employer_cost: Double
    let employee: HrmsPayslipEmployee?
}

// ───────────────────────────── my leave ─────────────────────────────
struct HrmsLeaveBalance: Decodable, Equatable, Identifiable {
    let leave_type_id: String
    let code: String
    let name: String
    let paid: Bool
    let opening: Double
    let accrued: Double
    let used: Double
    let balance: Double
    /// False when no HRMS balance row exists for me — a zero that means "not set up", not "none left".
    let on_file: Bool

    var id: String { leave_type_id }
}

struct HrmsSelfLeave: Decodable, Equatable {
    let year: Int
    let balances: [HrmsLeaveBalance]
    /// "hrms" — which module these balances came from. Leave lives in both until it is unified, and a zero means
    /// different things depending on which one answered, so the screen says which.
    let source: String?
    let note: String?
}

// ───────────────────────────── one call for the home screen ─────────────────────────────
struct HrmsSelfBootstrap: Decodable, Equatable {
    let linked: Bool
    let employee_id: String
    let profile: HrmsSelfProfile
    let attendance: HrmsSelfMonth
    let payslips: [HrmsPayslipRow]
    let leave: HrmsSelfLeave?
    let server_time: String?
}

// ───────────────────────────── the facts the app works out ─────────────────────────────
/// What a person can act on before payday, derived from the month the server sent. Deliberately small: these are
/// counts of what is and is not recorded, never a judgement about somebody's attendance, and never a second opinion
/// on the payroll figure — the accepted figure is HR's, and the app shows it as given.
struct MyMonthFacts: Equatable {
    /// Days in the month that have a record of any kind from the field-force module.
    let recordedDays: Int
    /// Days of the month that have happened (today, for the current month; the whole month for a past one).
    let daysSoFar: Int
    /// Days that have happened with NOTHING recorded. This is the number worth raising with HR: a day nobody
    /// recorded is not evidence that somebody was absent, and the payroll bridge will not count it either way until
    /// a human decides.
    let nothingRecorded: Int
    /// Days with a check-in and no check-out, not counting today (an open day today is just a day still going).
    let openCheckIns: Int
    /// How many days carry each status, highest count first then alphabetically — for a plain breakdown.
    let byStatus: [MyMonthStatusCount]
}

/// One status and how many days carry it. A struct rather than a tuple so a `ForEach` can draw it straight.
struct MyMonthStatusCount: Equatable, Identifiable {
    let status: String
    let days: Int

    var id: String { status }
}

enum MyHrmsFacts {
    /// Days in a "YYYY-MM". Hand-rolled rather than Calendar so it answers the same on every device and in a test.
    static func daysIn(month: String) -> Int {
        let parts = month.split(separator: "-")
        guard parts.count >= 2, let y = Int(parts[0]), let m = Int(parts[1]), (1...12).contains(m) else { return 30 }
        switch m {
        case 1, 3, 5, 7, 8, 10, 12: return 31
        case 4, 6, 9, 11:           return 30
        default:                    return (y % 4 == 0 && y % 100 != 0) || y % 400 == 0 ? 29 : 28
        }
    }

    static func facts(_ m: HrmsSelfMonth) -> MyMonthFacts {
        let total = m.payroll.map { Int($0.days_in_month) } ?? daysIn(month: m.month)
        // The current month has only run as far as today; a past or future month is taken whole or not at all.
        let isCurrent = m.today.hasPrefix(m.month)
        let soFar: Int
        if isCurrent {
            soFar = min(total, Int(m.today.split(separator: "-").last.flatMap { Int($0) } ?? total))
        } else {
            soFar = m.today > m.month ? total : 0
        }

        let dates = Set(m.days.map { $0.date })
        let open = m.days.filter { $0.checkin_at != nil && $0.checkout_at == nil && $0.date != m.today }.count

        var counts: [String: Int] = [:]
        for d in m.days { counts[d.status, default: 0] += 1 }
        let byStatus = counts
            .map { MyMonthStatusCount(status: $0.key, days: $0.value) }
            .sorted { $0.days != $1.days ? $0.days > $1.days : $0.status < $1.status }

        return MyMonthFacts(
            recordedDays: dates.count,
            daysSoFar: soFar,
            nothingRecorded: max(0, soFar - dates.count),
            openCheckIns: open,
            byStatus: byStatus
        )
    }

    /// "2026-11" → "Nov 2026", the same shape the web and the server use.
    static func monthLabel(_ month: String) -> String {
        let names = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        let parts = month.split(separator: "-")
        guard parts.count >= 2, let y = Int(parts[0]), let m = Int(parts[1]), (1...12).contains(m) else { return month }
        return "\(names[m - 1]) \(y)"
    }

    /// "2026-11-07" → "7 Nov 2026". Returns the input unchanged if it is not a date.
    static func dayLabel(_ date: String) -> String {
        let names = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        let parts = date.prefix(10).split(separator: "-")
        guard parts.count == 3, let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]), (1...12).contains(m) else { return date }
        return "\(d) \(names[m - 1]) \(y)"
    }

    /// The month before a "YYYY-MM", and the one after. Used by the month stepper.
    static func shift(month: String, by delta: Int) -> String {
        let parts = month.split(separator: "-")
        guard parts.count >= 2, let y = Int(parts[0]), let m = Int(parts[1]), (1...12).contains(m) else { return month }
        let zero = (y * 12 + (m - 1)) + delta
        let ny = zero / 12
        let nm = zero % 12 + 1
        return "\(ny)-\(nm < 10 ? "0" : "")\(nm)"
    }

    /// A day count as a person writes it: 21, or 20.5 when it really is a half day.
    static func days(_ v: Double) -> String {
        v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v)
    }

    /// Rupees, whole, grouped — the format the payslip screens use. Negative values keep their sign.
    static func rupees(_ v: Double) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = Locale(identifier: "en_IN")
        f.maximumFractionDigits = 0
        return "₹" + (f.string(from: NSNumber(value: v)) ?? String(Int(v)))
    }

    /// A status as a label. Unknown statuses are humanised rather than hidden, so a new server value still reads.
    static func statusLabel(_ status: String) -> String {
        switch status {
        case "checked_out": return "Full day"
        case "checked_in":  return "Checked in"
        case "on_break":    return "On break"
        case "half_day":    return "Half day"
        case "on_leave":    return "On leave"
        case "absent":      return "Absent"
        case "holiday":     return "Holiday"
        case "weekly_off":  return "Weekly off"
        default:            return status.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }
}
