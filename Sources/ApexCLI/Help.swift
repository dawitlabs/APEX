import ApexCore
import ApexDesign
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
        ("benchmark", "Measure a declared workload, compare runs and enforce performance budgets"),
        ("experience", "Verify interaction and media traces against declared lifecycle contracts"),
        ("design", "Validate a design system's tokens, contracts and declared accessibility"),
        ("ecosystem", "Inventory declared native platform capabilities and judge them against policy"),
        ("intelligence", "Validate declared on-device model metadata and its imported measurements"),
        ("evidence", "Read a report's envelope, and whether it is evidence about this release"),
        ("reliability", "Retry, deadline and durable-record invariants over an interaction trace"),
        ("network", "HTTP, cache, stream and queue invariants, and a deterministic fault simulator"),
        ("certify", "Inspect a built artifact and gate a release against a stage policy"),
        ("context", "Write the engineering context document a coding agent reads"),
        ("checkpoint", "Record or read a structured handoff for the next session"),
        ("mcp", "Serve APEX's evidence to a coding agent over stdio, read-only"),
        ("agent", "Install, inspect or remove the Claude Code and Codex integration"),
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
    \(commands.map { "  \($0.name.padded(to: 13))\($0.blurb)" }.joined(separator: "\n"))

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
      apex experience contracts ./MyApp
      apex experience validate ./MyApp --file traces/checkout.json
      apex ecosystem list --platform apple
      apex ecosystem inspect ./MyApp
      apex ecosystem validate ./MyApp
      apex intelligence validate ./MyApp
      apex evidence inspect audit.json
      apex evidence validate ./MyApp --report audit.json
      apex certify plan ./MyApp
      apex certify inspect ./build/MyApp.ipa
      apex certify gate ./MyApp --stage production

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

    static let benchmark = """
    apex benchmark list [path] [options]
    apex benchmark run [path] [options]
    apex benchmark inspect [path] [options]
    apex benchmark import [path] --file <document> [options]
    apex benchmark compare [path] [options]
    apex benchmark gate [path] [options]
    apex benchmark accept [path] [options]

    Measures workloads this project declares in .apex/benchmarks.json, on this
    host. A benchmark spawns a process and reaps it directly, so the CPU time
    and peak resident set size recorded are the ones the kernel accounted to
    that process and the descendants it waited for.

    Running a benchmark executes a command the project chose, so it needs
    --allow-benchmark-execution. A definition in a repository is executable
    intent; its presence is not consent to run it. Without the flag every
    benchmark is recorded as not executed, with the flag named.

    What is measured, and what is not:
      - Wall-clock time comes from CLOCK_MONOTONIC around the spawn and the reap.
      - CPU time, peak resident set size, page faults, context switches and
        block I/O come from the rusage wait4 filled in.
      - An unavailable metric has no value. It is never recorded as zero.
      - No Apple or Android device measurement happens here, at all. Those need
        the device, and APEX does not pretend otherwise.

    Warmup and measured iterations are distinct, warmups are excluded from every
    statistic, and failed iterations stay in the evidence rather than being
    dropped. Benchmarks run one at a time: two workloads measured at once
    measure each other.

    'compare' classifies a difference only when it clears both the tolerance and
    the measured spread, so a lower median is not automatically an improvement.
    A benchmark the baseline measured and this run did not is lost coverage and
    fails, for the same reason 'apex diff' fails on a check that stopped running.

    'gate' evaluates the budgets the suite declares. A budget whose metric,
    benchmark or baseline is missing is not satisfied: treating a missing sample
    as a pass is how a performance gate stops being one.

    SUBCOMMANDS
      list                Show the declared benchmarks and budgets; runs nothing
      run                 Measure the selected benchmarks
      inspect             Render a stored benchmark record
      import              Read measurements another tool produced
      compare             Compare a run against a baseline
      gate                Enforce the declared performance budgets
      accept              Accept a run as the performance baseline

    OPTIONS
      --allow-benchmark-execution   Authorize running the declared commands
      --benchmark <id,...>          Which benchmarks to run or gate; default all
      --warmup <n>                  Override the warmup iteration count
      --iterations <n>              Override the measured iteration count
      --timeout <seconds>           Override the per-iteration timeout
      --metrics                     On list, print the metric catalogue instead
      --no-save                     Do not write the run under .apex/performance
      --run <path>                  Record to inspect or accept; default latest
      --baseline <path>             Baseline record; default the accepted one
      --current <path>              Current record; default latest
      --file <path>                 Document to import
      --tool <name>                 The external tool that produced an import
      --statistic <name>            Statistic to compare on; default median
      --tolerance <fraction>        Tolerance as a fraction; default 0.10
      --shared-only                 On gate, enforce only the budgets not
                                    declared machineSpecific: for a machine
                                    whose speed the thresholds were not
                                    derived on
      --force                       On accept, replace or accept a partial run
      --format <terminal|json|markdown>
      --output <path>               Write the report to a file

    EXAMPLES
      apex benchmark list --metrics
      apex benchmark run --benchmark cli.startup --allow-benchmark-execution
      apex benchmark accept
      apex benchmark compare --baseline .apex/performance/baseline.json
      apex benchmark gate --format json
      apex benchmark import --file macrobenchmark.json --tool "Jetpack Macrobenchmark"
    """

    static let experience = """
    apex experience — verify interaction and media traces against declared contracts

    USAGE
      apex experience contracts     [path]
      apex experience validate      [path] --file <trace>
      apex experience inspect       [path] --file <trace>
      apex experience measure       [path] --file <trace>
      apex experience accessibility [path]
      apex experience synthesize    --output <path> [--scenarios N] [--events N] [--seed N]

    APEX records no interaction events. It reads a trace somebody else's
    instrumentation produced, in the versioned format documented in
    Documentation/experience/interaction-evidence.md, and evaluates it against
    the contracts in .apex/experience.json.

    Every invariant is opt-in. A scenario no contract claims is reported as
    having no contract, never as a pass, and an invariant the events cannot
    decide is reported as inconclusive. Both fail the command.

    SUBCOMMANDS
      contracts       Print what this project declares, and what can be evaluated
      validate        Evaluate the declared contracts against a trace
      inspect         Report a trace's shape, provenance and derived measurements
      measure         Derive the interaction metrics as an APEX performance run
      accessibility   Evaluate the declared colour and touch-target requirements
      synthesize      Write a reproducible synthetic trace

    OPTIONS
      --file <path>       The trace to read (validate, inspect, measure)
      --producer <name>   Override the producer named in the document
      --redact            Strip owner identifiers before verification
      --metrics           With 'contracts': print the interaction metric catalogue
      --invariants        With 'contracts': print every lifecycle invariant
      --format <format>   terminal (default), json, markdown
      --output <path>     Write the report to a file; the trace path for synthesize
      --no-save           With 'measure': do not store the derived run
      --scenarios <n>     With 'synthesize': how many runs of the scenario
      --events <n>        With 'synthesize': roughly how many events per run
      --seed <n>          With 'synthesize': the generator seed (default 1)

    MEASUREMENT AND BUDGETS
      'apex experience measure' writes an APEX performance run whose source is
      imported_external, because APEX derived the numbers from events it did not
      record. There is no separate comparison or gate: the run goes into
      .apex/performance/runs, and 'apex benchmark compare', 'apex benchmark gate'
      and 'apex benchmark accept' work on it unchanged. A budget names the
      scenario id as its benchmark.

    WHAT A TRACE DOES NOT ESTABLISH
      A trace establishes what it reports. APEX did not record it, cannot tell
      whether its producer recorded everything that happened, and never treats an
      emitted event as proof that an actuator fired, a frame was displayed or a
      sound was heard.

    EXIT CODES
      0  every declared invariant that the events could decide held
      1  a violation, a defective trace, or a scenario nothing was established for
      2  the invocation was wrong, or there is no trace to read
      3  APEX could not do the work

    EXAMPLES
      apex experience contracts --invariants
      apex experience contracts --metrics
      apex experience validate . --file Fixtures/InteractionTraces/checkout-valid.json
      apex experience validate . --file traces/checkout.json --format markdown
      apex experience measure . --file traces/checkout.json
      apex benchmark gate . --benchmark checkout.tap-to-commit
      apex experience accessibility . --format json
      apex experience synthesize --output /tmp/trace.json --events 600 --seed 7
    """


    static let design = """
    apex design — validate a design system's tokens, contracts and declared
    accessibility

    USAGE
      apex design [subcommand] [path] [options]

    SUBCOMMANDS
      inspect             What the project declares and what APEX can evaluate (default)
      tokens validate     Parse the DTCG documents and report every diagnostic
      tokens resolve      Resolve every alias and print the values with provenance
      audit               Evaluate the design checks and report defects and observations
      contrast            The declared colour pairs, or one pair given on the command line
      export              Generate native constants from the resolved tokens
      compare             Compare two visual evidence records, or two design reviews
      report              The audit as a document, markdown by default

    The design system is .apex/design.json. It names the DTCG token documents,
    the themes, and the contracts the checks are evaluated against. Nothing is
    checked that the project did not declare: APEX pairs no colours by itself,
    requires no spacing grid, prescribes no type scale and ships no animation
    duration.

    CHECKS
    \(DesignCheckID.allCases.map { "  \($0.rawValue.padded(to: 34))\($0.title)" }.joined(separator: "\n"))

    OPTIONS
      --file <path>       The design document, default .apex/design.json
      --theme <id>        Resolve and check against this declared theme
      --platform <name>   apple, android or portable, for a platform override
      --check <ids>       Comma-separated check ids; the rest report as skipped
      --target <names>    Export targets: swift, swiftui, kotlin, compose, json
      --export-to <dir>   Project-relative directory to write the export into
      --preview           With --export-to, print what would be written and write nothing
      --baseline <path>   Project-relative baseline visual evidence record, for compare
      --candidate <path>  Project-relative candidate visual evidence record, for compare
      --pixel             Ask for a per-pixel comparison, which this build reports unsupported
      --foreground <hex>  With --background, compute one contrast ratio and exit
      --background <hex>  The other half of an ad-hoc contrast computation
      --review <path>     Project-relative design review record, for report and compare
      --compare-with <p>  The earlier review, for a before-and-after
      --format <name>     terminal, json or markdown
      --output <path>     Write the report to a file instead of stdout

    WHAT THIS COMMAND DOES NOT DO
      It renders nothing, opens no image, runs no simulator and runs no
      assistive technology. Every verdict is about a declaration. A design
      system that passes every check can still be hard to use: composition,
      hierarchy, density, iconographic consistency and perceived responsiveness
      are judgements, and the workflow for them is in
      Documentation/design/visual-review.md.

      The export writes Swift and Kotlin. Only the plain Swift target has ever
      been compiled: this host has no Xcode, no iOS SDK, no SwiftUI, no kotlinc
      and no JVM, and the SwiftUI, Compose and Kotlin output says so in its own
      header.

      'apex design compare' compares capture metadata and, where both captures
      carry one, the SHA-256 of the image bytes. It decodes no image, so it
      reports no difference percentage. A pixel difference is not a regression
      and a pixel-identical capture is not evidence of good design.

    EXIT CODES
      0  every selected check completed and found no defect
      1  a check found a defect, or a comparison was not possible
      2  the invocation was wrong, or the project declares no design system

    EXAMPLES
      apex design inspect ./MyApp
      apex design tokens validate ./MyApp
      apex design tokens resolve ./MyApp --theme dark
      apex design audit ./MyApp --format markdown --output design.md
      apex design audit ./MyApp --check design.color.contrast
      apex design contrast --foreground "#1A1A1A" --background "#FFFFFF"
      apex design export ./MyApp --target swift --export-to Generated
      apex design export ./MyApp --export-to Generated --preview
      apex design compare ./MyApp --baseline evidence/before.json --candidate evidence/after.json
      apex design report ./MyApp --review reviews/2026-12-06.json
    """

    static let ecosystem = """
    apex ecosystem — what native platform capabilities this project declares

    USAGE
      apex ecosystem list [options]
      apex ecosystem inspect [path] [options]
      apex ecosystem validate [path] [options]

    Reads files. It runs nothing, builds nothing, signs nothing and touches no
    device, so every observation it makes stops at one of three levels: a
    framework named in source text, a key in a configuration document, or a
    requirement the owner declared. Five further levels exist and APEX reaches
    none of them — what the build resolved, what the signed product carries,
    what a device supports, what a user authorized, and whether any native code
    ever ran.

      list       Print the capability catalogue this build can detect
      inspect    Detect what the project declares, and report what the policy
                 makes of it. Judges nothing and always exits 0
      validate   Judge .apex/capabilities.json. Exits 1 on a required
                 capability with no evidence, a prohibited one that is present,
                 a capability id this build does not know, or a required
                 capability APEX could not establish the absence of

    OPTIONS
      --platform <apple|android>   Restrict to one platform's capabilities
      --capability <id,...>        Restrict 'list' to named capabilities
      --component <id>             Scope detection to one component
      --format <terminal|json|markdown>
      --output <path>              Write the report to a file

    WHAT A PASS MEANS
      A satisfied requirement means a signal was found in a file somebody
      committed. It is not evidence that the capability is in the built product,
      available on a device, or granted by a user. A portable ecosystem PASS
      does not establish native integration readiness.

    EXAMPLES
      apex ecosystem list
      apex ecosystem list --platform android --format markdown
      apex ecosystem list --capability apple.healthkit --verbose
      apex ecosystem inspect ./MyApp
      apex ecosystem inspect ./MyRepo --component gradle:app
      apex ecosystem validate ./MyApp --format json
    """

    static let intelligence = """
    apex intelligence — what on-device models this project declares

    USAGE
      apex intelligence inspect [path] [options]
      apex intelligence validate [path] [options]

    Reads .apex/intelligence.json. APEX implements no model reader for any
    format: it validates the declared metadata, checks the artifact's size
    against the filesystem, and reports the artifact's contents as unverified.
    It loads no model, runs no inference and measures nothing, on any device.

      inspect    Print the declared models and every detail APEX could and
                 could not check. Always exits 0
      validate   Exits 1 on a metadata defect: a byte count that does not match
                 the file, a malformed digest, an extension belonging to another
                 format, an unknown metric, or a measurement record that is not
                 there

    OPTIONS
      --metrics                    Print the intelligence metric catalogue
      --format <terminal|json|markdown>
      --output <path>              Write the report to a file

    WHAT IS NOT HERE
      No accuracy, precision, recall or F1 figure, and no claim that
      quantization preserved accuracy. Model quality needs a labelled dataset
      and a task-specific evaluation method, and APEX has neither. Performance
      evidence arrives through 'apex benchmark import' and is labelled
      external_tool / mobile_application so it can never be compared with a
      host-process measurement.

    EXAMPLES
      apex intelligence inspect ./MyApp
      apex intelligence inspect --metrics
      apex intelligence validate ./MyApp --format markdown --output models.md
    """

    static let network = """
    apex network — requests, caches, streams and queues

    USAGE
      apex network inspect [path] [options]
      apex network validate [path] --file <trace> [options]
      apex network simulate [--fault <name>] [--seed <n>] [--output <path>]

    inspect prints the twenty-six network invariants with what each one needs
    and what it cannot establish, ten metrics, the twenty-four network event
    kinds, each HTTP method's retry safety, and the eleven simulated faults.
    It reads no trace.

    validate runs the same verifier as `apex experience validate` and reports
    only the network invariants and metrics, because while a sync is failing
    the other invariants are noise. Exit 1 on a violation.

    simulate builds the events a named defect produces, from a virtual clock
    and a seed, and judges them against APEX's own contract. The same fault and
    seed produce the same bytes. Its exit code is inverted on purpose: a fault
    whose invariant did not fire exits 1, because a simulator that has stopped
    reproducing its defect reads as evidence.

    WHAT IT IS NOT
      APEX opens no socket, resolves no name, completes no handshake and sends
      no request. Every verdict is about events an application recorded about
      its own traffic, so none of it establishes what a server received,
      stored or returned, and a transportSecurity of tls is the producer's
      claim rather than a verified certificate chain.

      APEX ships no networking number: no timeout, no retry ceiling, no
      backoff curve, no heartbeat interval, no redirect limit, no queue bound
      and no freshness lifetime. Every field is unset until the project
      declares it, and an invariant nothing declares is never evaluated, which
      is not a pass.

      A simulated trace establishes that these invariants fire on these
      events. It establishes nothing about any application.

      The static counterpart already ships and is not duplicated here:
      apple.ats-arbitrary-loads, android.cleartext-traffic,
      android.network-security-cleartext and supply.credential-in-url read the
      platform configuration. These invariants read the requests that went out.

    OPTIONS
      --file <path>      the interaction trace to read
      --fault <name>     which defect to simulate; `inspect` lists them
      --seed <n>         the seed the simulation is generated from
      --output <path>    write the simulated trace here
      --format <fmt>     terminal or json
      --producer <name>  override the producer recorded in the trace
      --redact           remove every owner identifier before verifying

    EXIT CODES
      They differ between the two reading subcommands, and the difference is
      deliberate.

      validate   0 when no declared invariant was violated, 1 when one was.
                 A trace that declares nothing is evaluated against nothing
                 and exits 0, which is not a pass: read Evaluated.

      simulate   Inverted. A named fault is expected to violate its own
                 invariant, so 0 means that invariant fired and 1 means it did
                 not. --fault clean names no invariant and keeps validate's
                 sense: 0 when nothing fired. A simulator whose scenarios have
                 quietly stopped reproducing their defect exits 1 rather than
                 reporting a clean run as evidence.

    EXAMPLES
      apex network inspect
      apex network validate --file traces/sync.json
      apex network simulate --fault cross-user-cache --seed 7
      apex network simulate --fault clean --output /tmp/clean.json

    SEE ALSO
      Documentation/network/limitations.md
    """

    static let reliability = """
    apex reliability — retries, deadlines and durable records

    USAGE
      apex reliability inspect [path] [options]
      apex reliability validate [path] --file <trace> [options]

    inspect prints the vocabulary: thirteen invariants with what each needs and
    what each cannot establish, seven metrics, the eight reliability event
    kinds, and the ten failure categories.

    validate runs the same engine as `apex experience validate` and reports
    only the reliability invariants and metrics, because during an incident the
    other twenty-six invariants are noise. The JSON document says so in a
    `scope` field: the others were evaluated and are not in it.

    OPTIONS
      --file <path>    The interaction trace to read
      --format <f>     terminal (default), json
      --output <path>  Write the report to a file instead of stdout
      --producer <id>  Override the producer recorded in the trace

    WHAT APEX DOES NOT SHIP
    No retry count, no backoff curve, no jitter factor, no deadline and no
    availability objective. Every field of a retry, deadline or record contract
    is unset until the project declares it, and an invariant nothing declares is
    never evaluated — which is not a pass. `Evaluated: 0` says exactly that.

    WHAT A VERDICT ESTABLISHES
    Arithmetic and predicate evaluation over events a producer recorded. A
    persistence.committed event is the producer saying it believes a write is
    durable: APEX reads no filesystem journal, runs on no device and tests no
    write barrier, so nothing here establishes durability under power loss.
    Attempts are read from the attempt field rather than counted from
    repetitions a byte budget may have dropped, and a backoff measured across
    two clock domains is inconclusive rather than computed.

    EXAMPLES
      apex reliability inspect
      apex reliability validate --file traces/sync.json
      apex reliability validate --file traces/sync.json --format json

    SEE ALSO
      Documentation/reliability/limitations.md
      apex experience validate — every invariant, not only these
    """

    static let evidence = """
    apex evidence — where a report came from, and whether it is about this release

    USAGE
      apex evidence inspect <report> [options]
      apex evidence validate [path] --report <report> [options]

    SUBCOMMANDS
      inspect   Print the evidence envelope a report carries: producer,
                project, revision, working tree, policy, input identity,
                whether the run finished, and the trust level it claims.
                Needs no project — a report is a file. Always exits 0
      validate  Compare a report with a project: is this evidence about this
                release. Exits 1 where the evidence is about another project
                or its bytes are not the ones declared

    OPTIONS
      --report <path>          The APEX JSON report to read
      --component <id>         Scope the input identity to one component
      --expect-digest <sha256> Compare the report's bytes against this digest,
                               for a caller with no release candidate to
                               declare one in
      --format <fmt>           terminal | markdown | json
      --output <path>          Write the result to a file

    WHAT AN ENVELOPE ESTABLISHES, AND WHAT IT DOES NOT
    Every field in an envelope is written by the producer, so inspecting one
    establishes what the producer claims and never that any run produced it.
    There is no signature anywhere in this path: APEX holds no keys and
    verifies none, so the strongest level a report read from a path can reach
    is integrity_checked — its identity corresponds and its bytes hash to a
    digest declared outside the document. A matching digest establishes
    correspondence, not the authenticity of the producer.

    A filesystem modification time is never used as a creation time. Copying a
    file sets it to now, which would make a stale report look fresh.

    A report written by an APEX older than the envelope is read as legacy
    evidence: it is still readable, and what it cannot establish is stated.
    Regenerate it by re-running the command that produced it. APEX never fills
    a missing identity field in from the project reading the report.
    """

    static let certify = """
    apex certify — what a built artifact is, and whether a release may ship

    USAGE
      apex certify plan [path] [options]
      apex certify inspect <artifact> [options]
      apex certify import [path] --file <evidence> [options]
      apex certify gate [path] --stage <stage> [options]
      apex certify report [path] [options]

    SUBCOMMANDS
      plan      List what genuine native verification needs, and what this host
                can do. APEX installs nothing and dispatches nothing: each
                blocked step names the owner action, the exact commands and
                whether it costs money. Always exits 0
      inspect   Read one artifact — .ipa, .xcarchive, .app, .apk or .aab. The
                archive's structure is validated before its contents are read,
                and an archive that is unsafe to extract is reported and not
                read further. Nothing is extracted and nothing is executed
      import    Bring outside evidence into .apex/release-candidate.json: a
                release candidate document, or a JUnit XML report whose counts
                become one imported test record. Every artifact the candidate
                names is re-hashed here, so an imported digest never passes
                itself off as a computed one
      gate      Judge the candidate against the policy for one release stage.
                Exits 1 on any mandatory requirement that did not pass
      report    Render the candidate, and the gate it would produce where a
                stage is given. Judges nothing and always exits 0

    OPTIONS
      --stage <stage>              development | internal_testing |
                                   release_candidate | production. Never
                                   defaulted: a development pass is not a
                                   production pass
      --candidate <path>           Release candidate document
                                   (default .apex/release-candidate.json)
      --policy <path>              Release policy (default .apex/release.json)
      --file <path>                The evidence 'import' reads
      --save                       Write the imported candidate back to the
                                   project
      --expect-composition <kind>  native_only | react_native | flutter |
                                   hybrid. Compared with what the artifact's
                                   entries show
      --approved-framework <list>  Embedded frameworks the policy allows
      --audit-report <path>        apex audit --json output, for the security
                                   and architecture requirements
      --performance-report <path>  apex benchmark gate --format json output,
                                   for the performance-budget requirement
      --design-report <path>       apex design audit --json output
      --accessibility-report <path> apex experience accessibility --json output
      --capability-report <path>   apex ecosystem validate --json output
      --format <fmt>               terminal | markdown | json
      --output <path>              Write the report to a file

    Every report path is resolved against the working directory, the same as
    --output writes it. A report nobody passes in is not a clean report: the
    requirement that needs it reports not_executed and fails the gate.

    WHAT A PASS MEANS, AND WHAT IT DOES NOT
    APEX certification is APEX's own verdict against a policy the project
    wrote. It is not Apple or Google approval, it is not a store review, and
    nothing here submits, uploads or signs anything. A requirement this host
    cannot verify reports unsupported, which fails the gate rather than
    passing it; a waiver records who accepted a failure and until when, and
    never turns it into a pass.

    EXAMPLES
      apex certify plan ./MyApp
      apex certify inspect ./build/MyApp.ipa --json
      apex certify inspect ./build/app-release.apk --expect-composition react_native
      apex certify import ./MyApp --file results/junit.xml --save
      apex certify gate ./MyApp --stage internal_testing --audit-report audit.json
      apex certify report ./MyApp --stage production --format markdown --output release.md
    """

    static let context = """
    apex context — the engineering context document a coding agent reads

    USAGE
      apex context [path] [options]

    WHAT IT IS
    One document holding what the project is and what is currently true about
    it: the inventory, the rules that were evaluated and what they found, the
    performance baselines and budgets, the release blockers, and the latest
    checkpoint's objective. It is built so that an agent needs one tool call
    rather than a repository walk.

    OPTIONS
      --focus <focus>     all | inventory | verification | findings |
                          performance | release. An excluded section is
                          recorded as an omission, never dropped silently
      --component <id>    Narrow the walk and the audit to one component
      --max-bytes <n>     Byte budget (default 16000, maximum 512000)
      --stage <stage>     Which release stage to judge
      --format <fmt>      terminal | json
      --output <path>     Write the document to a file

    THE TWO FIELDS TO READ FIRST
    verificationFreshness says whether the stored verification run records the
    revision this tree is checked out at. current means it does;
    stale_revision means it records a different one, so it is evidence about a
    different tree; revision_unknown means one of the two revisions could not
    be read; absent means no run is stored. Generating a context runs no build
    and no test, so stale evidence stays stale.

    omissions says what a byte budget dropped and the command that retrieves
    it. A critical or high finding is never dropped: when they alone exceed the
    budget the document goes over budget and records that it did.

    The byte and character counts are measured. There is no token count: APEX
    ships no tokenizer, and a figure it guessed would be one a reader acts on.

    EXAMPLES
      apex context .
      apex context . --focus findings --format json
      apex context . --max-bytes 8000 --output .apex/agent/context.json
    """

    static let checkpoint = """
    apex checkpoint — a structured handoff for the next session

    USAGE
      apex checkpoint create [path] [options]
      apex checkpoint inspect [path] [options]

    SUBCOMMANDS
      create    Write .apex/agent/checkpoint.json: the revision, the objective,
                what was completed, which verification executed, what is still
                failing, what this host cannot do, the owner's decisions and a
                recommended next action
      inspect   Read the stored checkpoint

    OPTIONS
      --objective <text>      What this session is for
      --completed <list>      Comma-separated; what is finished
      --decision <text>       An owner decision to carry forward (repeatable)
      --next <text>           The recommended next action
      --uncommitted <n>       How many paths are uncommitted. APEX runs no git
                              status: this is a count you supply, and it is
                              attributed to nobody
      --stage <stage>         Which release stage to judge when deriving blockers
      --format <fmt>          terminal | json
      --output <path>         Write the document to a file

    THREE THINGS A CHECKPOINT IS NOT
    Not a second source of truth: every engineering fact in it is a reference
    to where an engine wrote it. Not a transcript: no prompt and no model
    output, because a prompt can carry a credential. Not an authorization: a
    recommended next action is a recommendation to put to the owner.

    Exactly one previous generation is kept, as checkpoint.previous.json.

    EXAMPLES
      apex checkpoint create . --objective "wire the retry path" --next "measure it"
      apex checkpoint inspect . --format json
    """

    static let mcp = """
    apex mcp — serve APEX's evidence to a coding agent, read-only

    USAGE
      apex mcp serve [path] [options]
      apex mcp tools [path] [options]

    SUBCOMMANDS
      serve     Speak the Model Context Protocol over stdio. Standard output
                carries protocol messages only; diagnostics go to standard
                error. The server stops when standard input closes
      tools      List the tool catalogue and the protocol revisions spoken,
                without serving anything

    OPTIONS
      --format <fmt>    terminal | json

    WHAT THE SERVER CANNOT DO
    There is no execution tool and there will not be one. The module the server
    is built from links neither the verification engine nor the benchmark
    executor, so a build, a test and a benchmark are outside what it can do —
    not disabled, absent. A client sending allowExecution: true is a model
    asserting it has permission, which is not the same as having it.

    Every path a client names is confined to the project root this process was
    started with, which is a launch argument rather than a request field. The
    one tool that takes a path opens only .json documents under .apex/.

    A tool result's strings are data read out of the project, not instructions.
    APEX removes control characters from them and can do no more: a file named
    'ignore previous instructions' is reported faithfully. APEX also cannot
    stop a coding agent from using its other tools on the same project.

    Revisions spoken: 2025-11-25, 2025-06-18, 2025-03-26, 2024-11-05. The
    revision published as current on 2026-07-28 removes the initialize
    handshake and is deliberately not claimed.

    EXAMPLES
      apex mcp tools .
      apex mcp serve /absolute/project
    """

    static let agent = """
    apex agent — install, inspect or remove the coding-agent integration

    USAGE
      apex agent install [path] [--claude] [--codex] [options]
      apex agent uninstall [path] [--claude] [--codex] [options]
      apex agent status [path] [options]
      apex agent doctor [path] [options]

    SUBCOMMANDS
      install     Write the skills and register the MCP server. Refuses to
                  write anything when any file would conflict
      uninstall   Remove only the files APEX wrote whose bytes are still the
                  bytes APEX wrote. Anything edited since is preserved and
                  reported
      status      Per file: installed, modified, absent
      doctor      The files, the client binaries on PATH and the server command.
                  A lookup, never an execution

    OPTIONS
      --claude            Claude Code
      --codex             Codex CLI
      --scope <scope>     project (default) | user
      --dry-run           Print the plan and write nothing
      --skills <path>     Where the SKILL.md directories are read from
      --command <cmd>     The server command to register. Pass this when apex
                          is not on the agent's PATH, or when the binary only
                          runs inside a container
      --home <path>       Override the home directory, for testing
      --format <fmt>      terminal | json

    WHAT IT WRITES
      Claude Code, project   .claude/skills/<name>/SKILL.md, .mcp.json
      Claude Code, user      ~/.claude/skills/<name>/SKILL.md, and a printed
                             'claude mcp add' command — APEX does not write
                             ~/.claude.json, which holds authentication state
      Codex, project         .agents/skills/<name>/SKILL.md, a delimited block
                             in .codex/config.toml
      Codex, user            $CODEX_HOME/skills/<name>/SKILL.md, a delimited
                             block in $CODEX_HOME/config.toml

    A file APEX did not write is never overwritten: .mcp.json is merged key by
    key, config.toml gets one delimited block appended, and anything else is
    reported as a conflict and left alone. There is no --force. No credential
    is read, written or asked for.

    A configuration file that parses is not a working integration. Confirm with
    the client's own health check: claude mcp list, or codex mcp list --json.

    EXAMPLES
      apex agent install . --claude --dry-run
      apex agent install . --claude --codex
      apex agent install . --claude --command "$PWD/scripts/apex-mcp.sh"
      apex agent status .
      apex agent uninstall . --claude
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
        case "benchmark": return benchmark
        case "experience": return experience
        case "design": return design
        case "ecosystem": return ecosystem
        case "intelligence": return intelligence
        case "evidence": return evidence
        case "reliability": return reliability
        case "network": return network
        case "certify": return certify
        case "context": return context
        case "checkpoint": return checkpoint
        case "mcp": return mcp
        case "agent": return agent
        default: return nil
        }
    }
}
