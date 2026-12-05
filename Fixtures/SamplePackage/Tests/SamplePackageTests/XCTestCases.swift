import XCTest
@testable import SamplePackage

final class ArithmeticXCTests: XCTestCase {
    func testAdd() {
        XCTAssertEqual(Arithmetic.add(2, 3), 5)
    }

    func testIsEven() {
        XCTAssertTrue(Arithmetic.isEven(4))
    }
}
