# Adopting APEX on a commercial application: the pilot plan

A plan, not a run. **Nothing in it has been executed, and no external
repository was read, cloned or modified during Round 09.** Every step needs the
owner's explicit authorization, naming the repository, before anyone starts.

## 1. The permitted repository

One repository, named in writing by its owner, with the owner confirming they
have the right to let APEX read it.

The first candidate is **PH Performance**, a commercial Swift and
React Native application, *if* the owner separately authorizes that repository
and states its scope. Until that happens the candidate is a placeholder and the
plan below is generic by design.

Out of scope unless separately named: every other repository, every private
dependency, every build server, every store console, every analytics or crash
backend, and every production database.

## 2. The read-only discovery phase

The whole first phase executes nothing in the pilot repository and writes
nothing into it.

```sh
cd /path/to/pilot
apex doctor .
apex inspect . --json > /outside/the/repo/inventory.json
apex audit . --no-baseline --format json --output /outside/the/repo/audit.json
apex rules list
```

`apex doctor` reports what the machine can verify. `apex inspect` walks the
tree and executes nothing — no manifest, no build script, no Gradle wrapper.
`apex audit` evaluates rules against files and has no process runner at all, so
there is no authorization flag to forget.

Nothing with `--allow-build`, `--allow-test`, `--allow-manifest` or
`--allow-benchmark-execution` runs in phase one. Each of those executes code the
repository chose, and on a commercial repository that is a decision its owner
takes, in a sandbox, knowing which command will run.

Every report goes to a path **outside** the pilot repository. An audit report
written inside it is a file the owner did not ask for in a tree that may be
committed by someone else's tooling.

## 3. Protecting the owner's files

- **`apex init` is not run on the pilot.** It writes `.apex/config.json`. Hand
  the owner a configuration to review and let them add it, or pass
  `--no-save` and keep every artefact outside the tree.
- **No baseline is created.** `apex baseline create` writes
  `.apex/sentinel-baseline.json` and is an acceptance decision, which is the
  owner's.
- **No skills and no MCP registration.** `apex agent install` writes into
  `.claude/`, `.mcp.json`, `.agents/` and `.codex/config.toml`. It refuses to
  overwrite a file it did not write and it has no `--force`, but the right
  default on someone else's repository is not to write at all. Use
  `--dry-run` and show the plan.
- **No git operation of any kind.** No branch, no commit, no stash, no
  checkout, no worktree. APEX runs no git command; a person must not either.
- **Read the tree at a commit the owner names**, in a copy they provide or a
  clone they authorize, never in a working tree someone is using.

## 4. Fitting the existing build workflow

APEX does not replace a build. The pilot's existing pipeline keeps running
exactly as it does, and APEX is added beside it in this order:

1. **`apex audit` as an advisory step.** Exit code ignored, report published.
2. **A baseline, created by the owner,** accepting what the project has today.
   Policy can then be adopted without fixing everything first, and the accepted
   findings stay visible in every report.
3. **`apex audit` as a gate on new findings only,** with
   `sentinel.mandatoryRules` naming the few rules the project will not regress
   past.
4. **Everything else advisory, indefinitely,** until the owner asks for more.

A toolkit that fails a commercial build on its first day gets removed on its
second.

## 5. Which modules apply, and which do not

| Module | Applies to the pilot? |
| --- | --- |
| Discovery, Verification | Yes. `swift.syntax` and `swift.typecheck` read sources and execute nothing |
| Sentinel | Yes, with an architecture policy derived from the manifest, not hand-written |
| Design | Only if the project will declare `.apex/design.json`. Without one, all twelve rules report `not_applicable`, which establishes nothing |
| Experience | Only if the project will instrument. This is the largest piece of work in the pilot and it belongs to the application's own team |
| Ecosystem | Yes, immediately: it reads `Info.plist`, entitlements, the privacy manifest and `AndroidManifest.xml` |
| Performance | Host-process measurement only. A React Native application's real performance is not measurable here |
| Certification | Only once the project declares a release policy. Do not install one in the pilot |
| Agent | Only with the owner's authorization, and read-only |
| Intelligence | Only if the project declares an on-device model |

**A React Native or hybrid application is a specific limitation worth stating up
front.** `apex certify inspect` does not decode DEFLATE, binary property lists
or binary `AndroidManifest.xml`, so an `.ipa` or `.apk` yields no application
id, no version, no permissions and no `android:debuggable` — the report names
`aapt2 dump badging` instead of guessing. And the JavaScript half of a hybrid
application is invisible to every check APEX ships: there is no TypeScript
adapter, and adding one is specifically not wanted
(`Documentation/decisions/`).

