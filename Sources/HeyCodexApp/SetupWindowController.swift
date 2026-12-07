import AppKit
import HeyCodexKit

/// The setup flow: three pages, in the order a first-time user needs them.
///
/// 1. What this is, and why an always-listening app is safe. This is the page
///    that earns the microphone permission, and a menu could not carry it.
/// 2. Both permissions together, each with live state, so progress is visible
///    and a revoked permission is obvious later.
/// 3. One real test, which also proves the hotkey matches ChatGPT, then where
///    the app lives from now on.
///
/// Reopenable from the menu on purpose. Permissions get revoked and hotkeys get
/// changed, and "open setup and look at the ticks" is a better answer to a
/// broken install than a support thread.
///
/// The window floats: Hey Codex has no Dock icon, so a normal window disappears
/// behind whatever the user was doing the moment a permission dialog takes focus,
/// with no way back to it.
@MainActor
final class SetupWindowController: NSWindowController, NSWindowDelegate {
    enum Page: Int { case welcome, permissions, test }

    private let controller: AppController
    private let finished: () -> Void
    private var page: Page = .welcome
    private var poll: Timer?

    private let heading = NSTextField(labelWithString: "")
    private let body = NSTextField(wrappingLabelWithString: "")
    private let detail = NSTextField(wrappingLabelWithString: "")
    private let primary = NSButton(title: "", target: nil, action: nil)
    private let secondary = NSButton(title: "", target: nil, action: nil)
    private let progressLabel = NSTextField(labelWithString: "")

    /// Permission rows, built once and updated in place so the ticks can change
    /// while the user is looking at them.
    private let micRow = PermissionRow(title: "마이크",
                                       reason: "호출어를 듣기 위해 필요합니다. 음성은 이 Mac에서만 처리합니다.")
    private let axRow = PermissionRow(title: "앱 제어 권한",
                                      reason: "ChatGPT 음성 모드 단축키를 대신 누르기 위해 필요합니다.")
    private let permissionsStack = NSStackView()
    /// The escape hatch. Granting Accessibility by adding the app in System
    /// Settings, rather than through the app's own prompt, does not always reach
    /// a process that is already running: `AXIsProcessTrusted` keeps saying no,
    /// so the automatic post-grant relaunch never triggers and setup has no way
    /// forward. A restart the user can press does not depend on macOS
    /// volunteering anything.
    private let restartButton = NSButton(title: "이미 허용했나요? Hey Codex 다시 실행",
                                        target: nil, action: nil)

    /// The hotkey editor lives on the test page. Telling people to change
    /// ChatGPT to suit us is backwards: plenty already have a Voice hotkey they
    /// like, and Hey Codex is the side that should adapt.
    private let hotkeyStack = NSStackView()
    private let control = NSButton(checkboxWithTitle: "Control", target: nil, action: nil)
    private let option = NSButton(checkboxWithTitle: "Option", target: nil, action: nil)
    private let command = NSButton(checkboxWithTitle: "Command", target: nil, action: nil)
    private let keyField = NSTextField(string: "V")

    /// The page a fresh window should open on. Reopening a finished setup from
    /// the menu must not march the user through the welcome text again.
    static func startingPage(for controller: AppController) -> Page {
        controller.setupState.isComplete ? .test : .welcome
    }

    init(controller: AppController, startAt page: Page = .welcome, finished: @escaping () -> Void) {
        self.controller = controller
        self.finished = finished
        self.page = page
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 400),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Hey Codex 초기 설정"
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.center()
        super.init(window: window)
        window.delegate = self
        buildView()
        render()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func present() {
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        startPolling()
    }

    // MARK: - Layout

