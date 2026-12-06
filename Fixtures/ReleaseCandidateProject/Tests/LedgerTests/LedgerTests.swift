import Ledger
import Testing

@Suite("Ledger")
struct LedgerTests {
    @Test("An empty ledger balances to zero")
    func empty() {
        #expect(Ledger().balance == 0)
    }

    @Test("Recording accumulates")
    func record() {
        var ledger = Ledger()
        ledger.record(120)
        ledger.record(-45)
        #expect(ledger.balance == 75)
        #expect(ledger.entries.count == 2)
    }
}
