import ApexCore
import ApexExperience
import Foundation
import Testing

/// The one lifecycle predicate the earlier rounds could not express: was the
/// application allowed to do this, on whose behalf, and was it still allowed at
/// the moment it did it.
@Suite("Authorization contracts")
struct AuthorizationContractTests {
    private let everyClause = AuthorizationPolicy(
        requireGrantBeforeUse: true,
        forbidUseAfterRevocation: true,
        requireGrantOwnerMatch: true
    )

    private func verify(
        _ policy: AuthorizationPolicy,
        clocks: [ClockDeclaration] = [ClockDeclaration(id: "monotonic", kind: .monotonic)],
        record: (inout TraceRecorder) -> Void
    ) -> ScenarioVerification {
        ExperienceFixtures.verify(
            contract: ExperienceFixtures.contract(authorization: policy),
            clocks: clocks,
            record: record
        )
    }

    private func violations(_ verification: ScenarioVerification) -> [String] {
        verification.violations.map(\.invariantID).sorted()
    }

    @Test("A grant, uses and a revocation in order is verified")
    func granted() {
        let verification = verify(everyClause) { recorder in
            _ = recorder.record(
                .authorizationGranted, at: 0,
                resourceOwner: ExperienceFixtures.owner("a", scope: .account),
                authorizationScope: "health.write.workouts"
            )
            _ = recorder.record(
                .authorizationUsed, at: 10_000_000,
                resourceOwner: ExperienceFixtures.owner("a", scope: .account),
                authorizationScope: "health.write.workouts"
            )
            _ = recorder.record(
                .authorizationRevoked, at: 20_000_000,
                resourceOwner: ExperienceFixtures.owner("a", scope: .account),
                authorizationScope: "health.write.workouts"
            )
        }
        #expect(verification.outcome == .verified)
        #expect(violations(verification).isEmpty)
        #expect(verification.evaluatedInvariants.contains("authorization.use-without-grant"))
    }

    @Test("A use with no grant in the scenario is a critical violation")
    func useWithoutGrant() {
        let verification = verify(AuthorizationPolicy(requireGrantBeforeUse: true)) { recorder in
            _ = recorder.record(.authorizationUsed, at: 0, authorizationScope: "route:account-settings")
        }
        #expect(verification.outcome == .violations)
        #expect(violations(verification) == ["authorization.use-without-grant"])
        #expect(verification.violations.first?.severity == .critical)
    }

    @Test("A use before its grant is a violation, not merely unordered")
    func useBeforeGrant() {
        let verification = verify(AuthorizationPolicy(requireGrantBeforeUse: true)) { recorder in
            _ = recorder.record(.authorizationUsed, at: 0, authorizationScope: "notifications")
            _ = recorder.record(.authorizationGranted, at: 10_000_000, authorizationScope: "notifications")
        }
        #expect(violations(verification) == ["authorization.use-without-grant"])
    }

    @Test("A use after a revocation is a violation")
    func useAfterRevocation() {
        let verification = verify(AuthorizationPolicy(forbidUseAfterRevocation: true)) { recorder in
            _ = recorder.record(.authorizationGranted, at: 0, authorizationScope: "health.read.steps")
            _ = recorder.record(.authorizationRevoked, at: 10_000_000, authorizationScope: "health.read.steps")
            _ = recorder.record(.authorizationUsed, at: 20_000_000, authorizationScope: "health.read.steps")
        }
        #expect(violations(verification) == ["authorization.use-after-revocation"])
    }

    @Test("A grant after a revocation authorizes again, so the later use holds")
    func regrant() {
        let ordering = AuthorizationPolicy(requireGrantBeforeUse: true, forbidUseAfterRevocation: true)
        let verification = verify(ordering) { recorder in
            _ = recorder.record(.authorizationGranted, at: 0, authorizationScope: "notifications")
            _ = recorder.record(.authorizationRevoked, at: 10_000_000, authorizationScope: "notifications")
            _ = recorder.record(.authorizationGranted, at: 20_000_000, authorizationScope: "notifications")
            _ = recorder.record(.authorizationUsed, at: 30_000_000, authorizationScope: "notifications")
        }
        #expect(verification.outcome == .verified)
    }

