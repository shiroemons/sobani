import Cocoa
import os.log

@MainActor
final class OnboardingWindowController: NSObject, NSWindowDelegate {
    private var panel: NSPanel?
    private var glassActive = false
    var contentContainer: NSView?
    private var currentStep = 0
    private let totalSteps = 4
    private let onboardingManager: OnboardingManager
    let hotkeySettings: HotkeySettings
    let hotkeyManager: CarbonHotkeyManager
    private var onComplete: (() -> Void)?
    var onAddImage: (() -> Void)?
    var onFinish: (() -> Void)?
    private var observers: [NSObjectProtocol] = []
    private var inputSourceObserver: NSObjectProtocol?
    private let logger = Logger(category: "OnboardingWindowController")
    static let iconSize: CGFloat = 48
    static let contentPadding: CGFloat = 40
    private static let dotSize: CGFloat = 8
    private static let dotSpacing: CGFloat = 12
    private static let rowHeight: CGFloat = 56
    private static let titleY: CGFloat = 320
    private static let descriptionY: CGFloat = 280
    private static let iconY: CGFloat = 360
    private static let pageIndicatorY: CGFloat = 75
    private static let navigationButtonY: CGFloat = 35
    private static let finishDelay: TimeInterval = 0.3

    init(
        onboardingManager: OnboardingManager = .shared,
        hotkeySettings: HotkeySettings = .shared,
        hotkeyManager: CarbonHotkeyManager = .shared
    ) {
        self.onboardingManager = onboardingManager
        self.hotkeySettings = hotkeySettings
        self.hotkeyManager = hotkeyManager
        super.init()
    }

    isolated deinit {
        removeObservers()
    }

    /// ガイドを表示中か。表示中に開き直すときは新しいコントローラーを作らず `bringToFront()` を使う。
    var isVisible: Bool {
        panel?.isVisible ?? false
    }

