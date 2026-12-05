import Testing
@testable import SamplePackage

@Test func addsTwoNumbers() {
    #expect(Arithmetic.add(40, 2) == 42)
}

@Test func detectsOddNumbers() {
    #expect(Arithmetic.isEven(7) == false)
}