## 6. Initial defect candidates

What to look for first, in order of how likely it is to be real and
actionable:

1. **`supply.insecure-repository` and `supply.insecure-distribution`.** A
   dependency repository or a Gradle distribution over plain HTTP. Structured
   evidence, immediately actionable.
2. **`supply.credential-in-url`.** A token in a repository URL. Critical if
   present, and found by reading a file.
3. **`android.debuggable-manifest`, `android.cleartext-traffic`,
   `apple.ats-arbitrary-loads`.** Each read from a real parser.
4. **`ecosystem.prohibited-capability-present`**, once the owner declares what
   the product must not use. This is where a capability policy earns its cost:
   the question "does anything in here touch contacts?" becomes a gate.
5. **`arch.forbidden-import`**, once the owner writes down the layers. On a
   large application this is the finding with the most value and the most
   argument, which is why it needs the owner's own layer graph.
6. **A missing lockfile**, if `supply.missing-lockfile` is enabled.

Deliberately not on the list: anything from Design, Experience, Performance or
Certification, because none of them can say anything until the project declares
something, and a rule reporting `skipped` established nothing.

## 7. Verification requirements for the pilot

A finding is reported to the owner only when:

- the rule's own outcome is `findings`, never `inconclusive` or `skipped`;
- the evidence quality is `structured` or `derived`, or, for a `lexical`
  finding, a person has opened the file and confirmed it;
- the fix is stated, and it is a change to the application rather than a change
  to the policy;
- and the limitation is stated with it.

A finding nobody can act on is noise, and noise is how a toolkit gets switched
off ([ADR 0013](../decisions/0013-lexical-source-analysis-boundary.md)).

## 8. Native build limitations in the pilot

Stated to the owner before the first report:

- No Xcode, no iOS SDK, no device, no simulator on the host APEX is run from
  here. `apple.sdk` is `unsupported`, which fails a mandatory gate rather than
  passing it.
- No `kotlinc`, no Gradle, no JVM in the container the suite runs in. Four
  Kotlin checks report their blocker by name.
- Therefore **no production certification is possible from this host**, for any
  native application, and that is the correct outcome.
- Every design, interaction, capability and intelligence verdict is arithmetic
  over declarations in files. APEX renders nothing, decodes no image, runs no
  application and drives no assistive technology.

## 9. Privacy requirements

- **No commercial source, configuration, evidence, report, path, identifier or
  screenshot enters the APEX repository.** Not in a fixture, not in an example,
  not in a test, not in a commit message, not in `Documentation/`.
- Any fixture derived from what the pilot teaches is **re-authored** from the
  shape of the problem, with invented names and `example.invalid` identifiers,
  as `Fixtures/ReferenceApplication` is.
- Reports live outside the repository and are handed to the owner directly.
- APEX reads no credential, writes none and asks for none. It makes no network
  request and sends no telemetry, so there is nothing to opt out of.
- An account identifier that reaches a report is hashed to a stable token before
  it is printed. Verify this in the pilot's first report rather than trusting
  it.

## 10. Deliverables

1. An inventory: what APEX found, what it could not classify, and what it
   executed, which is nothing.
2. A findings report, filtered by section 7, each with its evidence quality and
   its limitation.
3. A proposed `.apex/config.json`, for the owner to install or not.
4. A proposed architecture policy, derived from the manifest by
   `scripts/generate-architecture-policy.sh`, for the owner to correct.
5. A list of what APEX could not establish about this application, which on a
   hybrid application is most of it.
6. A written recommendation: adopt, adopt partially, or do not adopt. "Do not
   adopt" must be a real option in the deliverable or the pilot is not an
   evaluation.

## 11. Stopping conditions

Stop, and report, immediately on any of these:

- A command would write into the pilot repository and nobody authorized it.
- A finding needs a build, a test or a manifest evaluation to confirm, and the
  owner has not authorized execution.
- The audit's findings are mostly `lexical` and mostly unactionable: that is
  APEX not being ready for this codebase, and saying so is the result.
- A rule fires on generated or vendored code. Fix the discovery scope before
  reporting anything.
- Anything that looks like a credential, a customer identifier or personal data
  appears in a report. Stop, do not save the report, tell the owner.
- The pilot's owner asks for a figure APEX cannot measure — frame timing,
  battery, a device number. Say so; do not substitute a host measurement.
- Scope creep: a second repository, a production environment, a store console.
- The work would need a new adapter, a new module or a new rule to be useful.
  That is a finding about APEX's readiness, and the pilot has delivered it.
