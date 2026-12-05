public enum Defective {
    /// Returns the wrong answer on purpose, so APEX has a real failing test to report.
    public static func add(_ lhs: Int, _ rhs: Int) -> Int { lhs + rhs + 1 }
}