    @Test("One account's grant spent for another is a violation, with both owners hashed")
    func ownerMismatch() {
        let verification = verify(AuthorizationPolicy(requireGrantOwnerMatch: true)) { recorder in
            _ = recorder.record(
                .authorizationGranted, at: 0,
                resourceOwner: ExperienceFixtures.owner("account-a@example.test", scope: .account),
                authorizationScope: "health.read.steps"
            )
            _ = recorder.record(
                .authorizationUsed, at: 10_000_000,
                resourceOwner: ExperienceFixtures.owner("account-b@example.test", scope: .account),
                authorizationScope: "health.read.steps"
            )
        }
        #expect(violations(verification) == ["authorization.grant-owner-mismatch"])
        let detail = verification.violations.first?.detail ?? ""
        #expect(!detail.contains("account-a@example.test"))
        #expect(!detail.contains("account-b@example.test"))
        #expect(detail.contains("account:"))
    }

    @Test("Two clock domains are inconclusive, never satisfied")
    func clockDomainSplit() {
        let verification = verify(
            AuthorizationPolicy(requireGrantBeforeUse: true, forbidUseAfterRevocation: true),
            clocks: [
                ClockDeclaration(id: "monotonic", kind: .monotonic),
                ClockDeclaration(id: "other", kind: .monotonic),
            ]
        ) { recorder in
            _ = recorder.record(.authorizationGranted, at: 0, authorizationScope: "notifications")
            _ = recorder.record(.authorizationRevoked, at: 5_000_000, authorizationScope: "notifications")
            _ = recorder.record(
                .authorizationUsed, at: 1_000_000, clockID: "other", authorizationScope: "notifications"
            )
        }
        #expect(verification.outcome == .inconclusive)
        #expect(verification.violations.isEmpty)
        #expect(verification.inconclusive.count == 2)
    }

    @Test("A use with no owner is inconclusive where the grant has one")
    func unownedUse() {
        let verification = verify(AuthorizationPolicy(requireGrantOwnerMatch: true)) { recorder in
            _ = recorder.record(
                .authorizationGranted, at: 0,
                resourceOwner: ExperienceFixtures.owner("a", scope: .account),
                authorizationScope: "health.read.steps"
            )
            _ = recorder.record(.authorizationUsed, at: 10_000_000, authorizationScope: "health.read.steps")
        }
        #expect(verification.outcome == .inconclusive)
        #expect(verification.inconclusive.count == 1)
    }

    @Test("A grant with no owner cannot be compared, and does not pass by default")
    func unownedGrant() {
        let verification = verify(AuthorizationPolicy(requireGrantOwnerMatch: true)) { recorder in
            _ = recorder.record(.authorizationGranted, at: 0, authorizationScope: "health.read.steps")
            _ = recorder.record(
                .authorizationUsed, at: 10_000_000,
                resourceOwner: ExperienceFixtures.owner("a", scope: .account),
                authorizationScope: "health.read.steps"
            )
        }
        #expect(verification.outcome == .inconclusive)
    }

    @Test("Every clause is opt-in: authorization events with no policy assert nothing")
    func everyClauseIsOptIn() {
        let verification = verify(AuthorizationPolicy()) { recorder in
            _ = recorder.record(.authorizationUsed, at: 0, authorizationScope: "health.read.steps")
        }
        #expect(verification.outcome == .noInvariantDeclared)
        #expect(verification.violations.isEmpty)
        #expect(!AuthorizationPolicy().isConfigured)
        #expect(ExperienceFixtures.contract(authorization: AuthorizationPolicy()).declaresNoInvariant)
        #expect(!ExperienceFixtures.contract(authorization: everyClause).declaresNoInvariant)
    }

    @Test("An authorization event with no scope is a structural defect")
    func scopeRequired() {
        var recorder = ExperienceFixtures.recorder()
        _ = recorder.record(.authorizationUsed, at: 0)
        let trace = ExperienceFixtures.trace(&recorder)
        let defects = TraceValidator.validate(trace, limits: .default)
        #expect(defects.contains { $0.code == .missingAuthorizationScope })
    }

    @Test("What a satisfied clause does not establish is stated on the policy")
    func limitationsStated() {
        #expect(AuthorizationPolicy.limitations.count == 3)
        let text = AuthorizationPolicy.limitations.joined(separator: " ")
        #expect(text.contains("operating system"))
        #expect(text.contains("consent in the legal sense"))
        #expect(text.contains("not independent proof"))
        for id in ["authorization.use-without-grant", "authorization.use-after-revocation",
                   "authorization.grant-owner-mismatch"] {
            let descriptor = InvariantCatalogue.descriptor(id)
            #expect(descriptor != nil, Comment(rawValue: id))
            #expect(descriptor?.defaultSeverity == .critical, Comment(rawValue: id))
            #expect(descriptor?.limitations.count ?? 0 >= 3, Comment(rawValue: id))
        }
    }
}
