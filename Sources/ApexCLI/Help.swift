import ApexCore

enum Help {
    static let commands: [(name: String, blurb: String)] = [
        ("init", "Create .apex/config.json for an existing project"),
        ("doctor", "Report what verification this machine can actually perform"),
        ("inspect", "Inventory the project read-only, without executing its code"),
        ("verify", "Run verification checks and persist the evidence"),
        ("report", "Render a report from evidence already collected"),
    ]

    static let root = """
    \(Apex.fullName) \(Apex.version)

    A verification-first toolkit for Swift and Apple-platform projects. APEX
    distinguishes what it has observed from what it has executed, and never
    reports a check it did not run as a pass.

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
      apex init ./MyPackage
      apex inspect ./MyPackage --json
      apex verify ./MyPackage --checks all --allow-build --allow-test
      apex report ./MyPackage --format markdown --output report.md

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

    APEX does not install tools and does not pull container images.

    OPTIONS
      --json              Emit the capability report as JSON

    EXIT CODES
      0  the diagnosis completed; read the states to see what is usable
      3  the diagnosis itself could not be performed
    """

    static let inspect = """
    apex inspect — inventory the project read-only

    USAGE
      apex inspect [path] [options]

    Walks the project and reports manifests, lockfiles and Swift sources split
    into production, test and unclassified. Classification is inferred from
    layout and file names, and every entry says so: a file named *Tests.swift
    is not proof of a registered test.

    This command executes nothing the project controls. It does not evaluate
    Package.swift, and it reads Git metadata from .git as plain files rather
    than by running git. Declared package targets need the manifest evaluated,
    which is the 'swiftpm.manifest' verification check.

    Symbolic links are not followed by default, links pointing outside the
    project root are refused, and already-visited directories are not
    revisited, so traversal loops terminate.

    OPTIONS
      --json              Emit the full inventory as JSON
      --limit <n>         Show at most n paths per section in terminal output

    EXIT CODES
      0  the inventory completed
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
      swift.syntax        Parse every discovered Swift file with the compiler
                          frontend. Reads sources; executes nothing. Parsing is
                          not compilation.
      swiftpm.manifest    Evaluate Package.swift to read declared targets.
                          Executes project code: needs --allow-manifest.
      swiftpm.build       Run 'swift build'. Executes project code: needs
                          --allow-build.
      swiftpm.test        Run 'swift test' and read the executed test counts.
                          Executes project code: needs --allow-test.
      apple.sdk           Report whether Apple-platform verification is
                          possible on this host.

    EXECUTION AUTHORIZATION
      A manifest, a build plugin and a test can all run arbitrary code. APEX
      refuses to run them unless authorized, per run or in the configuration.
      The subprocess runner is not a sandbox and is not presented as one.

    OPTIONS
      --checks <list>     Comma-separated check ids, or 'all'
                          (default: verification.checks from the configuration)
      --allow-build       Authorize 'swift build'
      --allow-test        Authorize 'swift test'
      --allow-manifest    Authorize evaluating Package.swift
      --timeout <sec>     Per-command timeout (default: from configuration)
      --json              Emit the run record as JSON
      --no-save           Do not write the run record to the evidence directory

    EXIT CODES
      0  every check that ran passed, or nothing ran
      1  a check failed, or a test run was inconclusive
      2  an unknown check id or a bad option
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

    static func text(for command: String?) -> String? {
        switch command {
        case nil: return root
        case "init": return initialize
        case "doctor": return doctor
        case "inspect": return inspect
        case "verify": return verify
        case "report": return report
        default: return nil
        }
    }
}
