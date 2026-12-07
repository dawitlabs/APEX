import ApexAgent
import ApexCertification
import ApexCore
import ApexSentinel
import Foundation
import Testing

/// The installer writes into files a developer owns. These are the three
/// properties that make that safe: it never overwrites what it did not write,
/// running it twice changes nothing, and uninstalling keeps anything edited.
@Suite("Agent installation")
struct AgentInstallTests {
    static let skills = [
        SkillSource(
            name: "apex-master",
            description: "orchestration",
            contents: "---\nname: apex-master\ndescription: orchestration\n---\n\nbody\n"
        ),
        SkillSource(
            name: "apex-sentinel",
            description: "rules",
            contents: "---\nname: apex-sentinel\ndescription: rules\n---\n\nbody\n"
        ),
    ]

    private func installer(_ directory: TemporaryDirectory, home: TemporaryDirectory) -> AgentInstaller {
        AgentInstaller(
            projectRoot: directory.url,
            home: home.url,
            serverCommand: ["apex", "mcp", "serve", directory.url.path],
            skills: Self.skills
        )
    }

    private func contents(_ directory: TemporaryDirectory, _ relative: String) -> String? {
        try? String(contentsOf: directory.url.appendingPathComponent(relative), encoding: .utf8)
    }

    // MARK: planning and applying

    @Test("A first install creates every skill and the MCP registration", arguments: AgentClient.allCases)
    func firstInstall(_ client: AgentClient) throws {
        let project = try TemporaryDirectory()
        let home = try TemporaryDirectory()
        let installer = installer(project, home: home)

        let plan = try installer.plan(client: client, scope: .project)
        #expect(plan.changes.allSatisfy { $0.action == .create })
        #expect(plan.conflicts.isEmpty)

        let result = try installer.apply(plan)
        #expect(result.written.count == plan.changes.count)
        let skillPath = client == .claude
            ? ".claude/skills/apex-master/SKILL.md"
            : ".agents/skills/apex-master/SKILL.md"
        #expect(contents(project, skillPath)?.contains("apex-master") == true)
    }

    @Test("Installing twice writes nothing the second time", arguments: AgentClient.allCases)
    func idempotent(_ client: AgentClient) throws {
        let project = try TemporaryDirectory()
        let home = try TemporaryDirectory()
        let installer = installer(project, home: home)

        _ = try installer.apply(try installer.plan(client: client, scope: .project))
        let second = try installer.plan(client: client, scope: .project)
        #expect(second.changes.allSatisfy { $0.action == .unchanged }, "second plan: \(second.changes.map(\.action))")
        let applied = try installer.apply(second)
        #expect(applied.written.isEmpty)
    }

    /// The property that matters most: a file APEX did not write is never
    /// overwritten, whatever its path.
    @Test("A skill file APEX did not write is a conflict, and the install refuses")
    func ownerFileIsNeverOverwritten() throws {
        let project = try TemporaryDirectory()
        let home = try TemporaryDirectory()
        let mine = "---\nname: apex-master\ndescription: mine\n---\n\nI wrote this.\n"
        try project.write(mine, to: ".claude/skills/apex-master/SKILL.md")

        let installer = installer(project, home: home)
        let plan = try installer.plan(client: .claude, scope: .project)
        #expect(!plan.conflicts.isEmpty)
        #expect(plan.changes.contains { $0.action == .conflictExistingIntegration })
        #expect(contents(project, ".claude/skills/apex-master/SKILL.md") == mine)
    }

    @Test("A skill APEX wrote and the owner then edited is a conflict, not an update")
    func editedManagedFileIsAConflict() throws {
        let project = try TemporaryDirectory()
        let home = try TemporaryDirectory()
        let installer = installer(project, home: home)
        _ = try installer.apply(try installer.plan(client: .claude, scope: .project))

        let edited = (contents(project, ".claude/skills/apex-master/SKILL.md") ?? "") + "\nmy own note\n"
        try project.write(edited, to: ".claude/skills/apex-master/SKILL.md")

        let plan = try installer.plan(client: .claude, scope: .project)
        #expect(plan.changes.contains { $0.action == .conflictOwnerModified })
        #expect(!plan.conflicts.isEmpty)
    }

