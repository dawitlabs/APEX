/// A deliberately small subject for the certification demonstration.
///
/// The point of this fixture is the evidence around it, not the code in it.
/// It exists so that `apex certify` has a real project to be pointed at: one
/// written for this repository, with no relation to any product.
public struct Ledger: Sendable {
    public private(set) var entries: [Int]

    public init(entries: [Int] = []) {
        self.entries = entries
    }

    public mutating func record(_ amount: Int) {
        entries.append(amount)
    }

    public var balance: Int { entries.reduce(0, +) }
}
