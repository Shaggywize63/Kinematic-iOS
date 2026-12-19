//
//  DutyConsentNotice.swift
//  Kinematic CRM
//
//  DPDP §5 — the "what we collect and why" notice shown once, before the
//  FIRST GPS fix or selfie capture tied to attendance, and before the OS
//  permission prompt fires. Mirrors `LocationGate` in LocationHonesty.swift:
//  the attendance flow checks `DutyConsent.noticeIfUnseen(_:)` and, if a
//  notice comes back, shows it and RETURNS — the rep simply taps Check In
//  again once they dismiss it, the same "retry after resolving" shape the
//  location gate already uses. Nothing here blocks or replaces the existing
//  permission flow; it only ever runs once per device per kind.
//

import SwiftUI

/// Drives the one-time notice sheet. `kind` picks the wording — location
/// (GPS during duty hours) or biometric (the face-recognition signature taken
/// at check-in).
struct DutyConsentNotice: Identifiable {
    enum Kind {
        case location
        case biometric
    }
    let id = UUID()
    let kind: Kind
}

enum DutyConsent {
    static let seenLocationKey = "hasSeenLocationConsentNotice"
    static let seenBiometricKey = "hasSeenBiometricConsentNotice"

    private static func key(for kind: DutyConsentNotice.Kind) -> String {
        kind == .location ? seenLocationKey : seenBiometricKey
    }

    /// A notice to show before this kind of collection starts for the first
    /// time on this device, or nil once the rep has already seen it (the
    /// caller then proceeds with its existing permission flow unchanged).
    static func noticeIfUnseen(_ kind: DutyConsentNotice.Kind, defaults: UserDefaults = .standard) -> DutyConsentNotice? {
        guard !defaults.bool(forKey: key(for: kind)) else { return nil }
        return DutyConsentNotice(kind: kind)
    }

    /// Recorded once the rep taps "I understand" — this kind's notice never shows again on this device.
    static func markSeen(_ kind: DutyConsentNotice.Kind, defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: key(for: kind))
    }
}

/// Reusable "shows once" notice sheet. Attach at a stable host (mirrors
/// `locationGateAlert`) and bind it to the `DutyConsentNotice?` state the
/// attendance flow sets.
extension View {
    /// `onContinue` runs AFTER the rep taps through and the "seen" flag is
    /// recorded — a caller that put its own action behind the gate (e.g.
    /// FaceEnrollmentView's manual re-enroll) resumes it there instead of
    /// making the rep tap twice. The attendance flow passes none: it already
    /// follows the same "tap Check In again" shape as the location gate.
    func dutyConsentSheet(_ notice: Binding<DutyConsentNotice?>, onContinue: (() -> Void)? = nil) -> some View {
        sheet(item: notice) { n in
            DutyConsentNoticeView(kind: n.kind) {
                DutyConsent.markSeen(n.kind)
                notice.wrappedValue = nil
                onContinue?()
            }
        }
    }
}

private struct DutyConsentNoticeView: View {
    let kind: DutyConsentNotice.Kind
    let onContinue: () -> Void

    private var icon: String { kind == .location ? "location.fill" : "faceid" }
    private var title: String {
        kind == .location ? "Your location during duty hours" : "Face recognition for attendance"
    }
    private var noticeBody: String {
        switch kind {
        case .location:
            return "While you're clocked in, Kinematic records your device's location to verify your check-ins and visits. This stops the moment you check out, as described in our Privacy Notice."
        case .biometric:
            return "Kinematic matches an anonymous mathematical signature of your face at check-in to confirm it's you. Your photo itself is never stored or sent — only this signature, as described in our Privacy Notice."
        }
    }

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: icon)
                .font(.system(size: 36))
                .foregroundColor(Brand.red)
                .padding(.top, 20)
            Text(title)
                .font(.system(size: 19, weight: .bold))
                .multilineTextAlignment(.center)
            Text(noticeBody)
                .font(.system(size: 14))
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 12)
            if let url = URL(string: "https://kinematicapp.com/privacy") {
                Link("Read our Privacy Notice", destination: url)
                    .font(.system(size: 13, weight: .semibold))
            }
            Spacer(minLength: 0)
            Button(action: onContinue) {
                Text("I understand")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Brand.red))
            }
        }
        .padding(24)
        .presentationDetents([.medium])
        .interactiveDismissDisabled()
    }
}
