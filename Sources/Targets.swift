import AppKit
import Darwin

struct Identity: Equatable {
    let pid: pid_t
    let seconds, micros: UInt64

    static func current(_ pid: pid_t) -> Identity? {
        guard pid > 1, pid != getpid() else { return nil }
        var data = proc_bsdinfo()
        let size = Int32(MemoryLayout.size(ofValue: data))
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &data, size) == size,
              data.pbi_uid == getuid(), data.pbi_ruid == getuid() else { return nil }
        return Identity(pid: pid, seconds: data.pbi_start_tvsec, micros: data.pbi_start_tvusec)
    }
}

enum Targets {
    static let services = [
        "local.codex.mlx-serve-studio": "MLX-Serve",
        "local.opencode.qwen4-mlx": "Qwen4 MLX",
        "local.macai.qwen": "MacAI Qwen",
        "local.macai.gateway": "MacAI Gateway",
        "local.macai.worker": "MacAI Worker",
        "local.langcore.amphion-voice": "Amphion Voice",
        "local.nodetool.images": "Nodetool Images"
    ]
    static let protected: Set<String> = [
        "com.apple.finder", "com.apple.dock", "com.apple.systemuiserver",
        "com.apple.loginwindow", "com.apple.windowmanager", "com.apple.controlcenter",
        "com.apple.securityagent", "com.apple.coreservices.uiagent",
        "com.apple.notificationcenterui", "local.memoryguard.monitor"
    ]

    static func allowed(id: String?, path: String?, regular: Bool) -> Bool {
        guard regular, let id, !id.isEmpty, let path, path.hasSuffix(".app"),
              !path.hasPrefix("/System/Library/"), !path.hasPrefix("/Library/Apple/") else { return false }
        return !protected.contains(id.lowercased())
    }

    static func applications() -> [QuitTarget] {
        NSWorkspace.shared.runningApplications.compactMap { app in
            guard allowed(id: app.bundleIdentifier, path: app.bundleURL?.path,
                          regular: app.activationPolicy == .regular),
                  !app.isTerminated, let who = Identity.current(app.processIdentifier) else { return nil }
            return QuitTarget(name: app.localizedName ?? app.bundleIdentifier ?? "앱", who: who, app: app)
        }.sorted { $0.name < $1.name }
    }

    // Read only numeric PIDs and exact labels in the user's launchd namespace.
    static func parseServices(_ output: String) -> [pid_t: String] {
        var found = [pid_t: String]()
        for line in output.split(separator: "\n") {
            let cols = line.split(whereSeparator: { $0.isWhitespace })
            if cols.count == 3, let pid = pid_t(cols[0]), pid > 1, let name = services[String(cols[2])] {
                found[pid] = name
            }
        }
        return found
    }

    static func launched() -> [pid_t: String]? {
        let task = Process(), pipe = Pipe()
        task.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        task.arguments = ["list"]
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        do { try task.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        guard task.terminationStatus == 0 else { return nil }
        return parseServices(String(decoding: data, as: UTF8.self))
    }

    static func standalone(_ executable: String, arguments: @autoclosure () -> [String]) -> String? {
        switch executable.lowercased() {
        case "ds1214", "ds4-server": return "DeepSeek ds4"
        case "mlx-serve", "mlx_lm.server", "mlx_vlm.server": return "MLX"
        case "llama-server": return "llama.cpp"
        case "ollama": return arguments().dropFirst().first == "serve" ? "Ollama" : nil
        default: break
        }
        guard executable.lowercased().hasPrefix("python") else { return nil }
        let argv = Array(arguments().dropFirst().prefix(3))
        guard argv.count >= 2, argv[0] == "-m" else { return nil }
        switch argv[1] {
        case "mlx_lm.server", "mlx_vlm.server": return "MLX"
        case "amphionlive_mlx.server": return "Amphion Voice"
        case "vllm.entrypoints.openai.api_server": return "vLLM"
        case "uvicorn" where argv.last == "fish_live:app": return "Fish Voice"
        default: return nil
        }
    }

    private static func argv(_ pid: pid_t) -> [String] {
        var mib = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4, size <= 4_194_304 else { return [] }
        var data = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &data, &size, nil, 0) == 0, size > 4 else { return [] }
        let argc = Int(data.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) })
        guard argc > 0, let end = data[4..<size].firstIndex(of: 0) else { return [] }
        var pos = end
        while pos < size && data[pos] == 0 { pos += 1 }
        var args: [String] = []
        for _ in 0..<min(argc, 4) {
            guard pos < size, let next = data[pos..<size].firstIndex(of: 0) else { break }
            args.append(String(decoding: data[pos..<next], as: UTF8.self))
            pos = next + 1
        }
        return args
    }

    static func servers() -> (targets: [QuitTarget], complete: Bool) {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return ([], false) }
        var pids = [pid_t](repeating: 0, count: Int(count) + 256)
        let bytes = Int32(pids.count * MemoryLayout<pid_t>.stride)
        let n = proc_listallpids(&pids, bytes)
        guard n > 0 else { return ([], false) }
        let users = pids.prefix(Int(n)).compactMap { Identity.current($0) }
        let jobs = launched()
        var path = [CChar](repeating: 0, count: 4096)
        var result = [QuitTarget]()
        for who in users {
            var name = jobs?[who.pid]
            if name == nil, proc_pidpath(who.pid, &path, UInt32(path.count)) > 0 {
                let executable = URL(fileURLWithPath: String(cString: path)).lastPathComponent
                name = standalone(executable, arguments: argv(who.pid))
            }
            if let name { result.append(QuitTarget(name: name, who: who, app: nil)) }
        }
        return (result.sorted { $0.name < $1.name }, jobs != nil && Int(n) < pids.count)
    }
}

struct QuitTarget {
    let name: String
    let who: Identity
    let app: NSRunningApplication?

    func requestQuit() -> Bool {
        guard Identity.current(who.pid) == who else { return false }
        if let app { return !app.isTerminated && app.terminate() }
        return Darwin.kill(who.pid, SIGTERM) == 0
    }
}
