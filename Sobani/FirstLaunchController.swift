import AppKit
import Observation
import SwiftUI

/// 最初の画像の選択と、表示した実物の横で読める操作案内を一つのパネルで切り替える。
@MainActor @Observable
final class FirstLaunchController: NSObject, NSWindowDelegate {
    struct Candidate {
        let file: ImageManager.ImageFile
        let preview: NSImage
    }

    enum SelectionError {
        case multipleImages, unreadable, changed, saveFailed

        var message: String {
            switch self {
            case .multipleImages: L("welcome.one_image")
            case .unreadable: String(format: L("welcome.invalid"), "\(AppConstants.maxImagePixelDimension)")
            case .changed: L("welcome.changed")
            case .saveFailed: L("welcome.save_failed")
            }
        }
    }

    let panel = NSPanel(
        contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false
    )
    let preferences: AppPreferences
    let mascot: NSImage?
    private let images: ImageManager
    private let onboarding: OnboardingManager
    private weak var app: AppDelegate?
    private var confirmedFile: ImageManager.ImageFile?
    private(set) var candidate: Candidate?
    private(set) var usesCustomImage = false
    private(set) var selectionError: SelectionError?
    private(set) var showingTips = false

    init(app: AppDelegate, images: ImageManager) {
        self.app = app
        self.images = images
        onboarding = app.onboardingManager
        preferences = app.preferences
        mascot = images.defaultImage()
        super.init()
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = SobaniWindowLevel.editor
        panel.titlebarAppearsTransparent = true
        panel.delegate = self
        NotificationCenter.default.addObserver(
            self, selector: #selector(refreshContent), name: .languageDidChange, object: nil
        )
    }

    func showPicker() {
        showingTips = false
        refreshContent()
        panel.center()
        panel.makeKeyAndOrderFront(nil)
    }

    @objc private func refreshContent() {
        panel.title = L(showingTips ? "welcome.tips" : "onboarding.step1.title")
        let content = FirstLaunchView(controller: self)
        let host = NSHostingView(rootView: content)
        panel.contentView = host
        panel.setContentSize(host.fittingSize)
    }

    var alternateLanguage: Language {
        preferences.languageManager.resolvedLanguageCode == Language.japanese.rawValue ? .english : .japanese
    }

    func switchLanguage() {
        preferences.language = alternateLanguage
    }

    func selectMascot() {
        usesCustomImage = false
        selectionError = nil
    }

    func selectCustomImage() {
        if candidate == nil {
            chooseFile()
        } else {
            usesCustomImage = true
            selectionError = nil
        }
    }

    func chooseFile() {
        guard let url = app?.selectImageFile(ImageFileDialog.makeDefaultImagePanel()) else { return }
        preview(url)
    }

    func drop(_ urls: [URL], at point: CGPoint = .zero) -> Bool {
        guard urls.count == 1, let url = urls.first else {
            selectionError = .multipleImages
            return false
        }
        return preview(url)
    }

    @discardableResult
    private func preview(_ url: URL) -> Bool {
        guard url.isFileURL, DragDropUtils.isSupportedImageURL(url),
              let file = ImageManager.ImageFile(url: url.resolvingSymlinksInPath()),
              let thumbnail = images.thumbnail(for: file, maxPixelSize: 320) else {
            selectionError = .unreadable
            return false
        }
        candidate = Candidate(file: file, preview: thumbnail)
        selectCustomImage()
        return true
    }

