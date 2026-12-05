import ApexCore
import ApexVerification

enum Help {
    static let commands: [(name: String, blurb: String)] = [
        ("init", "Create .apex/config.json for an existing project"),
        ("doctor", "Report what verification this machine can actually perform"),
        ("inspect", "Inventory the project read-only, without executing its code"),
        ("verify", "Run verification checks and persist the evidence"),
        ("report", "Render a report from evidence already collected"),
        ("diff", "Compare two evidence records and name what changed"),
        ("audit", "Evaluate policy rules and report findings, executing nothing"),
        ("rules", "List the Sentinel rules, or explain one in full"),
        ("baseline", "Accept the findings a project has today, or inspect what was accepted"),
    ]

    /// The rule list is generated from the rules this build ships, for the same
    /// reason the check list is: help cannot drift from what runs.
    static var ruleList: String {
        Adapters.sentinel.descriptors.map { descriptor in
            let marker = descriptor.requiresConfiguration ? " [needs configuration]" : ""
            return "  \(descriptor.id.padded(to: 38))\(descriptor.title)\(marker)"
        }.joined(separator: "\n")
    }

    /// The check list is generated from the adapters this build ships, so help
    /// cannot drift from what `apex verify` will actually run.
    static var checkList: String {
        Adapters.registry.descriptors.map { descriptor in
            let marker = descriptor.executesProjectCode ? " [executes project code]" : ""
            return "  \(descriptor.id.padded(to: 22))\(descriptor.synopsis)\(marker)"
        }.joined(separator: "\n")
    }

    static let root = """
    \(Apex.fullName) \(Apex.version)

    A verification-first engineering toolkit for Swift, Kotlin/JVM, Android and
    Kotlin Multiplatform projects, including repositories that hold more than
    one of them. APEX distinguishes what it has observed from what it has
    executed, and never reports a check it did not run as a pass.

    USAGE
      apex <command> [path] [options]

    COMMANDS
    \(commands.map { "  \($0.name.padded(to: 10))\($0.blurb)" }.joined(separator: "\n"))

    GLOBAL OPTIONS
      --json              Machine-readable output, free of terminal escape codes
      --verbose, -v       Include commands, limitations and every diagnostic
      --quiet, -q         Suppress human-readable output; data output is kept
      --no-color          Disable colour (also honours NO_COLOR and CI)
      --help, -h          Show help for apex or for a command
      --version           Print the APEX version

    EXIT CODES
      0  the command completed and nothing it verified failed
      1  a verification check reported a defect in the inspected project
      2  the invocation was wrong: bad arguments or missing configuration
      3  APEX could not do the work: missing toolchain, unreadable paths

    EXAMPLES
      apex doctor
      apex doctor --require swiftc,java
      apex init ./MyPackage
      apex inspect ./MyRepo --json
      apex inspect ./MyRepo --ecosystem kotlin
      apex verify ./MyPackage --checks all --allow-build --allow-test
      apex verify ./MyRepo --component gradle:app --checks kotlin.gradle.wrapper
      apex verify ./MyRepo --all-components
      apex report ./MyPackage --format markdown --output report.md
      apex audit ./MyRepo
      apex audit ./MyRepo --category security --format sarif --output audit.sarif
      apex rules list
      apex rules explain android.debuggable-manifest
      apex baseline create ./MyRepo --note "accepted at adoption"
      apex diff ./MyPackage --baseline .apex/evidence/run-A.json

    'path' defaults to the current directory. Run 'apex <command> --help' for
    the options a command accepts.
    """

    static let initialize = """
    apex init — create .apex/config.json for an existing project

    USAGE
      apex init [path] [options]

    Writes a default APEX configuration. The command is idempotent: running it
    again on an initialized project changes nothing and succeeds. An existing
    configuration is never silently overwritten.

    APEX does not modify the project's own sources, manifests or build scripts.

    OPTIONS
      --name <name>       Project name to record (default: the directory name)
      --force             Replace an existing configuration
      --json              Print the resulting configuration as JSON

    EXIT CODES
      0  configuration written, or already present and left unchanged
      2  the existing configuration is invalid or uses an unsupported schema
    """

    static let doctor = """
    apex doctor — report what verification this machine can actually perform

    USAGE
      apex doctor [path] [options]

    Resolves each tool on PATH and runs its version command, recording the exit
    status. A binary that exists but fails to run is reported as
    'present_but_failing', never as available.

    Capabilities that cannot exist on this operating system, such as xcodebuild
    on Linux, are reported as 'unsupported_on_platform'. That is a fact about
    the host and is never treated as a defect in the project.

    Swift, JVM, Kotlin, Gradle and Android SDK capabilities are all reported.
    A capability read from disk but deliberately not executed is 'configured':
    a project's own Gradle Wrapper is in that category, because running it to
    ask its version would execute project-controlled code and could download a
    Gradle distribution.

    APEX does not install tools, does not pull container images and does not
    download SDK components or Gradle distributions.

    OPTIONS
      --require <list>    Comma-separated capability ids that must be
                          'available'; exits 3 if any is not. Suitable for CI.
                          Defaults to verification.requiredCapabilities.
      --json              Emit the capability report as JSON

    EXIT CODES
      0  the diagnosis completed; read the states to see what is usable
      3  a required capability is unavailable, or the diagnosis failed
    """

