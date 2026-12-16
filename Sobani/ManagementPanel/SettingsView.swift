import AppKit
import Combine
import Observation
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    let viewModel: SettingsWindowModel
    private let inputSourceNotifications: NotificationCenter
    private let preferences: AppPreferences
    // ビューの再生成のたびに OS へ問い合わせず、表示とアクティブ化の際に同期する。
    @State private var loginStatus: SMAppService.Status = .notRegistered
    @AppStorage private var isSnapEnabled: Bool
    @AppStorage private var glassEnabled: Bool
    @Environment(\.panelGlass) private var glass
    @State private var ghostAlpha: CGFloat
    @State private var currentLanguage: Language
    @State private var hotkeys: HotkeyEditor

    init(
        viewModel: SettingsWindowModel,
        hotkeys: HotkeyEditor? = nil,
        inputSourceNotifications: NotificationCenter = DistributedNotificationCenter.default()
    ) {
        let preferences = viewModel.preferences
        self.viewModel = viewModel
        self.inputSourceNotifications = inputSourceNotifications
        self.preferences = preferences
        _isSnapEnabled = AppStorage(wrappedValue: false, AppConstants.snapEnabledKey, store: preferences.defaults)
        _glassEnabled = preferences.panelGlassStorage
        _ghostAlpha = State(initialValue: preferences.ghostAlpha)
        _hotkeys = State(initialValue: hotkeys ?? HotkeyEditor(
            settings: HotkeySettings(defaults: preferences.defaults),
            manager: viewModel.hotkeyManager
        ))
        _currentLanguage = State(initialValue: preferences.language)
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
        .scrollContentBackground(glass == .active ? .hidden : .automatic)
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
        // 全件リセットなどで連続する保存通知は、最後にまとめて反映する。
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification, object: preferences.defaults)
            .debounce(for: .milliseconds(50), scheduler: RunLoop.main)) { _ in
            guard viewModel.presentingWindow?.isVisible != false else { return }
            syncPreferences()
        }
        .onReceive(inputSourceNotifications.publisher(for: KeyCodeMapper.inputSourceDidChange)
            .receive(on: RunLoop.main)) { _ in
            hotkeys.sync(refreshLabels: true)
        }
        .onDisappear { hotkeys.cancelRecording() }
    }

    private func syncSettingsFromStorage() {
        guard viewModel.presentingWindow?.isVisible != false else { return }
        loginStatus = viewModel.loginManager.status
        syncPreferences()
    }

    // スライダー操作などの設定保存では、OS のログイン項目を再照会しない。
    private func syncPreferences() {
        let savedGhostAlpha = preferences.ghostAlpha
        if ghostAlpha != savedGhostAlpha {
            ghostAlpha = savedGhostAlpha
        }
        let savedLanguage = preferences.language
        if currentLanguage != savedLanguage { currentLanguage = savedLanguage }
        hotkeys.sync()
    }

    // MARK: - General

    // システム側からの同期では再登録せず、ユーザーの切り替えだけを反映する。
    private var launchAtLogin: Binding<Bool> {
        Binding(get: { loginStatus.isRegistered }, set: { requested in
            loginStatus = viewModel.loginManager.applySelection(requested)
        })
    }

    @ViewBuilder
    private var generalSection: some View {
        Section {
            SettingsSwitch(key: "management.launch_at_login", isOn: launchAtLogin)
            if loginStatus == .requiresApproval {
                Button(L("login.approval_pending")) {
                    viewModel.loginManager.openSystemSettingsIfApprovalRequired()
                }
            }

            SettingsSwitch(key: "management.snap_enabled", isOn: $isSnapEnabled)
        } header: {
            PanelLabel(title: L("management.general"), symbol: "slider.horizontal.3")
        }
    }

    // MARK: - Ghost Mode

    @ViewBuilder
    private var ghostModeSection: some View {
        Section {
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
        } header: {
            PanelLabel(title: L("management.ghost_mode_section"), symbol: AppConstants.ghostModeSymbol)
        }
    }

    // MARK: - Appearance

    @ViewBuilder
    private var appearanceSection: some View {
        Section {
            Picker(L("management.language"), selection: Binding(get: { currentLanguage }, set: { language in
                currentLanguage = language
                preferences.language = language
            })) {
                ForEach(Language.allCases, id: \.rawValue) { language in
                    Text(language.displayName).tag(language)
                }
            }
            .pickerStyle(.menu)

            if #available(macOS 26, *) {
                glassToggle
            }
        } header: {
            PanelLabel(title: L("management.appearance"), symbol: "paintpalette")
        }
    }

    @available(macOS 26, *)
    private var glassToggle: some View {
        let description = L(glass == .suspended
            ? "management.liquid_glass_suspended"
            : "management.liquid_glass_description")
        return SettingsSwitch(key: "management.liquid_glass", isOn: $glassEnabled, detail: description)
    }

    // MARK: - Hotkey

    @ViewBuilder
    private var hotkeySection: some View {
        Section {
            SettingsSwitch(key: "management.hotkey_enabled", isOn: Binding(
                get: { hotkeys.isEnabled },
                set: { hotkeys.setEnabled($0) }
            ), size: .regular)

            if hotkeys.isEnabled {
                ForEach(hotkeys.display.rows) { row in
                    hotkeyRow(row)
                }

                if hotkeys.display.hasDuplicates {
                    Label(
                        L("management.hotkey_duplicate_warning"),
                        systemImage: "exclamationmark.triangle"
                    )
                }
                ForEach(hotkeys.manager.failedActions, id: \.self) { action in
                    Label(String(format: L("hotkey.unavailable"), action.label), systemImage: "exclamationmark.triangle")
                }

                if hotkeys.display.hasNonDefaults {
                    HStack {
                        Spacer()
                        Button {
                            hotkeys.reset()
                        } label: {
                            Label(
                                L("management.hotkey_reset_all"),
                                systemImage: "arrow.counterclockwise"
                            )
                        }
                        .font(.caption)
                        .foregroundStyle(PanelPalette.supportingText)
                        .buttonStyle(.borderless)
                    }
                }
            }
        } header: {
            PanelLabel(title: L("management.hotkey_section"), symbol: "keyboard")
        }
    }

    private func hotkeyRow(_ row: HotkeyEditor.HotkeyRow) -> some View {
        let action = row.binding.action
        return HStack {
            Text(action.label)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            if !row.isDefault {
                Button {
                    hotkeys.reset(action)
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help(L("management.hotkey_reset_default"))
                .accessibilityLabel(L("management.hotkey_reset_default"))
            }
            HotkeyRecorderButton(editor: hotkeys, action: action, shortcutLabel: row.label)
                .fixedSize()
        }
    }

    // MARK: - Update

    @ViewBuilder
    private var updateSection: some View {
        Section {
            HStack {
                Text(L("management.current_version"))
                Spacer()
                Text("v\(AppConstants.versionInfo.version)")
                    .font(.body.monospaced())
                    .foregroundStyle(PanelPalette.supportingText)
            }

            UpdateCheckButton(manager: viewModel.updater)
        } header: {
            PanelLabel(title: L("management.update_section"), symbol: "arrow.triangle.2.circlepath")
        }
    }
}

