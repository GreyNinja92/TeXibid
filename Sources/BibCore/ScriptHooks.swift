import Foundation

/// BibDesk's script hooks: a script of the user's runs when something happens
/// to a document. BibDesk ran AppleScripts with the event as parameters; here a
/// hook is any script — shell, Python, AppleScript or JavaScript for Automation —
/// that gets the event in environment variables and the publications' BibTeX on
/// standard input. If it writes BibTeX to standard output, those publications
/// are updated from it (matched by cite key; the entry type it writes is ignored).
public enum ScriptHookEvent: String, CaseIterable, Codable, Sendable, Identifiable {
    case changeField = "Change Field"
    case addFile = "Add File or URL"
    case removeFile = "Remove File or URL"
    case willAutoFile = "Will Auto File"
    case didAutoFile = "Did Auto File"
    case willGenerateCiteKey = "Will Generate Cite Key"
    case didGenerateCiteKey = "Did Generate Cite Key"
    case importPublications = "Import Publications"
    case willDeletePublications = "Will Delete Publications"
    case openDocument = "Open Document"
    case saveDocument = "Save Document"

    public var id: String { rawValue }

    /// Whether publications still exist afterwards, so the script's output can update them.
    public var canUpdatePublications: Bool {
        switch self {
        case .willDeletePublications, .openDocument, .saveDocument: return false
        default: return true
        }
    }

    public var help: String {
        switch self {
        case .changeField: return "After fields are edited. BIBSTUDIO_FIELD names the field; old and new values are in BIBSTUDIO_OLD_VALUES / BIBSTUDIO_NEW_VALUES."
        case .addFile: return "After files or URLs are linked. Their paths or URLs are in BIBSTUDIO_NEW_VALUES."
        case .removeFile: return "After files or URLs are unlinked. Their paths or URLs are in BIBSTUDIO_OLD_VALUES."
        case .willAutoFile: return "Before linked files are filed; BibStudio waits for the script."
        case .didAutoFile: return "After linked files are filed."
        case .willGenerateCiteKey: return "Before cite keys are generated; BibStudio waits for the script, so it can fill in fields first."
        case .didGenerateCiteKey: return "After cite keys are generated. Old keys are in BIBSTUDIO_OLD_VALUES."
        case .importPublications: return "After publications are added by import, paste or drop."
        case .willDeletePublications: return "Before publications are deleted. Standard input holds their BibTeX."
        case .openDocument: return "When a document opens."
        case .saveDocument: return "When a document is written to disk, including autosaves."
        }
    }
}

public struct ScriptHookContext: Sendable {
    public var event: ScriptHookEvent
    public var documentPath: String?
    public var citeKeys: [String]
    public var field: String?
    public var oldValues: [String]
    public var newValues: [String]
    /// The publications, as BibTeX, given on standard input.
    public var bibTeX: String

    public init(event: ScriptHookEvent, documentPath: String? = nil, citeKeys: [String] = [], field: String? = nil,
                oldValues: [String] = [], newValues: [String] = [], bibTeX: String = "") {
        self.event = event; self.documentPath = documentPath; self.citeKeys = citeKeys; self.field = field
        self.oldValues = oldValues; self.newValues = newValues; self.bibTeX = bibTeX
    }

    /// Values are newline-separated; a value's own newlines become spaces.
    public var environment: [String: String] {
        func list(_ a: [String]) -> String { a.map { $0.replacingOccurrences(of: "\n", with: " ") }.joined(separator: "\n") }
        var env: [String: String] = [
            "BIBSTUDIO_EVENT": event.rawValue,
            "BIBSTUDIO_CITE_KEYS": list(citeKeys),
            "BIBSTUDIO_OLD_VALUES": list(oldValues),
            "BIBSTUDIO_NEW_VALUES": list(newValues),
        ]
        if let documentPath { env["BIBSTUDIO_DOCUMENT"] = documentPath }
        if let field { env["BIBSTUDIO_FIELD"] = field }
        return env
    }
}

public struct ScriptHookResult: Sendable {
    public var status: Int32
    public var output: String
    public var errorOutput: String
    public var timedOut: Bool

    /// Publications the script wrote to standard output.
    public var entries: [BibEntry] {
        guard status == 0, output.contains("@") else { return [] }
        return BibParser.parseEntries(output).entries
    }
}

public enum ScriptHookRunner {
    /// How a script file is started: AppleScript and JXA through osascript,
    /// executables directly, anything else through the shell.
    public static func command(for script: URL) -> (executable: URL, arguments: [String]) {
        let osascript = URL(fileURLWithPath: "/usr/bin/osascript")
        switch script.pathExtension.lowercased() {
        case "scpt", "applescript", "scptd": return (osascript, [script.path])
        case "js", "jxa": return (osascript, ["-l", "JavaScript", script.path])
        default:
            if FileManager.default.isExecutableFile(atPath: script.path) { return (script, []) }
            return (URL(fileURLWithPath: "/bin/sh"), [script.path])
        }
    }

