// Parses cleanly and cannot be type-checked. The distinction `swift.syntax`
// and `swift.typecheck` exist to keep apart.
struct Inventory {
    let count: Int = "seventeen"

    func total() -> Int {
        count + missingHelper()
    }
}