    func start() {
        let file = usesCustomImage ? candidate?.file : nil
        if file != confirmedFile {
            // 選択後に元のファイルが変わっていたら、確認した内容と違う画像を保存しない。
            if let file, ImageManager.ImageFile(url: file.url) != file {
                candidate = nil
                selectMascot()
                selectionError = .changed
                return
            }
            let saved = if let file { images.setCustomDefault(from: file.url) } else { images.resetCustomDefault() }
            guard saved else {
                selectionError = .saveFailed
                return
            }
            confirmedFile = file
            app?.applyDefaultImage(toWindowsDisplaying: AppConstants.defaultImageName, in: images)
        }
        guard let window = displayImage() else { return }
        if onboarding.shouldShowOnboarding { onboarding.markCompleted() }
        selectionError = nil
        showingTips = true
        refreshContent()
        panel.setFrameOrigin(NSPanel.auxiliaryPanelOrigin(
            near: window.window, panelSize: panel.frame.size, gap: Self.spacing
        ))
        panel.makeKeyAndOrderFront(nil)
    }

    private static let spacing: CGFloat = 20
    static let tipsWidth: CGFloat = 330

    private func displayImage() -> ImageWindow? {
        guard let app, let image = images.defaultImage() else {
            selectionError = .unreadable
            return nil
        }
        let existing = app.zOrderedWindows.first {
            $0.displayName == AppConstants.defaultImageName && $0.playback == nil
        }
        let window = existing ?? app.makeImageWindow(
            image: image, displayName: AppConstants.defaultImageName,
            windowId: app.issueWindowId(), in: images
        )
        let screen = (existing?.window ?? panel).visibleScreenFrame.insetBy(dx: Self.spacing, dy: Self.spacing)
        let availableWidth = max(1, screen.width - Self.tipsWidth - Self.spacing)
        let size = window.imageView.frame.size
        let scale = min(1, availableWidth / size.width, screen.height / size.height)
        let displaySize = CGSize(width: size.width * scale, height: size.height * scale)
        // 選び直したときも、ユーザーが移動した位置をできるだけ維持して案内の場所を空ける。
        let frame = existing?.window.frame ?? screen
        let halfWidth = displaySize.width / 2
        let halfHeight = displaySize.height / 2
        let hasSpaceOnLeft = frame.midX - halfWidth >= screen.minX + Self.tipsWidth + Self.spacing
        let rightEdge = hasSpaceOnLeft ? screen.maxX : screen.minX + availableWidth
        let center = CGPoint(
            x: max(screen.minX + halfWidth, min(frame.midX, rightEdge - halfWidth)),
            y: max(screen.minY + halfHeight, min(frame.midY, screen.maxY - halfHeight))
        )
        window.placeImage(center: center, size: displaySize)
        if existing == nil {
            app.addImageWindows([window])
        } else {
            window.setHidden(false)
        }
        return window
    }

    func openGuide() {
        app?.showOnboarding()
    }

    func close() {
        panel.close()
    }

    func windowWillClose(_ notification: Notification) {
        // 閉じる操作では未確定の画像を保存せず、空のデスクトップだけが残るのを防ぐ。
        if !showingTips, app?.zOrderedWindows.isEmpty == true { _ = displayImage() }
        if onboarding.shouldShowOnboarding { onboarding.markCompleted() }
        NotificationCenter.default.removeObserver(self, name: .languageDidChange, object: nil)
        panel.contentView = nil
        app?.firstLaunchController = nil
    }
}

private struct FirstLaunchView: View {
    private let controller: FirstLaunchController
    private let showingTips: Bool
    @State private var targeted: Bool

    init(controller: FirstLaunchController) {
        self.controller = controller
        showingTips = controller.showingTips
        _targeted = State(initialValue: false)
    }

    var body: some View {
        Group {
            if showingTips {
                tips
            } else {
                picker
            }
        }
        .background {
            AuxiliaryPanelBackground(defaults: controller.preferences.defaults, kind: .window, onChange: nil)
        }
        .onExitCommand(perform: controller.close)
    }

