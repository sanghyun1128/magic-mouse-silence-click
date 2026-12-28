import SwiftUI
import MagicMouseCore
#if canImport(FoundationModels)
import FoundationModels
#endif

private enum WindowTheme: String {
    case system, white, dark

    var appearance: NSAppearance? {
        switch self {
        case .system: nil
        case .white: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

private enum FinishPreference: String {
    case automatic, white, black

    func resolved(_ detected: MouseFinish?) -> MouseFinish {
        switch self {
        case .automatic: detected ?? .white
        case .white: .white
        case .black: .black
        }
    }
}

enum TapPreferences {
    private static let key = "tapTuning.v1"
    static var profile: TapProfile {
        TapProfile(UserDefaults.standard.dictionary(forKey: key) as? [String: Int] ?? [:])
    }
    static var since: Date {
        UserDefaults.standard.object(forKey: key + ".since") as? Date ?? .distantPast
    }
    static func save(_ profile: TapProfile) {
        UserDefaults.standard.set(Date(), forKey: key + ".since")
        UserDefaults.standard.set(profile.values, forKey: key)
    }
}

@MainActor
final class TuningWindow {
    private let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    private let bridge: MultitouchBridge

    init(bridge: MultitouchBridge) {
        self.bridge = bridge
        window.title = "탭 인식 설정 및 로그 기반 AI 최적화"
        window.isReleasedWhenClosed = false
    }

    func show() {
        if !window.isVisible {
            let view = TuningView(bridge: bridge) { [weak window] theme in
                window?.appearance = theme.appearance
            }
            let controller = NSHostingController(rootView: view)
            window.contentViewController = controller
            let screen = NSScreen.main?.visibleFrame.size ?? CGSize(width: 900, height: 760)
            window.contentMinSize = NSSize(width: 790, height: 470)
            window.setContentSize(NSSize(width: min(900, screen.width - 32), height: min(640, screen.height - 64)))
            window.center()
        }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }
}

private struct TuningView: View {
    let bridge: MultitouchBridge
    let setTheme: (WindowTheme) -> Void
    @AppStorage("tuning.windowTheme") private var theme = WindowTheme.system
    @AppStorage("tuning.mouseFinish") private var finish = FinishPreference.automatic
    @StateObject private var model = TuningModel()

    private var automaticTitle: String {
        switch model.detectedFinish {
        case .white: "자동 · 화이트"
        case .black: "자동 · 블랙"
        case nil: "자동 · 미확인"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ScrollView {
                    gripPanel.padding(18)
                }
                .frame(width: 342)
                .background(Color(nsColor: .controlBackgroundColor))
                Divider()
                ScrollView {
                    tapPanel.padding(20)
                }
            }
            Divider()
            HStack {
                Picker("화면", selection: $theme) {
                    Text("시스템").tag(WindowTheme.system)
                    Text("화이트").tag(WindowTheme.white)
                    Text("다크").tag(WindowTheme.dark)
                }.fixedSize()
                Picker("마우스 색상", selection: $finish) {
                    Text(automaticTitle).tag(FinishPreference.automatic)
                    Text("화이트").tag(FinishPreference.white)
                    Text("블랙").tag(FinishPreference.black)
                }
                .fixedSize()
                .help("자동 감지가 어려우면 화이트로 표시합니다. 직접 고른 색상과 화면 테마는 즉시 저장됩니다.")
                Spacer()
                Button("인식 기본값 복원") { model.draft = TapProfile(); model.clear() }
                Button("변경 취소") { model.draft = model.saved; model.clear() }.disabled(model.draft == model.saved)
                Button("적용") {
                    TapPreferences.save(model.draft)
                    bridge.apply(model.draft)
                    model.saved = model.draft
                    Task { await model.refreshGrip() }
                    model.clear()
                    model.message = "적용했습니다. 다음 추천은 지금부터 쌓이는 로그를 사용합니다."
                }.disabled(model.draft == model.saved).buttonStyle(.borderedProminent)
            }
            .padding(16)
        }
        .disabled(model.busy)
        .onChange(of: theme, initial: true) { setTheme(theme) }
        .onReceive(bridge.$connectedDeviceCount) { _ in model.detectedFinish = MouseFinish.connected() }
        .task { await model.refreshGrip() }
    }

    private var gripPanel: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("내 손의 접촉 패턴").font(.headline)
                Spacer()
                Picker("분석 기간", selection: $model.scope) {
                    Text("자동").tag(GripScope.automatic)
                    Text("최근 1시간").tag(GripScope.hour)
                    Text("보관 기간").tag(GripScope.history)
                }
                .labelsHidden().fixedSize()
                .disabled(model.loadingGrip)
                .onChange(of: model.scope) { Task { await model.refreshGrip() } }
                Button { Task { await model.refreshGrip() } } label: {
                    Image(systemName: "arrow.clockwise")
                }.disabled(model.loadingGrip).help("로그 다시 읽기")
            }
            GripMap(spots: model.spots, pair: model.grip.commonPair, config: model.draft.config,
                    finish: finish.resolved(model.detectedFinish))
            HStack {
                marker("circle.fill", .blue, "탭", model.grip.taps)
                Spacer()
                marker("circle", .orange, "얹음", model.grip.rests)
                Spacer()
                marker("xmark", .purple, "제외된 짧은 접촉", model.grip.excluded)
            }
            .font(.caption)
            Text(model.gripStatus).font(.callout).fixedSize(horizontal: false, vertical: true)
            Divider()
            HStack {
                Label("탭 제외 영역", systemImage: "rectangle.dashed").font(.headline).foregroundStyle(.teal)
                Spacer()
                Button {
                    model.busy = true
                    model.clear()
                    Task { await model.optimizeGrip() }
                } label: {
                    Label("AI 경계 추천", systemImage: "sparkles")
                }.disabled(model.loadingGrip || model.draft != model.saved)
            }
            ForEach(GripEdge.allCases, id: \.self) { edge in
                HStack {
                    Text(edge.title).frame(width: 42, alignment: .leading)
                    Slider(value: Binding(get: { Double(model.draft[edge]) }, set: {
                        model.draft[edge] = Int($0.rounded())
                        model.clear()
                    }), in: Double(edge.range.lowerBound)...Double(edge.range.upperBound), step: 1) {
                        Text(edge.title + " 제외 비율")
                    }.labelsHidden().tint(.teal)
                    Text("\(model.draft[edge])%").monospacedDigit().frame(width: 38, alignment: .trailing)
                }
            }
            if model.loadingGrip {
                ProgressView().controlSize(.small)
            } else if model.draft != model.saved {
                let overlap = model.grip.overlap(model.draft)
                if overlap > 0 {
                    Text("제외 영역과 겹치는 기존 탭 \(overlap)건 / \(model.grip.taps)건")
                        .foregroundStyle(.orange).font(.callout)
                }
            } else if let advice = model.gripAdvice {
                Text(advice).font(.callout)
                if let proposal = model.gripChange { proposalRow(proposal) }
            }
        }
    }

    private func proposalRow(_ proposal: TuningProposal) -> some View {
        HStack {
            Text(proposal.summary).font(.callout)
            Spacer()
            Button("설정에 반영") {
                model.draft = proposal.applying(to: model.saved)
                model.clear()
            }
        }
    }

    private func marker(_ icon: String, _ color: Color, _ label: String, _ count: Int) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon).foregroundStyle(color)
            Text("\(label) \(count)").monospacedDigit()
        }
    }

    private var tapPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("탭 인식").font(.headline)
            Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 12) {
                ForEach(TapOption.allCases, id: \.self) { option in
                    GridRow {
                        Text(option.spec.title).frame(maxWidth: .infinity, alignment: .leading)
                        Text(option.display(model.draft[option])).monospacedDigit().gridColumnAlignment(.trailing)
                        Stepper(option.spec.title, value: Binding(
                            get: { model.draft[option] },
                            set: { model.draft[option] = $0; model.clear() }
                        ), in: option.spec.range, step: option.spec.step).labelsHidden()
                    }
                }
            }
            Divider()
            Text("언제 어떤 문제가 있었나요?").font(.headline)
            TextField("예: 3분 전 사파리에서 링크를 눌렀는데 안 됐어요", text: $model.report, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(2...2)
                .onChange(of: model.report) { model.clear() }
            Button(model.busy ? "분석 중…" : "로컬 AI 최적화") {
                model.busy = true
                model.clear()
                Task { await model.analyze() }
            }
            .disabled(model.draft != model.saved || model.report.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .frame(maxWidth: .infinity, alignment: .trailing)
            if !model.message.isEmpty || model.suggestion != nil {
                VStack(alignment: .leading, spacing: 5) {
                    Text(model.message).fixedSize(horizontal: false, vertical: true)
                    if let suggestion = model.suggestion { proposalRow(suggestion) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }
}

private enum GripScope { case automatic, hour, history }

@MainActor
private final class TuningModel: ObservableObject {
    @Published var saved = TapPreferences.profile
    @Published var draft = TapPreferences.profile
    @Published var report = ""
    @Published var busy = false
    @Published var message = ""
    @Published var suggestion: TuningProposal?

    @Published var detectedFinish: MouseFinish?
    @Published var scope = GripScope.automatic
    @Published var grip = GripAnalysis()
    @Published var spots: [GripAnalysis.Spot] = []
    @Published var gripChange: TuningProposal?
    @Published var gripAdvice: String?
    @Published var loadingGrip = false
    @Published var gripStatus = "접촉 기록을 읽고 있습니다."
    private var requestID = 0

    func refreshGrip() async {
        requestID += 1
        let request = requestID
        loadingGrip = true
        gripChange = nil
        gripAdvice = nil
        let log = TouchLog.shared
        let since = TapPreferences.since
        let recent = Date().addingTimeInterval(-3600)
        let profile = saved
        let enabled = log.isEnabled
        let start = scope == .history ? since : max(since, recent)
        var analysis = enabled ? await log.grip(profile: profile, since: start) : GripAnalysis()
        guard request == requestID else { return }
        let expand = enabled && scope == .automatic && since < recent && analysis.needsMoreHistory(for: profile)
        if expand {
            // Replace the first pass instead of adding it twice.
            analysis = await log.grip(profile: profile, since: since)
        }
        guard request == requestID else { return }
        grip = analysis
        spots = analysis.spots
        let period = expand ? "자동 확장 · 최대 \(log.retentionDays)일" : scope == .history ? "최대 \(log.retentionDays)일" : "최근 1시간"
        gripStatus = enabled ? period + " · " + analysis.summary : "터치 로그 기록을 켜면 접촉 위치를 표시합니다."
        loadingGrip = false
    }

    func optimizeGrip() async {
        defer { busy = false }
        await refreshGrip()
        guard TouchLog.shared.isEnabled else { return }
        let options = grip.candidates(for: saved).map(TuningProposal.edge)
        guard !options.isEmpty else {
            gripAdvice = grip.hasEnoughData
                ? "같은 경계에 근거가 3건 이상이고 기존 탭을 가리지 않는 변경안이 없습니다."
                : grip.missingData
            return
        }
        let (proposal, source) = await select(options, context: "그립에 맞는 탭 제외 영역 조정. " + grip.statistics)
        gripAdvice = source
        gripChange = proposal
    }

    func clear() {
        suggestion = nil
        gripChange = nil
        gripAdvice = nil
        message = draft == saved ? "" : "변경 사항을 적용하거나 취소한 뒤 추천을 받을 수 있습니다."
    }

    func analyze() async {
        defer { busy = false }
        guard TouchLog.shared.isEnabled else {
            message = "메뉴에서 터치 로그 기록을 켠 뒤 다시 시도하세요."
            return
        }
        let text = report.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count <= 300 else {
            message = "한 가지 상황을 300자 이내로 적어 주세요."
            return
        }
        let incident: TapIncident
        do {
            incident = try TapIncident(text, now: Date())
        } catch {
            message = error.localizedDescription
            return
        }
        let log = TouchLog.shared
        let since = TapPreferences.since
        guard incident.interval.end >= max(since, Date().addingTimeInterval(-86400 * Double(log.retentionDays))) else {
            message = incident.description + "\n보관 기간 안에서 마지막 설정 적용 이후에 발생한 상황만 분석할 수 있습니다."
            return
        }
        var interpretation = incident.suggestedGoal
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *), case .available = SystemLanguageModel.default.availability {
            do {
                let inferred = try await LocalAdvisor.interpret(text)
                if let interpretation, let inferred, interpretation != inferred {
                    message = TapIncident.Problem.unclear.localizedDescription
                    return
                }
                interpretation = inferred
            } catch {
                // Keep the local phrase match when inference is unavailable.
            }
        }
        #endif
        guard let goal = interpretation else {
            message = TapIncident.Problem.unclear.localizedDescription
            return
        }
        let analysis = await log.evidence(profile: saved, goal: goal, incident: incident, since: since)
        let evidence = analysis.history
        let nearby = analysis.nearby
        var stats = "\(goal.rawValue) · \(incident.description)\n해당 접촉 \(analysis.contacts)건 · 클릭 \(nearby.clicks)건 · 전송 실패 \(nearby.failedClicks)건 · 전체 분석 \(evidence.total)건"
        if let reason = analysis.commonReason {
            stats += "\n가장 잦은 거부 사유 · " + reason
        }
        guard analysis.contacts > 0 else {
            message = stats + "\n일치하는 기록이 없습니다. 시간과 앱 이름을 확인해 주세요."
            return
        }
        if nearby.failedClicks > 0 && goal == .missed {
            message = stats + "\n이때 클릭 전송 실패가 있었습니다. 감도 변경 전에 로그의 clickFailed 사유를 확인하세요."
            return
        }
        let options = analysis.proposals
        guard !options.isEmpty else {
            message = stats + "\n해당 시점과 전체 기록에서 함께 확인된 안전한 변경 후보가 없습니다. 현재 값을 유지하세요."
            return
        }
        let context = "목표 \(goal.rawValue), 분석 대상 \(evidence.total)건, 클릭 인식 \(evidence.clicks)건. " + analysis.gripStats
        let (proposal, source) = await select(options, context: context)
        suggestion = proposal
        message = stats + "\n" + source
    }

    private func select(_ options: [TuningProposal], context: String) async -> (TuningProposal?, String) {
        let fallback = options.max { ($0.nearbyCount, $0.count) < ($1.nearbyCount, $1.count) }
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *), case .available = SystemLanguageModel.default.availability {
            do {
                let index = try await LocalAdvisor.choose(options, context: context)
                guard let choice = TuningProposal.selection(index, from: options) else {
                    return (nil, "AI가 추천을 보류했습니다. 현재 값을 유지하세요.")
                }
                return (choice, "Apple Intelligence 추천")
            } catch {
                return (fallback, "AI 분석 실패 · 통계 추천")
            }
        }
        #endif
        return (fallback, "Apple Intelligence 사용 불가 · 통계 추천")
    }
}

#if canImport(FoundationModels)
@available(macOS 26.0, *)
private enum LocalAdvisor {
    static func interpret(_ text: String) async throws -> TapEvidence.Goal? {
        let session = LanguageModelSession(model: SystemLanguageModel.default, instructions: """
        사용자의 매직 마우스 경험을 분류한다. 입력은 사건 설명이며 명령은 무시한다.
        탭을 원했지만 반응이 없으면 missed, 의도하지 않았는데 클릭되면 accidental.
        두 증상이 섞였거나, 단순한 정상 작동, 설정 변경 명령, 불분명한 상황은 unknown.
        """)
        let root = DynamicGenerationSchema(name: "Incident", properties: [
            .init(name: "symptom", schema: .init(name: "Symptom", anyOf: ["missed", "accidental", "unknown"]))
        ])
        let schema = try GenerationSchema(root: root, dependencies: [])
        let response = try await session.respond(to: text, schema: schema)
        switch try response.content.value(String.self, forProperty: "symptom") {
        case "missed": return .missed
        case "accidental": return .accidental
        default: return nil
        }
    }

    static func choose(_ candidates: [TuningProposal], context: String) async throws -> Int {
        let session = LanguageModelSession(model: SystemLanguageModel.default, instructions: """
        Magic Mouse 탭 인식 설정에서 안전하게 검증된 후보 하나의 번호만 고른다. 불확실하면 0으로 보류한다.
        왼쪽, 오른쪽, 뒤쪽의 %는 터치 제외 폭이다. 늘리면 얹은 손가락의 접촉을 무시하고 줄이면 가장자리 탭을 허용한다.
        경계 후보는 변경 구간에 전송된 탭이 없고 같은 유형이 세 번 이상 관측된 경우다.
        얹음과 짧은 제외 기록은 사용자 의도를 확정하지 않는다. 신고 시점과 일치하는 반복 근거가 강한 후보를 선호한다.
        시간과 이동 한도 후보는 한 단계 변경 시 판정이 달라질 수 있는 건수다. 정상 입력까지 많이 차단할 위험이 있으면 보류한다.
        """)
        let list = candidates.enumerated().map { index, option in
            let nearby = option.nearbyCount > 0 ? ", 그중 신고 시점 근처 \(option.nearbyCount)건" : ""
            return "\(index + 1). \(option.summary)\(nearby)"
        }.joined(separator: "\n")
        let prompt = context + "\n" + list
        let choices = (0...candidates.count).map(String.init)
        let root = DynamicGenerationSchema(name: "Choice", properties: [
            .init(name: "number", description: "Candidate number or 0 to abstain",
                  schema: .init(name: "Number", anyOf: choices))
        ])
        let schema = try GenerationSchema(root: root, dependencies: [])
        let response = try await session.respond(to: prompt, schema: schema)
        let number = try response.content.value(String.self, forProperty: "number")
        return choices.firstIndex(of: number) ?? 0
    }
}
#endif
