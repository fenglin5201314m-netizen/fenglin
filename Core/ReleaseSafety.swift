/// Compile-time release gates, not UI toggles and never model-controlled.
/// A source prototype is not a signed, device-qualified application.
enum ReleaseSafety {
    static let originalCommitsQualified = false
    static let isolatedGuestQualified = false
    static let buildLabel = "0.3.0-attachments-skills-terminal-probe"
}
