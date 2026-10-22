import Foundation

/// Something that answers a prompt with text: Claude through the API, or the Claude Code / Codex
/// command-line tools signed in with the user's subscription.
protocol TextCompleting: Sendable {
    func complete(system: String, prompt: String, maxTokens: Int) async throws -> String
}

extension ClaudeClient: TextCompleting {}

/// Where a question, summary, or coaching request is processed, said next to the button before it is sent
/// (Codex review): on this Mac, or which outside service gets the transcript excerpts.
enum AIPlace: Equatable {
    case onDevice
    case cloud(AIBackend)

    var note: String {
        switch self {
        case .onDevice: String(localized: "Answered on this Mac with Apple Intelligence; nothing is sent anywhere.")
        case .cloud(.apiKey): String(localized: "Sent to Claude (Anthropic API): your question and parts of the transcript leave this Mac.")
        case .cloud(.claudeCode): String(localized: "Sent to Claude with your Claude subscription: your question and parts of the transcript leave this Mac.")
        case .cloud(.codex): String(localized: "Sent to ChatGPT with your ChatGPT subscription: your question and parts of the transcript leave this Mac.")
        }
    }

    var icon: String {
        switch self {
        case .onDevice: "lock.laptopcomputer"
        case .cloud: "icloud.and.arrow.up"
        }
    }
}

/// Where the optional AI features get their answers.
enum AIBackend: String, CaseIterable, Identifiable {
    /// Anthropic API with the user's own key (billed per use).
    case apiKey
    /// The Claude Code command-line tool, using the user's Claude subscription.
    case claudeCode
    /// The Codex command-line tool, using the user's ChatGPT subscription.
    case codex

    var id: Self { self }

    var title: String {
        switch self {
        case .apiKey: String(localized: "Anthropic API Key")
        case .claudeCode: String(localized: "Claude Code (Claude subscription)")
        case .codex: String(localized: "Codex (ChatGPT subscription)")
        }
    }
}

/// Set once by the watchdog when a command-line tool runs out of time.
private final class TimeoutFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func set() { lock.withLock { value = true } }
    var isSet: Bool { lock.withLock { value } }
}

/// Runs the Claude Code or Codex command-line tool once per request. Each call starts the tool, which
/// takes a few seconds, and counts against the subscription's usage limits.
struct CommandLineCompleter: TextCompleting {
    enum Tool: Sendable {
        case claudeCode(model: String)
        /// `model` nil uses the model in the user's own Codex settings (~/.codex/config.toml); `effort` likewise
        /// overrides its reasoning effort ("low" answers sooner).
        case codex(model: String?, effort: String?)

        var executableName: String {
            switch self {
            case .claudeCode: "claude"
            case .codex: "codex"
            }
        }
    }

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    let tool: Tool
    let executable: URL
    var timeout: Duration = .seconds(240)
    /// How long a timed-out tool gets to quit after being asked before it and its children are killed.
    var killDelay: Duration = .seconds(5)

    /// Apps opened from the Finder get a minimal PATH, so look where installers put these tools.
    static let searchDirectories: [URL] = {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [home.appending(path: ".local/bin"), home.appending(path: ".claude/local"),
                URL(fileURLWithPath: "/opt/homebrew/bin"), URL(fileURLWithPath: "/usr/local/bin"),
                home.appending(path: ".npm-global/bin"), home.appending(path: ".bun/bin")]
    }()

    /// Writing to a pipe whose reader has gone raises SIGPIPE, which ends the process by default.
    private static let ignoreBrokenPipes: Void = { signal(SIGPIPE, SIG_IGN) }()

    static func find(_ name: String, in directories: [URL] = searchDirectories) -> URL? {
        directories.map { $0.appending(path: name) }.first { FileManager.default.isExecutableFile(atPath: $0.path(percentEncoded: false)) }
    }

