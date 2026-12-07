import AppKit
import HeyCodexKit

/// Hey Codex is intentionally an accessory/menu-bar app: it has no floating
/// notch or overlay and never takes focus from the current app.
@main
@MainActor
enum HeyCodexMain {
    static var delegate: AppDelegate?

    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        self.delegate = delegate
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let controller = AppController()
    // variableLength, not squareLength: the item has to widen to fit the
    // setup label. A square item silently clips every title to nothing.
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var settingsWindow: SettingsWindowController?
    private var enrollmentWindow: WakePhraseEnrollmentWindowController?
    private var setupWindow: SetupWindowController?
    private var setupPoll: Timer?
    /// True in the instance started by an automatic post-grant relaunch. It stops
    /// a failed grant from restarting the app in a loop.
    private let didRelaunchForAccessibility =
        CommandLine.arguments.contains("--relaunched-after-accessibility-grant")
    private var isRefreshingMenu = false
    /// Last observed Accessibility trust, so a grant landing can be noticed as a
    /// change rather than as a state. One relaunch per process was not enough: if
    /// the first one happens while the grant does not yet apply to this build, the
    /// user is left with no way forward at all.
    private var wasAccessibilityTrusted = AXIsProcessTrusted()
    static let accessibilityRelaunchArgument = "--relaunched-after-accessibility-grant"
    private let menu = NSMenu()

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let image = NSImage(systemSymbolName: "dot.radiowaves.left.and.right", accessibilityDescription: "Hey Codex 음성 감지") {
            image.isTemplate = true
            statusItem.button?.image = image
        }
        statusItem.button?.toolTip = "Hey Codex"
        statusItem.menu = menu
        menu.delegate = self
        controller.onStatusChange = { [weak self] in self?.refreshMenu() }
        beginLaunchFlow()
        refreshMenu()
        controller.checkForUpdates(userInitiated: false)
        controller.configureLoginItemOnce()
        controller.logPermissionState("launch")
        startSetupPolling()
        // Show the user where Hey Codex lives, once, on the very first launch
        // with setup outstanding. An accessory app that appears silently among
        // a dozen other menu bar icons is an app nobody finds.
        // Discovery is handled by the status item carrying readable text, which
        // works regardless of activation state. Programmatically opening the
        // menu at launch does not, so it is not relied on.
        if didRelaunchForAccessibility {
            // Came back from the automatic post-grant relaunch: pick the flow up
            // where it left off rather than leaving a blank menu bar.
            showSetup(startAt: .permissions)
        } else if controller.needsFirstRunSetup {
            // Open on the first unfinished step. Permissions carry over a
            // reinstall, so a returning user should land on the test, not be
            // walked through the welcome text again.
            showSetup(startAt: SetupWindowController.startingPage(for: controller))
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) { refreshMenu() }