    static let inspect = """
    apex inspect — inventory the project read-only

    USAGE
      apex inspect [path] [options]

    Walks the project once and reports manifests, lockfiles, Gradle wrappers,
    components, and Swift, Kotlin and Java sources split into production, test
    and unclassified. Classification is inferred from layout and file names,
    and every entry says so: a file named *Tests.swift is not proof of a
    registered test, and a .kt file is not proof of an Android application.

    A component is one independently buildable part of the repository. Each
    source file belongs to exactly one component, so a repository holding an
    iOS app and an Android app never counts a file twice.

    This command executes nothing the project controls. It does not evaluate
    Package.swift, it does not run Gradle or gradlew, and it reads Git metadata
    from .git as plain files rather than by running git. Gradle plugin
    declarations are read from build scripts as text, so a plugin applied
    conditionally or from a convention plugin is invisible here and an absent
    marker is never reported as proof of absence.

    Symbolic links are not followed by default, links pointing outside the
    project root are refused, and already-visited directories are not
    revisited, so traversal loops terminate.

    OPTIONS
      --ecosystem <name>  Show only components of one ecosystem: swift, kotlin
      --component <id>    Show only one component, by the id printed here
      --json              Emit the full inventory as JSON
      --limit <n>         Show at most n paths per section in terminal output

    EXIT CODES
      0  the inventory completed
      2  an unknown component id or ecosystem
      3  the project root could not be read
    """

    static let verify = """
    apex verify — run verification checks and persist the evidence

    USAGE
      apex verify [path] [options]

    Runs the selected checks and writes a run record to the evidence directory.
    Each check records its own outcome, the commands it ran, the toolchain that
    ran them, and the limits of what it establishes.

    CHECKS
    \(checkList)

    COMPONENT SELECTION
      By default APEX verifies the component at the project root, or the only
      component there is. In a repository with several independent components
      and no root component it refuses to choose, and tells you the ids: APEX
      never silently verifies the wrong application in a monorepo.

    EXECUTION AUTHORIZATION
      A manifest, a build plugin, a Gradle build script and a test can all run
      arbitrary code. APEX refuses to run them unless authorized, per run or in
      the configuration. A project's own Gradle Wrapper needs a further opt-in,
      verification.kotlin.allowProjectWrapper, because it downloads and runs a
      distribution the project names. Gradle tasks have no defaults: APEX runs
      the tasks named in verification.kotlin.gradleCompileTasks and
      gradleTestTasks, and nothing else.

      The subprocess runner is not a sandbox and is not presented as one.

    OPTIONS
      --checks <list>     Comma-separated check ids, or 'all'
                          (default: verification.checks from the configuration)
      --ecosystem <name>  Verify every component of one ecosystem: swift, kotlin
      --component <id>    Verify one component, by the id 'apex inspect' prints
      --all-components    Verify every detected component
      --allow-build       Authorize builds and Gradle compile tasks
      --allow-test        Authorize test runs, Swift and Gradle alike
      --allow-manifest    Authorize evaluating Package.swift
      --timeout <sec>     Per-command timeout (default: from configuration)
      --json              Emit the run record as JSON
      --no-save           Do not write the run record to the evidence directory

    EXIT CODES
      0  every check that ran passed, or nothing ran
      1  a check failed, or a test run was inconclusive
      2  an unknown check id, an ambiguous component, or a bad option
      3  verification could not be performed
    """

    static let report = """
    apex report — render a report from evidence already collected

    USAGE
      apex report [path] [options]

    Reads the most recent run record and renders it. This command never runs
    verification: a report can only describe work that already happened. If no
    evidence exists, it says so and exits 2.

    APEX reports no overall engineering score. The overall status is the worst
    outcome recorded, so unresolved failures cannot be averaged away by
    passing checks.

    OPTIONS
      --format <fmt>      terminal, json or markdown (default: terminal)
      --output <path>     Write to a file instead of standard output
      --run <path>        Render a specific run record instead of the latest
      --list              List the available run records and exit
      --json              Shorthand for --format json

    EXIT CODES
      0  the rendered evidence contains no failures
      1  the rendered evidence contains a failure or an inconclusive result
      2  no evidence exists yet, or a bad option
      3  the evidence could not be read
    """

