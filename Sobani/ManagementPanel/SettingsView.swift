import Combine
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
    @State private var areHotkeysEnabled = HotkeySettings.shared.isEnabled
    @State private var hotkeyBindings: [AppDelegate.HotkeyBinding] = []
    @State private var hotkeyLabels: [AppDelegate.KeyboardAction: String] = [:]
    @State private var recordingAction: AppDelegate.KeyboardAction?
    @State private var hasDuplicateHotkeys = false
    @State private var hasNonDefaultHotkeys = false
    @State private var canCheckForUpdates = false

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
            updateHotkeyState()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            guard let window = note.object as? NSWindow, window === viewModel.presentingWindow else { return }
            syncSettingsFromStorage()
            updateHotkeyState()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            syncSettingsFromStorage()
        }
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: RunLoop.main)) { _ in
            syncSettingsFromStorage()
        }
        .onReceive(DistributedNotificationCenter.default().publisher(for: KeyCodeMapper.inputSourceDidChange)
            .receive(on: RunLoop.main)) { _ in
            updateHotkeyState()
        }
        .onDisappear {
            guard recordingAction != nil else { return }
            recordingAction = nil
            notifyHotkeySettingsChanged()
        }
    }

    private func syncSettingsFromStorage() {
        let launchEnabled = LaunchAtLoginManager.shared.isRegistered
        needsLoginApproval = LaunchAtLoginManager.shared.status == .requiresApproval
        if isLaunchAtLogin != launchEnabled { isLaunchAtLogin = launchEnabled }
        let snapEnabled = SnapSettings.isEnabled
        if isSnapEnabled != snapEnabled { isSnapEnabled = snapEnabled }
        let savedGhostAlpha = GhostModeSettings.globalAlpha
        if ghostAlpha != savedGhostAlpha {
            ghostAlpha = savedGhostAlpha
        }
        let savedTheme = AppThemeSettings.currentTheme
        if currentTheme != savedTheme { currentTheme = savedTheme }
        let savedLanguage = LanguageManager.shared.currentLanguage
        if currentLanguage != savedLanguage { currentLanguage = savedLanguage }
        let savedHotkeyEnabled = HotkeySettings.shared.isEnabled
        if areHotkeysEnabled != savedHotkeyEnabled { areHotkeysEnabled = savedHotkeyEnabled }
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
                    guard ghostAlpha != GhostModeSettings.globalAlpha else { return }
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

            if areHotkeysEnabled {
                ForEach(hotkeyBindings, id: \.action) { binding in
                    hotkeyRow(binding: binding)
                }

                if hasDuplicateHotkeys {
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

                if hasNonDefaultHotkeys {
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

    private func hotkeyRow(binding: AppDelegate.HotkeyBinding) -> some View {
        let action = binding.action
        return HStack {
            Text(action.label)
            Spacer()
            if !HotkeySettings.isDefault(binding) {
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
                shortcutLabel: hotkeyLabels[action, default: ""],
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

    private func updateHotkeyState() {
        let bindings = HotkeySettings.shared.buildConfig().bindings
        hotkeyBindings = bindings
        let shortcuts = bindings.map { (keyCode: $0.keyCode, modifiers: $0.modifiers) }
        hasDuplicateHotkeys = HotkeyInputValidator.containsDuplicates(shortcuts)
        hasNonDefaultHotkeys = bindings.contains { !HotkeySettings.isDefault($0) }
        hotkeyLabels = Dictionary(uniqueKeysWithValues: bindings.map { binding in
            (binding.action, KeyCodeMapper.shortcutDisplayString(keyCode: binding.keyCode, modifiers: binding.modifiers))
        })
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
