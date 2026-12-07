import AppKit
import HeyCodexKit

@MainActor
final class SettingsWindowController: NSWindowController {
    private let controller: AppController
    private let shortcutKey = NSTextField(string: "v")
    private let control = NSButton(checkboxWithTitle: "Control", target: nil, action: nil)
    private let option = NSButton(checkboxWithTitle: "Option", target: nil, action: nil)
    private let command = NSButton(checkboxWithTitle: "Command", target: nil, action: nil)
    private let sensitivity = NSPopUpButton(frame: .zero, pullsDown: false)
    private let autoUpdates = NSButton(checkboxWithTitle: "자동으로 업데이트 확인",
                                       target: nil, action: nil)
    private let inputDevice = NSPopUpButton(frame: .zero, pullsDown: false)
    private let inputHint = NSTextField(wrappingLabelWithString: "")
    /// Menu index to device UID. Index 0 is Automatic, which has no UID.
    private var inputDeviceUIDs: [String?] = [nil]
    /// True while the popup is being rebuilt. Rebuilding empties the menu, which
    /// momentarily leaves index 0 (Automatic) selected, and an action delivered in
    /// that window would save nil straight over the user's chosen microphone.
    private var isReloadingDevices = false
    private let notice = NSTextField(labelWithString: "")
    private let phraseValue = NSTextField(labelWithString: "")
    /// Set by AppDelegate so Settings opens the same enrollment window the menu
    /// does, rather than a second competing instance.
    var onChangeWakePhrase: (() -> Void)?

