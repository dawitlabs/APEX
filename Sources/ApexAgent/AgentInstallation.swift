import ApexCore
import Foundation

public enum AgentClient: String, Codable, Sendable, CaseIterable {
    case claude
    case codex

    public var displayName: String {
        switch self {
        case .claude: return "Claude Code"
        case .codex: return "Codex CLI"
        }
    }

    public static func parse(_ raw: String) throws -> AgentClient {
        guard let client = AgentClient(rawValue: raw.lowercased()) else {
            throw ApexError.invalidArgument(
                "unknown agent client '\(raw)'. Available: \(AgentClient.allCases.map(\.rawValue).joined(separator: ", "))"
            )
        }
        return client
    }
}

public enum InstallScope: String, Codable, Sendable, CaseIterable {
    /// Inside the project, committed with it, and the default: a team shares
    /// the integration the way it shares a lint configuration.
    case project
    /// In the operator's own agent configuration, which affects every project
    /// they open. Never the default, and never chosen for them.
    case user

    public static func parse(_ raw: String) throws -> InstallScope {
        guard let scope = InstallScope(rawValue: raw.lowercased()) else {
            throw ApexError.invalidArgument(
                "unknown scope '\(raw)'. Available: \(InstallScope.allCases.map(\.rawValue).joined(separator: ", "))"
            )
        }
        return scope
    }
}

/// What installing one file would do. Nothing here writes; a plan is produced,
/// shown, and only then applied.
public enum FileAction: String, Codable, Sendable {
    /// The file does not exist and would be created.
    case create
    /// The file exists and already holds exactly what APEX would write.
    case unchanged
    /// APEX wrote this file, it is unmodified since, and its content has moved
    /// on.
    case updateManaged = "update_managed"
    /// A structured file APEX does not own, which APEX would edit by inserting
    /// or replacing only its own key.
    case mergeIntoExisting = "merge_into_existing"
    /// A file APEX does not own, to which APEX would append one delimited
    /// block and nothing else.
    case appendBlock = "append_block"
    /// APEX wrote this file and somebody has edited it since. Not overwritten,
    /// and not removed by uninstall.
    case conflictOwnerModified = "conflict_owner_modified"
    /// Another APEX integration is already configured here under a
    /// configuration APEX did not write.
    case conflictExistingIntegration = "conflict_existing_integration"

    public var writes: Bool {
        switch self {
        case .create, .updateManaged, .mergeIntoExisting, .appendBlock: return true
        case .unchanged, .conflictOwnerModified, .conflictExistingIntegration: return false
        }
    }

    public var isConflict: Bool {
        self == .conflictOwnerModified || self == .conflictExistingIntegration
    }
}

public struct PlannedChange: Sendable, Equatable {
    public let url: URL
    /// Path as the report shows it: relative to the project, or `~`-prefixed.
    public let label: String
    public let action: FileAction
    public let kind: String
    /// What would be written. Absent for a conflict and for an unchanged file.
    public let contents: String?
    public let note: String?

    public init(url: URL, label: String, action: FileAction, kind: String, contents: String?, note: String? = nil) {
        self.url = url
        self.label = label
        self.action = action
        self.kind = kind
        self.contents = contents
        self.note = note
    }
}

public struct InstallPlan: Sendable {
    public let client: AgentClient
    public let scope: InstallScope
    public let changes: [PlannedChange]
    /// What the operator has to do themselves, verbatim.
    public let commands: [String]
    public let notes: [String]

    public var conflicts: [PlannedChange] { changes.filter(\.action.isConflict) }
    public var writes: [PlannedChange] { changes.filter(\.action.writes) }
    public var isIdempotent: Bool { writes.isEmpty && conflicts.isEmpty }
}

/// One file APEX wrote, and the hash it wrote.
///
/// The hash is FNV-1a, the same deterministic non-cryptographic hash the
/// finding fingerprints use. It answers one question — has this file changed
/// since APEX wrote it — and answers it well enough that `uninstall` never
/// deletes an edited file. It is **not** resistant to a deliberately
/// constructed collision, so a file crafted to collide with the recorded hash
/// would be deleted by `uninstall`. Nobody attacks their own editor, and APEX
/// does not spawn `sha256sum` from this module.
public struct InstalledFile: Codable, Sendable, Equatable {
    public var path: String
    public var hash: String
    public var kind: String
    public var installedAt: Date
    /// For a block appended to a file APEX does not own: the exact text to
    /// remove, hashed, so uninstall can take the block out and leave the rest.
    public var blockHash: String?