    private var picker: some View {
        VStack(spacing: 12) {
            Button(action: controller.switchLanguage) {
                Label(controller.alternateLanguage.displayName, systemImage: "globe")
            }
            .buttonStyle(.link)
            .frame(maxWidth: .infinity, alignment: .trailing)

            Text(L("welcome.question")).font(.title.bold())
            Text(L("welcome.intro"))
            HStack(spacing: 16) {
                card(
                    title: L("welcome.mascot"), image: controller.mascot,
                    caption: L("welcome.ready"), selected: !controller.usesCustomImage,
                    action: controller.selectMascot
                )
                card(
                    title: controller.candidate?.file.url.lastPathComponent ?? L("welcome.choose"),
                    image: controller.candidate?.preview,
                    caption: controller.candidate == nil ? L("welcome.drop") : nil,
                    selected: controller.usesCustomImage,
                    action: controller.selectCustomImage
                )
            }
            .padding(.top, 6)
            .contentShape(Rectangle())
            .overlay {
                RoundedRectangle(cornerRadius: 18)
                    .stroke(Color.accentColor, lineWidth: targeted ? 3 : 0)
                    .allowsHitTesting(false)
            }
            Button(action: controller.start) {
                Text(L(controller.usesCustomImage ? "welcome.start_custom" : "welcome.start"))
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
            }
            .keyboardShortcut(.defaultAction)
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .padding(.top, 6)
            Group {
                if let error = controller.selectionError {
                    Label {
                        Text(error.message).fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                            .accessibilityHidden(true)
                    }
                } else {
                    Label(L("welcome.later"), systemImage: "person.fill")
                }
            }
            .font(.callout)
            .frame(height: 38, alignment: .top)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 32)
        .frame(width: AppConstants.Onboarding.width, height: 460)
        .contentShape(Rectangle())
        .dropDestination(for: URL.self, action: controller.drop, isTargeted: $targeted.update)
    }

    private func card(
        title: String, image: NSImage?, caption: String?, selected: Bool, action: @escaping () -> Void
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16)
        return Button(action: action) {
            VStack(spacing: 4) {
                Group {
                    if let image {
                        Image(nsImage: image).resizable().scaledToFit()
                    } else {
                        Image(systemName: "photo.badge.plus")
                            .font(.system(size: 68))
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(Color.accentColor)
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 128)
                .padding(.bottom, 6)
                .accessibilityHidden(true)
                Text(title).font(.headline).lineLimit(1).truncationMode(.middle)
                Text(caption ?? "").font(.callout).frame(height: 22)
            }
            .padding(.horizontal, 12)
            .padding(.top, 14)
            .padding(.bottom, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .frame(minWidth: 0, maxWidth: .infinity)
        .background(shape.fill(selected ? Color.accentColor.opacity(0.11) : Color.primary.opacity(0.04)))
        .overlay(shape.stroke(selected ? Color.accentColor : .secondary.opacity(0.4), lineWidth: selected ? 2 : 1))
        .overlay(alignment: .bottom) {
            if caption == nil {
                Button(L("welcome.choose_again"), action: controller.chooseFile)
                    .buttonStyle(.link).font(.callout)
                    .frame(height: 22).padding(.bottom, 10)
            }
        }
        .overlay(alignment: .topTrailing) {
            if selected {
                Image(systemName: "checkmark.circle.fill")
                    .symbolRenderingMode(.palette).foregroundStyle(.white, Color.accentColor)
                    .font(.title2).padding(12).accessibilityHidden(true).allowsHitTesting(false)
            }
        }
    }

    private var tips: some View {
        VStack(alignment: .leading, spacing: 14) {
            PanelLabel(title: L("onboarding.step2.drag"), symbol: "hand.draw")
            PanelLabel(title: L("onboarding.step2.scroll"), symbol: "arrow.up.and.down")
            PanelLabel(title: L("onboarding.step2.rightClick"), symbol: "cursorarrow.click")
            Divider()
            PanelLabel(title: L("welcome.find_guide"), symbol: "person.fill").font(.callout)
            HStack {
                Button(L("welcome.reselect"), action: controller.showPicker)
                Spacer()
                Button(L("onboarding.title"), action: controller.openGuide)
                Button(L("welcome.done"), action: controller.close)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(18)
        .frame(width: FirstLaunchController.tipsWidth)
    }
}
