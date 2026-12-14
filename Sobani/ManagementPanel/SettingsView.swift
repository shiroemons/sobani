import ServiceManagement
import SwiftUI

struct SettingsView: View {
    let viewModel: ManagementPanelViewModel
    private let appVersion = AppConstants.appVersion
    @State private var isLaunchAtLogin = LaunchAtLoginManager.shared.isRegistered
    @State private var needsLoginApproval = LaunchAtLoginManager.shared.status == .requiresApproval
    @State private var isSnapEnabled = SnapSettings.isEnabled
    @State private var ghostAlpha = GhostModeSettings.globalAlpha
    @State private var currentTheme = AppThemeSettings.currentTheme
    @State private var currentLanguage = LanguageManager.shared.currentLanguage
    @State private var hotkeySettingsVersion = 0
    @State private var recordingAction: AppDelegate.KeyboardAction?
    @State private var hasDuplicateHotkeys = false
    @State private var hasNonDefaultHotkeys = false
    @State private var hotkeyDebounceTask: Task<Void, Never>?
    @State private var canCheckForUpdates = false

    var body: some View {
        Form {
            generalSection
            ghostModeSection
            appearanceSection
            hotkeySection
                .id(hotkeySettingsVersion)
            updateSection
        }
        .formStyle(.grouped)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            syncSettingsFromStorage()
            updateHotkeyState()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            guard let window = note.object as? NSWindow, window === viewModel.presentingWindow else { return }
            syncSettingsFromStorage()
            updateHotkeyState()
        }
        .onDisappear {
            // 保留中のデバウンスまたは録音状態があれば、画面離脱時に確実にホットキー再登録を反映する
            let needsNotify = hotkeyDebounceTask != nil || recordingAction != nil
            hotkeyDebounceTask?.cancel()
            hotkeyDebounceTask = nil
            recordingAction = nil
            if needsNotify {
                NotificationCenter.default.post(name: AppConstants.hotkeySettingsDidChange, object: nil)
            }
        }
    }

    private func syncSettingsFromStorage() {
        let launchEnabled = LaunchAtLoginManager.shared.isRegistered
        needsLoginApproval = LaunchAtLoginManager.shared.status == .requiresApproval
        if isLaunchAtLogin != launchEnabled { isLaunchAtLogin = launchEnabled }
        let snapEnabled = SnapSettings.isEnabled
        if isSnapEnabled != snapEnabled { isSnapEnabled = snapEnabled }
        let savedGhostAlpha = GhostModeSettings.globalAlpha
        if abs(ghostAlpha - savedGhostAlpha) >= AppConstants.floatingPointTolerance {
            ghostAlpha = savedGhostAlpha
        }
        let savedTheme = AppThemeSettings.currentTheme
        if currentTheme != savedTheme { currentTheme = savedTheme }
        let savedLanguage = LanguageManager.shared.currentLanguage
        if currentLanguage != savedLanguage { currentLanguage = savedLanguage }
    }

    // MARK: - General

    @ViewBuilder
    private var generalSection: some View {
        Section(L("management.general")) {
            Toggle(L("management.launch_at_login"), isOn: $isLaunchAtLogin)
                .onChange(of: isLaunchAtLogin) { _, requested in
                    let manager = LaunchAtLoginManager.shared
                    guard requested != manager.isRegistered else { return }
                    do {
                        try manager.setEnabled(requested)
                        if requested {
                            manager.openSystemSettingsIfApprovalRequired()
                        }
                    } catch {
                        if !manager.openSystemSettingsIfApprovalRequired() {
                            AlertFactory.make(style: .warning, messageText: error.localizedDescription).runModal()
                        }
                    }
                    isLaunchAtLogin = manager.isRegistered
                    needsLoginApproval = manager.status == .requiresApproval
                }
            if needsLoginApproval {
                Button(L("login.approval_pending")) {
                    LaunchAtLoginManager.shared.openSystemSettingsIfApprovalRequired()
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
                    value: $ghostAlpha,
                    range: AppConstants.ghostModeAlphaMin...AppConstants.ghostModeAlphaMax,
                    valueFont: .body.monospaced()
                )
                .onChange(of: ghostAlpha) {
                    guard abs(ghostAlpha - GhostModeSettings.globalAlpha) >= AppConstants.floatingPointTolerance else {
                        return
                    }
                    viewModel.applyGlobalGhostAlpha(ghostAlpha)
                }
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
                guard currentLanguage != LanguageManager.shared.currentLanguage else { return }
                LanguageManager.shared.currentLanguage = currentLanguage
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

            if HotkeySettings.isEnabled {
                ForEach(AppDelegate.KeyboardAction.allCases, id: \.self) { action in
                    hotkeyRow(action: action)
                }

                if hasDuplicateHotkeys {
                    Label(
                        L("management.hotkey_duplicate_warning"),
                        systemImage: "exclamationmark.triangle"
                    )
                    .foregroundStyle(.red)
                } else {
                    ForEach(CarbonHotkeyManager.shared.failedActions, id: \.self) { action in
                        Label(String(format: L("hotkey.unavailable"), action.label), systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    }
                }

                if hasNonDefaultHotkeys {
                    HStack {
                        Spacer()
                        Button {
                            recordingAction = nil
                            HotkeySettings.resetAllToDefaults()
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

    private func hotkeyRow(action: AppDelegate.KeyboardAction) -> some View {
        HStack {
            Text(action.label)
            Spacer()
            if !HotkeySettings.isDefault(for: action) {
                Button {
                    recordingAction = nil
                    HotkeySettings.resetToDefault(for: action)
                    notifyHotkeySettingsChanged()
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help(L("management.hotkey_reset_default"))
            }
            HotkeyRecorderButton(
                keyCode: HotkeySettings.keyCode(for: action),
                modifiers: HotkeySettings.modifiers(for: action),
                isRecording: recordingBinding(for: action),
                onCapture: { code, mods in
                    HotkeySettings.setKeyCode(code, for: action)
                    HotkeySettings.setModifiers(mods, for: action)
                    notifyHotkeySettingsChanged(immediate: true)
                },
                onStartRecording: {
                    hotkeyDebounceTask?.cancel()
                    hotkeyDebounceTask = nil
                    CarbonHotkeyManager.shared.unregisterAll()
                },
                onCancelRecording: {
                    NotificationCenter.default.post(name: AppConstants.hotkeySettingsDidChange, object: nil)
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

    private func updateHotkeyState() {
        let shortcuts = AppDelegate.KeyboardAction.allCases.map { action in
            (
                keyCode: HotkeySettings.keyCode(for: action),
                modifiers: HotkeySettings.modifiers(for: action)
            )
        }
        hasDuplicateHotkeys = HotkeyInputValidator.containsDuplicates(shortcuts)
        hasNonDefaultHotkeys = AppDelegate.KeyboardAction.allCases.contains {
            !HotkeySettings.isDefault(for: $0)
        }
    }

    // MARK: - Hotkey Bindings

    private func hotkeyEnabledBinding() -> Binding<Bool> {
        Binding(
            get: { HotkeySettings.isEnabled },
            set: { newValue in
                recordingAction = nil
                HotkeySettings.isEnabled = newValue
                notifyHotkeySettingsChanged()
            }
        )
    }

    private func notifyHotkeySettingsChanged(immediate: Bool = false) {
        hotkeySettingsVersion += 1
        updateHotkeyState()
        hotkeyDebounceTask?.cancel()
        hotkeyDebounceTask = nil
        if immediate {
            NotificationCenter.default.post(name: AppConstants.hotkeySettingsDidChange, object: nil)
            return
        }
        hotkeyDebounceTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            NotificationCenter.default.post(name: AppConstants.hotkeySettingsDidChange, object: nil)
        }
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