    public init(path: String, hash: String, kind: String, installedAt: Date, blockHash: String? = nil) {
        self.path = path
        self.hash = hash
        self.kind = kind
        self.installedAt = installedAt
        self.blockHash = blockHash
    }
}

public struct InstallManifest: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1
    public static let supportedSchemaVersions = [1]
    public static let defaultRelativePath = ".apex/agent/installed.json"

    public var schemaVersion: Int
    public var apexVersion: String
    /// Keyed `"<client>.<scope>"`.
    public var installations: [String: [InstalledFile]]

    public init(
        schemaVersion: Int = InstallManifest.currentSchemaVersion,
        apexVersion: String = Apex.version,
        installations: [String: [InstalledFile]] = [:]
    ) {
        self.schemaVersion = schemaVersion
        self.apexVersion = apexVersion
        self.installations = installations
    }

    public static func key(_ client: AgentClient, _ scope: InstallScope) -> String {
        "\(client.rawValue).\(scope.rawValue)"
    }

    public func encoded() throws -> Data { try ApexJSON.encoder().encode(self) }

    public static func decode(from data: Data) throws -> InstallManifest {
        struct Probe: Decodable { let schemaVersion: Int }
        guard let probe = try? ApexJSON.decoder().decode(Probe.self, from: data) else {
            throw ApexError.configurationInvalid(reason: "the install manifest is not valid APEX JSON")
        }
        guard supportedSchemaVersions.contains(probe.schemaVersion) else {
            throw ApexError.unsupportedSchemaVersion(found: probe.schemaVersion, supported: currentSchemaVersion)
        }
        return try ApexJSON.decoder().decode(InstallManifest.self, from: data)
    }
}

/// One skill, as it exists on disk in a skills directory.
public struct SkillSource: Sendable, Equatable {
    public let name: String
    public let description: String
    public let contents: String
    /// Files the skill references, relative to the skill directory.
    public let supportingFiles: [String]

    public init(name: String, description: String, contents: String, supportingFiles: [String] = []) {
        self.name = name
        self.description = description
        self.contents = contents
        self.supportingFiles = supportingFiles
    }

    /// Reads a skills directory: one subdirectory per skill, each holding a
    /// `SKILL.md` whose front matter declares a name and a description.
    ///
    /// Both fields are required here even though Claude Code treats them as
    /// optional, because Codex requires them and a skill that works in one
    /// client and not the other is the integration bug this installer exists
    /// to avoid.
    public static func read(directory: URL) throws -> [SkillSource] {
        let manager = FileManager.default
        guard let entries = try? manager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            throw ApexError.pathNotFound(directory.path)
        }
        var skills: [SkillSource] = []
        for entry in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let skillFile = entry.appendingPathComponent("SKILL.md")
            guard manager.fileExists(atPath: skillFile.path) else { continue }
            let contents = try String(contentsOf: skillFile, encoding: .utf8)
            let frontMatter = try parseFrontMatter(contents, path: skillFile.lastPathComponent)
            guard frontMatter.name == entry.lastPathComponent else {
                throw ApexError.configurationInvalid(
                    reason: "\(entry.lastPathComponent)/SKILL.md declares name '\(frontMatter.name)'; a skill's name must match its directory"
                )
            }
            let supporting = (try? manager.subpathsOfDirectory(atPath: entry.path))?
                .filter { $0 != "SKILL.md" && !$0.hasSuffix("/") }
                .filter { !manager.directoryExists(entry.appendingPathComponent($0)) }
                .sorted() ?? []
            skills.append(SkillSource(
                name: frontMatter.name,
                description: frontMatter.description,
                contents: contents,
                supportingFiles: supporting
            ))
        }
        guard !skills.isEmpty else {
            throw ApexError.configurationInvalid(reason: "no skill directory holding a SKILL.md under \(directory.path)")
        }
        return skills
    }

    /// A deliberately small YAML reader: the two scalar keys a skill must
    /// declare, read from the first `---` block. APEX adds no YAML dependency
    /// for two strings, and a skill file that needs more than this is a skill
    /// file this installer should refuse rather than guess at.
    static func parseFrontMatter(_ contents: String, path: String) throws -> (name: String, description: String) {
        let lines = contents.components(separatedBy: "\n")
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---" else {
            throw ApexError.configurationInvalid(reason: "\(path) does not begin with a '---' front matter block")
        }
        var fields: [String: String] = [:]
        var key: String?
        for line in lines.dropFirst() {
            if line.trimmingCharacters(in: .whitespaces) == "---" { break }
            if line.hasPrefix(" ") || line.hasPrefix("\t"), let key {
                // A folded continuation line, which a long description uses.
                fields[key] = (fields[key].map { $0 + " " } ?? "") + line.trimmingCharacters(in: .whitespaces)
                continue
            }
            guard let separator = line.firstIndex(of: ":") else { continue }
            let name = String(line[line.startIndex..<separator]).trimmingCharacters(in: .whitespaces)
            var value = String(line[line.index(after: separator)...]).trimmingCharacters(in: .whitespaces)
            if value.hasPrefix("\""), value.hasSuffix("\""), value.count >= 2 {
                value = String(value.dropFirst().dropLast())
            }
            fields[name] = value
            key = name
        }
        guard let name = fields["name"], !name.isEmpty else {
            throw ApexError.configurationInvalid(reason: "\(path) declares no 'name'")
        }
        guard let description = fields["description"], !description.isEmpty else {
            throw ApexError.configurationInvalid(reason: "\(path) declares no 'description'")
        }
        return (name, description)
    }
}