    @Test("An existing .mcp.json keeps every server the owner declared")
    func mergesClaudeConfiguration() throws {
        let project = try TemporaryDirectory()
        let home = try TemporaryDirectory()
        try project.write(
            "{\"mcpServers\":{\"theirs\":{\"command\":\"node\",\"args\":[\"server.js\"]}}}",
            to: ".mcp.json"
        )
        let installer = installer(project, home: home)
        let plan = try installer.plan(client: .claude, scope: .project)
        #expect(plan.changes.contains { $0.label == ".mcp.json" && $0.action == .mergeIntoExisting })
        _ = try installer.apply(plan)

        let merged = try #require(contents(project, ".mcp.json"))
        #expect(merged.contains("theirs"))
        #expect(merged.contains("apex"))
    }

    @Test("An existing config.toml is appended to, never parsed and rewritten")
    func appendsCodexBlock() throws {
        let project = try TemporaryDirectory()
        let home = try TemporaryDirectory()
        let theirs = "# the owner wrote this\n[mcp_servers.theirs]\ncommand = \"other\"\n"
        try project.write(theirs, to: ".codex/config.toml")

        let installer = installer(project, home: home)
        let plan = try installer.plan(client: .codex, scope: .project)
        #expect(plan.changes.contains { $0.label == ".codex/config.toml" && $0.action == .appendBlock })
        _ = try installer.apply(plan)

        let written = try #require(contents(project, ".codex/config.toml"))
        #expect(written.hasPrefix(theirs))
        #expect(written.contains("# >>> apex agent install"))
        #expect(written.contains("[mcp_servers.apex]"))
    }

    /// User scope for Claude Code prints a command instead of writing
    /// `~/.claude.json`, because that file holds authentication state.
    @Test("No plan ever names a file that holds a credential")
    func neverTouchesCredentials() throws {
        let project = try TemporaryDirectory()
        let home = try TemporaryDirectory()
        let installer = installer(project, home: home)
        for client in AgentClient.allCases {
            for scope in InstallScope.allCases {
                let plan = try installer.plan(client: client, scope: scope)
                for change in plan.changes {
                    let path = change.url.path
                    #expect(!path.hasSuffix(".claude.json"), "\(path)")
                    #expect(!path.hasSuffix("auth.json"), "\(path)")
                    #expect(!path.contains("credentials"), "\(path)")
                }
            }
        }
    }

    @Test("Claude user scope registers the server as a command to run, not a file to write")
    func userScopeMCPIsACommand() throws {
        let project = try TemporaryDirectory()
        let home = try TemporaryDirectory()
        let plan = try installer(project, home: home).plan(client: .claude, scope: .user)
        #expect(!plan.changes.contains { $0.kind == "mcp-json" })
        #expect(plan.commands.contains { $0.contains("claude mcp add") })
    }

    // MARK: uninstalling

    @Test("Uninstall removes what APEX wrote and preserves what was edited")
    func safeUninstall() throws {
        let project = try TemporaryDirectory()
        let home = try TemporaryDirectory()
        try project.write(
            "{\"mcpServers\":{\"theirs\":{\"command\":\"node\"}}}",
            to: ".mcp.json"
        )
        let installer = installer(project, home: home)
        _ = try installer.apply(try installer.plan(client: .claude, scope: .project))

        let edited = (contents(project, ".claude/skills/apex-sentinel/SKILL.md") ?? "") + "\nmine\n"
        try project.write(edited, to: ".claude/skills/apex-sentinel/SKILL.md")

        let result = try installer.uninstall(client: .claude, scope: .project, dryRun: false)
        #expect(result.removed.contains(".claude/skills/apex-master/SKILL.md"))
        #expect(result.preserved.contains { $0.path == ".claude/skills/apex-sentinel/SKILL.md" })
        #expect(contents(project, ".claude/skills/apex-sentinel/SKILL.md") == edited)

        let remaining = try #require(contents(project, ".mcp.json"))
        #expect(remaining.contains("theirs"))
        #expect(!remaining.contains("\"apex\""))
    }

