import AppKit
import HeyCodexKit

/// A small, local-only three-recording enrollment flow. It intentionally stops
/// the listener while the recorder owns the microphone, then hands the tuned
/// keyword lines back to AppController before listening resumes.
@MainActor
final class WakePhraseEnrollmentWindowController: NSWindowController, NSWindowDelegate, NSTextFieldDelegate {
    private let controller: AppController
    private let finished: () -> Void
    private let phraseField: NSTextField
    private let progress = NSTextField(labelWithString: "")
    private let detail = NSTextField(wrappingLabelWithString: "")
    /// Real, honest activity feedback: spins whenever work is happening off the
    /// main thread (the fitness check, tuning) so a multi-second stage never
    /// reads as a hang. Indeterminate only - there is no percentage to compute
    /// for either stage, so this never fakes one.
    private let spinner = NSProgressIndicator()
    private let startButton = NSButton(title: "세 번 말해서 등록하기", target: nil, action: nil)
    private var recorder: EnrollmentRecorder?
    private var samples: [WakeEnrollment.Sample] = []
    private var didFinish = false
    /// Whether the wake listener was running when enrollment began, so it can
    /// be put back exactly as it was.
    private var resumeListening = false
    private var presetPicker: NSPopUpButton?
    private var didSucceed = false
    /// Whether the user has already been warned that this phrase looks unlikely to
    /// work and chose to record it anyway.
    private var acknowledgedRisk = false
    /// The fitness check's last verdict for the phrase being recorded, so a failed
    /// enrollment can tell an unspottable phrase apart from a mic or delivery
    /// problem. Defaults to `.good` when the check never ran (no models directory).
    private var lastFitnessVerdict: WakePhraseFitness.Verdict = .good
    private let titleLabel = NSTextField(labelWithString: "나만의 호출어를 정해 보세요")