    private func refreshMenu() {
        // A menu rebuild can be triggered from inside a rebuild: a banner sets
        // state, which refreshes the menu. One level is all that is ever needed,
        // and re-entering is how a stack overflow starts.
        guard !isRefreshingMenu else { return }
        isRefreshingMenu = true
        defer { isRefreshingMenu = false }

        menu.removeAllItems()
        let state = controller.setupState

        if state.isComplete, controller.isVoiceStateVerified {
            buildReadyMenu()
        } else {
            buildSetupMenu(state)
        }

        menu.addItem(.separator())
        menu.addItem(item("문제 신고…", #selector(reportIssue)))
        let login = item("로그인 시 실행", #selector(toggleLoginItem))
        login.state = LoginItem.isEnabled ? .on : .off
        if LoginItem.isBlockedByUser {
            login.isEnabled = false
            login.toolTip = "시스템 설정의 로그인 항목에서 Hey Codex가 비활성화되어 있습니다."
        }
        menu.addItem(login)
        menu.addItem(item("Hey Codex 정보", #selector(showAbout)))
        menu.addItem(.separator())
        let privacy = NSMenuItem(title: "호출어 감지는 이 Mac에서만 처리합니다", action: nil, keyEquivalent: "")
        privacy.isEnabled = false
        menu.addItem(privacy)
        menu.addItem(item("Hey Codex 종료", #selector(quit)))
        refreshStatusIcon(state)
    }

    /// Setup lives in a window now, not in the menu. A menu could not carry the
    /// explanation that earns an always-listening microphone permission, and it
    /// closes the instant the user clicks anything, which is exactly when they
    /// leave for System Settings.
    private func buildSetupMenu(_ state: SetupState) {
        addHeading("Hey Codex 설정을 완료해 주세요")
        menu.addItem(action("초기 설정 열기…", #selector(openSetup)))
        switch state {
        case .needsMicrophone:            addNote("마이크 권한이 필요합니다.")
        case .microphoneBlocked:          addNote("마이크 접근이 꺼져 있습니다.")
        case .needsAccessibility:         addNote("앱 제어 권한이 필요합니다.")
        case .accessibilityPendingRelaunch: addNote("권한을 적용하기 위해 다시 실행하는 중…")
        case .ready:                      addNote("음성 모드 테스트만 남았습니다.")
        }
        if !controller.isChatGPTInstalled {
            menu.addItem(.separator())
            addNote("ChatGPT 데스크톱 앱이 설치되어 있지 않습니다.")
            menu.addItem(item("Mac용 ChatGPT 다운로드…", #selector(openChatGPTDownload)))
        }
    }

    private func buildReadyMenu() {
        // Always name the phrase. "Listening locally" told the user nothing
        // about what to actually say.
        let title = controller.isListening && controller.isArmed
            ? "“\(controller.settings.wakePhrase)” 호출 대기 중"
            : controller.status.menuText
        let state = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        state.isEnabled = false
        menu.addItem(state)
        if let update = controller.availableUpdate {
            menu.addItem(action("새 버전: \(update.version)", #selector(openUpdate)))
        }
        menu.addItem(.separator())

        if !controller.isArmed {
            menu.addItem(item("음성 대화 종료", #selector(endVoiceSession)))
            if !controller.isVoiceStateVerified {
                menu.addItem(item("이미 음성 대화를 닫았어요: 감지 재개", #selector(rearmVoice)))
            }
            menu.addItem(.separator())
        }
        if !controller.isChatGPTInstalled {
            addNote("ChatGPT 데스크톱 앱이 설치되어 있지 않습니다.")
            menu.addItem(item("Mac용 ChatGPT 다운로드…", #selector(openChatGPTDownload)))
            menu.addItem(.separator())
        }
        // Until a launch has actually been observed to work, put the test first
        // and weight it. Otherwise the user's first spoken phrase doubles as the
        // app's first ever attempt, with nothing proven and no way to see that
        // the shortcut went nowhere.
        if !controller.isVoiceStateVerified {
            menu.addItem(action("지금 ChatGPT 음성 모드 테스트", #selector(testVoiceShortcut)))
            addNote("한 번 테스트해 단축키가 맞는지 확인하세요.")
        } else {
            menu.addItem(item("ChatGPT 음성 단축키 테스트", #selector(testVoiceShortcut)))
        }
        let phraseTitle = controller.hasEnrolledWakePhrase
            ? "호출어: “\(controller.settings.wakePhrase)”…"
            : "나만의 호출어 설정…"
        menu.addItem(item(phraseTitle, #selector(enrollWakePhrase)))
        menu.addItem(item("설정…", #selector(openSettings)))
        menu.addItem(item("초기 설정 및 진단…", #selector(openSetup)))
        menu.addItem(item("업데이트 확인…", #selector(checkForUpdates)))
    }

    private func addHeading(_ text: String) {
        let heading = NSMenuItem(title: text, action: nil, keyEquivalent: "")
        heading.isEnabled = false
        menu.addItem(heading)
    }

    private func addNote(_ text: String) {
        let note = NSMenuItem(title: text, action: nil, keyEquivalent: "")
        note.isEnabled = false
        note.attributedTitle = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 11),
            .foregroundColor: NSColor.secondaryLabelColor,
        ])
        menu.addItem(note)
    }

    /// The one thing to do next, weighted so it reads as the next step.
    private func action(_ title: String, _ selector: Selector) -> NSMenuItem {
        let entry = NSMenuItem(title: title, action: selector, keyEquivalent: "")
        entry.attributedTitle = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
        ])
        return entry
    }

    private func refreshStatusIcon(_ state: SetupState) {
        // No coloured labels. Setup is a window now, and everything is managed by
        // clicking this icon, so the icon should look like one thing that always
        // means the same thing rather than a status marquee.
        let name: String
        if !state.isComplete {
            name = "exclamationmark.circle"
        } else if !controller.isListening {
            name = "pause.circle"
        } else if controller.isArmed {
            name = "dot.radiowaves.left.and.right"
        } else {
            name = "lock.fill"
        }
        guard let button = statusItem.button else { return }
        button.title = ""
        button.attributedTitle = NSAttributedString(string: "")
        button.imagePosition = .imageOnly
        if let image = NSImage(systemSymbolName: name, accessibilityDescription: "Hey Codex") {
            image.isTemplate = true
            button.image = image
        }
        button.toolTip = state.isComplete
            ? "Hey Codex — “\(controller.settings.wakePhrase)” 호출 대기 중"
            : "Hey Codex — 설정이 완료되지 않았습니다"
    }

    private func startSetupPolling() {
        setupPoll?.invalidate()
        setupPoll = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                guard !self.controller.setupState.isComplete else {
                    self.setupPoll?.invalidate()
                    self.setupPoll = nil
                    self.refreshMenu()
                    return
                }
                // macOS has recorded the grant but this process was told no and
                // never will be told otherwise. The user already did their part,
                // so finish it for them rather than asking for another click.
                self.controller.logPermissionState("poll")
                let trusted = AXIsProcessTrusted()
                let justBecameTrusted = trusted && !self.wasAccessibilityTrusted
                self.wasAccessibilityTrusted = trusted
                // Relaunch on the first pending state, and again any time the
                // grant newly lands. A user who removes and re-adds the row, as
                // the stale-grant copy tells them to, has to be able to recover.
                if self.controller.setupState == .accessibilityPendingRelaunch,
                   !self.didRelaunchForAccessibility || justBecameTrusted {
                    self.setupPoll?.invalidate()
                    self.setupPoll = nil
                    self.controller.relaunch(reason: Self.accessibilityRelaunchArgument)
                    return
                }
                self.refreshMenu()
            }
        }
    }

    private func item(_ title: String, _ action: Selector) -> NSMenuItem {
        NSMenuItem(title: title, action: action, keyEquivalent: "")
    }

    @objc private func toggleLoginItem() {
        LoginItem.setEnabled(!LoginItem.isEnabled)
        refreshMenu()
    }

    @objc private func openSetup() {
        showSetup(startAt: SetupWindowController.startingPage(for: controller))
    }

    @objc private func relaunchApp() { controller.relaunch() }

    private func showSetup(startAt page: SetupWindowController.Page = .welcome) {
        let window = setupWindow ?? SetupWindowController(controller: controller, startAt: page) { [weak self] in
            self?.setupWindow = nil
            self?.refreshMenu()
        }
        setupWindow = window
        window.present()
    }

    @objc private func openChatGPTDownload() {
        NSWorkspace.shared.open(URL(string: "https://openai.com/chatgpt/download/")!)
    }

    /// Open the status menu programmatically.
    ///
    /// `performClick` does not reliably show a status item's menu when the app
    /// is not frontmost, which is exactly the situation here: the user is in
    /// System Settings, not in Hey Codex. `popUp` does work, but refuses while
    /// the menu is attached to the status item, so it is detached for the call.
    private func reopenMenu() {
        refreshMenu()
        guard let button = statusItem.button else { return }
        NSApp.activate(ignoringOtherApps: true)
        statusItem.menu = nil
        menu.popUp(positioning: nil,
                   at: NSPoint(x: 0, y: button.bounds.maxY + 5),
                   in: button)
        statusItem.menu = menu
    }

    @objc private func rearmVoice() { controller.rearmVoice() }
    @objc private func endVoiceSession() { controller.endVoiceSession() }
    @objc private func testVoiceShortcut() { controller.testVoiceShortcut() }
    @objc private func quit() { NSApplication.shared.terminate(nil) }

    @objc private func openUpdate() {
        guard let update = controller.availableUpdate else { return }
        NSWorkspace.shared.open(update.url)
    }

    @objc private func checkForUpdates() {
        controller.onUpdateStatus = { [weak self] status in
            self?.controller.onUpdateStatus = nil
            let alert = NSAlert()
            switch status {
            case .upToDate:
                alert.messageText = "최신 버전을 사용 중입니다"
                alert.informativeText = "현재 버전: \(self?.controller.appVersion ?? "")"
                alert.addButton(withTitle: "확인")
                alert.runModal()
            case .available(let version, let url):
                alert.messageText = "새 버전 \(version)을 사용할 수 있습니다"
                alert.informativeText = "현재 버전: \(self?.controller.appVersion ?? "")"
                alert.addButton(withTitle: "릴리스 보기")
                alert.addButton(withTitle: "나중에")
                if alert.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(url) }
            case .failed(let reason):
                alert.messageText = "업데이트를 확인하지 못했습니다"
                alert.informativeText = reason
                alert.addButton(withTitle: "확인")
                alert.runModal()
            }
        }
        controller.checkForUpdates(userInitiated: true)
    }

    @objc private func reportIssue() {
        NSWorkspace.shared.open(URL(string: "https://github.com/cyburke/hey-codex/issues")!)
    }

    @objc private func showAbout() {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "개발 버전"
        let alert = NSAlert()
        alert.messageText = "Hey Codex \(version)"
        alert.informativeText = """
            “Hey Codex”라고 부르면 ChatGPT 음성 모드가 열립니다.

            호출어를 이 Mac에서 감지한 뒤 ChatGPT의 음성 단축키를 누릅니다.
            호출어 감지용 음성을 녹음하거나 외부로 전송하지 않습니다.

            하루 한 번 GitHub에서 새 버전을 확인하며, 설정에서 끌 수 있습니다.
            업데이트를 자동으로 설치하지는 않습니다.

            한국어 UI 버전 · 영어 호출어 “Hey Codex”
            GPL-3.0 오픈 소스 · 원작: littlemelon77/hey-claude.
            """
        alert.addButton(withTitle: "확인")
        alert.addButton(withTitle: "GitHub에서 보기")
        if alert.runModal() == .alertSecondButtonReturn {
            NSWorkspace.shared.open(URL(string: "https://github.com/cyburke/hey-codex")!)
        }
    }

    @objc private func enrollWakePhrase() {
        let window = enrollmentWindow
            ?? WakePhraseEnrollmentWindowController(controller: controller,
                                                    initialPhrase: controller.settings.wakePhrase) { [weak self] in
                self?.enrollmentWindow = nil
                self?.refreshMenu()
            }
        enrollmentWindow = window
        window.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func openSettings() {
        let window = settingsWindow ?? SettingsWindowController(controller: controller)
        window.onChangeWakePhrase = { [weak self] in self?.enrollWakePhrase() }
        settingsWindow = window
        window.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func beginLaunchFlow() {
        // Never prompt for the microphone at launch. Permission is asked for
        // only when the user picks the step out of the menu, so the prompt
        // always has context.
        if controller.isMicrophoneAuthorized { controller.startListening() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        controller.needsFirstRunSetup ? openSetup() : openSettings()
        return true
    }
}
