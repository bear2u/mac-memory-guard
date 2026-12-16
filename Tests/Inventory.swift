import AppKit
@main enum Preview {
    static func main() {
        _ = NSApplication.shared
        guard let reading = MemoryMeter().read() else { exit(1) }
        print("Memory", reading.usedGiB, "/", reading.totalGiB, reading.percent, "%")
        let services = Targets.servers()
        print("Service scan", services.complete)
        for server in services.targets { print("AI", server.who.pid, server.name) }
        let snapshot = UsageSnapshot.read(apps: UsageSnapshot.apps(), servers: services.targets)
        print("Groups:", snapshot.groups.count, "Processes:", snapshot.processes.count)
        for row in snapshot.groups.prefix(12) {
            print(row.name, row.count, row.amount, snapshot.actions[row.id]?.scope as Any)
        }
        for row in snapshot.groups where row.name == "Finder" || row.name == "메모리 가드" {
            precondition(snapshot.actions[row.id] == nil)
        }
        for server in services.targets where Identity.current(server.who.pid) == server.who {
            let action = snapshot.actions[server.who.pid]
            precondition(action?.scope == .server && action?.permitted(excluded: ["server." + server.name]) == false)
        }
    }
}