    init(controller: AppController, initialPhrase: String, finished: @escaping () -> Void) {
        self.controller = controller
        self.finished = finished
        phraseField = NSTextField(string: initialPhrase)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 310),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "호출어 등록"
        window.center()
        super.init(window: window)
        window.delegate = self
        buildView()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func buildView() {
        guard let window else { return }
        let root = NSStackView()
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 14
        root.edgeInsets = NSEdgeInsets(top: 26, left: 28, bottom: 26, right: 28)
        window.contentView = root

        titleLabel.font = .systemFont(ofSize: 19, weight: .semibold)
        root.addArrangedSubview(titleLabel)
        root.addArrangedSubview(NSTextField(wrappingLabelWithString: "영어 호출어를 입력한 뒤 세 번 말해 주세요. 등록에 쓰는 녹음은 이 Mac에서 처리하고 이후 삭제합니다."))
        let presets = NSPopUpButton(frame: .zero, pullsDown: false)
        presets.addItems(withTitles: WakePhrase.presets)
        presets.addItem(withTitle: "직접 입력…")
        let current = phraseField.stringValue
        presets.selectItem(withTitle: WakePhrase.presets.contains(current) ? current : "직접 입력…")
        presets.target = self
        presets.action = #selector(choosePreset(_:))
        self.presetPicker = presets
        phraseField.widthAnchor.constraint(equalToConstant: 240).isActive = true
        let phraseRow = NSStackView(views: [phraseField, presets])
        phraseRow.orientation = .horizontal
        phraseRow.spacing = 10
        root.addArrangedSubview(phraseRow)
        detail.textColor = .secondaryLabelColor
        detail.stringValue = "“Hey Jarvis”, “Wake Up Codex”처럼 짧은 영어 문구가 좋습니다. 한 단어보다 두세 단어가 오작동을 줄이는 데 좋습니다."
        detail.maximumNumberOfLines = 0
        root.addArrangedSubview(detail)
        progress.font = .systemFont(ofSize: 14, weight: .medium)
        progress.maximumNumberOfLines = 0
        progress.preferredMaxLayoutWidth = 400
        progress.lineBreakMode = .byWordWrapping
        progress.widthAnchor.constraint(equalToConstant: 400).isActive = true
        progress.stringValue = "준비되면 시작하세요"
        spinner.style = .spinning
        spinner.isIndeterminate = true
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        let progressRow = NSStackView(views: [progress, spinner])
        progressRow.orientation = .horizontal
        progressRow.alignment = .firstBaseline
        progressRow.spacing = 8
        root.addArrangedSubview(progressRow)
        startButton.target = self
        startButton.action = #selector(start)
        // Default button: macOS tints it with the accent colour and binds Return.
        // This is the window's only real action, so it should always read as such.
        startButton.keyEquivalent = "\r"
        phraseField.delegate = self
        let buttons = NSStackView(views: [startButton])
        buttons.orientation = .horizontal
        buttons.spacing = 10
        if controller.hasEnrolledWakePhrase {
            let reset = NSButton(title: "기본 호출어 “Hey Codex”로 돌아가기", target: self, action: #selector(resetToDefault))
            reset.bezelStyle = .rounded
            buttons.addArrangedSubview(reset)
        }
        root.addArrangedSubview(buttons)
        refreshPendingState()
    }

    /// Suggestions only fill the field - every phrase, preset or not, still has
    /// to be recorded. The keyword comes from this user's voice, so there is no
    /// such thing as a preset that skips enrollment.
    @objc private func choosePreset(_ sender: NSPopUpButton) {
        guard let title = sender.titleOfSelectedItem, title != "직접 입력…" else { return }
        phraseField.stringValue = title
        refreshPendingState()
    }

    func controlTextDidChange(_ obj: Notification) { refreshPendingState() }

    /// Picking a suggestion changes nothing on its own - the phrase only becomes
    /// real after it is recorded. Say so the moment the field diverges from the
    /// phrase that is actually active, so nobody closes the window believing
    /// they switched.
    private func refreshPendingState() {
        let typed = phraseField.stringValue.trimmingCharacters(in: .whitespaces)
        let active = controller.settings.wakePhrase
        let pending = !typed.isEmpty
            && typed.compare(active, options: .caseInsensitive) != .orderedSame
        // A button that says Record must record. Finishing an enrollment, or
        // resetting to the bundled phrase, repoints this button at "완료"; typing
        // or picking a phrase afterwards has to point it back, or the window just
        // closes when you ask it to record.
        startButton.target = self
        startButton.action = #selector(start)
        acknowledgedRisk = false
        didSucceed = false
        startButton.title = pending ? "“\(typed)” 세 번 말하기" : "세 번 말해서 등록하기"
        progress.textColor = pending ? .controlAccentColor : .labelColor
        progress.stringValue = pending
            ? "“\(typed)”는 아직 적용되지 않았습니다. 세 번 말해 등록해 주세요."
            : "준비되면 시작하세요"
    }

    @objc private func start() {
        guard let phrase = WakePhrase.normalize(phraseField.stringValue) else {
            progress.stringValue = "1~5개 영어 단어로, 48자 이내로 입력하세요."
            return
        }
        if !WakePhrase.isRecommended(phrase) {
            detail.stringValue = "한 단어는 잘못 반응하기 쉽습니다. 두세 단어를 권장하지만 그대로 진행할 수도 있습니다."
        }
        phraseField.isEnabled = false
        startButton.isEnabled = false
        samples.removeAll()
        checkFitness(of: phrase)
    }

    /// Start/stop the spinner together with the busy state it represents, so
    /// there is exactly one place that can leave it spinning forever by mistake.
    private func setBusy(_ busy: Bool) {
        if busy { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
    }

    /// Try the phrase before asking anyone to say it three times, and say what
    /// happened, but never refuse.
    ///
    /// The check speaks the phrase with `say` and tests the real keyword, which
    /// catches phrases like "Hey Xena" that no amount of recording will fix. It is a
    /// synthesized voice though, not this user's: it says "hey chatgpt" in a way the
    /// model hears as "HEY CHAT GP", losing the final letter, so it condemns a
    /// perfectly sayable phrase. Its verdict is therefore a warning, and the three
    /// real recordings decide.
    private func checkFitness(of phrase: String) {
        guard let models = controller.modelsDirectory else {
            lastFitnessVerdict = .good
            beginRecording()
            return
        }
        let kwsModel = models.appendingPathComponent("sherpa-onnx-kws-zipformer-gigaspeech-3.3M-2024-01-01")
        progress.textColor = .secondaryLabelColor
        // The negatives this check screens against are cached on disk after the
        // first run ever (see SynthesizedSpeech), so only the genuinely slow
        // first run gets told it is slow - every run after is honestly quick.
        progress.stringValue = SynthesizedSpeech.negativesCached
            ? "호출어 확인 중…"
            : "준비 중입니다. 잠시 기다려 주세요…"
        setBusy(true)

        Task.detached { [weak self] in
            let cache = WakeEngineCache(modelDir: kwsModel)
            let verdict = WakePhraseFitness.check(
                tokens: KeywordTokenizer.tokenize(phrase, modelDir: kwsModel) ?? "",
                spoken: SynthesizedSpeech.samples(of: phrase),
                negatives: SynthesizedSpeech.falseAlarmClips(),
                thresholds: KeywordTuning.fitnessCheckThresholds,
                fires: { line, threshold, audio in cache.fires(line, threshold: threshold, audio: audio) })
            await MainActor.run {
                guard let self else { return }
                self.setBusy(false)
                self.lastFitnessVerdict = verdict
                switch verdict {
                case .good:
                    self.beginRecording()
                case .cannotSpot:
                    // Name the real cause when there is one:
                    // this model has no way to spell a word starting with X or Z.
                    // Still just a warning - record it and see, and a shorter
                    // spelling of the same phrase may work even when the full
                    // phrase does not.
                    let reason = WakePhraseFitness.startsWithUnspellableLetter(phrase)
                        ? " 이 모델은 X나 Z로 시작하는 단어를 처리하기 어렵습니다."
                        : ""
                    self.warn("사전 테스트에서 “\(phrase)”를 감지하지 못했습니다.\(reason) 실제 목소리는 감지할 수도 있으니 녹음해서 확인해 보세요.")
                case .tooCommon:
                    self.warn("“\(phrase)”는 일상 대화와 비슷해 평소 말할 때 음성 모드가 열릴 수 있습니다.")
                }
            }
        }
    }

    /// Warn once, then get out of the way: pressing the button again records.
    private func warn(_ message: String) {
        guard !acknowledgedRisk else { beginRecording(); return }
        acknowledgedRisk = true
        progress.attributedStringValue = hint(message + " 또는 ‘그래도 등록하기’를 누르세요.",
                                              bold: ["그래도 등록하기"], color: .systemOrange)
        phraseField.isEnabled = true
        startButton.isEnabled = true
        startButton.title = "그래도 등록하기"
    }

    private func beginRecording() {
        // The wake listener and the enrollment recorder cannot both own the
        // microphone. Stop listening for the duration and restore it after.
        resumeListening = controller.isListening
        controller.stopListening()
        recordNext()
    }

    /// Builds hint text with named buttons set in bold, so the reader can tell
    /// an instruction from the button name it refers to. Same pattern as
    /// `SetupWindowController.hint(_:bold:)`, with a color parameter added
    /// since this window's progress label changes color per state (warning,
    /// success, error) and an attributed string carries its own color per run,
    /// so setting `.textColor` afterward would not touch it.
    private func hint(_ text: String, bold: [String], color: NSColor) -> NSAttributedString {
        let attributed = NSMutableAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 14, weight: .medium),
            .foregroundColor: color,
        ])
        for phrase in bold {
            var range = (text as NSString).range(of: phrase)
            while range.location != NSNotFound {
                attributed.addAttribute(.font,
                                        value: NSFont.systemFont(ofSize: 14, weight: .bold),
                                        range: range)
                let next = NSRange(location: range.location + range.length,
                                   length: (text as NSString).length - range.location - range.length)
                range = (text as NSString).range(of: phrase, options: [], range: next)
            }
        }
        return attributed
    }

    private func recordNext() {
        guard samples.count < 3 else { finishEnrollment(); return }
        guard let models = controller.modelsDirectory else {
            progress.stringValue = "음성 감지 모델이 없습니다. 이 창을 닫고 Hey Codex를 다시 설치해 주세요."
            return
        }
        let kwsModel = models.appendingPathComponent("sherpa-onnx-kws-zipformer-gigaspeech-3.3M-2024-01-01")
        // Prompt only once capture is running. Announcing "say it now" before the
        // first buffer has arrived invites the user to speak into a microphone
        // that is not listening yet, which reads as a failed capture and makes
        // them repeat themselves.
        progress.textColor = .secondaryLabelColor
        progress.stringValue = "마이크 준비 중…"
        let kind: WakeEnrollment.Sample.Kind = samples.count < 2 ? .isolated : .natural
        let recorder = EnrollmentRecorder(endpointSilenceMs: controller.settings.endpointSilenceMs)
        self.recorder = recorder
        do {
            try recorder.record(
                onSpeechStart: { [weak self] in
                    Task { @MainActor in self?.progress.stringValue = "듣는 중…" }
                },
                onClip: { [weak self] clip in
                    Task { @MainActor in self?.accept(clip, kind: kind, models: kwsModel) }
                })
            let index = samples.count + 1
            let phrase = phraseField.stringValue
            // Short settle for the first buffers to arrive before prompting.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                guard let self, self.recorder === recorder else { return }
                self.progress.textColor = .labelColor
                self.progress.stringValue = "3회 중 \(index)번째입니다. 지금 “\(phrase)”라고 말하세요"
            }
        } catch {
            progress.textColor = .systemRed
            progress.stringValue = "마이크를 사용할 수 없습니다: \(error.localizedDescription)"
            startButton.isEnabled = true
        }
    }

    private func accept(_ clip: [Float], kind: WakeEnrollment.Sample.Kind, models: URL) {
        recorder?.stop()
        recorder = nil
        progress.stringValue = "방금 녹음을 확인하는 중…"
        Task.detached { [weak self] in
            let tokens = KwsDebug.decodeTokens(modelDir: models, samples: clip).tokens
            let usable = WakeEnrollment.isPlausibleWake(tokens: tokens)
            await MainActor.run {
                guard let self else { return }
                if usable {
                    self.samples.append(.init(audio: clip, kind: kind))
                    self.progress.stringValue = "확인했습니다. 3회 중 \(self.samples.count)회 녹음 완료"
                } else {
                    self.progress.textColor = .systemOrange
                    self.progress.stringValue = "잘 듣지 못했습니다. 평소 속도로 호출어를 말한 뒤 잠시 멈춰 주세요."
                }
            }
            try? await Task.sleep(for: .milliseconds(500))
            await MainActor.run { self?.recordNext() }
        }
    }

    private func finishEnrollment() {
        guard let models = controller.modelsDirectory else { return }
        let kwsModel = models.appendingPathComponent("sherpa-onnx-kws-zipformer-gigaspeech-3.3M-2024-01-01")
        let phrase = phraseField.stringValue

        progress.textColor = .labelColor
        progress.stringValue = SynthesizedSpeech.negativesCached
            ? "목소리에 맞게 조정하는 중…"
            : "준비 중입니다. 잠시 기다려 주세요…"
        setBusy(true)
        let captured = samples.map(\.audio)

        Task.detached { [weak self] in
            // One engine per (line, threshold), reused across every clip tested
            // against it, instead of a fresh engine per clip - see
            // WakeEngineCache for the measurement and the reuse-safety check.
            let cache = WakeEngineCache(modelDir: kwsModel)
            let calibration = WakeCalibration(fires: { line, threshold, audio in
                cache.fires(line, threshold: threshold, audio: audio)
            })
            let tokenize: (String) -> String? = { KeywordTokenizer.tokenize($0, modelDir: kwsModel) }
            // Screened once, against every candidate: MANDATORY SAFETY per
            // Nothing gets armed without first proving it
            // stays quiet on ordinary speech.
            let negatives = SynthesizedSpeech.falseAlarmClips()
            let search = WakeCandidateSearch.search(
                phrase: phrase, samples: captured, negatives: negatives, tokenize: tokenize,
                calibration: calibration,
                onCandidate: { candidate in
                    Task { @MainActor [weak self] in
                        self?.progress.stringValue = "“\(candidate)” 감지 조정 중…"
                    }
                })

            // Diagnostics always have *something* to report against, even when no
            // candidate became usable: the phrase's own spelling if it tokenizes,
            // otherwise the first candidate that does. Without this, a rejected
            // enrollment of an unspellable phrase leaves no trail to explain it.
            let candidatePhrases = WakeCandidateSearch.candidatePhrases(for: phrase)
            let diagnosticTokens = search?.candidate.tokens
                ?? tokenize(phrase)
                ?? candidatePhrases.lazy.compactMap(tokenize).first
                ?? ""
            EnrollmentDiagnostics.saveAudioIfEnabled(captured)
            // Diagnosed fire count for the failure message: how well the best
            // reported spelling actually did against these takes, not a bare
            // hardcoded zero. `search` being nil does not mean nothing ever
            // fired - it means nothing fired ENOUGH (isUsable) or safely
            // (the false-alarm screen); this is still worth telling apart
            // from a phrase this model cannot spell at all.
            var failedFiredCount = 0
            if search == nil, !diagnosticTokens.isEmpty {
                let grid = EnrollmentDiagnostics.grid(
                    lines: [diagnosticTokens],
                    thresholds: KeywordTuning.calibrationThresholds,
                    samples: captured,
                    fires: { line, threshold, audio in
                        calibration.fires(WakeCalibration.keywordLine(tokens: line, threshold: threshold),
                                          threshold, audio)
                    })
                let failed = calibration.calibrate(tokens: diagnosticTokens, samples: captured)
                failedFiredCount = failed.firedCount
                EnrollmentDiagnostics.record(phrase: phrase, tokens: diagnosticTokens,
                                             sampleCounts: captured.map(\.count), grid: grid,
                                             result: failed)
            } else if let search {
                EnrollmentDiagnostics.record(phrase: phrase, tokens: search.candidate.tokens,
                                             sampleCounts: captured.map(\.count), grid: "",
                                             result: search.calibration)
            }

            await MainActor.run {
                guard let self else { return }
                self.setBusy(false)
                guard let search else {
                    self.progress.textColor = .systemOrange
                    self.progress.stringValue = diagnosticTokens.isEmpty
                        ? "이 모델은 해당 호출어를 처리할 수 없습니다. 다른 영어 단어를 선택하세요."
                        : self.failureMessage(firedCount: failedFiredCount)
                    self.phraseField.isEnabled = true
                    self.startButton.isEnabled = true
                    self.restoreListening()
                    return
                }
                do {
                    try self.controller.completeEnrollment(phrase: phrase,
                                                          keywordLines: [search.calibration.keywordLine],
                                                          threshold: search.calibration.threshold)
                    self.showSuccess(phrase: phrase, candidate: search.candidate, result: search.calibration)
                } catch {
                    self.progress.textColor = .systemOrange
                    self.progress.stringValue = error.localizedDescription
                    self.phraseField.isEnabled = true
                    self.startButton.isEnabled = true
                    self.restoreListening()
                }
            }
        }
    }

    /// None of the three takes fired. Say why in a way that points at the right
    /// fix: the fitness check already told us, moments earlier, whether this
    /// phrase can be spotted at all. If it cannot, no amount of re-recording or
    /// microphone fiddling will change that. If it can, the recordings themselves
    /// are the likely problem, and mic and delivery advice are fair.
    private func failureMessage(firedCount: Int) -> String {
        guard firedCount == 0 else {
            return "녹음 3개 중 \(firedCount)개만 감지했습니다.\n매번 같은 방식으로 말하며 다시 등록해 주세요."
        }
        if lastFitnessVerdict == .cannotSpot {
            return "마이크보다 호출어 자체를 감지하기 어려운 것으로 보입니다.\n다른 영어 호출어로 시도해 주세요."
        }
        return "녹음 3개를 모두 감지하지 못했습니다.\n마이크를 확인한 뒤 다시 시도해 주세요."
    }

    /// Confirmation belongs in this window. An NSAlert here was the only modal in
    /// the whole app, and it read as something having gone wrong.
    ///
    /// MANDATORY HONESTY: when the armed spelling is not
    /// the phrase the user typed, they are told plainly what the app is
    /// actually listening for. Never a silent substitution.
    private func showSuccess(phrase: String, candidate: WakeCandidateSearch.Candidate,
                             result: WakeCalibration.Result) {
        didSucceed = true
        titleLabel.stringValue = "호출어가 “\(phrase)”로 설정되었습니다"
        var lines = ["이제 “\(phrase)”라고 말해 ChatGPT 음성 모드가 열리는지 확인하세요."]
        if !candidate.isFullPhrase {
            lines.append("감지 정확도를 위해 전체 호출어 중 “\(candidate.phrase)” 부분을 사용합니다. 이 부분을 또렷하게 말해 주세요.")
        }
        if !result.allFired {
            lines.append("3회 중 2회 감지에 성공했습니다. 사용할 수 있지만 잘 반응하지 않으면 다시 등록해 주세요.")
        }
        if result.isMarginal {
            lines.append("높은 민감도가 필요해 잘못 반응할 수 있습니다. 조금 더 길거나 구별하기 쉬운 호출어를 권장합니다.")
        }
        detail.stringValue = lines.joined(separator: "\n\n")
        progress.textColor = .systemGreen
        progress.stringValue = "저장했습니다. 호출어 감지 중입니다."
        phraseField.isEnabled = false
        startButton.title = "완료"
        startButton.isEnabled = true
        startButton.target = self
        startButton.action = #selector(closeAfterSuccess)
        presetPicker?.isEnabled = false
        restoreListening()
    }

    @objc private func closeAfterSuccess() { complete() }

    @objc private func resetToDefault() {
        do {
            try controller.resetWakePhraseToDefault()
            phraseField.stringValue = "Hey Codex"
            titleLabel.stringValue = "기본 호출어 “Hey Codex”로 돌아왔습니다"
            detail.stringValue = "등록한 호출어를 삭제하고 기본 호출어 “Hey Codex” 감지를 다시 시작했습니다."
            progress.textColor = .systemGreen
            progress.stringValue = "저장했습니다."
            didSucceed = true
            startButton.title = "완료"
            startButton.target = self
            startButton.action = #selector(closeAfterSuccess)
            startButton.isEnabled = true
        } catch {
            progress.stringValue = error.localizedDescription
        }
    }

    private func complete() {
        guard !didFinish else { return }
        didFinish = true
        recorder?.stop()
        restoreListening()
        close()
        finished()
    }

    /// Enrollment took the microphone away from the listener; give it back
    /// whether the user finished, cancelled, or closed the window.
    private func restoreListening() {
        guard resumeListening, !controller.isListening else { return }
        resumeListening = false
        controller.startListening()
    }

    func windowWillClose(_ notification: Notification) {
        guard !didFinish else { return }
        didFinish = true
        recorder?.stop()
        restoreListening()
        finished()
    }
}
