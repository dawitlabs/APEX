import ApexCertification
import ApexCore
import Foundation
import Testing

/// Twelve ways to hand a release gate evidence that is not about it.
///
/// Every test here is a negative control. Before Round 10 the first of them
/// passed a mandatory `security_rules` requirement with a clean audit report
/// from an unrelated project, and the verdict was labelled `local_execution`
/// for a file the gate had only read. ``foreignProjectReportIsRefused`` is
/// that reproduction, kept so it cannot come back, and
/// `CertifyCLITests.gateRefusesAForeignAuditReport` is the same substitution
/// through the real command.
///
/// The property under test throughout: **a report establishes something about
/// the release being certified, or it establishes nothing.** The gate judges
/// the envelope against the candidate, and what it could not establish is
/// recorded on the verdict rather than rounded up.
@Suite("Evidence substitution")
struct EvidenceSubstitutionTests {
    static let now = Date(timeIntervalSince1970: 1_800_000_000)
    static let revision = "a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6e7f8a9b0"
    static let otherRevision = "0b9a8f7e6d5c4b3a2f1e0d9c8b7a6f5e4d3c2b1a"
    static let payloadDigest = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
    static let otherDigest = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
    static let inputDigest = "5891b5b522d5df086d0ff0b110fbd9d21bb4fc7163af34d08286a2e846f6be03"
    static let otherInputDigest = "6b51d431df5d7f141cbececcf79edf3dd861c3b4069f0b11661a3eefacbba918"

    // MARK: the expectation and the envelope under test

    static func inputs(digest: String = inputDigest) -> InputIdentity {
        InputIdentity(
            combinedDigest: digest, fileCount: 12, totalByteCount: 4096,
            scope: ["sources", "manifests"]
        )
    }

    static func expectation(
        project: String = "Ledger",
        revision: String? = revision,
        workingTree: WorkingTreeState = .clean,
        inputs identity: InputIdentity? = inputs(),
        policyID: String? = "policy-1",
        artifactDigest: String? = otherDigest,
        payload: String? = payloadDigest
    ) -> EvidenceExpectation {
        EvidenceExpectation(
            project: project,
            sourceRevision: revision,
            workingTree: workingTree,
            inputs: identity,
            configurationID: "config-1",
            policyID: policyID,
            artifactDigest: artifactDigest,
            declaredPayloadDigest: payload
        )
    }

    /// An envelope that corresponds in every field, so each test can change
    /// exactly one thing and the failure names that thing.
    static func envelope(
        project: String? = "Ledger",
        revision: String? = revision,
        workingTree: WorkingTreeState = .clean,
        inputs identity: InputIdentity? = inputs(),
        policyID: String? = "policy-1",
        completion: EvidenceCompletion = .complete,
        trust: EvidenceTrust? = .locallyExecuted,
        schemaVersion: Int = EvidenceEnvelope.currentSchemaVersion
    ) -> EvidenceEnvelope {
        EvidenceEnvelope(
            schemaVersion: schemaVersion,
            evidenceID: "evidence-1",
            evidenceKind: "audit",
            producer: "apex",
            producerVersion: Apex.version,
            project: project,
            sourceRevision: revision,
            branch: "main",
            workingTree: workingTree,
            inputs: identity,
            configurationID: "config-1",
            policyID: policyID,
            artifactDigest: otherDigest,
            recordedAt: now,
            completion: completion,
            trust: trust
        )
    }

    static func assess(
        _ envelope: EvidenceEnvelope,
        payload: String? = payloadDigest,
        against expectation: EvidenceExpectation = expectation()
    ) -> EvidenceAssessment {
        EvidenceCorrespondence.assess(
            kind: "audit", path: "reports/audit.json",
            envelope: envelope, observedPayloadDigest: payload,
            expectation: expectation
        )
    }

    private func field(
        _ assessment: EvidenceAssessment,
        _ identity: EvidenceIdentityField
    ) throws -> FieldCorrespondence {
        try #require(assessment.fields.first { $0.field == identity }, "no verdict for \(identity.rawValue)")
    }

    // MARK: the baseline

