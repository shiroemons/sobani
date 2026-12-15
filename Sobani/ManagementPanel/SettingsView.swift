import Combine
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    let viewModel: ManagementPanelViewModel
    private let appVersion = AppConstants.appVersion
    private let loginManager: LaunchAtLoginManager
    private let languageManager: LanguageManager
    // ビューの再生成のたびに OS へ問い合わせず、表示とアクティブ化の際に同期する。
    @State private var loginStatus: SMAppService.Status = .notRegistered
    @State private var isSnapEnabled = SnapSettings.isEnabled
    @State private var ghostAlpha = GhostModeSettings.globalAlpha
    @State private var currentTheme = AppThemeSettings.currentTheme
    @State private var currentLanguage: Language
    @State private var areHotkeysEnabled = HotkeySettings.shared.isEnabled
    @State private var hotkeyDisplay = HotkeyDisplay()
    @State private var recordingAction: AppDelegate.KeyboardAction?
    @State private var canCheckForUpdates = false

    init(
        viewModel: ManagementPanelViewModel,
        languageManager: LanguageManager = .shared
    ) {
        self.viewModel = viewModel
        self.loginManager = viewModel.appDelegate?.loginManager ?? .shared
        self.languageManager = languageManager
        _currentLanguage = State(initialValue: languageManager.currentLanguage)
    }

    var body: some View {
        Form {
            generalSection
            ghostModeSection
            appearanceSection
            hotkeySection
            updateSection
        }
        .formStyle(.grouped)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            syncSettingsFromStorage()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            guard let window = note.object as? NSWindow, window === viewModel.presentingWindow else { return }
            syncSettingsFromStorage()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            syncSettingsFromStorage()
        }
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: RunLoop.main)) { _ in
            syncPreferences()
        }
        .onReceive(DistributedNotificationCenter.default().publisher(for: KeyCodeMapper.inputSourceDidChange)
            .receive(on: RunLoop.main)) { _ in
            updateHotkeyState(refreshLabels: true)
        }
        .onDisappear {
            guard recordingAction != nil else { return }
            recordingAction = nil
            notifyHotkeySettingsChanged()
        }
    }

    private func syncSettingsFromStorage() {
        guard viewModel.isPanelVisible else { return }
        loginStatus = loginManager.status
        syncPreferences()
    }

    // スライダー操作などの設定保存では、OS のログイン項目を再照会しない。
    private func syncPreferences() {
        let snapEnabled = SnapSettings.isEnabled
        if isSnapEnabled != snapEnabled { isSnapEnabled = snapEnabled }
        let savedGhostAlpha = GhostModeSettings.globalAlpha
        if ghostAlpha != savedGhostAlpha {
            ghostAlpha = savedGhostAlpha
        }
        let savedTheme = AppThemeSettings.currentTheme
        if currentTheme != savedTheme { currentTheme = savedTheme }
        let savedLanguage = languageManager.currentLanguage
        if currentLanguage != savedLanguage { currentLanguage = savedLanguage }
        let savedHotkeyEnabled = HotkeySettings.shared.isEnabled
        if areHotkeysEnabled != savedHotkeyEnabled { areHotkeysEnabled = savedHotkeyEnabled }
        updateHotkeyState()
    }

    // MARK: - General

    // システム側からの同期では再登録せず、ユーザーの切り替えだけを反映する。
    private var launchAtLogin: Binding<Bool> {
        Binding(get: { loginStatus.isRegistered }, set: { requested in
            loginStatus = loginManager.applySelection(requested)
        })
    }

    @ViewBuilder
    private var generalSection: some View {
        Section(L("management.general")) {
            Toggle(L("management.launch_at_login"), isOn: launchAtLogin)
            if loginStatus == .requiresApproval {
                Button(L("login.approval_pending")) {
                    loginManager.openSystemSettingsIfApprovalRequired()
                }
            }

            Toggle(L("management.snap_enabled"), isOn: $isSnapEnabled)
                .onChange(of: isSnapEnabled) {
                    guard isSnapEnabled != SnapSettings.isEnabled else { return }
                    SnapSettings.isEnabled = isSnapEnabled
                }
        }
    }

    // MARK: - Ghost Mode

    @ViewBuilder
    private var ghostModeSection: some View {
        Section(L("management.ghost_mode_section")) {
            HStack {
                Text(L("management.ghost_alpha"))
                OpacitySliderRow(
                    value: Binding(get: { ghostAlpha }, set: { value in
                        ghostAlpha = value
                        viewModel.appDelegate?.applyGlobalGhostAlpha(value)
                    }),
                    range: AppConstants.ghostModeAlphaMin...AppConstants.ghostModeAlphaMax,
                    accessibilityTitle: L("management.ghost_alpha"),
                    valueFont: .body.monospaced()
                )
            }
        }
    }

    // MARK: - Appearance

    @ViewBuilder
    private var appearanceSection: some View {
        Section(L("management.appearance")) {
            Picker(L("management.language"), selection: $currentLanguage) {
                ForEach(Language.allCases, id: \.rawValue) { language in
                    Text(language.displayName).tag(language)
                }
            }
            .pickerStyle(.menu)
            .onChange(of: currentLanguage) {
                guard currentLanguage != languageManager.currentLanguage else { return }
                languageManager.currentLanguage = currentLanguage
            }

            Picker(L("management.theme"), selection: $currentTheme) {
                ForEach(AppTheme.allCases, id: \.rawValue) { theme in
                    Label {
                        Text(theme.displayName)
                    } icon: {
                        Image(systemName: theme.iconName)
                    }
                    .tag(theme)
                }
            }
            .pickerStyle(.menu)
            .onChange(of: currentTheme) {
                guard currentTheme != AppThemeSettings.currentTheme else { return }
                AppThemeSettings.currentTheme = currentTheme
            }
        }
    }

    // MARK: - Hotkey

    @ViewBuilder
    private var hotkeySection: some View {
        Section(L("management.hotkey_section")) {
            Toggle(L("management.hotkey_enabled"), isOn: hotkeyEnabledBinding())

            if areHotkeysEnabled {
                ForEach(hotkeyDisplay.rows, id: \.binding.action) { row in
                    hotkeyRow(row)
                }

                if hotkeyDisplay.hasDuplicates {
                    Label(
                        L("management.hotkey_duplicate_warning"),
                        systemImage: "exclamationmark.triangle"
                    )
                    .foregroundStyle(.red)
                }
                ForEach(CarbonHotkeyManager.shared.failedActions, id: \.self) { action in
                    Label(String(format: L("hotkey.unavailable"), action.label), systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                }

                if hotkeyDisplay.hasNonDefaults {
                    HStack {
                        Spacer()
                        Button {
                            recordingAction = nil
                            HotkeySettings.shared.resetAllToDefaults()
                            notifyHotkeySettingsChanged()
                        } label: {
                            Label(
                                L("management.hotkey_reset_all"),
                                systemImage: "arrow.counterclockwise"
                            )
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .buttonStyle(.borderless)
                    }
                }
            }
        }
    }

    private func hotkeyRow(_ row: HotkeyRow) -> some View {
        let action = row.binding.action
        return HStack {
            Text(action.label)
            Spacer()
            if !row.isDefault {
                Button {
                    recordingAction = nil
                    HotkeySettings.shared.resetToDefault(for: action)
                    notifyHotkeySettingsChanged()
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help(L("management.hotkey_reset_default"))
                .accessibilityLabel(L("management.hotkey_reset_default"))
            }
            HotkeyRecorderButton(
                shortcutLabel: row.label,
                actionLabel: action.label,
                isRecording: recordingBinding(for: action),
                onCapture: { code, mods in
                    HotkeySettings.shared.setKeyCode(code, for: action)
                    HotkeySettings.shared.setModifiers(mods, for: action)
                    notifyHotkeySettingsChanged()
                },
                onStartRecording: {
                    CarbonHotkeyManager.shared.unregisterAll()
                },
                onCancelRecording: {
                    notifyHotkeySettingsChanged()
                }
            )
        }
    }

    private func recordingBinding(for action: AppDelegate.KeyboardAction) -> Binding<Bool> {
        Binding(
            get: { recordingAction == action },
            set: { isRecording in
                if isRecording {
                    recordingAction = action
                } else if recordingAction == action {
                    recordingAction = nil
                }
            }
        )
    }

    private func updateHotkeyState(refreshLabels: Bool = false) {
        let bindings = areHotkeysEnabled ? HotkeySettings.shared.buildConfig().bindings : []
        let updated = hotkeyDisplay.updated(bindings: bindings, refreshLabels: refreshLabels) { binding in
            KeyCodeMapper.shortcutDisplayString(keyCode: binding.keyCode, modifiers: binding.modifiers)
        }
        if let updated { hotkeyDisplay = updated }
    }

    // MARK: - Hotkey Bindings

    private func hotkeyEnabledBinding() -> Binding<Bool> {
        Binding(
            get: { areHotkeysEnabled },
            set: { newValue in
                recordingAction = nil
                areHotkeysEnabled = newValue
                HotkeySettings.shared.isEnabled = newValue
                notifyHotkeySettingsChanged()
            }
        )
    }

    private func notifyHotkeySettingsChanged() {
        updateHotkeyState()
        NotificationCenter.default.post(name: AppConstants.hotkeySettingsDidChange, object: nil)
    }

    // MARK: - Update

    @ViewBuilder
    private var updateSection: some View {
        Section(L("management.update_section")) {
            HStack {
                Text(L("management.current_version"))
                Spacer()
                Text("v\(appVersion)")
                    .font(.body.monospaced())
                    .foregroundStyle(.secondary)
            }

            Button(L("management.check_update")) {
                SparkleManager.shared.checkForUpdates(nil)
            }
            .disabled(!canCheckForUpdates)
            // 確認中・ダウンロード中は押せない。状態の変化は KVO で受け取る
            .onReceive(SparkleManager.shared.canCheckForUpdatesPublisher) { canCheckForUpdates = $0 }
        }
    }
}

extension SettingsView {
    struct HotkeyRow {
        let binding: AppDelegate.HotkeyBinding
        let label: String
        let isDefault: Bool
    }

    struct HotkeyDisplay {
        private(set) var rows: [HotkeyRow] = []
        private(set) var hasDuplicates = false
        private(set) var hasNonDefaults = false

        func updated(
            bindings: [AppDelegate.HotkeyBinding],
            refreshLabels: Bool = false,
            label: (AppDelegate.HotkeyBinding) -> String
        ) -> Self? {
            guard refreshLabels || !rows.elementsEqual(bindings, by: { $0.binding == $1 }) else { return nil }
            let updated = bindings.enumerated().map { index, binding in
                // 入力ソースが変わったときだけ、未変更の行もキーボード配列から引き直す。
                if !refreshLabels, rows.indices.contains(index), rows[index].binding == binding {
                    return rows[index]
                }
                return HotkeyRow(binding: binding, label: label(binding), isDefault: HotkeySettings.isDefault(binding))
            }
            return Self(
                rows: updated,
                hasDuplicates: HotkeyInputValidator.containsDuplicates(bindings),
                hasNonDefaults: updated.contains { !$0.isDefault }
            )
        }
    }
}