private struct SettingsSwitch: View {
    let key: String
    @Binding var isOn: Bool
    var detail: String?
    var size: ControlSize = .mini

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(L(key))
                if let detail {
                    Text(detail)
                        .font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { isOn.toggle() }
            .accessibilityHidden(true)
            SettingsSwitchControl(key: key, isOn: $isOn, detail: detail)
                .controlSize(size)
                .fixedSize()
        }
    }
}

// macOS のバージョンや支援技術の起動状態によらず、操作対象自体に名前と説明を渡す。
private struct SettingsSwitchControl: NSViewRepresentable {
    let key: String
    @Binding var isOn: Bool
    let detail: String?

    func makeCoordinator() -> Coordinator {
        Coordinator(selection: $isOn)
    }

    func makeNSView(context: Context) -> NSSwitch {
        let control = NSSwitch()
        control.target = context.coordinator
        control.action = #selector(Coordinator.change(_:))
        return control
    }

    func updateNSView(_ control: NSSwitch, context: Context) {
        context.coordinator.selection = $isOn
        control.controlSize = context.environment.controlSize == .mini ? .mini : .regular
        control.state = isOn ? .on : .off
        control.setAccessibilityIdentifier(key)
        control.setAccessibilityLabel(L(key))
        control.setAccessibilityHelp(detail)
    }

    @MainActor final class Coordinator: NSObject {
        var selection: Binding<Bool>

        init(selection: Binding<Bool>) {
            self.selection = selection
        }

        @objc func change(_ sender: NSSwitch) {
            selection.wrappedValue = sender.state == .on
        }
    }
}

struct UpdateCheckButton: View {
    let manager: SparkleManager
    @State private var canCheckForUpdates: Bool

