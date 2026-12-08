/// Identity and exit-code contract for the APEX toolkit.
public enum Apex {
    public static let version = "0.2.0"
    public static let name = "apex"
    public static let fullName = "APEX — Advanced Platform Engineering & Excellence"
}

/// Exit codes are part of the CLI contract and are documented in `apex --help`.
public enum ApexExitCode: Int32, Sendable {
    /// The command completed and nothing it verified failed.
    case success = 0
    /// A verification check reported a defect in the inspected project.
    case verificationFailed = 1
    /// The invocation itself was wrong: bad arguments, missing configuration.
    case usageError = 2
    /// APEX could not perform the work: unreadable paths, missing toolchain, crashed subprocess.
    case infrastructureError = 3
}
