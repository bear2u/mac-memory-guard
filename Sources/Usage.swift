import AppKit

struct UsageRow: Identifiable {
    let id: pid_t
    let name: String
    let kind: String
    let bytes: UInt64
    let count: Int

    var amount: String {
        if bytes >= 1 << 30 { return String(format: "%.2f GiB", Double(bytes) / Reading.gib) }
        if bytes >= 1 << 20 { return String(format: "%.1f MiB", Double(bytes) / 1_048_576) }
        return String(format: "%.0f KiB", Double(bytes) / 1024)
    }
}

struct UsageSnapshot {
    struct App {
        let pid: pid_t
        let title: String
        var key: String? = nil
    }
    struct Entry {
        let pid: pid_t
        let title: String
        let app: App?
        let server: String?
        let footprint: UInt64
    }
    let groups: [UsageRow]
    let processes: [UsageRow]

    let actions: [pid_t: ManualQuit]

    init(_ entries: [Entry], actions: [pid_t: ManualQuit] = [:]) {
        self.actions = actions
        var totals: [pid_t: UsageRow] = [:]
        var single: [UsageRow] = []
        for item in entries {
            let kind = item.server != nil ? "AI 서버" : (item.app != nil ? "앱" : "프로세스")
            let owner = item.server == nil ? item.app : nil
            let key = owner?.pid ?? item.pid
            let old = totals[key]
            totals[key] = UsageRow(id: key, name: item.server ?? owner?.title ?? item.title, kind: kind,
                                   bytes: (old?.bytes ?? 0) + item.footprint, count: (old?.count ?? 0) + 1)
            single.append(UsageRow(id: item.pid, name: item.server ?? item.title, kind: kind,
                                   bytes: item.footprint, count: 1))
        }
        func order(_ a: UsageRow, _ b: UsageRow) -> Bool {
            a.bytes == b.bytes ? a.id < b.id : a.bytes > b.bytes
        }
        groups = totals.values.sorted(by: order)
        processes = single.sorted(by: order)
    }

    static func apps() -> [String: App] {
        var names: [String: App] = [:]
        for app in NSWorkspace.shared.runningApplications {
            guard let path = app.bundleURL?.path, path.hasSuffix(".app"),
                  !path.contains(".app/Contents/"), let title = app.localizedName else { continue }
            let eligible = Targets.allowed(id: app.bundleIdentifier, path: path,
                                           regular: app.activationPolicy == .regular)
            names[path] = App(pid: app.processIdentifier, title: title, key: eligible ? app.bundleIdentifier : nil)
        }
        return names
    }

    static func footprint(_ pid: pid_t) -> UInt64? {
        var data = rusage_info_v2()
        let result = withUnsafeMutablePointer(to: &data) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V2, $0)
            }
        }
        return result == 0 ? data.ri_phys_footprint : nil
    }

    static func read(apps: [String: App], servers: [QuitTarget]) -> UsageSnapshot {
        let services = Dictionary(servers.map { ($0.who.pid, $0) }, uniquingKeysWith: { a, _ in a })
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return UsageSnapshot([]) }
        var list = [pid_t](repeating: 0, count: Int(count) + 256)
        let capacity = Int32(list.count * MemoryLayout<pid_t>.stride)
        let n = proc_listallpids(&list, capacity)
        guard n > 0 else { return UsageSnapshot([]) }
        var pathBuffer = [CChar](repeating: 0, count: 4096)
        var entries = [Entry]()
        var actions = [pid_t: ManualQuit]()
        for pid in list.prefix(Int(n)) where pid > 0 {
            guard let size = footprint(pid), size > 0 else { continue }
            let hasPath = proc_pidpath(pid, &pathBuffer, UInt32(pathBuffer.count)) > 0
            let path = hasPath ? String(cString: pathBuffer) : ""
            let app = path.range(of: ".app/Contents/").flatMap { range in
                apps[String(path[..<range.lowerBound]) + ".app"]
            }
            let name = path.split(separator: "/").last.map(String.init) ?? "이름 없음"
            let server = services[pid]
            actions[pid] = ManualQuit.make(pid: pid, path: path, name: name, owner: app, server: server)
            entries.append(Entry(pid: pid, title: name, app: app, server: server?.name, footprint: size))
        }
        return UsageSnapshot(entries, actions: actions)
    }
}

// Manual actions are tied to the sampled process, never to a row number or a name.
struct ManualQuit {
    enum Scope: Equatable {
        case app, server, process
        var text: String {
            switch self {
            case .app: return "앱 전체에 정상 종료를 요청합니다. 저장하지 않은 작업을 확인하세요."
            case .server: return "이 서버의 작업이 중단됩니다. 서버 설정에 따라 다시 시작될 수 있습니다."
            case .process: return "이 프로세스에 종료 신호를 보냅니다. 관련 작업이 중단될 수 있습니다."
            }
        }
    }

    let who: Identity
    let path: String
    let title: String
    let scope: Scope
    let protectionKey: String?

    static func userTool(_ path: String) -> Bool {
        guard !path.contains(".app/Contents/") else { return false }
        let roots = [NSHomeDirectory() + "/", "/opt/homebrew/", "/usr/local/", "/Volumes/", "/Applications/"]
        return roots.contains { path.hasPrefix($0) }
    }

    static func make(pid: pid_t, path: String, name: String, owner: UsageSnapshot.App?,
                     server: QuitTarget?) -> ManualQuit? {
        guard !path.isEmpty, let who = Identity.current(pid) else { return nil }
        if let server {
            guard server.who == who else { return nil }
            return ManualQuit(who: who, path: path, title: server.name, scope: .server,
                              protectionKey: "server." + server.name)
        }
        if let owner {
            guard let key = owner.key else { return nil }
            let main = owner.pid == pid
            return ManualQuit(who: who, path: path, title: main ? owner.title : name,
                              scope: main ? .app : .process, protectionKey: key)
        }
        guard userTool(path) else { return nil }
        return ManualQuit(who: who, path: path, title: name, scope: .process, protectionKey: nil)
    }

    func permitted(excluded: Set<String>) -> Bool {
        guard let key = protectionKey else { return scope == .process && Self.userTool(path) }
        return !Targets.protected.contains(key.lowercased()) && !excluded.contains(key)
    }

    func send(excluded: Set<String>) -> Bool {
        guard permitted(excluded: excluded), Identity.current(who.pid) == who else { return false }
        var buffer = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(who.pid, &buffer, UInt32(buffer.count)) > 0, String(cString: buffer) == path else { return false }
        if scope == .app {
            guard let target = Targets.applications().first(where: {
                $0.who == who && $0.app?.bundleIdentifier == protectionKey
            }) else { return false }
            return target.requestQuit()
        }
        return QuitTarget(name: title, who: who, app: nil).requestQuit()
    }
}