    private func buildView() {
        guard let window else { return }
        let root = NSStackView()
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 14
        root.edgeInsets = NSEdgeInsets(top: 28, left: 30, bottom: 26, right: 30)

        progressLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        progressLabel.textColor = .secondaryLabelColor
        root.addArrangedSubview(progressLabel)

        heading.font = .systemFont(ofSize: 22, weight: .bold)
        heading.textColor = .labelColor
        root.addArrangedSubview(heading)

        body.font = .systemFont(ofSize: 13)
        body.textColor = .labelColor
        body.preferredMaxLayoutWidth = 490
        body.maximumNumberOfLines = 0
        root.addArrangedSubview(body)

        permissionsStack.orientation = .vertical
        permissionsStack.alignment = .leading
        permissionsStack.spacing = 12
        permissionsStack.addArrangedSubview(micRow.view)
        permissionsStack.addArrangedSubview(axRow.view)
        restartButton.bezelStyle = .rounded
        restartButton.target = self
        restartButton.action = #selector(restartToPickUpPermissions)
        permissionsStack.addArrangedSubview(restartButton)
        micRow.onAction = { [weak self] in self?.grantMicrophone() }
        axRow.onAction = { [weak self] in
            guard let self else { return }
            if self.controller.accessibilityGrantIsStale {
                self.controller.openVoiceShortcutSettings()
            } else {
                self.grantAccessibility()
            }
        }
        root.addArrangedSubview(permissionsStack)

        let keyLabel = NSTextField(labelWithString: "키")
        keyLabel.font = .systemFont(ofSize: 13)
        keyField.alignment = .center
        keyField.widthAnchor.constraint(equalToConstant: 40).isActive = true
        hotkeyStack.orientation = .horizontal
        hotkeyStack.spacing = 10
        hotkeyStack.alignment = .centerY
        for view in [control, option, command, keyLabel, keyField] {
            hotkeyStack.addArrangedSubview(view)
        }
        root.addArrangedSubview(hotkeyStack)

        detail.font = .systemFont(ofSize: 12)
        detail.textColor = .labelColor
        detail.preferredMaxLayoutWidth = 490
        detail.maximumNumberOfLines = 0
        root.addArrangedSubview(detail)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .vertical)
        root.addArrangedSubview(spacer)

        let buttons = NSStackView(views: [secondary, primary])
        buttons.orientation = .horizontal
        buttons.spacing = 10
        root.addArrangedSubview(buttons)

