import Testing
@testable import FailingTestsPackage

@Test func addReturnsTheWrongAnswer() {
    #expect(Defective.add(2, 2) == 4)
}

@Test func addPassesForTheOffByOneValue() {
    #expect(Defective.add(1, 1) == 3)
}