    /// Runs the hook off the main thread. The script is stopped after `timeout` seconds.
    public static func run(script: URL, context: ScriptHookContext, timeout: TimeInterval = 30) async throws -> ScriptHookResult {
        let (exe, args) = command(for: script)
        let env = ProcessInfo.processInfo.environment.merging(context.environment) { $1 }
        let input = Data(context.bibTeX.utf8)
        let dir = context.documentPath.map { URL(fileURLWithPath: $0).deletingLastPathComponent() }
        return try await Task.detached {
            try runBlocking(exe, args: args + [context.event.rawValue], env: env, dir: dir, input: input, timeout: timeout)
        }.value
    }

    static func runBlocking(_ exe: URL, args: [String], env: [String: String], dir: URL?, input: Data,
                            timeout: TimeInterval) throws -> ScriptHookResult {
            let p = Process()
            p.executableURL = exe
            p.arguments = args
            p.environment = env
            if let dir { p.currentDirectoryURL = dir }
            let inPipe = Pipe(), out = Pipe(), err = Pipe()
            p.standardInput = inPipe
            p.standardOutput = out
            p.standardError = err
            // A script that exits without reading its input must not SIGPIPE the app.
            _ = fcntl(inPipe.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
            try p.run()
            let killer = DispatchWorkItem { if p.isRunning { p.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
            // Feed stdin on its own thread so a script that doesn't read it can't block us.
            let writer = Thread {
                try? inPipe.fileHandleForWriting.write(contentsOf: input)
                try? inPipe.fileHandleForWriting.close()
            }
            writer.start()
            // Drain stderr concurrently; read stdout here, then wait.
            nonisolated(unsafe) var errData = Data()
            let errDone = DispatchSemaphore(value: 0)
            Thread { errData = err.fileHandleForReading.readDataToEndOfFile(); errDone.signal() }.start()
            let data = out.fileHandleForReading.readDataToEndOfFile()
            errDone.wait()
            p.waitUntilExit()
            killer.cancel()
            let timedOut = p.terminationReason == .uncaughtSignal && p.terminationStatus == SIGTERM
            return ScriptHookResult(status: p.terminationStatus, output: BibParser.decode(data),
                                    errorOutput: String(decoding: errData, as: UTF8.self), timedOut: timedOut)
    }

    /// Applies a hook's output to the publications it was given: an entry with
    /// the same cite key sets that publication's key and the fields it lists
    /// (an empty field removes it; fields it leaves out are kept, so a script can
    /// print only what it changes). With a single publication in and out, it is
    /// matched even if the script changed the key.
    public static func updates(from output: [BibEntry], for originals: [BibEntry]) -> [BibEntry] {
        guard !output.isEmpty else { return [] }
        var byKey: [String: BibEntry] = [:]
        for e in originals { byKey[e.citeKey.lowercased()] = e }
        var result: [BibEntry] = []
        for o in output {
            var target = byKey[o.citeKey.lowercased()]
            if target == nil, originals.count == 1, output.count == 1 { target = originals[0] }
            guard var t = target else { continue }
            let before = t
            t.citeKey = o.citeKey
            for f in o.fields { t.set(f.name, f.value.isEmpty ? nil : f.value) }
            if t != before { result.append(t) }
        }
        return result
    }
}

/// BibDesk's "Open Using Filter": a shell command reads the file on standard
/// input and writes BibTeX (or any format BibStudio imports) on standard output.
public enum ShellFilter {
    public static func run(command: String, input: Data, directory: URL? = nil, timeout: TimeInterval = 60) async throws -> String {
        let env = ProcessInfo.processInfo.environment.merging(["PATH": "/opt/homebrew/bin:/usr/local/bin:/Library/TeX/texbin:/usr/bin:/bin:/usr/sbin:/sbin"]) { old, new in
            old.contains("/opt/homebrew/bin") ? old : new + ":" + old
        }
        let r = try await Task.detached {
            try ScriptHookRunner.runBlocking(URL(fileURLWithPath: "/bin/sh"), args: ["-c", command], env: env, dir: directory, input: input, timeout: timeout)
        }.value
        if r.timedOut { throw ImportError("The filter didn’t finish within \(Int(timeout)) seconds.") }
        if r.status != 0 {
            let detail = r.errorOutput.trimmingCharacters(in: .whitespacesAndNewlines).prefix(400)
            throw ImportError("The filter failed (exit \(r.status))." + (detail.isEmpty ? "" : " \(detail)"))
        }
        return r.output
    }
}
