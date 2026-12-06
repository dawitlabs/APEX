import ApexCore
import ApexDesign
import ApexEcosystem
import ApexExperience
import ApexKotlin
import ApexPerformance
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
            + ExperienceSentinelRules.all + DesignSentinelRules.all + EcosystemSentinelRules.all
    )

    /// Metric descriptors declared outside `ApexPerformance`, registered once
    /// before any command runs so that a budget or a benchmark definition can
    /// resolve one to its unit.
    ///
    /// Composed here for the same reason the rules are: the CLI is the only
    /// place that knows every module in the build. A clash is a programming
    /// error in this list, so it traps rather than being reported to the user
    /// as a problem with their project.
    static func registerMetrics() {
        do {
            try MetricCatalogue.register(ExperienceMetricCatalogue.all)
            try MetricCatalogue.register(IntelligenceMetricCatalogue.all)
        } catch {
            fatalError("the metric catalogues this build composes collide: \(error)")
        }
    }
}
