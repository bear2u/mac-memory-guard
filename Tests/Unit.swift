import AppKit

@main enum Tests {
    static func main() throws {
        if CommandLine.arguments.contains("--idle") { sleep(12); return }
        var policy = GuardPolicy(enabled: true, recovering: false)
        func value(_ basis: UInt64) -> Reading { Reading(used: basis, total: 10000) }
        var custom = GuardPolicy(threshold: 95, enabled: true, recovering: false)
        precondition(custom.sample(value(9500)) == .none)
        precondition(custom.sample(value(9501)) == .requestQuit)
        precondition(custom.sample(value(8501)) == .none)
        precondition(custom.sample(value(8500)) == .recovered)
        print("PASS · 95% 경계와 회복")
        precondition(policy.sample(nil) == .none)
        precondition(policy.sample(value(9000)) == .none)
        precondition(policy.sample(value(9001)) == .requestQuit)
        for n in [10000, 9000, 8501, 9100] {
            precondition(policy.sample(value(UInt64(n))) == .none)
        }
        precondition(policy.sample(value(8500)) == .recovered)
        precondition(policy.sample(value(9550)) == .requestQuit)
        policy.enabled = false
        precondition(policy.sample(value(6000)) == .recovered)
        precondition(policy.sample(value(9999)) == .none)
        var stats = vm_statistics64()
        stats.internal_page_count = 40
        stats.wire_count = 10
        stats.compressor_page_count = 5
        stats.purgeable_count = 3
        stats.external_page_count = 45
        precondition(Reading.estimate(stats, pageSize: 4096, total: 409600)?.percent == 52)
        precondition(Reading.estimate(stats, pageSize: 0, total: 0) == nil)
        precondition(Reading.estimate(stats, pageSize: 4096, total: 1024) == nil)
        precondition(MemoryMeter().read() != nil)
        print("PASS · 측정, 임계값, 중복 방지, 재작동, 일시 정지")

        for id in Targets.protected {
            precondition(!Targets.allowed(id: id, path: "/Applications/X.app", regular: true))
        }
        precondition(!Targets.allowed(id: "com.apple.Finder", path: "/X.app", regular: true))
        precondition(!Targets.allowed(id: "org.app", path: "/System/Library/CoreServices/X.app", regular: true))
        precondition(!Targets.allowed(id: "org.app", path: "/Applications/X.app", regular: false))
        precondition(Targets.allowed(id: "org.app", path: "/Applications/X.app", regular: true))
        precondition(Identity.current(1) == nil && Identity.current(getpid()) == nil)
        let jobs = Targets.parseServices("1234 0 local.macai.qwen\n- 0 local.macai.worker\n999 0 local.unknown\n456 0 local.macai.qwen.test")
        precondition(jobs == [1234: "MacAI Qwen"])
        precondition(Targets.standalone("python", arguments: ["python", "-c", "mlx_lm.server"]) == nil)
        precondition(Targets.standalone("python3", arguments: ["python", "-m", "uvicorn", "other:app"]) == nil)
        precondition(Targets.standalone("Python", arguments: ["python", "-m", "uvicorn", "fish_live:app"]) != nil)
        precondition(Targets.standalone("ds1214", arguments: []) != nil)
        precondition(Targets.standalone("ollama", arguments: ["ollama","list"]) == nil)
        print("PASS · 시스템 보호, AI 서버 구분")

        let owner = UsageSnapshot.App(pid: 300, title: "Browser")
        let fixture = UsageSnapshot([
            .init(pid: 300, title: "Browser", app: owner, server: nil, footprint: 700),
            .init(pid: 301, title: "Helper", app: owner, server: nil, footprint: 500),
            .init(pid: 302, title: "Python", app: nil, server: "AI", footprint: 1100)
        ])
        precondition(fixture.groups.count == 2 && fixture.groups.first?.bytes == 1200)
        precondition(fixture.groups.first?.count == 2 && fixture.groups.first?.name == "Browser")
        precondition(fixture.processes.count == 3 && fixture.processes.first?.name == "AI")
        precondition(fixture.processes.first?.kind == "AI 서버" && fixture.processes.last?.id == 301)
        precondition((UsageSnapshot.footprint(getpid()) ?? 0) > 0)
        print("PASS · 앱별 합산, 프로세스 정렬, 서버 표시, 실시간 사용량")

        precondition(!ManualQuit.userTool("/System/Library/CoreServices/loginwindow"))
        precondition(!ManualQuit.userTool("/usr/libexec/WindowServer"))
        precondition(!ManualQuit.userTool("/Applications/MemoryGuard.app/Contents/MacOS/MemoryGuard"))
        precondition(!ManualQuit.userTool("/usr/bin/sleep"))
        precondition(ManualQuit.userTool("/opt/homebrew/bin/node"))
        func disposable() throws -> Process {
            let child = Process()
            child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
            child.arguments = ["--idle"]
            try child.run()
            return child
        }
        let first = try disposable()
        let second = try disposable()
        let sample = UsageSnapshot.read(apps: [:], servers: [])
        guard let picked = sample.actions[first.processIdentifier],
              let other = sample.actions[second.processIdentifier] else { fatalError("Missing test process") }
        precondition(picked.scope == .process)
        let protected = ManualQuit(who: picked.who, path: picked.path, title: "Protected",
                                   scope: .process, protectionKey: "org.example")
        precondition(!protected.send(excluded: ["org.example"]))
        let stalePath = ManualQuit(who: picked.who, path: picked.path + ".different", title: "Changed",
                                   scope: .process, protectionKey: nil)
        precondition(!stalePath.send(excluded: []))
        precondition(first.isRunning && second.isRunning)
        precondition(picked.send(excluded: []))
        first.waitUntilExit()
        precondition(first.terminationStatus == SIGTERM && second.isRunning)
        precondition(!picked.send(excluded: []))
        precondition(other.send(excluded: []))
        second.waitUntilExit()
        print("PASS · 선택한 프로세스만 종료, 보호 목록, 실행 파일 변경, 사라진 대상 차단")

        // Exercise SIGTERM only on this test's own disposable child.
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sleep")
        child.arguments = ["3"]
        try child.run()
        let who = Identity.current(child.processIdentifier)!
        let stale = Identity(pid: who.pid, seconds: who.seconds - 1, micros: who.micros)
        precondition(!QuitTarget(name: "stale", who: stale, app: nil).requestQuit())
        precondition(child.isRunning)
        precondition(QuitTarget(name: "test", who: who, app: nil).requestQuit())
        child.waitUntilExit()
        precondition(child.terminationReason == .uncaughtSignal && child.terminationStatus == SIGTERM)
        print("PASS · PID 재사용 방지, 테스트 전용 자식 프로세스 SIGTERM 확인")
    }
}