public extension FileManager {
    func directoryExists(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        let exists = fileExists(atPath: url.path, isDirectory: &isDirectory)
        return exists && isDirectory.boolValue
    }
}

/// Plans and applies an agent integration, and takes it away again.
///
/// Three rules decide every behaviour here
/// ([ADR 0026](Documentation/decisions/0026-agent-installation.md)):
///
/// 1. **A file APEX did not write is never overwritten.** A structured file is
///    merged key by key; an unstructured one gets a delimited block appended;
///    an owner-edited file APEX wrote is reported as a conflict and left alone.
/// 2. **Uninstall removes only what the manifest records and the hash still
///    matches.** Everything else is listed and preserved.
/// 3. **No credential is read, written or asked for.** APEX configures a local
///    command. The operator's agent subscription and authentication are
///    theirs, and APEX never touches `~/.claude.json`, `auth.json` or any other
///    file holding one — which is also why user-scope MCP registration is a
///    command APEX prints rather than a file it writes.
public struct AgentInstaller: Sendable {
    public let projectRoot: URL
    /// Where user-scope files go. Supplied rather than read from the
    /// environment so tests install into a temporary home and never near the
    /// operator's own configuration.
    public let home: URL
    /// `$CODEX_HOME`, which defaults to `<home>/.codex`.
    public let codexHome: URL
    /// The command an agent should run to start the server.
    public let serverCommand: [String]
    public let skills: [SkillSource]

    public init(
        projectRoot: URL,
        home: URL,
        codexHome: URL? = nil,
        serverCommand: [String],
        skills: [SkillSource]
    ) {
        self.projectRoot = projectRoot
        self.home = home
        self.codexHome = codexHome ?? home.appendingPathComponent(".codex", isDirectory: true)
        self.serverCommand = serverCommand
        self.skills = skills
    }

    public var manifestURL: URL {
        projectRoot.appendingPathComponent(InstallManifest.defaultRelativePath)
    }

    public func loadManifest() throws -> InstallManifest {
        guard let data = FileManager.default.contents(atPath: manifestURL.path) else {
            return InstallManifest()
        }
        return try InstallManifest.decode(from: data)
    }

    // MARK: locations

    public func skillsDirectory(_ client: AgentClient, _ scope: InstallScope) -> URL {
        switch (client, scope) {
        // Verified against Claude Code 2.1.337's own documentation: a project
        // skill is `.claude/skills/<name>/SKILL.md`.
        case (.claude, .project): return projectRoot.appendingPathComponent(".claude/skills", isDirectory: true)
        case (.claude, .user): return home.appendingPathComponent(".claude/skills", isDirectory: true)
        // `.agents/skills` is the location OpenAI documents, and the one
        // observed in Codex 0.174.0's own prompt-input dump. `$CODEX_HOME/skills`
        // is where Codex's bundled skill-installer puts a user skill, and was
        // observed to be discovered too.
        case (.codex, .project): return projectRoot.appendingPathComponent(".agents/skills", isDirectory: true)
        case (.codex, .user): return codexHome.appendingPathComponent("skills", isDirectory: true)
        }
    }