    static let diff = """
    apex diff — compare two evidence records and name what changed

    USAGE
      apex diff [path] --baseline <record.json> [--current <record.json>]

    Compares two run records check by check and component by component. Two
    checks are compared only when their check id and their component id both
    match; anything else is reported as an added, removed or rescoped check.

    WHAT IT WILL NOT DO
      A smaller failure count is not called an improvement when the checks that
      found those failures stopped running. A check that went from 'passed' to
      'skipped', 'unsupported', 'not_executed' or 'inconclusive' is a
      regression, and so is a check that disappeared while passing. A check
      whose own version changed is reported as incomparable rather than
      compared. Records for two different projects are never compared.

      A fall in the executed test count is reported as a coverage change, not a
      regression: tests are sometimes removed on purpose.

    OPTIONS
      --baseline <path>   The earlier run record (required)
      --current <path>    The later run record (default: the latest saved record)
      --json              Emit the comparison as JSON

    EXIT CODES
      0  no regression: unchanged, improved, or a coverage change
      1  a regression, or a passing check that stopped running
      2  the two records cannot be compared, or a bad option
      3  a record could not be read
    """

    static let audit = """
    apex audit [path] [options]

    Evaluates policy rules over the project and reports findings. Reads files;
    runs nothing. There is no authorization flag because there is nothing to
    authorize: a rule is given the inventory and a bounded file reader, and has
    no way to start a process.

    A finding carries a severity, which is how much it would matter, and an
    evidence quality, which is how it was established:

      structured  read from XML, JSON or a properties file with a real parser
      lexical     found in a file's code, with comments and strings accounted for
      derived     computed from several structured inputs, such as a layer graph
      declared    stated by the project's own configuration

    OPTIONS
      --format <f>        terminal (default), json, markdown, sarif
      --output <path>     Write the report to a file instead of stdout
      --rule <ids>        Comma-separated rule ids to run
      --category <names>  architecture, security, privacy, supply_chain, configuration
      --ecosystem <name>  swift or kotlin
      --component <id>    One component, as apex inspect prints it
      --fail-on <level>   critical, high (default), medium, low, informational, never
      --baseline <path>   Baseline file; defaults to .apex/sentinel-baseline.json
      --no-baseline       Ignore the baseline and report every finding as new

    THE GATE
    Exit 1 when a new finding is at or above --fail-on, when a rule listed in
    sentinel.mandatoryRules did not complete, when policy requires a baseline
    and none exists, or when the baseline does not apply to this run. Exit 3
    when a rule failed inside APEX. An audit that could not complete its
    mandatory analysis is never exit 0.

    RULES IN THIS BUILD
    \(ruleList)

    EXAMPLES
      apex audit
      apex audit --category security
      apex audit --rule android.debuggable-manifest,android.cleartext-traffic
      apex audit --format sarif --output apex.sarif
      apex audit --fail-on critical
      apex audit --no-baseline --verbose
    """

    static let rules = """
    apex rules list [options]
    apex rules explain <rule id>

    Describes the rules this build ships. 'explain' prints what a rule reads,
    what a finding does not establish, how to fix one, and which settings it
    accepts.

    OPTIONS
      --category <names>  Filter by category
      --ecosystem <name>  Filter by ecosystem
      --json              Emit the metadata as JSON

    EXAMPLES
      apex rules list
      apex rules list --category supply_chain
      apex rules explain supply.gradle-wrapper-checksum
      apex rules explain arch.forbidden-import --json
    """

    static let baseline = """
    apex baseline create [path] [options]
    apex baseline inspect [path] [options]

    A baseline is the set of findings a project has decided to accept for now,
    so that policy can be adopted without fixing everything first. New findings
    are measured against it; the findings in it stay visible in every report and
    are never deleted from one.

    Creating a baseline is always explicit. 'apex audit' reads the file and
    never writes it: an audit that added its own findings to the baseline would
    make the gate permanently green and would look exactly like a tool that
    works.

    A create is refused when the audit did not complete, because the entries
    would freeze a scope nobody knows; --force overrides that and says so.
    Critical findings accepted into a baseline are listed back on creation.

    OPTIONS
      --force             Replace an existing baseline, or accept a partial run
      --note <text>       Why this baseline exists; recorded in the file
      --path <path>       Baseline file; defaults to .apex/sentinel-baseline.json
      --verbose, -v       On inspect, list every accepted finding and fingerprint

    EXAMPLES
      apex baseline create --note "adopted policy on 2026-12-05"
      apex baseline inspect --verbose
      apex baseline create --force
    """

    static func text(for command: String?) -> String? {
        switch command {
        case nil: return root
        case "init": return initialize
        case "doctor": return doctor
        case "inspect": return inspect
        case "verify": return verify
        case "report": return report
        case "diff": return diff
        case "audit": return audit
        case "rules": return rules
        case "baseline": return baseline
        default: return nil
        }
    }
}