    /// 表示中のガイドを最前面に出す。
    func bringToFront() {
        guard let panel else { return }
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func show(onComplete: (() -> Void)? = nil) {
        if panel != nil {
            bringToFront()
            return
        }
        self.onComplete = onComplete

        let width = AppConstants.Onboarding.width
        let height = AppConstants.Onboarding.height
        let panelRect = NSRect(x: 0, y: 0, width: width, height: height)

        let newPanel = NSPanel(
            contentRect: panelRect,
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        newPanel.title = L("onboarding.title")
        newPanel.level = SobaniWindowLevel.editor
        newPanel.hidesOnDeactivate = false
        newPanel.delegate = self
        newPanel.isReleasedWhenClosed = false
        newPanel.center()

        // ページ遷移と言語変更では本文のみ差し替え、背景と設定の監視を残す。
        let root = NSView(frame: panelRect)
        let container = NSView(frame: panelRect)
        root.addSubview(container)
        contentContainer = container
        newPanel.installPanelBackground(in: root, defaults: hotkeySettings.defaults) { [weak self, weak container] active in
            self?.glassActive = active
            container?.updatePanelButtons(glass: active)
        }

        currentStep = 0
        buildCurrentStep()

        newPanel.makeKeyAndOrderFront(nil)
        NSApp.activate()
        panel = newPanel

        installObservers()
        logger.info("Onboarding window shown")
    }

    private func installObservers() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: .languageDidChange,
            object: nil,
            queue: .main
        ) { @Sendable [weak self] _ in
            MainActor.assumeIsolated {
                self?.rebuildForLanguageChange()
            }
        })
        let refreshHotkeys: @Sendable (Notification) -> Void = { [weak self] _ in
            MainActor.assumeIsolated { self?.rebuildHotkeyStep() }
        }
        observers.append(center.addObserver(
            forName: CarbonHotkeyManager.registrationDidChange, object: hotkeyManager, queue: .main,
            using: refreshHotkeys
        ))
        inputSourceObserver = DistributedNotificationCenter.default().addObserver(
            forName: KeyCodeMapper.inputSourceDidChange, object: nil, queue: .main, using: refreshHotkeys
        )
    }

    private func removeObservers() {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        observers.removeAll()
        if let inputSourceObserver {
            DistributedNotificationCenter.default().removeObserver(inputSourceObserver)
            self.inputSourceObserver = nil
        }
    }

    // MARK: - NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        complete()
    }

    // MARK: - Private

    private func teardown() {
        removeObservers()
        panel?.delegate = nil
        panel = nil
        contentContainer = nil
    }

    private func complete() {
        onboardingManager.markCompleted()
        let savedOnComplete = onComplete
        onComplete = nil
        onAddImage = nil
        onFinish = nil
        teardown()
        savedOnComplete?()
        logger.info("Onboarding completed")
    }

    private func rebuildForLanguageChange() {
        panel?.title = L("onboarding.title")
        buildCurrentStep()
    }

    private func rebuildHotkeyStep() {
        guard currentStep == 1 || currentStep == 2 else { return }
        buildCurrentStep()
    }

    private func buildCurrentStep() {
        guard let container = contentContainer else { return }
        container.subviews.forEach { $0.removeFromSuperview() }

        switch currentStep {
        case 0: buildStep1(in: container)
        case 1: buildStep2(in: container)
        case 2: buildStep3Hotkey(in: container)
        case 3: buildStep4(in: container)
        default: break
        }

        buildPageIndicator(in: container)
        buildNavigationButtons(in: container)
        container.updatePanelButtons(glass: glassActive)
    }

    private func goToStep(_ step: Int) {
        guard step >= 0, step < totalSteps else { return }
        currentStep = step
        buildCurrentStep()
    }

    // MARK: - Page Indicator

    func buildPageIndicator(in container: NSView) {
        let width = container.bounds.width
        let frames = Self.pageIndicatorDotFrames(
            totalSteps: totalSteps, containerWidth: width,
            dotSize: Self.dotSize, dotSpacing: Self.dotSpacing
        )
        let y: CGFloat = Self.pageIndicatorY

        for (step, frame) in frames.enumerated() {
            let dot = NSBox(
                frame: NSRect(x: frame.origin.x, y: y, width: frame.width, height: frame.height))
            dot.boxType = .custom
            dot.borderWidth = 0
            dot.titlePosition = .noTitle
            dot.cornerRadius = Self.dotSize / 2
            dot.fillColor = step == currentStep ? .controlAccentColor : .separatorColor
            container.addSubview(dot)
        }
    }

    // MARK: - Navigation Buttons

    func buildNavigationButtons(in container: NSView) {
        let width = container.bounds.width
        let buttonY: CGFloat = Self.navigationButtonY
        let config = Self.navigationButtonConfig(currentStep: currentStep, totalSteps: totalSteps)

        let buttonWidth = Self.navigationButtonWidth
        let buttonHeight = Self.navigationButtonHeight
        let margin = Self.navigationSideMargin
        let trailingX = width - margin - buttonWidth

        if config.showBack {
            let backButton = NSButton(
                title: L("onboarding.button.prev"), target: self, action: #selector(prevStep))
            backButton.frame = NSRect(x: margin, y: buttonY, width: buttonWidth, height: buttonHeight)
            backButton.bezelStyle = .rounded
            container.addSubview(backButton)
        }

        if config.showSkip {
            let skipButton = NSButton(
                title: L("onboarding.button.skip"), target: self, action: #selector(skipOnboarding))
            skipButton.frame = NSRect(
                x: (width - buttonWidth) / 2, y: buttonY, width: buttonWidth, height: buttonHeight)
            skipButton.bezelStyle = .rounded
            skipButton.isBordered = false
            skipButton.font = NSFont.systemFont(ofSize: Self.smallFontSize)
            container.addSubview(skipButton)

            let skipHint = NSTextField(wrappingLabelWithString: L("onboarding.skipHint"))
            skipHint.frame = NSRect(
                x: margin, y: buttonY - Self.skipHintOffsetY,
                width: width - margin * 2, height: Self.skipHintHeight)
            skipHint.font = NSFont.systemFont(ofSize: Self.skipHintFontSize)
            skipHint.textColor = .labelColor
            skipHint.alignment = .center
            skipHint.isEditable = false
            skipHint.isSelectable = false
            skipHint.isBordered = false
            skipHint.drawsBackground = false
            container.addSubview(skipHint)
        }

        if config.showNext {
            let nextButton = NSButton(
                title: L("onboarding.button.next"), target: self, action: #selector(nextStep))
            nextButton.frame = NSRect(x: trailingX, y: buttonY, width: buttonWidth, height: buttonHeight)
            nextButton.bezelStyle = .rounded
            nextButton.keyEquivalent = "\r"
            container.addSubview(nextButton)
        }

        if config.showStart {
            let startButton = NSButton(
                title: L("onboarding.button.start"), target: self,
                action: #selector(finishOnboarding))
            let startWidth = Self.startButtonWidth
            startButton.frame = NSRect(
                x: (width - startWidth) / 2, y: buttonY, width: startWidth, height: buttonHeight)
            startButton.bezelStyle = .rounded
            startButton.keyEquivalent = "\r"
            container.addSubview(startButton)
        }

        if config.showClose {
            let closeButton = NSButton(
                title: L("onboarding.button.close"), target: self,
                action: #selector(skipOnboarding))
            closeButton.frame = NSRect(x: trailingX, y: buttonY, width: buttonWidth, height: buttonHeight)
            closeButton.bezelStyle = .rounded
            container.addSubview(closeButton)
        }
    }

    // MARK: - Actions

    @objc private func nextStep() {
        goToStep(currentStep + 1)
    }

    @objc private func prevStep() {
        goToStep(currentStep - 1)
    }

    @objc private func addImageFromOnboarding() {
        let addHandler = onAddImage
        panel?.close()
        addHandler?()
    }

    @objc private func skipOnboarding() {
        panel?.close()
    }

    @objc private func finishOnboarding() {
        // panel.close() が同期で complete() → onComplete を呼ぶため、onFinish を先に退避する
        let finishHandler = onFinish
        panel?.close()
        guard let finishHandler else { return }
        DispatchQueue.main.asyncAfter(
            deadline: .now() + Self.finishDelay
        ) { @Sendable in
            MainActor.assumeIsolated {
                finishHandler()
            }
        }
    }

}

// MARK: - Step Layout Constants

extension OnboardingWindowController {
    // MARK: Step 共通
    static let smallFontSize: CGFloat = 12
    static let titleHeight: CGFloat = 30
    static let titleFontSize: CGFloat = 20
    static let descriptionFontSize: CGFloat = 14

    // MARK: ナビゲーションボタン
    private static let navigationButtonWidth: CGFloat = 80
    private static let navigationButtonHeight: CGFloat = 32
    private static let navigationSideMargin: CGFloat = 20
    private static let startButtonWidth: CGFloat = 110
    private static let skipHintOffsetY: CGFloat = 20
    private static let skipHintHeight: CGFloat = 16
    private static let skipHintFontSize: CGFloat = 10

    // MARK: Step 1: メニューバーアイコンイラスト
    private static let step1IconBackgroundWidth: CGFloat = 36
    private static let step1IconBackgroundHeight: CGFloat = 28
    private static let step1IconBackgroundY: CGFloat = 218
    private static let step1IconBackgroundCornerRadius: CGFloat = 6
    private static let step1StatusIconSize: CGFloat = 18
    private static let step1StatusIconY: CGFloat = 223
    private static let step1HintY: CGFloat = 160
    private static let step1HintHeight: CGFloat = 50

    // MARK: Step 2: 操作一覧
    private static let step2TitleY: CGFloat = 420
    private static let step2StartY: CGFloat = 380
    private static let step2IconX: CGFloat = 110
    private static let step2LabelX: CGFloat = 150
    private static let step2LabelYOffset: CGFloat = 4
    private static let step2DescriptionYOffset: CGFloat = -14
    private static let step2HintYOffset: CGFloat = -31
    private static let step2SeparatorYOffset: CGFloat = -33
    private static let step2ContentInset: CGFloat = 190
    private static let step2SeparatorInset: CGFloat = 240
    private static let step2SymbolSize: CGFloat = 24
    static let step2LabelFontSize: CGFloat = 13
    private static let step2HintFontSize: CGFloat = 11

    // MARK: Step 3: グローバルホットキー
    static let step3IconY: CGFloat = 380
    static let step3TitleY: CGFloat = 340
    static let step3HotkeyStartY: CGFloat = 305
    static let step3HotkeyRowHeight: CGFloat = 22
    static let step3HotkeyX: CGFloat = 80
    static let step3HotkeyInset: CGFloat = 160
    static let step3HotkeyKeyWidth: CGFloat = 120
    static let step3HotkeyLabelHeight: CGFloat = 20
    static let step3HintHeight: CGFloat = 36
    static let step3HintY: CGFloat = 172

    // MARK: Step 4: はじめよう
    private static let step4DescriptionY: CGFloat = 250
    private static let step4DescriptionHeight: CGFloat = 60
    private static let step4CTAY: CGFloat = 200
    private static let step4CTAWidth: CGFloat = 200
    private static let step4CTAHeight: CGFloat = 36
}

// MARK: - Step Builders

extension OnboardingWindowController {
    // MARK: - Step 1: Welcome

    func buildStep1(in container: NSView) {
        let width = container.bounds.width

        let iconView = makeSymbolView("star.fill", size: Self.iconSize)
        iconView.frame.origin = CGPoint(x: (width - Self.iconSize) / 2, y: Self.iconY)
        container.addSubview(iconView)

        let titleLabel = makeTitleLabel(L("onboarding.step1.title"))
        titleLabel.frame = NSRect(
            x: Self.contentPadding, y: Self.titleY,
            width: width - Self.contentPadding * 2, height: Self.titleHeight)
        container.addSubview(titleLabel)

        let desc1 = makeDescriptionLabel(L("onboarding.step1.description1"))
        desc1.frame = NSRect(
            x: Self.contentPadding, y: Self.descriptionY,
            width: width - Self.contentPadding * 2, height: 40)
        container.addSubview(desc1)

        // Simulated menu bar icon display
        let bgWidth = Self.step1IconBackgroundWidth
        let bgHeight = Self.step1IconBackgroundHeight
        let iconBackground = NSBox(frame: NSRect(
            x: (width - bgWidth) / 2, y: Self.step1IconBackgroundY,
            width: bgWidth, height: bgHeight))
        iconBackground.boxType = .custom
        iconBackground.borderWidth = 0
        iconBackground.titlePosition = .noTitle
        iconBackground.cornerRadius = Self.step1IconBackgroundCornerRadius
        iconBackground.fillColor = NSColor.controlAccentColor.withAlphaComponent(0.15)
        container.addSubview(iconBackground)

        let statusSize = Self.step1StatusIconSize
        let statusIcon = makeSymbolView("person.fill", size: statusSize)
        statusIcon.frame = NSRect(
            x: (width - statusSize) / 2, y: Self.step1StatusIconY,
            width: statusSize, height: statusSize)
        container.addSubview(statusIcon)

        let hintLabel = makeDescriptionLabel(L("onboarding.step1.hint"))
        hintLabel.frame = NSRect(
            x: Self.contentPadding, y: Self.step1HintY,
            width: width - Self.contentPadding * 2, height: Self.step1HintHeight)
        hintLabel.textColor = .labelColor
        hintLabel.font = NSFont.systemFont(ofSize: Self.smallFontSize)
        container.addSubview(hintLabel)
    }

    // MARK: - Step 2: Basic Operations

    func buildStep2(in container: NSView) {
        let width = container.bounds.width

        let titleLabel = makeTitleLabel(L("onboarding.step2.title"))
        titleLabel.frame = NSRect(
            x: Self.contentPadding, y: Self.step2TitleY,
            width: width - Self.contentPadding * 2, height: Self.titleHeight)
        container.addSubview(titleLabel)

        let symbols = [
            "hand.draw", "scroll", "contextualmenu.and.cursorarrow", "eye", "face.dashed"]
        let hotkey = hotkeyRows(actions: [.toggleVisibility]).first
        let labels = [
            L("onboarding.step2.dragLabel"), L("onboarding.step2.scrollLabel"),
            L("onboarding.step2.rightClickLabel"), hotkey?.key ?? L("onboarding.hotkey.unavailable"),
            L("onboarding.step2.ghostLabel")
        ]
        let descriptions = [
            L("onboarding.step2.drag"), L("onboarding.step2.scroll"),
            L("onboarding.step2.rightClick"), hotkey == nil ? L("onboarding.hotkey.disabled") : L("onboarding.step2.hotkey"),
            L("onboarding.step2.ghost")
        ]
        let hints: [String?] = [
            L("onboarding.step2.dragHint"), L("onboarding.step2.scrollHint"),
            nil, hotkey == nil ? nil : L("onboarding.step2.hotkeyHint"), nil
        ]

        let rowHeight = Self.rowHeight
        let startY = Self.step2StartY
        let iconX = Self.step2IconX
        let labelX = Self.step2LabelX
        let contentWidth = width - Self.step2ContentInset

        for index in 0..<symbols.count {
            let rowY = startY - CGFloat(index) * rowHeight
            let content = StepRowContent(
                symbol: symbols[index], label: labels[index],
                description: descriptions[index], hint: hints[index])
            let context = StepRowContext(
                rowY: rowY, iconX: iconX, labelX: labelX,
                contentWidth: contentWidth, containerWidth: width,
                addSeparator: index < symbols.count - 1
            )
            buildStepRow(in: container, content: content, context: context)
        }
    }

    // MARK: - Step 4: Get Started

    func buildStep4(in container: NSView) {
        let width = container.bounds.width

        let iconView = makeSymbolView("party.popper", size: Self.iconSize)
        iconView.frame.origin = CGPoint(x: (width - Self.iconSize) / 2, y: Self.iconY)
        container.addSubview(iconView)

        let titleLabel = makeTitleLabel(L("onboarding.step4.title"))
        titleLabel.frame = NSRect(
            x: Self.contentPadding, y: Self.titleY,
            width: width - Self.contentPadding * 2, height: Self.titleHeight)
        container.addSubview(titleLabel)

        let descLabel = makeDescriptionLabel(L("onboarding.step4.description"))
        descLabel.frame = NSRect(
            x: Self.contentPadding, y: Self.step4DescriptionY,
            width: width - Self.contentPadding * 2, height: Self.step4DescriptionHeight)
        container.addSubview(descLabel)

        let ctaButton = NSButton(
            title: L("onboarding.step4.cta"), target: self,
            action: #selector(addImageFromOnboarding))
        let ctaWidth = Self.step4CTAWidth
        ctaButton.frame = NSRect(
            x: (width - ctaWidth) / 2, y: Self.step4CTAY, width: ctaWidth, height: Self.step4CTAHeight)
        ctaButton.bezelStyle = .rounded
        ctaButton.font = NSFont.systemFont(ofSize: Self.descriptionFontSize)
        container.addSubview(ctaButton)
    }
}

// MARK: - View Helpers

extension OnboardingWindowController {
    fileprivate struct StepRowContent {
        let symbol: String
        let label: String
        let description: String
        let hint: String?
    }

    fileprivate struct StepRowContext {
        let rowY: CGFloat
        let iconX: CGFloat
        let labelX: CGFloat
        let contentWidth: CGFloat
        let containerWidth: CGFloat
        let addSeparator: Bool
    }

    fileprivate func buildStepRow(
        in container: NSView, content: StepRowContent, context: StepRowContext
    ) {
        let icon = makeSymbolView(content.symbol, size: Self.step2SymbolSize)
        icon.frame.origin = CGPoint(x: context.iconX, y: context.rowY)
        container.addSubview(icon)

        let labelField = NSTextField(labelWithString: content.label)
        labelField.frame = NSRect(
            x: context.labelX, y: context.rowY + Self.step2LabelYOffset,
            width: context.contentWidth, height: 20
        )
        labelField.font = NSFont.boldSystemFont(ofSize: Self.step2LabelFontSize)
        container.addSubview(labelField)

        let descField = NSTextField(labelWithString: content.description)
        descField.frame = NSRect(
            x: context.labelX, y: context.rowY + Self.step2DescriptionYOffset,
            width: context.contentWidth, height: 18
        )
        descField.font = NSFont.systemFont(ofSize: Self.smallFontSize)
        descField.textColor = .labelColor
        container.addSubview(descField)

        if let hint = content.hint, !hint.isEmpty {
            let hintField = NSTextField(labelWithString: hint)
            hintField.frame = NSRect(
                x: context.labelX, y: context.rowY + Self.step2HintYOffset,
                width: context.contentWidth, height: 16
            )
            hintField.font = NSFont.systemFont(ofSize: Self.step2HintFontSize)
            hintField.textColor = .labelColor
            container.addSubview(hintField)
        }

        if context.addSeparator {
            let separatorWidth = context.containerWidth - Self.step2SeparatorInset
            let separator = NSBox(frame: NSRect(
                x: context.iconX, y: context.rowY + Self.step2SeparatorYOffset,
                width: separatorWidth, height: 1
            ))
            separator.boxType = .separator
            container.addSubview(separator)
        }
    }

    func makeSymbolView(_ symbolName: String, size: CGFloat) -> NSImageView {
        let imageView = NSImageView(frame: NSRect(x: 0, y: 0, width: size, height: size))
        imageView.image = SFSymbolUtils.icon(symbolName, pointSize: size)
        imageView.contentTintColor = .labelColor
        return imageView
    }

    func makeTitleLabel(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = NSFont.boldSystemFont(ofSize: Self.titleFontSize)
        label.alignment = .center
        return label
    }

    func makeDescriptionLabel(_ text: String) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = NSFont.systemFont(ofSize: Self.descriptionFontSize)
        label.alignment = .center
        label.isEditable = false
        label.isSelectable = false
        label.isBordered = false
        label.drawsBackground = false
        return label
    }
}

// MARK: - Testable Static Methods

extension OnboardingWindowController {
    struct NavigationButtonConfig {
        let showBack: Bool
        let showSkip: Bool
        let showNext: Bool
        let showStart: Bool
        let showClose: Bool
    }

    nonisolated static func navigationButtonConfig(
        currentStep: Int, totalSteps: Int
    ) -> NavigationButtonConfig {
        let isFirstStep = currentStep == 0
        let isLastStep = currentStep >= totalSteps - 1
        return NavigationButtonConfig(
            showBack: !isFirstStep,
            showSkip: !isLastStep,
            showNext: !isLastStep,
            showStart: isLastStep,
            showClose: isLastStep
        )
    }

    nonisolated static func pageIndicatorDotFrames(
        totalSteps: Int, containerWidth: CGFloat, dotSize: CGFloat, dotSpacing: CGFloat
    ) -> [CGRect] {
        guard totalSteps > 0 else { return [] }
        let totalWidth = CGFloat(totalSteps) * dotSize + CGFloat(totalSteps - 1) * dotSpacing
        let startX = (containerWidth - totalWidth) / 2
        return (0..<totalSteps).map { step in
            CGRect(
                x: startX + CGFloat(step) * (dotSize + dotSpacing),
                y: 0,
                width: dotSize,
                height: dotSize
            )
        }
    }
}