        window.contentView = root
    }

    // MARK: - Pages

    private func render() {
        switch page {
        case .welcome:     renderWelcome()
        case .permissions: renderPermissions()
        case .test:        renderTest()
        }
        window?.layoutIfNeeded()
    }


    /// Body copy with room to breathe. A plain wrapping label packs lines flush
    /// together, which turns a short list into a wall.
    private func setBody(_ text: String) {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 5
        style.paragraphSpacing = 9
        body.attributedStringValue = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 13),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: style,
        ])
    }

    private func renderWelcome() {
        progressLabel.stringValue = "1 / 3단계"
        heading.stringValue = "Hey Codex에 오신 것을 환영합니다"
        // Name the default phrase, not the enrolled one. This page also offers
        // "Hey Jarvis" as the example of a custom phrase, so interpolating a
        // user's own phrase here reads as a contradiction.
        setBody("""
            어떤 앱을 쓰고 있든 “Hey Codex”라고 부르면 음성 모드가 열립니다.

            🎙  영어 호출어 “Hey Codex”를 감지합니다
            🔒  호출어 감지는 이 Mac에서만 처리합니다
            ⌨️  ChatGPT의 음성 모드 단축키를 대신 누릅니다
            ✨  설정에서 “Hey Jarvis” 같은 영어 호출어로 바꿀 수 있습니다

            두 가지 권한을 허용하면 테스트를 시작할 수 있습니다.
            """)
        permissionsStack.isHidden = true
        hotkeyStack.isHidden = true
        detail.stringValue = ""
        primary.title = "시작하기"
        primary.target = self
        primary.action = #selector(goToPermissions)
        primary.keyEquivalent = "\r"
        primary.isHidden = false
        secondary.title = "나중에"
        secondary.target = self
        secondary.action = #selector(closeSetup)
        secondary.isHidden = false
    }

    private func renderPermissions() {
        progressLabel.stringValue = "2 / 3단계"
        heading.stringValue = "두 가지 권한을 허용해 주세요"
        setBody("""
            마이크와 앱 제어 권한을 각각 허용해 주세요. \
            허용하면 이 화면에 자동으로 반영됩니다.
            """)
        permissionsStack.isHidden = false
        hotkeyStack.isHidden = true
        refreshPermissionRows()
        primary.title = "계속"
        primary.target = self
        primary.action = #selector(goToTest)
        primary.keyEquivalent = "\r"
        primary.isHidden = false
        primary.isEnabled = controller.setupState.isComplete
        restartButton.isHidden = controller.setupState.isComplete
        secondary.title = "나중에"
        secondary.target = self
        secondary.action = #selector(closeSetup)
        secondary.isHidden = false
    }

    private func renderTest() {
        progressLabel.stringValue = "3 / 3단계"
        heading.stringValue = "음성 모드 단축키를 맞춰 주세요"
        permissionsStack.isHidden = true
        if !controller.isChatGPTInstalled {
            setBody("""
                Hey Codex는 ChatGPT 데스크톱 앱의 음성 모드 단축키를 사용합니다. \
                먼저 Mac용 ChatGPT를 설치한 뒤 돌아와 주세요.
                """)
            hotkeyStack.isHidden = true
            detail.stringValue = ""
            primary.title = "Mac용 ChatGPT 다운로드"
            primary.target = self
            primary.action = #selector(openChatGPTDownload)
            primary.isEnabled = true
            secondary.title = "완료"
            secondary.target = self
            secondary.action = #selector(closeSetup)
            secondary.isHidden = false
            return
        }
        setBody("""
            마지막으로 ChatGPT에서 음성 모드를 여는 단축키를 맞춰 주세요.

            ChatGPT의 설정 → 음성(Voice)에서 음성 대화 단축키를 확인하고 \
            아래에 똑같이 설정하세요. 비어 있다면 먼저 ChatGPT에서 지정하세요.
            """)
        hotkeyStack.isHidden = false
        loadHotkeyFields()
        detail.attributedStringValue = hint("""
            ✨  다른 영어 호출어를 쓰고 싶나요?

            메뉴 막대에서 ‘나만의 호출어 설정’을 선택한 뒤 세 번 말하면 등록됩니다. \
            “Hey Jarvis”, “Hey Computer” 같은 짧은 영어 문구가 좋습니다.
            """, bold: ["나만의 호출어 설정"])
        primary.title = "저장하고 테스트"
        primary.target = self
        primary.action = #selector(runTest)
        primary.keyEquivalent = "\r"
        primary.isEnabled = true
        primary.isHidden = false
        secondary.title = "완료"
        secondary.target = self
        secondary.action = #selector(closeSetup)
        secondary.isHidden = false
    }

    /// Restart so a fresh process reads the permissions macOS has recorded.
    @objc private func restartToPickUpPermissions() {
        controller.relaunch(reason: AppDelegate.accessibilityRelaunchArgument)
    }

    private func refreshPermissionRows() {
        micRow.setGranted(controller.isMicrophoneAuthorized,
                          actionTitle: controller.needsMicrophoneSettings ? "설정 열기" : "허용")
        switch controller.setupState {
        case .ready:
            axRow.setGranted(true, actionTitle: "허용")
        default:
            // Mid-grant, or not granted. Either way this is not done yet, and
            // showing a tick next to a disabled Continue button reads as a bug.
            // Once a relaunch has already been spent and it is still stuck -
            // whether the row is stale for this build or the grant never
            // landed at all - "허용" cannot do anything further, so the
            // button sends them to the pane instead of pretending otherwise.
            axRow.setGranted(false, actionTitle: controller.accessibilityGrantIsStale ? "설정 열기" : "허용")
        }
        primary.isEnabled = controller.setupState.isComplete
        restartButton.isHidden = controller.setupState.isComplete
        // Runs on every poll tick, not just when the page first renders, so the
        // guidance updates the moment the state does - e.g. the instant a
        // relaunch reveals the grant is stuck rather than only telling the
        // user that after they come back and look again.
        detail.stringValue = permissionsGuidance()
    }

    /// Names the permission actually blocking Continue and says why, in words
    /// that match what is on screen. A disabled Continue button with no
    /// explanation is how a first-time user ends up fighting the wrong
    /// permission for an hour.
    /// Short lines, and the reason. A paragraph of explanation on a page where
    /// someone is stuck reads as noise; they need to know which permission, what
    /// to click, and why macOS is behaving oddly.
    private func permissionsGuidance() -> String {
        switch controller.setupState {
        case .needsMicrophone:
            return """
                마이크 권한이 있어야 계속할 수 있습니다.
                • 마이크 옆 ‘허용’을 누르세요.
                • 그다음 앱 제어 권한을 허용하세요.
                """
        case .microphoneBlocked:
            return """
                마이크 접근이 꺼져 있습니다.
                • 마이크 옆 ‘설정 열기’를 누르세요.
                • Hey Codex의 마이크 접근을 켠 뒤 돌아오세요.
                """
        case .needsAccessibility, .accessibilityPendingRelaunch:
            if controller.accessibilityGrantIsStale {
                return """
                    앱을 교체한 뒤 이전 권한이 적용되지 않고 있습니다.
                    • 시스템 설정 → 개인정보 보호 및 보안을 여세요.
                    • ‘기기 제어 및 데이터 접근’ 또는 ‘손쉬운 사용’으로 이동하세요.
                    • Hey Codex를 선택해 빼기(−) 버튼으로 제거하세요.
                    • 돌아와서 ‘허용’을 다시 누르세요.
                    """
            }
            return """
                단축키 입력을 위한 앱 제어 권한이 필요합니다.
                • 앱 제어 권한 옆 ‘허용’을 누르세요.
                • 시스템 설정 → 개인정보 보호 및 보안에서
                  ‘기기 제어 및 데이터 접근’ 또는 ‘손쉬운 사용’을 여세요.
                • HeyCodex 스위치를 켜면 앱이 자동으로 다시 실행됩니다.
                """
        case .ready:
            return ""
        }
    }

    // MARK: - Polling

    private func startPolling() {
        poll?.invalidate()
        // The user is in System Settings, where the app is told nothing. Notice
        // the grant landing rather than making them find a re-check button.
        poll = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if self.page == .permissions {
                    self.refreshPermissionRows()
                    if self.controller.setupState.isComplete {
                        self.page = .test
                        self.render()
                    }
                }
            }
        }
    }

    // MARK: - Actions

    @objc private func goToPermissions() {
        page = .permissions
        render()
    }

    @objc private func goToTest() {
        page = .test
        render()
    }

    @objc private func grantMicrophone() {
        // Once refused, macOS never prompts again. Sending the user to the
        // Settings pane is the only route left.
        if controller.needsMicrophoneSettings {
            controller.openMicrophoneSettings()
            return
        }
        controller.requestMicrophoneAccess { [weak self] granted in
            guard let self else { return }
            if granted { self.controller.startListening() }
            // The system dialog took focus; take it back or the window is lost.
            NSApp.activate(ignoringOtherApps: true)
            self.window?.makeKeyAndOrderFront(nil)
            self.refreshPermissionRows()
        }
    }

    @objc private func grantAccessibility() {
        if controller.requestAccessibility() {
            refreshPermissionRows()
            return
        }
        controller.openVoiceShortcutSettings()
        refreshPermissionRows()
    }

    @objc private func openChatGPTDownload() {
        NSWorkspace.shared.open(URL(string: "https://openai.com/chatgpt/download/")!)
    }

    /// Builds hint text with menu item names set in bold. Without it a sentence
    /// like "Pick 나만의 호출어 설정 from the menu" gives the reader no way
    /// to tell where the instruction stops and the menu item starts.
    private func hint(_ text: String, bold: [String]) -> NSAttributedString {
        let attributed = NSMutableAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 12),
            .foregroundColor: NSColor.labelColor,
        ])
        for phrase in bold {
            var range = (text as NSString).range(of: phrase)
            while range.location != NSNotFound {
                attributed.addAttribute(.font,
                                        value: NSFont.systemFont(ofSize: 12, weight: .semibold),
                                        range: range)
                let next = NSRange(location: range.location + range.length,
                                   length: (text as NSString).length - range.location - range.length)
                range = (text as NSString).range(of: phrase, options: [], range: next)
            }
        }
        return attributed
    }

    private func loadHotkeyFields() {
        let shortcut = controller.settings.voiceShortcut
        control.state = shortcut.control ? .on : .off
        option.state = shortcut.option ? .on : .off
        command.state = shortcut.command ? .on : .off
        keyField.stringValue = shortcut.key.uppercased()
    }

    @objc private func runTest() {
        // Save what is on screen first, so the test always exercises the hotkey
        // the user just told us about rather than a stale one.
        do {
            try controller.updateShortcut(key: keyField.stringValue,
                                         control: control.state == .on,
                                         option: option.state == .on,
                                         command: command.state == .on)
        } catch {
            heading.stringValue = "사용할 수 없는 단축키입니다"
            body.stringValue = error.localizedDescription
            return
        }
        primary.isEnabled = false
        primary.title = controller.isChatGPTRunning ? "테스트 중…" : "ChatGPT 실행 중…"
        controller.testVoiceShortcut { [weak self] result in
            guard let self else { return }
            self.primary.isEnabled = true
            NSApp.activate(ignoringOtherApps: true)
            self.window?.makeKeyAndOrderFront(nil)
            switch result {
            case .success:
                self.heading.stringValue = "설정이 끝났습니다 🎉"
                self.setBody("""
                    ChatGPT 음성 모드가 열렸는지 확인하세요. 이제 어느 앱에서든 \
                    “\(self.controller.settings.wakePhrase)”라고 말해 보세요.

                    🔍  메뉴 막대의 작은 아이콘에서 Hey Codex를 찾을 수 있습니다.
                    ✨  호출어 변경, 민감도 조절, 테스트도 그곳에서 할 수 있습니다.
                    """)
                self.detail.attributedStringValue = self.hint("""
                    아무것도 열리지 않았나요? ChatGPT의 음성 단축키가 \(self.controller.settings.voiceShortcut.displayString)인지 확인하세요.

                    ChatGPT의 설정 → 음성에서 확인하고 위의 단축키를 맞춘 뒤 다시 테스트하세요.
                    """, bold: ["설정", "음성"])
                self.primary.title = "다시 테스트"
                self.hotkeyStack.isHidden = false
                self.secondary.title = "완료"
                self.secondary.keyEquivalent = "\r"
            case .failure(let error):
                self.heading.stringValue = "음성 모드를 열지 못했습니다"
                self.body.stringValue = error.localizedDescription
                self.primary.title = "다시 시도"
            }
        }
    }

    @objc private func closeSetup() { close() }

    func windowWillClose(_ notification: Notification) {
        poll?.invalidate()
        poll = nil
        finished()
    }

    /// A permission with a visible state, so a granted one reads as done and a
    /// revoked one is obvious when the window is reopened later.
    @MainActor
    final class PermissionRow {
        let view = NSStackView()
        var onAction: (() -> Void)?
        private let mark = NSTextField(labelWithString: "")
        private let button = NSButton(title: "허용", target: nil, action: nil)
        private let titleLabel: NSTextField

        init(title: String, reason: String) {
            titleLabel = NSTextField(labelWithString: title)
            titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
            let reasonLabel = NSTextField(wrappingLabelWithString: reason)
            reasonLabel.font = .systemFont(ofSize: 11)
            reasonLabel.textColor = .secondaryLabelColor
            reasonLabel.preferredMaxLayoutWidth = 330
            reasonLabel.maximumNumberOfLines = 0

            mark.font = .systemFont(ofSize: 17, weight: .bold)
            mark.widthAnchor.constraint(equalToConstant: 22).isActive = true

            let text = NSStackView(views: [titleLabel, reasonLabel])
            text.orientation = .vertical
            text.alignment = .leading
            text.spacing = 2
            text.widthAnchor.constraint(equalToConstant: 340).isActive = true

            button.target = self
            button.action = #selector(tapped)

            view.orientation = .horizontal
            view.alignment = .centerY
            view.spacing = 12
            view.addArrangedSubview(mark)
            view.addArrangedSubview(text)
            view.addArrangedSubview(button)
        }

        @objc private func tapped() { onAction?() }

        func setGranted(_ granted: Bool, actionTitle: String = "허용") {
            button.title = actionTitle
            mark.stringValue = granted ? "✓" : "○"
            mark.textColor = granted ? .systemGreen : .secondaryLabelColor
            button.isHidden = granted
            button.isEnabled = !granted
        }
    }
}
