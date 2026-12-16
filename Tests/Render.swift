import SwiftUI

@main enum Render {
    static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let suite = "test.guard." + UUID().uuidString
        let prefs = UserDefaults(suiteName: suite)!
        defer { prefs.removePersistentDomain(forName: suite) }
        let editor = Monitor(defaults: prefs)
        precondition(editor.policy.threshold == 90)
        editor.saveThreshold(95)
        editor.saveThreshold(85)
        editor.saveThreshold(100)
        let model = Monitor(defaults: UserDefaults(suiteName: suite)!)
        precondition(model.policy.threshold == 95)
        print("PASS · 기준 저장, 범위 검증 및 재로드")
        // Render documentation with synthetic values, without polling the host.
        model.login = true
        model.reading = Reading(used: 48 << 30, total: 64 << 30)
        model.samples = (0..<60).map { i in
            let base = i < 17 ? 36.0 : (i < 34 ? 58.0 : 73.0)
            return base + 3 * sin(Double(i) / 3) + Double(i % 4)
        }
        model.samples[59] = 75
        if CommandLine.arguments.contains("--usage") {
            model.ranking = true
            let rows = [
                UsageRow(id: 101, name: "MLX", kind: "AI 서버", bytes: 24 << 30, count: 1),
                UsageRow(id: 102, name: "Xcode", kind: "앱", bytes: 5640 << 20, count: 8),
                UsageRow(id: 103, name: "Safari", kind: "앱", bytes: 3174 << 20, count: 12),
                UsageRow(id: 104, name: "Terminal", kind: "앱", bytes: 680 << 20, count: 2),
                UsageRow(id: 105, name: "Finder", kind: "앱", bytes: 350 << 20, count: 1)
            ]
            var actions: [pid_t: ManualQuit] = [:]
            for row in rows.dropLast() {
                // A dummy identity cannot pass the start-time check.
                let who = Identity(pid: row.id, seconds: 0, micros: 0)
                actions[row.id] = ManualQuit(who: who, path: "", title: row.name,
                                            scope: row.id == 101 ? .server : .app, protectionKey: "demo")
            }
            let entries = rows.map { row in
                (0..<row.count).map { index in
                    UsageSnapshot.Entry(pid: row.id + pid_t(index * 100), title: row.name,
                                        app: .init(pid: row.id, title: row.name),
                                        server: row.id == 101 ? row.name : nil,
                                        footprint: row.bytes / UInt64(row.count))
                }
            }
            model.usage = UsageSnapshot(Array(entries.joined()), actions: actions)
        }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 362, height: 528),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        let view = NSHostingView(rootView: Dashboard(model: model).background(Color(nsColor: .windowBackgroundColor)))
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        window.display()
        let bmp = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: bmp)
        try bmp.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: model.ranking ? ".build/usage.png" : ".build/preview.png"))
    }
}
