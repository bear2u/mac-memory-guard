import SwiftUI
import ServiceManagement

private let green = Color(red: 0.03, green: 0.60, blue: 0.46)
private let amber = Color(red: 0.94, green: 0.49, blue: 0.13)

struct Graph: View {
    var samples: [Double]
    var accent: Color
    var threshold: Double
    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            func y(_ n: Double) -> CGFloat { h * (1 - n / 100) }
            for level in [0.0, 30, 60, threshold] {
                var line = Path()
                line.move(to: CGPoint(x: 0, y: y(level)))
                line.addLine(to: CGPoint(x: w, y: y(level)))
                context.stroke(line, with: .color(level == threshold ? amber : Color.secondary.opacity(0.18)),
                               style: StrokeStyle(lineWidth: 1, dash: level == threshold ? [4, 4] : []))
            }
            guard let last = samples.last else { return }
            let step = w / 59
            let start = w - CGFloat(samples.count - 1) * step
            var line = Path()
            for (i, sample) in samples.enumerated() {
                let point = CGPoint(x: start + step * CGFloat(i), y: y(sample))
                if i == 0 { line.move(to: point) } else { line.addLine(to: point) }
            }
            var area = line
            area.addLine(to: CGPoint(x: w, y: h))
            area.addLine(to: CGPoint(x: start, y: h))
            area.closeSubpath()
            context.fill(area, with: .linearGradient(Gradient(colors: [accent.opacity(0.36), accent.opacity(0.03)]),
                                                      startPoint: .zero, endPoint: CGPoint(x: 0, y: h)))
            context.stroke(line, with: .color(accent), lineWidth: 2)
            context.fill(Path(ellipseIn: CGRect(x: w - 3.5, y: y(last) - 3.5, width: 7, height: 7)), with: .color(accent))
        }.frame(height: 83).padding(.horizontal, 4)
    }
}