    init(manager: SparkleManager) {
        self.manager = manager
        _canCheckForUpdates = State(initialValue: false)
    }

    var body: some View {
        Button(L("management.check_update")) {
            manager.checkForUpdates(nil)
        }
        .disabled(!canCheckForUpdates)
        .onReceive(manager.canCheckForUpdatesPublisher) { canCheckForUpdates = $0 }
    }
}

// MARK: - HotkeyEditor

@MainActor @Observable
final class HotkeyEditor {
    private let settings: HotkeySettings
    private let shortcutLabel: (AppDelegate.HotkeyBinding) -> String
    let manager: CarbonHotkeyManager
    private(set) var isEnabled = false
    private(set) var recordingAction: AppDelegate.KeyboardAction?
    private(set) var display = HotkeyDisplay()
    @ObservationIgnored private var hasLoaded = false

    init(
        settings: HotkeySettings = .shared,
        manager: CarbonHotkeyManager = .shared,
        shortcutLabel: @escaping (AppDelegate.HotkeyBinding) -> String = {
            KeyCodeMapper.shortcutDisplayString(keyCode: $0.keyCode, modifiers: $0.modifiers)
        }
    ) {
        self.settings = settings
        self.manager = manager
        self.shortcutLabel = shortcutLabel
    }

    func beginRecording(_ action: AppDelegate.KeyboardAction) {
        guard isEnabled else { return }
        // 行を移るたびに解除と再登録を繰り返さない。
        if recordingAction == nil { manager.unregisterAll() }
        recordingAction = action
    }

    func cancelRecording(_ action: AppDelegate.KeyboardAction? = nil) {
        guard let recordingAction, action == nil || action == recordingAction else { return }
        finishEditing()
    }

    func capture(_ code: UInt16, modifiers: NSEvent.ModifierFlags, for action: AppDelegate.KeyboardAction) {
        guard recordingAction == action else { return }
        if settings.isEnabled {
            settings.setKeyCode(code, for: action)
            settings.setModifiers(modifiers, for: action)
        }
        finishEditing()
    }

    func setEnabled(_ enabled: Bool) {
        guard enabled != isEnabled else { return }
        settings.isEnabled = enabled
        finishEditing()
    }

    func reset(_ action: AppDelegate.KeyboardAction? = nil) {
        if let action {
            settings.resetToDefault(for: action)
        } else {
            settings.resetAllToDefaults()
        }
        finishEditing()
    }

    private func finishEditing() {
        recordingAction = nil
        reload(refreshLabels: false, register: true)
    }

    func sync(refreshLabels: Bool = false) {
        reload(refreshLabels: refreshLabels, register: false)
    }

    private func reload(refreshLabels: Bool, register: Bool) {
        let enabled = settings.isEnabled
        if enabled != isEnabled { isEnabled = enabled }
        if !enabled, recordingAction != nil { recordingAction = nil }
        let config = enabled ? settings.buildConfig() : AppDelegate.HotkeyConfig(bindings: [])
        let updated = display.updated(bindings: config.bindings, refreshLabels: refreshLabels, label: shortcutLabel)
        // 初回表示とキーボード配列の変更だけでは、登録済みのキーを取り直さない。
        let changedExternally = hasLoaded && !register && recordingAction == nil && updated != nil
            && (!refreshLabels || !display.matches(config.bindings))
        if let updated { display = updated }
        hasLoaded = true
        if register || changedExternally { manager.registerAll(config: config) }
    }
}

extension HotkeyEditor {
    // 同じ Form に並ぶ登録失敗の警告はアクションそのものを ID に使う。
    struct HotkeyRowID: Hashable {
        let action: AppDelegate.KeyboardAction
    }

    struct HotkeyRow: Identifiable {
        var id: HotkeyRowID { HotkeyRowID(action: binding.action) }
        let binding: AppDelegate.HotkeyBinding
        let label: String
        let isDefault: Bool
    }

    struct HotkeyDisplay {
        private(set) var rows: [HotkeyRow] = []
        private(set) var hasDuplicates = false
        private(set) var hasNonDefaults = false

        func matches(_ bindings: [AppDelegate.HotkeyBinding]) -> Bool {
            rows.elementsEqual(bindings, by: { $0.binding == $1 })
        }

        func updated(
            bindings: [AppDelegate.HotkeyBinding],
            refreshLabels: Bool = false,
            label: (AppDelegate.HotkeyBinding) -> String
        ) -> Self? {
            guard refreshLabels || !matches(bindings) else { return nil }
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