    public func mcpConfigurationURL(_ client: AgentClient, _ scope: InstallScope) -> URL? {
        switch (client, scope) {
        case (.claude, .project): return projectRoot.appendingPathComponent(".mcp.json")
        // `~/.claude.json` holds the operator's own state and is not a
        // documented configuration format. APEX prints the `claude mcp add`
        // command instead of writing it.
        case (.claude, .user): return nil
        case (.codex, .project): return projectRoot.appendingPathComponent(".codex/config.toml")
        case (.codex, .user): return codexHome.appendingPathComponent("config.toml")
        }
    }

    public func label(_ url: URL) -> String {
        if let relative = AgentScope.relativeComponents(of: url, under: projectRoot) {
            return relative.joined(separator: "/")
        }
        if let relative = AgentScope.relativeComponents(of: url, under: home) {
            return "~/" + relative.joined(separator: "/")
        }
        return url.lastPathComponent
    }

    // MARK: plan

    public func plan(client: AgentClient, scope: InstallScope, now: Date = Date()) throws -> InstallPlan {
        let manifest = try loadManifest()
        let recorded = Dictionary(
            uniqueKeysWithValues: (manifest.installations[InstallManifest.key(client, scope)] ?? []).map { ($0.path, $0) }
        )
        var changes: [PlannedChange] = []
        var commands: [String] = []
        var notes: [String] = []

        let skillRoot = skillsDirectory(client, scope)
        for skill in skills {
            let url = skillRoot.appendingPathComponent("\(skill.name)/SKILL.md")
            changes.append(plannedFile(url: url, contents: skill.contents, kind: "skill", recorded: recorded))
            if !skill.supportingFiles.isEmpty {
                notes.append("\(skill.name) references \(skill.supportingFiles.count) supporting files, copied with it")
            }
        }

        if let configuration = mcpConfigurationURL(client, scope) {
            switch client {
            case .claude:
                changes.append(try planClaudeMCP(url: configuration, recorded: recorded))
            case .codex:
                changes.append(try planCodexMCP(url: configuration, recorded: recorded))
            }
        } else {
            commands.append(
                "claude mcp add apex --scope user -- " + serverCommand.joined(separator: " ")
            )
            notes.append(
                "user-scope MCP registration is a command, not a file: APEX does not write ~/.claude.json, which holds the operator's own state"
            )
        }

        if client == .codex, scope == .project {
            notes.append(
                "Codex loads .codex/config.toml only for a project the operator has marked trusted; an untrusted project gets the skills and not the server"
            )
        }
        notes.append(
            "a skill and an MCP server are capabilities, not permissions: both clients still apply their own tool approval, and neither APEX nor this installer can bypass that"
        )
        return InstallPlan(client: client, scope: scope, changes: changes, commands: commands, notes: notes)
    }

    func plannedFile(
        url: URL,
        contents: String,
        kind: String,
        recorded: [String: InstalledFile]
    ) -> PlannedChange {
        let key = label(url)
        let existing = try? String(contentsOf: url, encoding: .utf8)
        guard let existing else {
            return PlannedChange(url: url, label: key, action: .create, kind: kind, contents: contents)
        }
        if existing == contents {
            return PlannedChange(url: url, label: key, action: .unchanged, kind: kind, contents: nil)
        }
        guard let entry = recorded[key] else {
            return PlannedChange(
                url: url, label: key, action: .conflictExistingIntegration, kind: kind, contents: nil,
                note: "a file is already here that APEX did not write; move it aside and run install again"
            )
        }
        guard entry.hash == FindingFingerprint.hash(existing) else {
            return PlannedChange(
                url: url, label: key, action: .conflictOwnerModified, kind: kind, contents: nil,
                note: "APEX wrote this file and it has been edited since; your edit is kept"
            )
        }
        return PlannedChange(url: url, label: key, action: .updateManaged, kind: kind, contents: contents)
    }

