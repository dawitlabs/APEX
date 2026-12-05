import ApexKotlin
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
}
