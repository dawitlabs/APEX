import ApexKotlin
import ApexSentinel
import ApexSwift
import ApexVerification

/// The adapters this build of APEX ships, composed here and nowhere else.
///
/// The CLI is the only place that knows both adapters exist: the engine, the
/// discovery walk and the reporting layer are all written against the shared
/// vocabulary, so adding an ecosystem means adding an adapter and one line
/// here.
enum Adapters {
    static let registry = AdapterRegistry(adapters: [SwiftAdapter(), KotlinAdapter()])

    /// Every Sentinel rule this build ships: the ecosystem-independent ones,
    /// plus each ecosystem's own. Composed here for the same reason the
    /// adapters are, and the engine sorts them into a deterministic order.
    static let sentinel = RuleEngine(
        rules: UniversalRules.all + AppleSentinelRules.all + AndroidSentinelRules.all
    )
}
