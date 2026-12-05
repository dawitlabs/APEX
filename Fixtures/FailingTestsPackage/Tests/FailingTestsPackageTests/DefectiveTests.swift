import XCTest
@testable import FailingTestsPackage

final class DefectiveTests: XCTestCase {
    func testAddPasses() {
        XCTAssertEqual(Defective.add(0, 0), 1)
    }

    func testAddFails() {
        XCTAssertEqual(Defective.add(2, 2), 4, "add is off by one")
    }
}