    /// Codex features that let the model act instead of answer: run commands or code, browse, use the computer,
    /// start other agents, look at or make images. Codex's read-only sandbox only stops writes; with these on, a
    /// transcript carrying instructions could make it read any file and send it out as a web search (tested with
    /// a file outside the working folder: read, a command run, a search made; with them off, none). Turned off
    /// as `-c features.<name>=false`, which ignores names a Codex version doesn't know, where `--disable` fails;
    /// `CodexFeatureTests` catches a rename. Codex 0.154 keeps `unified_exec` on whatever is asked, harmless with
    /// `shell_tool` off (it is the shell tool's implementation).
    static let codexFeaturesOff = ["shell_tool", "unified_exec", "shell_snapshot", "code_mode_host", "apps", "plugins",
                                   "browser_use", "browser_use_external", "computer_use", "in_app_browser",
                                   "in_app_local_automation", "multi_agent", "image_generation", "view_image",
                                   "hooks", "sleep_tool", "tool_suggest", "skill_search", "goals"]

    /// The command-line arguments, and whether the answer comes back in a file instead of standard output.
    func arguments(system: String, workingDirectory: URL, outputFile: URL) -> [String] {
        switch tool {
        case .claudeCode(let model):
            // No tools, no MCP servers, no settings or CLAUDE.md: just the model answering the prompt.
            ["-p", "--system-prompt", system, "--model", model, "--tools", "", "--no-session-persistence",
             "--strict-mcp-config", "--setting-sources", ""]
        case .codex(let model, let effort):
            // No web search, none of the user's MCP servers (their own Codex may have computer-use or a JavaScript
            // runner), no AGENTS.md instructions, no command rules: just the model answering the prompt.
            ["exec", "--skip-git-repo-check", "--sandbox", "read-only", "--ephemeral", "--color", "never", "--ignore-rules",
             "-c", "web_search=\"disabled\"", "-c", "mcp_servers={}", "-c", "project_doc_max_bytes=0"]
                + Self.codexFeaturesOff.flatMap { ["-c", "features.\($0)=false"] }
                + (model.map { ["-m", $0] } ?? [])
                + (effort.map { ["-c", "model_reasoning_effort=\"\($0)\""] } ?? [])
                + ["--cd", workingDirectory.path(percentEncoded: false), "--output-last-message", outputFile.path(percentEncoded: false), "-"]
        }
    }

