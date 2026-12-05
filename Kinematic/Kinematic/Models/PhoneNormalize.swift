import Foundation

/// Sanitise a typed, pasted or scanned Indian mobile number down to the digits the CRM stores.
///
/// THE BUG THIS FIXES. Every phone field here kept the FIRST ten digits of whatever arrived
/// (`raw.filter { $0.isNumber }.prefix(10)`). A visiting card prints "+91 98765 43210", so the field kept
/// `9198765432` — a different number, with the last two digits silently gone.
///
/// The prefixes that sit in front of a number are stripped first, so the ten digits left are the subscriber
/// number:
///
///     +91 98765 43210  ->  9876543210        0091 9876543210  ->  9876543210
///     098765 43210     ->  9876543210        9876543210       ->  9876543210  (untouched)
///
/// Typing is deliberately unaffected: an eleventh keystroke on a number with no recognisable prefix is still
/// dropped, exactly as before, so digits never shift under the cursor.
func normalizeIndianMobileInput(_ raw: String?, maxDigits: Int = 10) -> String {
    var d = (raw ?? "").filter { $0.isNumber }
    if d.count > maxDigits {
        // In the order they appear in front of a number: IDD, country code, STD trunk zero.
        if d.hasPrefix("00") { d = String(d.dropFirst(2)) }
        if d.count > maxDigits && d.hasPrefix("91") { d = String(d.dropFirst(2)) }
        while d.count > maxDigits && d.hasPrefix("0") { d = String(d.dropFirst(1)) }
    }
    return String(d.prefix(maxDigits))
}