    // MARK: Claude's .mcp.json

    /// The server entry, exactly as Claude Code's documented `.mcp.json`
    /// schema names it. `type` is omitted because an entry with no `type` is
    /// read as a stdio server, which is what this is.
    func claudeServerEntry() -> [String: Any] {
        var entry: [String: Any] = ["command": serverCommand.first ?? "apex"]
        let arguments = Array(serverCommand.dropFirst())
        // `args` is optional in the documented schema, and an empty array
        // renders as three lines of nothing in a file a person reads.
        if !arguments.isEmpty { entry["args"] = arguments }
        return entry
    }

    func planClaudeMCP(url: URL, recorded: [String: InstalledFile]) throws -> PlannedChange {
        let key = label(url)
        let entry = claudeServerEntry()
        guard let data = FileManager.default.contents(atPath: url.path) else {
            let rendered = try Self.renderJSON(["mcpServers": ["apex": entry]])
            return PlannedChange(url: url, label: key, action: .create, kind: "mcp-json", contents: rendered)
        }
        guard var document = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return PlannedChange(
                url: url, label: key, action: .conflictExistingIntegration, kind: "mcp-json", contents: nil,
                note: "\(key) is not a JSON object; APEX will not rewrite a file it cannot parse"
            )
        }
        var servers = document["mcpServers"] as? [String: Any] ?? [:]
        if let existing = servers["apex"] as? [String: Any] {
            let same = (existing["command"] as? String) == (entry["command"] as? String)
                && (existing["args"] as? [String] ?? []) == (entry["args"] as? [String] ?? [])
            if same {
                return PlannedChange(url: url, label: key, action: .unchanged, kind: "mcp-json", contents: nil)
            }
            if recorded[key] == nil {
                return PlannedChange(
                    url: url, label: key, action: .conflictExistingIntegration, kind: "mcp-json", contents: nil,
                    note: "an 'apex' MCP server is already configured here with a different command; APEX did not write it"
                )
            }
        }
        servers["apex"] = entry
        document["mcpServers"] = servers
        let rendered = try Self.renderJSON(document)
        return PlannedChange(
            url: url, label: key, action: .mergeIntoExisting, kind: "mcp-json", contents: rendered,
            note: "every other key in \(key) is preserved"
        )
    }

    static func renderJSON(_ object: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(
            withJSONObject: object,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        )
        return String(decoding: data, as: UTF8.self) + "\n"
    }

    // MARK: Codex's config.toml

    static let blockBegin = "# >>> apex agent install"
    static let blockEnd = "# <<< apex agent install"

    /// The TOML table Codex reads, wrapped in a delimited block.
    ///
    /// APEX ships no TOML parser and will not add one to write six lines, so an
    /// existing `config.toml` is appended to rather than rewritten: a new table
    /// at the end of a TOML document is a valid edit, and the delimiters are
    /// what lets `uninstall` take exactly these lines out again. The field
    /// names are Codex's own: `command`, `args` and `startup_timeout_sec` under
    /// `[mcp_servers.<name>]`.
    func codexBlock() -> String {
        let args = serverCommand.dropFirst().map { "\"\($0)\"" }.joined(separator: ", ")
        return """
        \(Self.blockBegin)
        # Generated by 'apex agent install --codex'. Edit outside this block, or
        # remove the block with 'apex agent uninstall --codex'.
        [mcp_servers.apex]
        command = "\(serverCommand.first ?? "apex")"
        args = [\(args)]
        startup_timeout_sec = 30
        \(Self.blockEnd)

        """
    }

    func planCodexMCP(url: URL, recorded: [String: InstalledFile]) throws -> PlannedChange {
        let key = label(url)
        let block = codexBlock()
        guard let existing = try? String(contentsOf: url, encoding: .utf8) else {
            return PlannedChange(url: url, label: key, action: .create, kind: "mcp-toml", contents: block)
        }
        if existing.contains(block) {
            return PlannedChange(url: url, label: key, action: .unchanged, kind: "mcp-toml", contents: nil)
        }
        if let current = Self.extractBlock(from: existing) {
            if recorded[key]?.blockHash == FindingFingerprint.hash(current) {
                let replaced = existing.replacingOccurrences(of: current, with: block)
                return PlannedChange(
                    url: url, label: key, action: .updateManaged, kind: "mcp-toml", contents: replaced,
                    note: "only the delimited APEX block in \(key) is replaced"
                )
            }
            return PlannedChange(
                url: url, label: key, action: .conflictOwnerModified, kind: "mcp-toml", contents: nil,
                note: "the APEX block in \(key) has been edited; your edit is kept"
            )
        }
        if existing.contains("[mcp_servers.apex]") {
            return PlannedChange(
                url: url, label: key, action: .conflictExistingIntegration, kind: "mcp-toml", contents: nil,
                note: "an 'apex' MCP server is already configured in \(key) outside an APEX block"
            )
        }
        let separator = existing.hasSuffix("\n") || existing.isEmpty ? "" : "\n"
        return PlannedChange(
            url: url, label: key, action: .appendBlock, kind: "mcp-toml",
            contents: existing + separator + "\n" + block,
            note: "the existing contents of \(key) are left exactly as they are and the block is appended"
        )
    }

    /// The delimited block as it currently stands in a file, delimiters
    /// included, or nothing when the file holds none.
    static func extractBlock(from text: String) -> String? {
        guard let start = text.range(of: blockBegin),
              let end = text.range(of: blockEnd, range: start.upperBound..<text.endIndex)
        else { return nil }
        var block = String(text[start.lowerBound..<end.upperBound])
        // The trailing newline belongs to the block: it is written with one,
        // so removing the block has to take it away again.
        let after = text[end.upperBound...]
        if after.hasPrefix("\n") { block += "\n" }
        return block
    }

    // MARK: apply

    public struct ApplyResult: Sendable {
        public let plan: InstallPlan
        public let written: [String]
        public let preserved: [String]
        public let manifestPath: String
    }

    @discardableResult
    public func apply(_ plan: InstallPlan, now: Date = Date()) throws -> ApplyResult {
        var manifest = try loadManifest()
        let key = InstallManifest.key(plan.client, plan.scope)
        var entries = Dictionary(
            uniqueKeysWithValues: (manifest.installations[key] ?? []).map { ($0.path, $0) }
        )
        var written: [String] = []

        for change in plan.changes {
            guard change.action.writes, let contents = change.contents else { continue }
            try FileManager.default.createDirectory(
                at: change.url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try Data(contents.utf8).write(to: change.url, options: .atomic)
            entries[change.label] = InstalledFile(
                path: change.label,
                hash: FindingFingerprint.hash(contents),
                kind: change.kind,
                installedAt: now,
                blockHash: change.kind == "mcp-toml" ? FindingFingerprint.hash(codexBlock()) : nil
            )
            written.append(change.label)
        }

        manifest.installations[key] = entries.values.sorted { $0.path < $1.path }
        manifest.apexVersion = Apex.version
        try FileManager.default.createDirectory(
            at: manifestURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try manifest.encoded().write(to: manifestURL, options: .atomic)

        return ApplyResult(
            plan: plan,
            written: written,
            preserved: plan.conflicts.map(\.label),
            manifestPath: label(manifestURL)
        )
    }

    // MARK: uninstall

    public struct UninstallResult: Sendable {
        public let removed: [String]
        public let blocksRemoved: [String]
        public let preserved: [(path: String, reason: String)]
        public let notRecorded: Bool
    }

    public func uninstall(client: AgentClient, scope: InstallScope, dryRun: Bool) throws -> UninstallResult {
        var manifest = try loadManifest()
        let key = InstallManifest.key(client, scope)
        guard let entries = manifest.installations[key], !entries.isEmpty else {
            return UninstallResult(removed: [], blocksRemoved: [], preserved: [], notRecorded: true)
        }
        var removed: [String] = []
        var blocksRemoved: [String] = []
        var preserved: [(path: String, reason: String)] = []
        var remaining: [InstalledFile] = []

        for entry in entries {
            let url = resolve(entry.path)
            guard let existing = try? String(contentsOf: url, encoding: .utf8) else {
                removed.append(entry.path)
                continue
            }
            if entry.kind == "mcp-toml" {
                // A block inside a file APEX does not own: take the block out
                // and leave the file.
                guard let block = Self.extractBlock(from: existing) else {
                    preserved.append((entry.path, "the APEX block is no longer in this file"))
                    continue
                }
                guard entry.blockHash == FindingFingerprint.hash(block) else {
                    preserved.append((entry.path, "the APEX block has been edited since APEX wrote it"))
                    remaining.append(entry)
                    continue
                }
                let stripped = existing.replacingOccurrences(of: block, with: "")
                if !dryRun {
                    let cleaned = stripped.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? ""
                        : stripped
                    try Data(cleaned.utf8).write(to: url, options: .atomic)
                }
                blocksRemoved.append(entry.path)
                continue
            }
            if entry.kind == "mcp-json" {
                guard let data = FileManager.default.contents(atPath: url.path),
                      var document = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                      var servers = document["mcpServers"] as? [String: Any]
                else {
                    preserved.append((entry.path, "the file is no longer a JSON object APEX recognises"))
                    continue
                }
                guard entry.hash == FindingFingerprint.hash(existing) else {
                    preserved.append((entry.path, "the file has been edited since APEX wrote it"))
                    remaining.append(entry)
                    continue
                }
                servers.removeValue(forKey: "apex")
                if servers.isEmpty, document.count == 1 {
                    if !dryRun { try? FileManager.default.removeItem(at: url) }
                    removed.append(entry.path)
                } else {
                    document["mcpServers"] = servers
                    if !dryRun {
                        try Data(try Self.renderJSON(document).utf8).write(to: url, options: .atomic)
                    }
                    blocksRemoved.append(entry.path)
                }
                continue
            }
            guard entry.hash == FindingFingerprint.hash(existing) else {
                preserved.append((entry.path, "the file has been edited since APEX wrote it"))
                remaining.append(entry)
                continue
            }
            if !dryRun {
                try? FileManager.default.removeItem(at: url)
                // An empty skill directory left behind is litter, and removing
                // a non-empty one would take somebody's file with it.
                let directory = url.deletingLastPathComponent()
                if (try? FileManager.default.contentsOfDirectory(atPath: directory.path))?.isEmpty == true {
                    try? FileManager.default.removeItem(at: directory)
                }
            }
            removed.append(entry.path)
        }

        if !dryRun {
            if remaining.isEmpty {
                manifest.installations.removeValue(forKey: key)
            } else {
                manifest.installations[key] = remaining.sorted { $0.path < $1.path }
            }
            if manifest.installations.isEmpty {
                try? FileManager.default.removeItem(at: manifestURL)
            } else {
                try manifest.encoded().write(to: manifestURL, options: .atomic)
            }
        }
        return UninstallResult(
            removed: removed.sorted(),
            blocksRemoved: blocksRemoved.sorted(),
            preserved: preserved.sorted { $0.path < $1.path },
            notRecorded: false
        )
    }

    func resolve(_ recordedPath: String) -> URL {
        if recordedPath.hasPrefix("~/") {
            return home.appendingPathComponent(String(recordedPath.dropFirst(2)))
        }
        return projectRoot.appendingPathComponent(recordedPath)
    }

    // MARK: status

    public struct StatusEntry: Sendable {
        public let client: AgentClient
        public let scope: InstallScope
        public let path: String
        public let kind: String
        public let state: String
    }

    /// What is installed, and whether each file is still what APEX wrote.
    public func status() throws -> [StatusEntry] {
        let manifest = try loadManifest()
        var entries: [StatusEntry] = []
        for client in AgentClient.allCases {
            for scope in InstallScope.allCases {
                let key = InstallManifest.key(client, scope)
                for file in manifest.installations[key] ?? [] {
                    let url = resolve(file.path)
                    let state: String
                    if let existing = try? String(contentsOf: url, encoding: .utf8) {
                        if file.kind == "mcp-toml" {
                            let block = Self.extractBlock(from: existing)
                            state = block == nil
                                ? "block_absent"
                                : (FindingFingerprint.hash(block!) == file.blockHash ? "installed" : "modified")
                        } else {
                            state = FindingFingerprint.hash(existing) == file.hash ? "installed" : "modified"
                        }
                    } else {
                        state = "absent"
                    }
                    entries.append(StatusEntry(
                        client: client, scope: scope, path: file.path, kind: file.kind, state: state
                    ))
                }
            }
        }
        return entries
    }
}
