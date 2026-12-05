@testable import ZeroTestsPackage

/// A test target that compiles and declares no tests at all. `swift test` exits 0
/// here, which is exactly the result APEX must refuse to call a passing suite.
struct TestHelper {
    static let unused = ZeroTests.marker
}
