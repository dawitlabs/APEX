import ApexCore
import Foundation

/// Shared reading of a source `AndroidManifest.xml`.
///
/// Every rule here repeats the same limitation, and it is the one that matters:
/// a source manifest is **not** the merged manifest. Gradle merges the
/// application manifest with every library's, applies build-type overlays and
/// manifest placeholders, and the result is what ships. APEX reads neither
/// Gradle nor the merged output, so a finding describes what this file asks for.
public enum AndroidManifestReader {
    public struct Document {
        public var root: XMLNode
        public var application: XMLNode?
    }

    public enum ReadFailure: Error, Equatable {
        case refused(String)
        case notAManifest(String)

        public var describe: String {
            switch self {
            case .refused(let detail): return "was refused by the bounded XML reader: \(detail)"
            case .notAManifest(let detail): return "is not an Android manifest: \(detail)"
            }
        }
    }

    public static func read(_ text: String) -> Result<Document, ReadFailure> {
        guard let data = text.data(using: .utf8) else {
            return .failure(.notAManifest("not valid UTF-8"))
        }
        let root: XMLNode
        do {
            root = try XMLReader.parse(data)
        } catch let error as XMLReaderError {
            return .failure(.refused(error.description))
        } catch {
            return .failure(.refused(String(describing: error)))
        }
        guard root.name == "manifest" else {
            return .failure(.notAManifest("root element is '\(root.name)', not 'manifest'"))
        }
        return .success(Document(root: root, application: root.children(named: "application").first))
    }

    public static let sourceManifestLimitation =
        "A source AndroidManifest.xml is not the merged manifest that ships. Gradle merges library manifests, applies build-type overlays and substitutes manifest placeholders, and APEX reads none of those, so this describes what the file declares."

    public static let placeholderLimitation =
        "An attribute whose value is a manifest placeholder such as ${debuggable} cannot be resolved without evaluating Gradle, and is reported as an observation rather than a setting."
}
