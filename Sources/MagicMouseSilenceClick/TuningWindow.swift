import SwiftUI
import MagicMouseCore
#if canImport(FoundationModels)
import FoundationModels
#endif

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
    private let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
    private let bridge: MultitouchBridge

    init(bridge: MultitouchBridge) {
        self.bridge = bridge
        window.title = "탭 인식 설정 및 로그 기반 AI 최적화"
        window.isReleasedWhenClosed = false
    }

    func show() {
        if !window.isVisible {
            let controller = NSHostingController(rootView: TuningView(bridge: bridge))
            window.contentViewController = controller
            window.setContentSize(controller.view.fittingSize)
            window.center()
        }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }
}

private struct TuningView: View {
    let bridge: MultitouchBridge
    @StateObject private var model = TuningModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("이 Mac의 내 계정에 연결된 모든 Magic Mouse에 적용됩니다.").foregroundStyle(.secondary)
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 10) {
                ForEach(TapOption.allCases, id: \.self) { option in
                    GridRow {
                        Text(option.spec.title)
                        Text(option.display(model.draft[option])).monospacedDigit().gridColumnAlignment(.trailing)
                        Stepper(option.spec.title, value: Binding(
                            get: { model.draft[option] },
                            set: { model.draft[option] = $0; model.clear() }
                        ), in: option.spec.range, step: option.spec.step).labelsHidden()
                        Text("기본 \(option.display(option.spec.initial))").foregroundStyle(.secondary)
                    }
                }
            }
            Divider()
            HStack {
                Picker("목표", selection: $model.goal) {
                    ForEach(TapEvidence.Goal.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.onChange(of: model.goal) { model.clear() }
                Button(model.busy ? "분석 중…" : "로컬 AI 최적화") {
                    model.busy = true
                    model.clear()
                    Task { await model.analyze() }
                }.disabled(model.draft != model.saved)
            }
            Text("보관 기간 내 마지막 적용 이후의 로그를 집계합니다. 인식 기록만으로 실제 의도를 알 수 없어 추천이 부정확할 수 있습니다.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 5) {
                Text(model.message).fixedSize(horizontal: false, vertical: true)
                if let suggestion = model.suggestion {
                    HStack {
                        Text(suggestion.summary).bold()
                        Spacer()
                        Button("설정에 반영") {
                            model.draft[suggestion.option] = suggestion.next
                            model.clear()
                        }
                    }
                }
            }.frame(minHeight: 88, alignment: .topLeading)
            Divider()
            HStack {
                Button("기본값 복원") { model.draft = TapProfile(); model.clear() }
                Spacer()
                Button("변경 취소") { model.draft = model.saved; model.clear() }.disabled(model.draft == model.saved)
                Button("적용") {
                    TapPreferences.save(model.draft)
                    bridge.apply(model.draft)
                    model.saved = model.draft
                    model.clear()
                    model.message = "적용했습니다. 다음 추천은 지금부터 쌓이는 로그를 사용합니다."
                }.disabled(model.draft == model.saved).buttonStyle(.borderedProminent)
            }
        }
        .disabled(model.busy)
        .padding(22)
        .frame(width: 510)
        .fixedSize(horizontal: false, vertical: true)
    }

}

@MainActor
private final class TuningModel: ObservableObject {
    @Published var saved = TapPreferences.profile
    @Published var draft = TapPreferences.profile
    @Published var goal = TapEvidence.Goal.accidental
    @Published var busy = false
    @Published var message = ""
    @Published var suggestion: TapEvidence.Candidate?

    func clear() {
        suggestion = nil
        message = draft == saved ? "" : "변경 사항을 적용하거나 취소한 뒤 추천을 받을 수 있습니다."
    }

    func analyze() async {
        defer { busy = false }
        guard TouchLog.shared.isEnabled else {
            message = "메뉴에서 터치 로그 기록을 켠 뒤 다시 시도하세요."
            return
        }
        let evidence = await TouchLog.shared.evidence(profile: saved, goal: goal, since: TapPreferences.since)
        let stats = "분석 \(evidence.total)건 · 클릭 \(evidence.clicks)건 · 전송 실패 \(evidence.failedClicks)건 · 추가 차단 \(evidence.blocked)건"
        if evidence.failedClicks > 0 && goal == .missed && evidence.candidates.isEmpty {
            message = stats + "\n클릭 전송 실패는 감도 조절로 해결되지 않습니다. 로그의 clickFailed 항목을 확인하세요."
            return
        }
        let candidates = evidence.candidates
        guard !candidates.isEmpty else {
            message = stats + "\n추천에는 분석 대상 30건 이상과 같은 항목의 조절 경계 근처 기록 3건 이상이 필요합니다."
            return
        }
        let fallback = candidates.max { $0.count < $1.count }
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *), case .available = SystemLanguageModel.default.availability {
            do {
                let index = try await LocalAdvisor.choose(candidates, goal: goal, evidence: evidence)
                guard candidates.indices.contains(index - 1) else {
                    message = stats + "\nAI가 확실한 후보를 고르지 못했습니다. 현재 값을 유지하세요."
                    return
                }
                suggestion = candidates[index - 1]
                message = stats + "\nApple Intelligence 추천"
                return
            } catch {
                message = stats + "\nAI 분석 실패로 통계 추천을 표시합니다."
                suggestion = fallback
                return
            }
        }
        #endif
        message = stats + "\n이 환경에서는 Apple Intelligence를 사용할 수 없어 통계 추천을 표시합니다."
        suggestion = fallback
    }
}

#if canImport(FoundationModels)
@available(macOS 26.0, *)
private enum LocalAdvisor {
    static func choose(_ candidates: [TapEvidence.Candidate], goal: TapEvidence.Goal,
                       evidence: TapEvidence) async throws -> Int {
        let session = LanguageModelSession(model: SystemLanguageModel.default, instructions: """
        Magic Mouse 탭 인식 설정을 보수적으로 추천한다. 후보 번호 하나만 선택한다.
        경계 근처 건수는 한 단계 변경하면 해당 조건 판정이 바뀔 수 있는 접촉 수다.
        오클릭 감소 후보는 인식된 클릭, 누락 감소 후보는 해당 사유로 거부된 접촉 기준이다.
        거부는 정상일 수 있고 인식이 의도를 뜻하지 않는다. 긴 접촉은 손을 얹은 것일 수 있다.
        다른 조건으로도 거부될 수 있다. 빈도만으로 오작동을 단정하지 마라.
        반복된 근거가 있고 정상 입력에 미칠 영향이 작은 후보를 선호한다.
        오클릭 감소 시 인식된 클릭의 큰 비율을 차단할 위험이 있거나 근거가 모호하면 0을 선택한다.
        """)
        let list = candidates.enumerated().map { "\($0.offset + 1). \($0.element.summary)" }.joined(separator: "\n")
        let prompt = "목표 \(goal.rawValue), 분석 대상 \(evidence.total)건, 클릭 인식 \(evidence.clicks)건\n\(list)"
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