    @Test("Evidence that corresponds in every field is integrity checked, and no higher")
    func correspondingEvidence() throws {
        let assessment = Self.assess(Self.envelope())
        #expect(assessment.bindingMismatches.isEmpty)
        #expect(try field(assessment, .project).outcome == .matched)
        #expect(try field(assessment, .payload).outcome == .matched)
        #expect(try field(assessment, .sourceRevision).outcome == .matched)
        #expect(try field(assessment, .inputs).outcome == .matched)
        // The producer claimed local execution. A reader of a file cannot
        // establish that, and the ceiling is where the claim stops.
        #expect(assessment.declaredTrust == .locallyExecuted)
        #expect(assessment.effectiveTrust == .integrityChecked)
        #expect(assessment.overstatedTrust)
        #expect(assessment.limitations.contains { $0.contains("integrity_checked") })
    }

    // MARK: 1. a report about a different project

    @Test("1. A report naming a different project is not evidence about this release")
    func foreignProjectReportIsRefused() throws {
        let assessment = Self.assess(Self.envelope(project: "APEX"))
        let project = try field(assessment, .project)
        #expect(project.outcome == .mismatched)
        #expect(project.reason == .valueDiffers)
        #expect(project.expected == "Ledger")
        #expect(project.found == "APEX")
        // The sentence is asserted as well as the values, because the P0 this
        // test exists for was a verdict a reader could not act on: whoever
        // sees the refusal has to be told which project each name belongs to.
        #expect(project.detail.contains("APEX"))
        #expect(project.detail.contains("Ledger"))
        // Binding at every stage: this one is never opt-in.
        #expect(assessment.bindingMismatches.contains { $0.field == .project })
        // And the trust collapses with it: a document about something else
        // establishes nothing about this, whatever it claims.
        #expect(assessment.effectiveTrust == .producerAsserted)
    }

    // MARK: 2. a report from an older revision

    @Test("2. A report from an older revision mismatches, and only a requirement that asked for it fails")
    func olderRevisionIsStale() throws {
        let assessment = Self.assess(Self.envelope(revision: Self.otherRevision))
        let field = try field(assessment, .sourceRevision)
        #expect(field.outcome == .mismatched)
        #expect(field.detail.contains(Self.otherRevision))
        // Not binding on its own: a revision mismatch is ordinary during
        // development, and a gate nobody can live with is a gate that gets
        // worked around. The requirement declares it.
        #expect(!assessment.bindingMismatches.contains { $0.field == .sourceRevision })
        #expect(assessment.effectiveTrust == .producerAsserted)
    }

    // MARK: 3. a report taken before the working tree changed

    @Test("3. A report whose inputs differ from the tree being certified mismatches on inputs")
    func inputsChangedSinceTheReport() throws {
        let assessment = Self.assess(Self.envelope(inputs: Self.inputs(digest: Self.otherInputDigest)))
        let field = try field(assessment, .inputs)
        #expect(field.outcome == .mismatched)
        #expect(field.reason == .valueDiffers)
    }

    // MARK: 3d. the whole identity comparison matrix

