import SwiftUI
import ServiceManagement

struct Candidate: Identifiable {
    var id: String
    var title: String
    var icon: NSImage?
    var server: Bool
}

final class Monitor: ObservableObject {
    private let meter = MemoryMeter()
    private let defaults: UserDefaults
    private var timer: Timer?
    private var lastPoint = -Double.infinity
    private var scanning = false
    private var lastScan = -Double.infinity
    private let worker = DispatchQueue(label: "local.memoryguard.requests", qos: .userInitiated)
    var showing = false
    @Published var ranking = false
    @Published var usage: UsageSnapshot?
    @Published private(set) var quitMessage: String?
    private var messageID = 0
    private var rankScan = false
    private var lastRankScan = -Double.infinity
    private let rankQueue = DispatchQueue(label: "local.memoryguard.usage", qos: .utility)
    var statusUpdate: (() -> Void)?
    @Published var reading: Reading?
    @Published var samples: [Double] = []
    @Published private(set) var policy: GuardPolicy
    @Published private(set) var excluded: Set<String>
    @Published private(set) var history: [String]
    @Published var targets: [Candidate] = []
    @Published var partial = false
    @Published var login = SMAppService.mainApp.status == .enabled
    @Published var loginIssue: String?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        policy = GuardPolicy(enabled: !defaults.bool(forKey: "paused"), recovering: defaults.bool(forKey: "recovering"))
        let saved = defaults.integer(forKey: "thresholdPercent")
        excluded = Set(defaults.stringArray(forKey: "protected") ?? ["io.tailscale.ipn.macsys", "io.tailscale.ipn.macos"])
        history = defaults.stringArray(forKey: "events") ?? []
        if GuardPolicy.limits.contains(saved) { policy.threshold = saved }
    }

    func saveThreshold(_ percent: Int) {
        guard GuardPolicy.limits.contains(percent), percent != policy.threshold else { return }
        defaults.set(percent, forKey: "thresholdPercent")
        policy.threshold = percent
        record("자동 종료 기준 \(percent)% 저장")
    }

    func start() {
        tick()
        let clock = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.tick() }
        clock.tolerance = 0.04
        RunLoop.main.add(clock, forMode: .common)
        timer = clock
    }

    func toggle(_ on: Bool) {
        policy.enabled = on
        defaults.set(!on, forKey: "paused")
        record(on ? "자동 종료 켬" : "자동 종료 끔")
        tick()
    }

    func protect(_ id: String, _ protect: Bool) {
        if protect { excluded.insert(id) } else { excluded.remove(id) }
        defaults.set(excluded.sorted(), forKey: "protected")
    }

    func setLogin(_ on: Bool) {
        loginIssue = nil
        do {
            if on { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
        } catch { loginIssue = error.localizedDescription }
        syncLogin()
    }

    func syncLogin() {
        let state = SMAppService.mainApp.status
        login = state == .enabled
        if state == .requiresApproval { loginIssue = "시스템 설정에서 로그인 항목을 허용해 주세요." }
        if login { loginIssue = nil }
    }

    var state: String {
        if reading == nil { return "측정 오류" }
        if !policy.enabled { return "모니터링만" }
        if policy.recovering { return "회복 대기" }
        return "감시 중"
    }

    private func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        let value = meter.read()
        reading = value
        if let value, now - lastPoint >= 0.9 {
            if now - lastPoint > 3 { samples.removeAll() }
            samples.append(value.percent)
            if samples.count > 60 { samples.removeFirst() }
            lastPoint = now
        }
        switch policy.sample(value) {
        case .requestQuit:
            defaults.set(true, forKey: "recovering")
            requestQuit()
        case .recovered:
            defaults.set(false, forKey: "recovering")
            record("85% 이하로 회복")
        case .none: break
        }
        statusUpdate?()
        if showing && ranking && now - lastRankScan >= 3 { refreshUsage() }
        if showing && !ranking && now - lastScan >= 5 { refresh() }
    }

    private func record(_ text: String) {
        let date = DateFormatter()
        date.dateFormat = "MM.dd HH:mm:ss"
        history.insert(date.string(from: Date()) + "   " + text, at: 0)
        history = Array(history.prefix(40))
        defaults.set(history, forKey: "events")
    }

    private func requestQuit() {
        guard let reading else { return }
        record(String(format: "%.3f%% 감지 · 정상 종료 요청", reading.percent))
        let skip = excluded
        let apps = Targets.applications().filter { !skip.contains($0.key) }
        worker.async {
            let scan = Targets.servers()
            let servers = scan.targets.filter { !skip.contains($0.key) }
            let sent = servers.filter { $0.requestQuit() }
            DispatchQueue.main.async {
                self.record("AI 서버 \(sent.count)/\(servers.count)개 요청 전달" + (scan.complete ? "" : " · 일부 조회 실패"))
                self.followUp(apps: apps, servers: servers)
            }
        }
        let sent = apps.filter { $0.requestQuit() }
        record("일반 앱 \(sent.count)/\(apps.count)개 요청 전달")
    }

    private func followUp(apps: [QuitTarget], servers: [QuitTarget]) {
        worker.asyncAfter(deadline: .now() + 15) {
            let scan = Targets.servers()
            let keys = Set(servers.map(\.key))
            let active = scan.targets.filter { keys.contains($0.key) }.map(\.name)
            DispatchQueue.main.async {
                let names = apps.filter { Identity.current($0.who.pid) == $0.who }.map(\.name) + active
                let result = names.isEmpty ? "실행 중인 대상 없음" : "실행 중 또는 재시작 · " + names.joined(separator: ", ")
                self.record("15초 후 " + result + (scan.complete ? "" : " · 일부 조회 실패"))
                self.refresh()
            }
        }
    }

    func quitOne(_ item: ManualQuit) {
        let sent = item.send(excluded: excluded)
        let result = sent ? "정상 종료 요청 전달" : "종료 요청 실패 · 대상 또는 권한 확인"
        let message = "\(item.title) (PID \(item.who.pid)) · \(result)"
        record(message)
        quitMessage = message
        messageID += 1
        let token = messageID
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
            if self.ranking { self.refreshUsage() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
            if token == self.messageID { self.quitMessage = nil }
        }
    }

    func refreshUsage() {
        guard !rankScan else { return }
        rankScan = true
        lastRankScan = ProcessInfo.processInfo.systemUptime
        let apps = UsageSnapshot.apps()
        rankQueue.async {
            let servers = Targets.servers().targets
            let snapshot = UsageSnapshot.read(apps: apps, servers: servers)
            DispatchQueue.main.async {
                if self.ranking { self.usage = snapshot }
                self.rankScan = false
            }
        }
    }

    func refresh() {
        guard !scanning else { return }
        scanning = true
        lastScan = ProcessInfo.processInfo.systemUptime
        worker.async {
            let scan = Targets.servers()
            DispatchQueue.main.async {
                var seen = Set<String>()
                self.targets = (scan.targets + Targets.applications()).compactMap { target in
                    guard seen.insert(target.key).inserted else { return nil }
                    return Candidate(id: target.key, title: target.name, icon: target.app?.icon, server: target.app == nil)
                }
                self.partial = !scan.complete
                self.scanning = false
            }
        }
    }
}

extension QuitTarget {
    var key: String { app?.bundleIdentifier ?? "server." + name }
}
