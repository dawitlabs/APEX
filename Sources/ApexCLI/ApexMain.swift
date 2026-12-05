import ApexCore
import ApexReporting
import Foundation

@main
struct ApexMain {
    private static let globalBooleans: Set<String> = ["help", "version", "json", "verbose", "quiet", "no-color"]
    private static let aliases = ["h": "help", "v": "verbose", "q": "quiet"]

    private static let commandBooleans: [String: Set<String>] = [
        "init": ["force"],
        "doctor": [],
        "inspect": [],
        "verify": ["allow-build", "allow-test", "allow-manifest", "no-save", "all-components"],
        "report": ["list"],
        "diff": [],
    ]

    private static let commandValues: [String: Set<String>] = [
        "init": ["name"],
        "doctor": ["require"],
        "inspect": ["limit", "ecosystem", "component"],
        "verify": ["checks", "timeout", "ecosystem", "component"],
        "report": ["format", "output", "run"],
        "diff": ["baseline", "current"],
    ]

    /// Splits a comma-separated option value, dropping empty entries.
    private static func list(_ value: String?) -> [String]? {
        guard let value else { return nil }
        let items = value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return items.isEmpty ? nil : items
    }

    static func main() async {
        let arguments = Array(CommandLine.arguments.dropFirst())
        let exitCode = await run(arguments: arguments)
        exit(exitCode.rawValue)
    }

    static func run(arguments: [String]) async -> ApexExitCode {
        // The command name is read before full parsing so that each command's
        // own options are known, and an unknown option is still an error.
        let commandName = arguments.first(where: { !$0.hasPrefix("-") })
        let bareTerminal = Terminal(colorEnabled: Terminal.shouldUseColor(noColorFlag: false, jsonOutput: false))

        if let commandName, commandBooleans[commandName] == nil {
            bareTerminal.failure(ApexError.unknownCommand(commandName).description)
            bareTerminal.writeError("Run 'apex --help' for the available commands.")
            return .usageError
        }

        let input: CommandLineInput
        do {
            input = try CommandLineInput.parse(
                arguments,
                booleanFlags: globalBooleans.union(commandName.flatMap { commandBooleans[$0] } ?? []),
                valueOptions: commandName.flatMap { commandValues[$0] } ?? [],
                aliases: aliases
            )
        } catch let error as ApexError {
            bareTerminal.failure(error.description)
            if let commandName, let help = Help.text(for: commandName) {
                bareTerminal.writeError("")
                bareTerminal.writeError(help)
            }
            return error.exitCode
        } catch {
            bareTerminal.failure(String(describing: error))
            return .infrastructureError
        }

        let json = input.boolean("json")
        let terminal = Terminal(
            colorEnabled: Terminal.shouldUseColor(noColorFlag: input.boolean("no-color"), jsonOutput: json),
            quiet: input.boolean("quiet")
        )

        if input.boolean("version") {
            terminal.writeData("\(Apex.name) \(Apex.version)")
            return .success
        }
        if input.boolean("help") || input.command == nil {
            terminal.writeData(Help.text(for: input.command) ?? Help.root)
            return input.command == nil && !input.boolean("help") ? .usageError : .success
        }

        guard input.positionals.count <= 1 else {
            terminal.failure("expected at most one path, got \(input.positionals.count): \(input.positionals.joined(separator: ", "))")
            return .usageError
        }
        let path = input.positionals.first ?? FileManager.default.currentDirectoryPath
        let commands = Commands(terminal: terminal, json: json, verbose: input.boolean("verbose"))

        do {
            switch input.command {
            case "init":
                return try commands.initialize(
                    path: path,
                    name: input.value("name"),
                    force: input.boolean("force")
                )
            case "doctor":
                return try await commands.doctor(path: path, options: .init(
                    require: list(input.value("require"))
                ))
            case "inspect":
                return try commands.inspect(path: path, options: .init(
                    limit: try input.integer("limit"),
                    ecosystem: try input.value("ecosystem").map { try Ecosystem.parse($0) },
                    component: input.value("component")
                ))
            case "verify":
                return try await commands.verify(path: path, options: .init(
                    checks: list(input.value("checks")),
                    allowBuild: input.boolean("allow-build"),
                    allowTest: input.boolean("allow-test"),
                    allowManifest: input.boolean("allow-manifest"),
                    timeout: try input.integer("timeout"),
                    save: !input.boolean("no-save"),
                    ecosystem: try input.value("ecosystem").map { try Ecosystem.parse($0) },
                    component: input.value("component"),
                    allComponents: input.boolean("all-components")
                ))
            case "report":
                let format = try input.value("format").map { try ReportFormat.parse($0) }
                    ?? (json ? ReportFormat.json : ReportFormat.terminal)
                return try commands.report(path: path, options: .init(
                    format: format,
                    output: input.value("output"),
                    run: input.value("run"),
                    list: input.boolean("list")
                ))
            case "diff":
                guard let baseline = input.value("baseline") else {
                    terminal.failure("apex diff requires --baseline <path to a run record>")
                    terminal.writeError("")
                    terminal.writeError(Help.diff)
                    return .usageError
                }
                return try commands.diff(path: path, options: .init(
                    baseline: baseline,
                    current: input.value("current")
                ))
            default:
                terminal.failure(ApexError.unknownCommand(input.command ?? "").description)
                return .usageError
            }
        } catch let error as ApexError {
            terminal.failure(error.description)
            return error.exitCode
        } catch is CancellationError {
            terminal.failure("cancelled")
            return .infrastructureError
        } catch {
            terminal.failure(String(describing: error))
            return .infrastructureError
        }
    }
}
