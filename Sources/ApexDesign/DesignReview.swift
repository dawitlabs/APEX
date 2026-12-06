import ApexCore
import Foundation

/// A dimension of subjective design quality.
///
/// These are the things software cannot decide. They are enumerated so that a
/// review is structured and comparable between rounds, not so that they can be
/// added up: there is no weighting, no total and no grade anywhere in this
/// file, and [ADR 0017](../../Documentation/decisions/0017-design-module-architecture.md)
/// records that an overall design score is refused for the same reason
/// [ADR 0006](../../Documentation/decisions/0006-no-overall-score.md) refused an
/// overall engineering one.
public enum ReviewDimension: String, Codable, Sendable, CaseIterable {
    case composition
    case typography
    case visualHierarchy = "visual_hierarchy"
    case brandIdentity = "brand_identity"
    case spacing
    case density
    case iconography
    case colorHarmony = "color_harmony"
    case clarity
    case navigation
    case motion
    case perceivedResponsiveness = "perceived_responsiveness"
    case accessibility

    public var prompt: String {
        switch self {
        case .composition: return "Does the screen have one clear subject, and does everything else defer to it?"
        case .typography: return "Is the hierarchy legible at a glance, and does the type hold at the largest accessibility size?"
        case .visualHierarchy: return "Can a first-time user say what to do next without reading everything?"
        case .brandIdentity: return "Would this be recognisable as this product with the logo removed?"
        case .spacing: return "Is the rhythm deliberate, and do related things group without a border to say so?"
        case .density: return "Is there the right amount on screen for the task, rather than the most that fits?"
        case .iconography: return "Do the icons look drawn by one hand at the sizes they are used at?"
        case .colorHarmony: return "Does the palette hold together, and does colour carry meaning consistently?"
        case .clarity: return "Is anything ambiguous, and is any copy doing work a layout should do?"
        case .navigation: return "Does the user always know where they are and how to get back?"
        case .motion: return "Does the motion explain a change, or decorate one?"
        case .perceivedResponsiveness: return "Does every action acknowledge itself immediately, whatever the work behind it takes?"
        case .accessibility: return "Does it work at the largest text size, with a screen reader, without colour, and by keyboard?"
        }
    }
}

/// What the reviewer concluded about one dimension. Deliberately coarse: a
/// five-point scale invites an average, and an average of judgements about
/// thirteen different things is not a number.
public enum ReviewVerdict: String, Codable, Sendable, CaseIterable {
    case approved
    case approvedWithChanges = "approved_with_changes"
    case changesRequired = "changes_required"
    /// The reviewer could not judge it from what they were given.
    case notAssessed = "not_assessed"
}

/// One reviewer's observation about one dimension.
public struct ReviewObservation: Codable, Sendable, Equatable {
    public var dimension: ReviewDimension
    public var verdict: ReviewVerdict
    /// What the reviewer saw. Required: a verdict with no observation is an
    /// opinion nobody can act on.
    public var observation: String
    /// The capture ids, screens or files the observation is about.
    public var evidence: [String]
    public var rationale: String?
    public var recommendation: String?

    public init(
        dimension: ReviewDimension,
        verdict: ReviewVerdict,
        observation: String,
        evidence: [String] = [],
        rationale: String? = nil,
        recommendation: String? = nil
    ) {
        self.dimension = dimension
        self.verdict = verdict
        self.observation = observation
        self.evidence = evidence
        self.rationale = rationale
        self.recommendation = recommendation
    }
}

