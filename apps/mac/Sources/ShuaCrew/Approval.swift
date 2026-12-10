import LocalAuthentication

/// Touch ID (or the Mac's password, or an Apple Watch) before Shua does something that sends, deletes or pushes.
/// Macs have no Face ID; this is the same check the system uses for Apple Pay and passwords.
@MainActor
enum Approval {
    static func check(_ reason: String, done: @escaping @MainActor (Bool) -> Void) {
        let context = LAContext()
        context.localizedCancelTitle = "Don't"
        var error: NSError?
        // No way to check (no password set at all): fall back to the notch's own Allow button, which was just pressed.
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else { done(true); return }
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { ok, _ in
            Task { @MainActor in done(ok) }
        }
    }

    /// Whether this Mac has Touch ID (for the Settings label).
    static var hasTouchID: Bool {
        let c = LAContext()
        return c.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) && c.biometryType == .touchID
    }
}
