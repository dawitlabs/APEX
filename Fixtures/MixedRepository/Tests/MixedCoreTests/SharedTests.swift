import Testing
@testable import MixedCore

@Test func identifierIsStored() {
    #expect(Shared(identifier: "a").identifier == "a")
}