    /// What to tell the user when the tool fails: the server's own message when its output carries one (Codex
    /// prints `ERROR: {"error": {"message": …}}` after warnings, which used to be cut off mid-JSON), and plain
    /// words for a model the ChatGPT account can't use. Never the whole error output: Codex echoes the prompt
    /// (the transcript) into it, so otherwise only its last line goes into the message.
    static func failureMessage(tool: String, errors: String) -> String {
        if errors.contains("not supported when using Codex with a ChatGPT account") {
            return String(localized: "This model isn't available with your ChatGPT account. Choose another in Settings → AI; \"Codex Setting\" always works.")
        }
        let quoted = errors.range(of: #""message":"((?:[^"\\]|\\.)*)""#, options: .regularExpression)
            .map { String(errors[$0].dropFirst(11).dropLast()) }
        let lastLine = errors.split(whereSeparator: \.isNewline).last.map { String($0.prefix(200)) } ?? ""
        let detail = (quoted ?? lastLine).trimmingCharacters(in: .whitespacesAndNewlines)
        return String(localized: "\(tool) failed: \(detail.isEmpty ? String(localized: "no details") : detail)")
    }

    /// Runs blocking work on a dispatch thread.
    static func onThread<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async { continuation.resume(returning: work()) }
        }
    }

    static func seconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }

    /// Codex has no system prompt option, so the instructions go first in the prompt.
    func input(system: String, prompt: String) -> String {
        switch tool {
        case .claudeCode: prompt
        case .codex: "Instructions:\n\(system)\n\n\(prompt)"
        }
    }

    func complete(system: String, prompt: String, maxTokens: Int) async throws -> String {
        let directory = FileManager.default.temporaryDirectory.appending(path: "Earshot AI \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let outputFile = directory.appending(path: "answer.txt")

        let process = Process()
        process.executableURL = executable
        process.arguments = arguments(system: system, workingDirectory: directory, outputFile: outputFile)
        process.currentDirectoryURL = directory   // an empty folder; neither tool is given a way to look elsewhere
        var environment = ProcessInfo.processInfo.environment
        let path = Self.searchDirectories.map { $0.path(percentEncoded: false) } + [environment["PATH"] ?? "/usr/bin:/bin"]
        environment["PATH"] = path.joined(separator: ":")   // codex is a Node script and needs node
        process.environment = environment
        let stdin = Pipe(), stdout = Pipe(), stderr = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr
        _ = Self.ignoreBrokenPipes
        try process.run()

        let text = input(system: system, prompt: prompt)
        // Writing and reading block until the tool is done with them, so they run on dispatch threads, not on
        // the task threads: blocking those starved other work, and a writer waiting for a free task thread came
        // too late for Claude Code ("Input must be provided either through stdin", BACKLOG 12).
        async let wrote: Void = Self.onThread {
            // The tool may exit without reading (not signed in, a crash, the watchdog). Writing then fails with
            // EPIPE: an error here, not a SIGPIPE or an exception that ends Earshot (LESSONS #41).
            try? stdin.fileHandleForWriting.write(contentsOf: Data(text.utf8))
            try? stdin.fileHandleForWriting.close()
        }
        async let read = Self.onThread { stdout.fileHandleForReading.readDataToEndOfFile() }
        async let readErrors = Self.onThread { stderr.fileHandleForReading.readDataToEndOfFile() }
        // The tool runs in its own process group, and terminate() signals the whole group, so a child such as
        // Codex's native binary under its npm launcher goes too. One that ignores the request would keep the
        // output pipes open and the readers waiting, so the group is killed a little later.
        let timedOut = TimeoutFlag()
        let (timeout, killDelay, group) = (timeout, killDelay, process.processIdentifier)
        // Dispatch timers, for the same reason: a sleeping task can wake far too late when the task threads are busy.
        let killGroup = DispatchWorkItem { kill(-group, SIGKILL) }
        let watchdog = DispatchWorkItem {
            timedOut.set()
            process.terminate()
            DispatchQueue.global().asyncAfter(deadline: .now() + Self.seconds(killDelay), execute: killGroup)
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + Self.seconds(timeout), execute: watchdog)
        defer {
            watchdog.cancel()
            killGroup.cancel()
        }
        _ = await wrote
        let output = await read
        let errors = await readErrors
        process.waitUntilExit()

        if timedOut.isSet {
            throw Failure(message: String(localized: "\(tool.executableName) didn't answer within \(Int(timeout.components.seconds)) seconds."))
        }
        guard process.terminationReason == .exit, process.terminationStatus == 0 else {
            throw Failure(message: Self.failureMessage(tool: tool.executableName, errors: String(decoding: errors, as: UTF8.self)))
        }
        let answer = switch tool {
        case .claudeCode: String(decoding: output, as: UTF8.self)
        case .codex: (try? String(contentsOf: outputFile, encoding: .utf8)) ?? ""
        }
        return answer.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

extension ClaudeClient.Model {
    /// The alias Claude Code accepts for `--model`.
    var claudeCodeAlias: String {
        switch self {
        case .sonnet: "sonnet"
        case .haiku: "haiku"
        case .opus: "opus"
        }
    }
}

/// The models the user's Codex offers, from the list Codex itself keeps (~/.codex/models_cache.json). Some may
/// not be available with a ChatGPT account; Settings → AI → Test says so.
enum CodexModels {
    static let cache = URL.homeDirectory.appending(path: ".codex/models_cache.json")
    static func available(from file: URL = cache) -> [String] {
        guard let data = try? Data(contentsOf: file),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let models = object["models"] as? [[String: Any]] else { return [] }
        return models.compactMap { model in
            guard let slug = model["slug"] as? String, (model["visibility"] as? String ?? "list") == "list" else { return nil }
            return slug
        }
    }
}