    init(controller: AppController) {
        self.controller = controller
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 540, height: 540),
                              styleMask: [.titled, .closable, .miniaturizable],
                              backing: .buffered, defer: false)
        window.title = "Hey Codex 설정"
        window.isMovableByWindowBackground = true
        window.center()
        super.init(window: window)
        buildView()
        reload()
        // Size to the content instead of a hardcoded height: the sections wrap
        // to the user's text size, and a fixed frame clips the last one.
        if let root = window.contentView {
            window.layoutIfNeeded()
            window.setContentSize(NSSize(width: 540, height: ceil(root.fittingSize.height)))
        }
        window.center()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func buildView() {
        guard let window else { return }
        let root = NSStackView()
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 10
        root.edgeInsets = NSEdgeInsets(top: 22, left: 26, bottom: 22, right: 26)
        window.contentView = root

        // Wake phrase ------------------------------------------------------
        root.addArrangedSubview(sectionHeader("호출어"))
        phraseValue.font = .systemFont(ofSize: 15, weight: .medium)
        let phraseRow = NSStackView(views: [phraseValue,
                                            NSButton(title: "변경…", target: self,
                                                     action: #selector(changeWakePhrase))])
        phraseRow.orientation = .horizontal
        phraseRow.spacing = 12
        root.addArrangedSubview(phraseRow)
        root.addArrangedSubview(hint("“Hey Jarvis”, “Hey Computer”처럼 영어 호출어를 정할 수 있습니다. 한 단어보다 두세 단어가 오작동을 줄이는 데 좋습니다."))

        root.addArrangedSubview(rule())

        // Microphone -------------------------------------------------------
        root.addArrangedSubview(sectionHeader("마이크"))
        inputDevice.target = self
        inputDevice.action = #selector(saveInputDevice)
        root.addArrangedSubview(inputDevice)
        inputHint.font = .systemFont(ofSize: 11)
        inputHint.textColor = .secondaryLabelColor
        inputHint.preferredMaxLayoutWidth = 470
        inputHint.maximumNumberOfLines = 0
        root.addArrangedSubview(inputHint)

        root.addArrangedSubview(rule())

        // Shortcut ---------------------------------------------------------
        root.addArrangedSubview(sectionHeader("ChatGPT 음성 모드 단축키"))
        root.addArrangedSubview(body("Hey Codex가 이 단축키를 대신 누릅니다. ChatGPT에 설정한 음성 대화 단축키와 같아야 합니다."))
        // Modifiers and the key live on separate rows. Inline, the "Command"
        // checkbox sat flush against the "키" field label and the row read as
        // "Command Key" - a misparse this window can least afford.
        let modifiers = NSStackView(views: [control, option, command])
        modifiers.orientation = .horizontal
        modifiers.spacing = 14
        root.addArrangedSubview(modifiers)

        let keyLabel = NSTextField(labelWithString: "키")
        keyLabel.font = .systemFont(ofSize: 13)
        keyLabel.textColor = .labelColor
        shortcutKey.alignment = .center
        shortcutKey.maximumNumberOfLines = 1
        shortcutKey.widthAnchor.constraint(equalToConstant: 40).isActive = true
        let saveShortcutButton = NSButton(title: "저장", target: self, action: #selector(saveShortcut))
        let keyRow = NSStackView(views: [keyLabel, shortcutKey, saveShortcutButton])
        keyRow.orientation = .horizontal
        keyRow.spacing = 8
        keyRow.setCustomSpacing(18, after: shortcutKey)
        root.addArrangedSubview(keyRow)

        root.addArrangedSubview(rule())

        // Sensitivity ------------------------------------------------------
        root.addArrangedSubview(sectionHeader("호출어 감지 민감도"))
        sensitivity.addItems(withTitles: ["기본", "높음", "최대"])
        sensitivity.target = self
        sensitivity.action = #selector(saveSensitivity)
        root.addArrangedSubview(sensitivity)
        root.addArrangedSubview(hint("민감도를 높이면 작은 목소리도 감지하지만 잘못 반응할 수 있습니다. 먼저 ‘기본’으로 사용해 보세요."))

        root.addArrangedSubview(rule())

        // Updates ----------------------------------------------------------
        root.addArrangedSubview(sectionHeader("업데이트"))
        autoUpdates.target = self
        autoUpdates.action = #selector(saveAutoUpdates)
        root.addArrangedSubview(autoUpdates)
        root.addArrangedSubview(hint("하루 한 번 GitHub에서 새 버전이 있는지 확인합니다. 이 옵션을 끄면 Hey Codex는 네트워크에 연결하지 않습니다."))

        root.addArrangedSubview(rule())

        // Privacy ----------------------------------------------------------
        root.addArrangedSubview(sectionHeader("개인정보 보호"))
        root.addArrangedSubview(body("호출어는 이 Mac에서 처리합니다. 기본적으로 음성을 녹음·저장하거나 외부로 전송하지 않습니다."))
        root.addArrangedSubview(hint("마이크는 호출어 감지에, 앱 제어 권한은 단축키 입력에 사용합니다."))

        notice.font = .systemFont(ofSize: 12, weight: .medium)
        notice.maximumNumberOfLines = 0
        root.addArrangedSubview(notice)
    }

    private func reload() {
        let shortcut = controller.settings.voiceShortcut
        shortcutKey.stringValue = shortcut.key.uppercased()
        control.state = shortcut.control ? .on : .off
        option.state = shortcut.option ? .on : .off
        command.state = shortcut.command ? .on : .off
        sensitivity.selectItem(at: sensitivityIndex(for: controller.settings.wakeKeywordsThreshold))
        phraseValue.stringValue = "“\(controller.settings.wakePhrase)”"
        autoUpdates.state = controller.settings.automaticUpdateChecks ? .on : .off
        reloadInputDevices()
        notice.stringValue = ""
    }

    @objc private func changeWakePhrase() { onChangeWakePhrase?() }

    /// Rebuilt every time the window opens, because microphones come and go.
    private func reloadInputDevices() {
        isReloadingDevices = true
        defer { isReloadingDevices = false }
        let devices = controller.availableInputDevices
        inputDevice.removeAllItems()
        inputDeviceUIDs = [nil]
        inputDevice.addItem(withTitle: "자동 (Mac의 입력 기기 사용)")
        for device in devices {
            inputDevice.addItem(withTitle: device.name)
            inputDeviceUIDs.append(device.uid)
        }
        let chosen = controller.settings.inputDeviceUID
        if let chosen, let index = inputDeviceUIDs.firstIndex(of: chosen) {
            inputDevice.selectItem(at: index)
        } else if let chosen {
            // Saved but not plugged in. Keep it listed and selected rather than
            // silently rewriting the preference, so reconnecting just works. Name
            // it, because a bare "Not connected" tells the user nothing.
            let name = controller.settings.inputDeviceName ?? "선택한 마이크"
            inputDevice.addItem(withTitle: "\(name) (연결 안 됨)")
            inputDeviceUIDs.append(chosen)
            inputDevice.selectItem(at: inputDeviceUIDs.count - 1)
        } else {
            inputDevice.selectItem(at: 0)
        }

        if devices.isEmpty {
            inputHint.stringValue = "연결된 마이크가 없습니다. 마이크를 연결해야 호출어를 감지할 수 있습니다."
        } else if controller.chosenInputUnavailable {
            let chosen = controller.settings.inputDeviceName ?? "선택한 마이크"
            inputHint.stringValue = "\(chosen) 연결이 끊겨 \(controller.activeInputName ?? "다른 마이크")를 사용 중입니다. 다시 연결되면 자동으로 돌아갑니다. Mac의 입력 설정을 따르려면 ‘자동’을 선택하세요."
        } else if controller.settings.inputDeviceUID == nil {
            let active = controller.activeInputName ?? "현재 마이크"
            inputHint.stringValue = "사용 중인 마이크: \(active). 시스템 설정 → 사운드에서 입력 기기를 바꾸면 자동으로 따라갑니다. 특정 마이크만 사용하려면 목록에서 선택하세요."
        } else if let active = controller.activeInputName {
            inputHint.stringValue = "\(active)로 고정되어 있습니다. Mac의 입력 기기를 바꿔도 이 마이크를 사용합니다. Mac 설정을 따르려면 목록의 ‘자동’을 선택하세요."
        } else {
            inputHint.stringValue = "이어폰이나 USB 마이크를 연결하면 여기에 표시됩니다."
        }
    }

    @objc private func saveInputDevice() {
        guard !isReloadingDevices else { return }
        let index = inputDevice.indexOfSelectedItem
        guard index >= 0, index < inputDeviceUIDs.count else { return }
        let uid = inputDeviceUIDs[index]
        // Nothing to do, and worth checking: a spurious action during a rebuild
        // would otherwise clear a saved choice by "selecting" Automatic.
        guard uid != controller.settings.inputDeviceUID else { return }
        do {
            try controller.selectInputDevice(uid: uid)
            notice.textColor = .systemGreen
            notice.stringValue = "저장했습니다. \(controller.activeInputName ?? "새 마이크")로 감지를 다시 시작했습니다."
            reloadInputDevices()
        } catch { show(error.localizedDescription) }
    }

    @objc private func saveAutoUpdates() {
        do {
            try controller.setAutomaticUpdateChecks(autoUpdates.state == .on)
            notice.textColor = .systemGreen
            notice.stringValue = autoUpdates.state == .on
                ? "저장했습니다. 하루 한 번 새 버전을 확인합니다."
                : "저장했습니다. 업데이트 확인을 꺼서 네트워크에 연결하지 않습니다."
        } catch { show(error.localizedDescription) }
    }

    private func sensitivityIndex(for threshold: Float) -> Int {
        if threshold <= 0.10 { return 2 }
        if threshold <= 0.18 { return 1 }
        return 0
    }

    @objc private func saveSensitivity() {
        let threshold: Float
        switch sensitivity.indexOfSelectedItem {
        case 0: threshold = 0.25
        case 1: threshold = 0.15
        default: threshold = 0.08
        }
        do {
            try controller.updateWakeSensitivity(threshold: threshold)
            notice.textColor = .systemGreen
            notice.stringValue = "저장했습니다. 새 민감도로 감지를 다시 시작했습니다."
        } catch { show(error.localizedDescription) }
    }

    @objc private func saveShortcut() {
        do {
            try controller.updateShortcut(key: shortcutKey.stringValue,
                                          control: control.state == .on,
                                          option: option.state == .on,
                                          command: command.state == .on)
            notice.textColor = .systemGreen
            notice.stringValue = "저장했습니다. ChatGPT의 설정 → 음성에서도 같은 단축키를 지정하세요."
        } catch { show(error.localizedDescription) }
    }

    private func show(_ text: String) {
        notice.textColor = .systemRed
        notice.stringValue = text
    }

    /// Section heading. Primary colour - headings must never be gray.
    private func sectionHeader(_ text: String) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.font = .systemFont(ofSize: 13, weight: .semibold)
        field.textColor = .labelColor
        return field
    }

    /// Explanatory copy the user is expected to read. Full-contrast primary
    /// colour: anything worth writing is worth making legible.
    private func body(_ text: String) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: text)
        field.font = .systemFont(ofSize: 12)
        field.textColor = .labelColor
        field.preferredMaxLayoutWidth = 470
        field.maximumNumberOfLines = 0
        return field
    }

    /// Genuinely secondary asides only - short, skippable, and never carrying
    /// information the user needs to complete a task.
    private func hint(_ text: String) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: text)
        field.font = .systemFont(ofSize: 12)
        field.textColor = .secondaryLabelColor
        field.preferredMaxLayoutWidth = 470
        field.maximumNumberOfLines = 0
        return field
    }

    override func showWindow(_ sender: Any?) {
        reload()
        super.showWindow(sender)
    }

    /// A separator in a vertical NSStackView needs BOTH dimensions pinned - with
    /// no height constraint it lays out at zero and never appears.
    private func rule() -> NSBox {
        let box = NSBox()
        box.boxType = .separator
        box.widthAnchor.constraint(equalToConstant: 484).isActive = true
        box.heightAnchor.constraint(equalToConstant: 1).isActive = true
        return box
    }
}