    @Test("A dry-run uninstall removes nothing")
    func dryRunUninstall() throws {
        let project = try TemporaryDirectory()
        let home = try TemporaryDirectory()
        let installer = installer(project, home: home)
        _ = try installer.apply(try installer.plan(client: .claude, scope: .project))

        let result = try installer.uninstall(client: .claude, scope: .project, dryRun: true)
        #expect(!result.removed.isEmpty)
        #expect(contents(project, ".claude/skills/apex-master/SKILL.md") != nil)
    }

    @Test("Uninstalling an installation APEX never recorded reports that, and removes nothing")
    func uninstallWithoutManifest() throws {
        let project = try TemporaryDirectory()
        let home = try TemporaryDirectory()
        try project.write("mine", to: ".claude/skills/apex-master/SKILL.md")
        let result = try installer(project, home: home).uninstall(client: .claude, scope: .project, dryRun: false)
        #expect(result.notRecorded)
        #expect(result.removed.isEmpty)
        #expect(contents(project, ".claude/skills/apex-master/SKILL.md") == "mine")
    }

    @Test("Status reports installed, modified and absent, and nothing else")
    func statusStates() throws {
        let project = try TemporaryDirectory()
        let home = try TemporaryDirectory()
        let installer = installer(project, home: home)
        _ = try installer.apply(try installer.plan(client: .claude, scope: .project))

        try project.write("edited", to: ".claude/skills/apex-master/SKILL.md")
        try FileManager.default.removeItem(
            at: project.url.appendingPathComponent(".claude/skills/apex-sentinel/SKILL.md")
        )

        let entries = try installer.status()
        let byPath = Dictionary(uniqueKeysWithValues: entries.map { ($0.path, $0.state) })
        #expect(byPath[".claude/skills/apex-master/SKILL.md"] == "modified")
        #expect(byPath[".claude/skills/apex-sentinel/SKILL.md"] == "absent")
        #expect(byPath[".mcp.json"] == "installed")
    }

    // MARK: the skills this repository ships

    @Test("Every shipped skill has front matter whose name matches its directory")
    func shippedSkillsAreValid() throws {
        let directory = Repository.root.appendingPathComponent("Skills", isDirectory: true)
        let skills = try SkillSource.read(directory: directory)
        #expect(skills.count >= 10)
        for skill in skills {
            #expect(skill.name.hasPrefix("apex-"))
            #expect(!skill.description.isEmpty)
            #expect(skill.description.count <= 1024, "\(skill.name): a description this long crowds the client's prompt")
            #expect(skill.contents.hasPrefix("---\n"))
            let onDisk = directory.appendingPathComponent("\(skill.name)/SKILL.md")
            #expect(FileManager.default.fileExists(atPath: onDisk.path))
        }
    }

    @Test("A skill directory whose front matter disagrees with its name is refused")
    func skillNameMustMatch() throws {
        let directory = try TemporaryDirectory()
        _ = try directory.write(
            "---\nname: something-else\ndescription: x\n---\n\nbody\n",
            to: "apex-thing/SKILL.md"
        )
        #expect(throws: ApexError.self) { try SkillSource.read(directory: directory.url) }
    }

    @Test("A skill with no description is refused")
    func skillNeedsADescription() throws {
        let directory = try TemporaryDirectory()
        _ = try directory.write("---\nname: apex-thing\n---\n\nbody\n", to: "apex-thing/SKILL.md")
        #expect(throws: ApexError.self) { try SkillSource.read(directory: directory.url) }
    }

    @Test("A directory holding no SKILL.md at all is refused rather than installing nothing")
    func noSkillsIsAnError() throws {
        let directory = try TemporaryDirectory()
        _ = try directory.makeDirectory("not-a-skill")
        #expect(throws: ApexError.self) { try SkillSource.read(directory: directory.url) }
    }
}