struct Dashboard: View {
    @ObservedObject var model: Monitor
    @State private var tab = 0
    var accent: Color {
        guard let r = model.reading else { return .secondary }
        if r.percent > Double(model.policy.threshold) { return .red }
        return model.policy.recovering || r.percent >= 80 ? amber : green
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 7) {
                Image(systemName: "memorychip.fill").font(.title2).foregroundStyle(accent)
                Text("메모리 가드").font(.headline)
                Spacer()
                Circle().fill(model.policy.enabled ? accent : Color.secondary).frame(width: 7, height: 7)
                Text(model.state).font(.callout.weight(.medium))
            }
            if model.ranking {
                UsageView(model: model)
            } else {
                overview
            }
        }.padding(20).frame(width: 362, height: 528).tint(green)
    }

    @ViewBuilder var overview: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(model.reading.map { String(format: "%.1f%%", $0.percent) } ?? "—")
                .font(.system(size: 41, weight: .semibold, design: .rounded)).monospacedDigit()
            Spacer()
            Text(model.reading.map { String(format: "%.1f / %.0f GiB", $0.usedGiB, $0.totalGiB) } ?? "측정값 없음")
                .monospacedDigit().foregroundStyle(.secondary)
        }
        VStack(spacing: 7) {
            Graph(samples: model.samples, accent: accent, threshold: Double(model.policy.threshold))
            HStack {
                Text("최근 60초")
                Spacer()
                Text(model.reading.map { String(format: "%d%% 기준  %.1f GiB", model.policy.threshold, Double(model.policy.threshold) * $0.totalGiB / 100) } ?? "\(model.policy.threshold)% 기준")
                    .foregroundStyle(amber)
            }.font(.caption).foregroundStyle(.secondary)
        }
        Picker("보기", selection: $tab) {
            Text("설정").tag(0)
            Text("종료 대상").tag(1)
            Text("활동 기록").tag(2)
        }.labelsHidden().pickerStyle(.segmented).frame(maxWidth: .infinity)
        Group {
            switch tab {
            case 1: candidates
            case 2: events
            default: settings
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        Divider()
        HStack {
            Button {
                model.ranking = true
                model.refreshUsage()
            } label: {
                Label("메모리 사용 순위", systemImage: "chart.bar.xaxis")
            }.buttonStyle(.borderedProminent)
            Spacer()
            Button("메모리 가드 종료") { NSApp.terminate(nil) }.buttonStyle(.plain)
        }
    }

    @State private var draft: Int?
    var settings: some View {
        let current = model.policy.threshold
        let chosen = draft ?? current
        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("\(current)% 초과 시 자동 종료").font(.headline)
                Spacer()
                Toggle("자동 종료", isOn: Binding(get: { model.policy.enabled }, set: model.toggle)).labelsHidden()
            }
            HStack {
                Text("자동 종료 기준")
                Spacer()
                Picker("자동 종료 기준", selection: Binding(get: { chosen }, set: { draft = $0 })) {
                    ForEach(GuardPolicy.limits, id: \.self) { Text("\($0)%").tag($0) }
                }.labelsHidden().frame(width: 76)
                Button("저장") {
                    model.saveThreshold(chosen)
                    draft = nil
                }.buttonStyle(.borderedProminent).disabled(chosen == current)
            }
            Text(chosen != current && (model.reading?.percent ?? 0) > Double(chosen)
                 ? "현재 사용률이 선택한 기준보다 높습니다. 저장하면 즉시 종료를 요청할 수 있습니다."
                 : "기준 초과 시 AI 서버와 일반 앱에 정상 종료를 한 번 요청합니다. 서버가 다시 시작될 수 있습니다.")
                .fixedSize(horizontal: false, vertical: true).foregroundStyle(.secondary)
            Text(model.policy.recovering ? "85% 이하로 내려가면 다시 작동합니다." : "85% 이하로 회복하면 다시 작동합니다.")
                .font(.callout).foregroundStyle(model.policy.recovering ? amber : Color.secondary)
            Divider()
            HStack {
                Text("로그인 시 자동 실행")
                Spacer()
                Toggle("로그인 시 자동 실행", isOn: Binding(get: { model.login }, set: model.setLogin)).labelsHidden()
            }
            if model.loginIssue == nil {
                Text("회수 가능한 파일 캐시를 제외한 추정치입니다.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let issue = model.loginIssue {
                Button("로그인 항목 설정 열기") { SMAppService.openSystemSettingsLoginItems() }.help(issue)
            }
        }.toggleStyle(.switch).controlSize(.small)
    }

    var candidates: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("체크한 대상만 종료 요청을 받습니다.").font(.callout.weight(.medium))
            Text(model.partial ? "일부 서버 조회 실패" : "Finder와 시스템 프로세스는 항상 보호됩니다.")
                .font(.caption).foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(model.targets) { item in
                        HStack {
                            Toggle(isOn: Binding(get: { !model.excluded.contains(item.id) },
                                                 set: { model.protect(item.id, !$0) })) {
                                HStack {
                                    if let icon = item.icon {
                                        Image(nsImage: icon).resizable().frame(width: 18, height: 18)
                                    } else {
                                        Image(systemName: "server.rack").frame(width: 18).foregroundStyle(green)
                                    }
                                    Text(item.title).lineLimit(1)
                                }
                            }.toggleStyle(.checkbox)
                            Spacer()
                            Text(model.excluded.contains(item.id) ? "보호" : (item.server ? "AI 서버" : "앱"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }.padding(.trailing, 10)
            }
        }
    }

    var events: some View {
        ScrollView {
            if model.history.isEmpty {
                Text("아직 기록된 활동이 없습니다.").foregroundStyle(.secondary).padding(.top, 32)
            }
            VStack(alignment: .leading, spacing: 9) {
                ForEach(Array(model.history.enumerated()), id: \.offset) { _, event in
                    Text(event).font(.callout).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                    Divider()
                }
            }.padding(.trailing, 8)
        }
    }
}