    @Test("3d. Only two complete identities that agree establish correspondence")
    func identityMatrix() throws {
        // Six states, one table, and the property that matters stated once:
        // an identity that is missing, partial or uncomputable never
        // establishes correspondence. Every row names the reason as a value,
        // so rewording a diagnostic cannot move a verdict.
        let complete = Self.inputs()
        let differing = Self.inputs(digest: Self.otherInputDigest)
        let truncated = InputIdentity(
            combinedDigest: Self.inputDigest, fileCount: 12, totalByteCount: 4096,
            truncated: true
        )
        let unavailable = InputIdentity(
            combinedDigest: nil, fileCount: 0, totalByteCount: 0,
            unavailableReason: "the project root could not be walked"
        )

        let matrix: [(String, InputIdentity?, InputIdentity?, CorrespondenceOutcome, CorrespondenceReason)] = [
            ("both complete and equal", complete, complete, .matched, .valueMatched),
            ("both complete and different", complete, differing, .mismatched, .valueDiffers),
            ("the evidence has none", complete, nil, .indeterminate, .evidenceAbsent),
            ("the candidate has none", nil, complete, .notApplicable, .expectationAbsent),
            ("neither has one", nil, nil, .notApplicable, .expectationAbsent),
            ("both truncated", truncated, truncated, .indeterminate, .inputsTruncated),
            ("the evidence truncated", complete, truncated, .indeterminate, .inputsTruncated),
            ("the candidate truncated", truncated, complete, .indeterminate, .inputsTruncated),
            ("both uncomputable", unavailable, unavailable, .indeterminate, .inputsUnavailable),
            ("the evidence uncomputable", complete, unavailable, .indeterminate, .inputsUnavailable),
            ("the candidate uncomputable", unavailable, complete, .indeterminate, .inputsUnavailable),
            // When neither side can be compared, the candidate's own problem
            // is named first, because that is the one its owner can fix. The
            // reason always agrees with the sentence beside it.
            ("truncated candidate against uncomputable evidence", truncated, unavailable, .indeterminate, .inputsTruncated),
            ("uncomputable candidate against truncated evidence", unavailable, truncated, .indeterminate, .inputsUnavailable),
        ]

        for (label, expectedInputs, evidenceInputs, outcome, reason) in matrix {
            let assessment = Self.assess(
                Self.envelope(inputs: evidenceInputs),
                against: Self.expectation(inputs: expectedInputs)
            )
            let verdict = try field(assessment, .inputs)
            #expect(verdict.outcome == outcome, "\(label): outcome was \(verdict.outcome.rawValue)")
            #expect(verdict.reason == reason, "\(label): reason was \(verdict.reason.rawValue)")

            // The property, independent of the table: correspondence is
            // established by exactly one row, and the reason agrees with the
            // outcome about whether it was.
            let established = verdict.outcome.establishesCorrespondence
            #expect(
                established == (label == "both complete and equal"),
                "\(label) established correspondence: \(established)"
            )
            #expect(
                established == verdict.reason.canEstablishCorrespondence,
                "\(label): the outcome and the reason disagree"
            )
        }
    }

    // MARK: 4. rewriting the evidence's own fields

    @Test("4b. Modified evidence cannot buy its trust back by rewriting its own fields")
    func selfDeclaredFieldsCannotRestoreTrust() throws {
        // The payload digest the gate compares against is the one the release
        // candidate declared. A producer that edits a report and restates the
        // digest inside it is restating a value nobody reads for this purpose,
        // so these three rewrites must change nothing.
        let modified = Self.otherDigest

        // (a) The report's own recorded digest claim.
        let reDigested = Self.assess(Self.envelope(), payload: modified)
        #expect(!reDigested.bindingMismatches.isEmpty)
        #expect(reDigested.correspondence(.payload)?.reason == .valueDiffers)

        // (b) A fresher timestamp. A filesystem or producer timestamp is never
        // a creation time, and it is not an identity either.
        var reStamped = Self.envelope()
        reStamped.recordedAt = Date(timeIntervalSince1970: 2_000_000_000)
        #expect(!Self.assess(reStamped, payload: modified).bindingMismatches.isEmpty)

        // (c) A different producer, version and trust claim, all at once.
        var reBadged = Self.envelope(trust: .authenticated)
        reBadged.producer = "trusted-ci"
        reBadged.producerVersion = "99.0.0"
        let badged = Self.assess(reBadged, payload: modified)
        #expect(!badged.bindingMismatches.isEmpty)
        #expect(badged.effectiveTrust <= EvidenceTrust.integrityChecked)

        // And none of the three turned a mismatch into a match.
        for assessment in [reDigested, Self.assess(reStamped, payload: modified), badged] {
            #expect(assessment.correspondence(.payload)?.outcome == .mismatched)
        }
    }

    @Test("Every reason explains itself, and no reason but a match can establish one")
    func everyReasonIsUsable() throws {
        // `detail` is the sentence a person reads, and it is deliberately not
        // compared anywhere else in this suite. It is compared here, once, so
        // that an empty or value-free diagnostic still fails a test.
        let assessment = Self.assess(Self.envelope(inputs: Self.inputs(digest: Self.otherInputDigest)))
        for verdict in assessment.fields {
            #expect(verdict.detail.count > 20, "\(verdict.field.rawValue) has no usable diagnostic")
            #expect(!verdict.detail.hasSuffix(" "), "\(verdict.field.rawValue)'s diagnostic is unfinished")
        }
        for reason in CorrespondenceReason.allCases {
            #expect(
                reason.canEstablishCorrespondence == (reason == .valueMatched),
                "\(reason.rawValue) claims it can establish correspondence"
            )
        }
    }

    @Test("3c. An input identity nobody could compute is indeterminate, never matched")
    func unavailableInputsAreNotAMatch() throws {
        // Two identities that both failed to compute hold the same value:
        // nothing. Comparing them answers a question neither can answer, and
        // the mistake it hides is evidence from a different input state
        // satisfying a current-state requirement by both sides being unknown.
        let unavailable = InputIdentity(
            combinedDigest: nil, fileCount: 0, totalByteCount: 0,
            unavailableReason: "the project root could not be walked"
        )
        let bothUnavailable = Self.assess(
            Self.envelope(inputs: unavailable),
            against: Self.expectation(inputs: unavailable)
        )
        let absent = try field(bothUnavailable, .inputs)
        #expect(absent.outcome == .indeterminate)
        #expect(absent.reason == .inputsUnavailable)

        // A truncated inventory is a sample of the inputs, not a snapshot of
        // them, so it is not comparable either even though it has a digest.
        let truncated = InputIdentity(
            combinedDigest: Self.inputDigest, fileCount: 12, totalByteCount: 4096,
            truncated: true
        )
        let sampled = try field(
            Self.assess(Self.envelope(inputs: truncated), against: Self.expectation(inputs: truncated)),
            .inputs
        )
        #expect(sampled.outcome == .indeterminate)
        #expect(sampled.reason == .inputsTruncated)

        // And a requirement that declares `inputs` fails on either, rather
        // than passing because the comparison could not be made.
        for identity in [unavailable, truncated] {
            let assessment = Self.assess(
                Self.envelope(inputs: identity),
                against: Self.expectation(inputs: identity)
            )
            #expect(
                assessment.correspondence(.inputs)?.outcome != .matched,
                "an identity that cannot be compared read as matched"
            )
        }
    }

    @Test("3b. A dirty tree is not invalid, and it is not silently current either")
    func dirtyTreeIsStatedNotRefused() throws {
        // Development on a dirty tree is ordinary. What must not happen is a
        // report taken before an edit satisfying a requirement about the tree
        // after it, so the input digest is what decides and the state is
        // recorded beside it.
        let assessment = Self.assess(
            Self.envelope(workingTree: .dirty),
            against: Self.expectation(workingTree: .dirty)
        )
        #expect(assessment.bindingMismatches.isEmpty)
        #expect(assessment.limitations.contains { $0.contains("uncommitted changes") })
    }

    // MARK: 4. a report produced under a different policy

    @Test("4. A report produced under a different policy mismatches on policy")
    func differentPolicy() throws {
        let assessment = Self.assess(Self.envelope(policyID: "policy-2"))
        let field = try field(assessment, .policy)
        #expect(field.outcome == .mismatched)
        #expect(field.expected == "policy-1")
        #expect(field.found == "policy-2")
    }

    // MARK: 5. a report about a different artifact

    @Test("5. A report about a different artifact mismatches on artifact")
    func differentArtifact() throws {
        let assessment = Self.assess(
            Self.envelope(),
            against: Self.expectation(artifactDigest: Self.payloadDigest)
        )
        #expect(try field(assessment, .artifact).outcome == .mismatched)
    }

    // MARK: 6. a payload somebody edited after it was produced

    @Test("6. A report whose bytes do not match the digest the candidate declared is refused")
    func modifiedPayload() throws {
        let assessment = Self.assess(Self.envelope(), payload: Self.otherDigest)
        let field = try field(assessment, .payload)
        #expect(field.outcome == .mismatched)
        // Binding at every stage, like the project: an edited report is the
        // one substitution no stage tolerates.
        #expect(assessment.bindingMismatches.contains { $0.field == .payload })
        #expect(assessment.effectiveTrust == .producerAsserted)
    }

    @Test("6b. A matching digest is correspondence with a declared digest, not authenticity")
    func digestIsNotAuthenticity() throws {
        let assessment = Self.assess(Self.envelope())
        #expect(try field(assessment, .payload).outcome == .matched)
        // The ceiling exists for this: whoever declared the digest could have
        // declared the digest of a forged report. APEX ships no signature
        // system and says so rather than implying one.
        #expect(assessment.effectiveTrust == .integrityChecked)
        #expect(assessment.effectiveTrust < .authenticated)
        #expect(!EvidenceTrust.producible.contains(.authenticated))
    }

    // MARK: 7. a report missing an identity field a requirement needs

    @Test("7. A missing identity field is indeterminate, never a match")
    func missingIdentityField() throws {
        let assessment = Self.assess(Self.envelope(revision: nil, policyID: nil))
        #expect(try field(assessment, .sourceRevision).outcome == .indeterminate)
        #expect(try field(assessment, .policy).outcome == .indeterminate)
        // Nothing is filled in on the reader's side: an absent field stays
        // absent, and the requirement that needed it does not pass.
        #expect(assessment.envelope.sourceRevision == nil)
    }

    @Test("7b. A report with no envelope at all is legacy, and legacy is readable and not trusted")
    func legacyReportStaysReadable() throws {
        let assessment = Self.assess(EvidenceEnvelope())
        #expect(assessment.legacy)
        #expect(assessment.effectiveTrust == .producerAsserted)
        #expect(assessment.limitations.contains { $0.lowercased().contains("legacy") })
        // Every identity the envelope would have carried is indeterminate
        // rather than matched, which is what keeps a pre-Round-10 report from
        // satisfying an identity requirement by saying nothing. The payload
        // digest is the exception and is computed from the bytes on disk, so
        // it still corresponds: an old report can be known to be unmodified
        // without anything being known about what produced it.
        #expect(assessment.fields.filter { $0.field != .payload }.allSatisfy { $0.outcome != .matched })
        #expect(try field(assessment, .payload).outcome == .matched)
    }

    // MARK: 8. a copy with a newer modification time

    @Test("8. A copied report is judged by its contents, not by the clock on the file")
    func copiedReportWithNewerModificationTime() throws {
        // The envelope records when the producer says the run happened. A copy
        // carries that unchanged, so a `cp` that refreshes the file's mtime
        // changes nothing here: the revision it names is still the old one.
        let stale = Self.envelope(revision: Self.otherRevision)
        #expect(try field(Self.assess(stale), .sourceRevision).outcome == .mismatched)
        // And a filesystem timestamp is never read as a creation time: the
        // envelope's own recordedAt is the producer's claim, and it is
        // labelled as a claim.
        #expect(stale.recordedAt == Self.now)
        #expect(EvidenceTrust.integrityChecked.limitation.contains("producer"))
    }

    // MARK: 9. an incomplete run presented as a complete one

    @Test("9. A run that did not finish cannot satisfy a requirement, whatever it reported")
    func incompleteRun() throws {
        for state in [EvidenceCompletion.partial, .aborted, .unknown] {
            let assessment = Self.assess(Self.envelope(completion: state))
            #expect(!state.establishesCompleteRun, "\(state.rawValue) must not read as a finished run")
            #expect(try field(assessment, .completion).outcome != .matched, "\(state.rawValue)")
        }
        #expect(try field(Self.assess(Self.envelope(completion: .complete)), .completion).outcome == .matched)
    }

    // MARK: 10. synthetic evidence presented as locally executed

    @Test("10. Synthetic evidence stays synthetic however it corresponds")
    func syntheticIsNotPromoted() throws {
        let assessment = Self.assess(Self.envelope(trust: .synthetic))
        // Every field matches, and it is still the weakest trust there is: a
        // fixture that happens to name the right project is still a fixture,
        // and correspondence cannot promote it.
        #expect(assessment.bindingMismatches.isEmpty)
        #expect(assessment.effectiveTrust == .synthetic)
        #expect(assessment.limitations.contains { $0.contains("synthetic") })
    }

    @Test("10b. Imported native evidence still works, which is the workflow this must not break")
    func importedEvidenceIsStillUsable() throws {
        // The whole point of `imported` is that a device or a CI runner
        // produces evidence this host cannot. It corresponds, it is usable,
        // and it is labelled for what it is.
        let assessment = Self.assess(Self.envelope(trust: .imported))
        #expect(assessment.bindingMismatches.isEmpty)
        #expect(assessment.effectiveTrust == .integrityChecked)
        #expect(!assessment.overstatedTrust)
        #expect(assessment.effectiveTrust >= EvidenceTrust.imported)
    }

    // MARK: 11. an overstated provenance claim

    @Test("11. A claim of local execution is recorded as a claim and the reader's finding beside it")
    func overstatedProvenance() throws {
        let assessment = Self.assess(Self.envelope(trust: .locallyExecuted))
        #expect(assessment.declaredTrust == .locallyExecuted)
        #expect(assessment.effectiveTrust == .integrityChecked)
        #expect(assessment.overstatedTrust)
        // Both are kept. Dropping the claim would hide that the producer made
        // it, and honouring it would be the defect.
        #expect(assessment.limitations.contains { $0.contains("locally_executed") })
    }

    @Test("11b. Nothing in a request can raise the trust of a document read from a path")
    func nothingPromotesAReadDocument() throws {
        // Compared against the literal, not against
        // `EvidenceTrust.ceilingForReadDocument`. Comparing against the
        // constant made this tautological: a mutation that raised the ceiling
        // also raised the bound this test checks, and 22 tests passed with it
        // in place. The ceiling is asserted separately, once.
        #expect(EvidenceTrust.ceilingForReadDocument == .integrityChecked)
        for claimed in EvidenceTrust.allCases {
            let assessment = Self.assess(Self.envelope(trust: claimed))
            #expect(
                assessment.effectiveTrust <= EvidenceTrust.integrityChecked,
                "a report claiming \(claimed.rawValue) reached \(assessment.effectiveTrust.rawValue)"
            )
        }
        // A claim of local execution is the one that matters, so it is also
        // asserted on its own value rather than only through the bound.
        #expect(Self.assess(Self.envelope(trust: .locallyExecuted)).effectiveTrust == .integrityChecked)
        #expect(Self.assess(Self.envelope(trust: .locallyRecomputed)).effectiveTrust == .integrityChecked)
        #expect(Self.assess(Self.envelope(trust: .authenticated)).effectiveTrust == .integrityChecked)
    }

    // MARK: 12. advisory evidence against a mandatory requirement

    @Test("12. A mandatory requirement has a trust floor even when the policy names none")
    func mandatoryRequirementHasATrustFloor() throws {
        let mandatory = ReleaseRequirement(requirement: .securityRules, values: ["arch.forbidden-import"])
        #expect(mandatory.mandatory)
        // Nothing declared, and the floor is still above the weakest two: a
        // fixture and a bare producer claim do not satisfy a mandatory gate.
        #expect(mandatory.effectiveMinimumTrust == .imported)
        #expect(EvidenceTrust.synthetic < EvidenceTrust.imported)
        #expect(EvidenceTrust.producerAsserted < EvidenceTrust.imported)

        let advisory = ReleaseRequirement(
            requirement: .securityRules, mandatory: false, values: ["arch.forbidden-import"]
        )
        // An advisory requirement imposes no floor, because it fails nothing.
        #expect(advisory.effectiveMinimumTrust == nil)
    }

    @Test("12b. A floor no run on this host can reach is unsupported, not incomplete")
    func unreachableFloorIsUnsupported() throws {
        // `authenticated` is declared and never produced. A policy that
        // demands it is asking for something no APEX build can make, and the
        // honest answer is "run this on a machine that can", not "run this".
        #expect(!EvidenceTrust.producible.contains(.authenticated))
        #expect(EvidenceTrust.producible.allSatisfy { $0 < EvidenceTrust.authenticated })
    }

    // MARK: the schema

    @Test("An envelope from a newer schema is read as far as it is understood and labelled")
    func newerSchemaIsLabelled() throws {
        let assessment = Self.assess(Self.envelope(schemaVersion: EvidenceEnvelope.currentSchemaVersion + 1))
        #expect(assessment.limitations.contains { $0.contains("schema") })
    }

    @Test("Every identity field carries the question it answers, so a verdict can be read")
    func everyFieldExplainsItself() throws {
        for field in EvidenceIdentityField.allCases {
            #expect(!field.question.isEmpty, "\(field.rawValue) has no question")
        }
        #expect(EvidenceIdentityField.alwaysBinding == [.project, .payload])
    }

    @Test("Every trust level states what it does not establish")
    func everyTrustLevelStatesItsLimit() throws {
        for trust in EvidenceTrust.allCases {
            #expect(!trust.limitation.isEmpty, "\(trust.rawValue) has no limitation")
        }
        // The ordering is the one the floors are compared with, and it is
        // strictly increasing with no two levels equal.
        let strengths = EvidenceTrust.allCases.map(\.strength)
        #expect(Set(strengths).count == strengths.count)
    }
}