/// A human design review of one subject, at one moment.
public struct DesignReview: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var id: String
    /// What was reviewed: a screen, a flow, a release.
    public var subject: String
    /// Who reviewed it, as they wish to be named. Not validated and not
    /// resolved against anything.
    public var reviewer: String
    /// ISO-8601, as the reviewer wrote it.
    public var reviewedAt: String
    /// The build or revision reviewed.
    public var revision: String?
    /// Evidence records the review was conducted against.
    public var evidenceRecords: [String]
    public var observations: [ReviewObservation]
    /// The review this one is compared against, for a before-and-after.
    public var comparedWith: String?
    /// The reviewer's overall decision. One field, written by a person, not
    /// derived from the observations.
    public var decision: ReviewVerdict
    public var summary: String?

    public init(
        schemaVersion: Int = DesignReview.currentSchemaVersion,
        id: String,
        subject: String,
        reviewer: String,
        reviewedAt: String,
        revision: String? = nil,
        evidenceRecords: [String] = [],
        observations: [ReviewObservation] = [],
        comparedWith: String? = nil,
        decision: ReviewVerdict,
        summary: String? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.id = id
        self.subject = subject
        self.reviewer = reviewer
        self.reviewedAt = reviewedAt
        self.revision = revision
        self.evidenceRecords = evidenceRecords
        self.observations = observations
        self.comparedWith = comparedWith
        self.decision = decision
        self.summary = summary
    }

    /// Dimensions with no observation. Named rather than counted as approved:
    /// a review that skipped accessibility has not approved it.
    public var unassessedDimensions: [ReviewDimension] {
        var assessed: Set<ReviewDimension> = []
        for observation in observations where observation.verdict != .notAssessed {
            assessed.insert(observation.dimension)
        }
        return ReviewDimension.allCases.filter { !assessed.contains($0) }
    }

    public var changesRequired: [ReviewObservation] {
        observations.filter { $0.verdict == .changesRequired }
    }

    public func validated() throws -> DesignReview {
        guard schemaVersion == Self.currentSchemaVersion else {
            throw ApexError.unsupportedSchemaVersion(found: schemaVersion, supported: Self.currentSchemaVersion)
        }
        guard !reviewer.trimmingCharacters(in: .whitespaces).isEmpty else {
            throw ApexError.configurationInvalid(reason: "a review must name its reviewer")
        }
        var seen: Set<ReviewDimension> = []
        for observation in observations {
            guard seen.insert(observation.dimension).inserted else {
                throw ApexError.configurationInvalid(
                    reason: "two observations cover the '\(observation.dimension.rawValue)' dimension"
                )
            }
            guard !observation.observation.trimmingCharacters(in: .whitespaces).isEmpty else {
                throw ApexError.configurationInvalid(
                    reason: "the '\(observation.dimension.rawValue)' observation is empty; a verdict needs the observation behind it"
                )
            }
        }
        return self
    }

    public static func load(url: URL, maximumBytes: Int = 1_048_576) throws -> DesignReview {
        let data = try Data(contentsOf: url)
        guard data.count <= maximumBytes else {
            throw ApexError.configurationInvalid(
                reason: "the review is \(data.count) bytes, over the \(maximumBytes)-byte limit"
            )
        }
        return try JSONDecoder().decode(DesignReview.self, from: data).validated()
    }
}

/// Two reviews of the same subject, side by side.
///
/// No score moves, because there is no score. What this produces is the list of
/// dimensions whose verdict changed and in which direction, which is what a
/// before-and-after is actually for.
public struct ReviewComparison: Codable, Sendable, Equatable {
    public struct Change: Codable, Sendable, Equatable {
        public var dimension: ReviewDimension
        public var before: ReviewVerdict?
        public var after: ReviewVerdict?
    }

    public var beforeID: String
    public var afterID: String
    public var subject: String
    public var changes: [Change]
    public var unchanged: [ReviewDimension]
    public var limitations: [String]

    public static func compare(before: DesignReview, after: DesignReview) -> ReviewComparison {
        var changes: [Change] = []
        var unchanged: [ReviewDimension] = []
        for dimension in ReviewDimension.allCases {
            let first = before.observations.first { $0.dimension == dimension }?.verdict
            let second = after.observations.first { $0.dimension == dimension }?.verdict
            if first == second {
                if first != nil { unchanged.append(dimension) }
                continue
            }
            changes.append(Change(dimension: dimension, before: first, after: second))
        }
        return ReviewComparison(
            beforeID: before.id,
            afterID: after.id,
            subject: after.subject,
            changes: changes,
            unchanged: unchanged,
            limitations: [
                "These are two people's judgements, or one person's at two moments, and they are not measurements.",
                "A verdict moving from changes_required to approved records that the reviewer is satisfied. It does not establish that users find the result better: that needs observation of users.",
            ]
        )
    }
}

public extension ReviewObservation {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            dimension: try container.decode(ReviewDimension.self, forKey: .dimension),
            verdict: try container.decode(ReviewVerdict.self, forKey: .verdict),
            observation: try container.decode(String.self, forKey: .observation),
            evidence: try container.decodeIfPresent([String].self, forKey: .evidence) ?? [],
            rationale: try container.decodeIfPresent(String.self, forKey: .rationale),
            recommendation: try container.decodeIfPresent(String.self, forKey: .recommendation)
        )
    }
}

public extension DesignReview {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            schemaVersion: try container.decode(Int.self, forKey: .schemaVersion),
            id: try container.decode(String.self, forKey: .id),
            subject: try container.decode(String.self, forKey: .subject),
            reviewer: try container.decode(String.self, forKey: .reviewer),
            reviewedAt: try container.decode(String.self, forKey: .reviewedAt),
            revision: try container.decodeIfPresent(String.self, forKey: .revision),
            evidenceRecords: try container.decodeIfPresent([String].self, forKey: .evidenceRecords) ?? [],
            observations: try container.decodeIfPresent([ReviewObservation].self, forKey: .observations) ?? [],
            comparedWith: try container.decodeIfPresent(String.self, forKey: .comparedWith),
            decision: try container.decode(ReviewVerdict.self, forKey: .decision),
            summary: try container.decodeIfPresent(String.self, forKey: .summary)
        )
    }
}