struct UsageView: View {
    @ObservedObject var model: Monitor
    @State private var individual = false
    @State private var pending: ManualQuit?

    var body: some View {
        HStack {
            Button {
                model.ranking = false
                model.usage = nil
                model.refresh()
            } label: {
                Label("뒤로", systemImage: "chevron.left")
            }.keyboardShortcut(.leftArrow, modifiers: .command)
            Spacer()
            Text("메모리 사용 순위").font(.headline)
            Spacer()
            Button { model.refreshUsage() } label: {
                Label("새로고침", systemImage: "arrow.clockwise").labelStyle(.iconOnly)
            }.help("지금 새로고침").keyboardShortcut("r")
        }
        Picker("표시 기준", selection: $individual) {
            Text("앱별").tag(false)
            Text("프로세스별").tag(true)
        }.labelsHidden().pickerStyle(.segmented).frame(maxWidth: .infinity)
            .disabled(pending != nil)
        if let usage = model.usage {
            let rows = individual ? usage.processes : usage.groups
            if rows.isEmpty {
                Text("사용량을 읽지 못했습니다. 새로고침해 주세요.").foregroundStyle(.secondary)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 13) {
                        ForEach(rows) { row in
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(row.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                                        Spacer(minLength: 6)
                                        Text(row.amount).monospacedDigit().fontWeight(.semibold).fixedSize()
                                    }
                                    HStack(spacing: 6) {
                                        Text(row.kind).foregroundStyle(row.kind == "AI 서버" ? green : Color.secondary)
                                        Text(row.count > 1 ? "프로세스 \(row.count)개" : "PID \(String(row.id))")
                                            .foregroundStyle(.secondary)
                                        Spacer()
                                        GeometryReader { geo in
                                            Capsule().fill(Color.secondary.opacity(0.13))
                                            Capsule().fill(green).frame(width: geo.size.width * Double(row.bytes) / Double(rows[0].bytes))
                                        }.frame(width: 82, height: 5)
                                    }.font(.caption)
                                }.help(row.name)
                                if let action = usage.actions[row.id], action.permitted(excluded: model.excluded) {
                                    Button("종료") { pending = action }
                                        .controlSize(.small).buttonStyle(.bordered)
                                        .foregroundStyle(.red).fixedSize()
                                        .accessibilityLabel("\(action.title) 종료")
                                        .help("\(action.title) · PID \(String(row.id)) 종료 요청")
                                } else {
                                    Label("보호", systemImage: "lock.fill").font(.caption2)
                                        .foregroundStyle(.secondary).frame(width: 40)
                                        .help("시스템 또는 보호 대상이거나 종료 권한이 없습니다.")
                                }
                            }
                        }
                    }.padding(.trailing, 10)
                }.id(individual).disabled(pending != nil)
            }
        } else {
            Spacer()
            ProgressView("사용량 확인 중…").controlSize(.small).frame(maxWidth: .infinity)
            Spacer()
        }
        Divider()
        if let item = pending {
            VStack(alignment: .leading, spacing: 7) {
                Text("\(item.title) · PID \(String(item.who.pid))")
                    .font(.headline).lineLimit(2).truncationMode(.middle).help(item.path)
                Text(item.scope.text).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Button("취소") { pending = nil }.keyboardShortcut(.cancelAction)
                    Button("종료 요청", role: .destructive) {
                        pending = nil
                        model.quitOne(item)
                    }.buttonStyle(.borderedProminent).tint(.red)
                }
            }
        } else {
            Text(model.quitMessage ?? "3초마다 갱신 · 종료할 항목을 선택한 뒤 이름과 PID를 확인하세요. 보호된 항목은 종료할 수 없습니다.")
                .lineLimit(3).fixedSize(horizontal: false, vertical: true).font(.caption)
                .foregroundStyle(model.quitMessage == nil ? Color.secondary : Color.primary)
        }
    }
}
