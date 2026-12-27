import AppKit
import SwiftUI

// MARK: - 管理パネルの外観

enum PanelPalette {
    // 半透明な面では標準の副次ラベルが背景に溶け込みやすい。
    static let supportingText = Color.primary
}

struct PanelLabel: View {
    let title: String
    let symbol: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .symbolRenderingMode(.monochrome)
                .font(.system(size: 15, weight: .medium))
                .frame(width: 22, height: 22)
                .accessibilityHidden(true)
            Text(title)
        }
    }
}

extension AppPreferences {
    var panelGlassStorage: AppStorage<Bool> {
        PanelGlass.storage(in: defaults)
    }
}

enum PanelGlass {
    case off
    case active
    case suspended

    static func storage(in defaults: UserDefaults) -> AppStorage<Bool> {
        AppStorage(wrappedValue: true, AppConstants.panelGlassEnabledKey, store: defaults)
    }

    func showsBackdrop(contrast: ColorSchemeContrast) -> Bool {
        self == .active && contrast == .standard
    }

    init(enabled: Bool, reduceTransparency: Bool) {
        if #available(macOS 26, *), enabled {
            self = reduceTransparency ? .suspended : .active
        } else {
            self = .off
        }
    }
}

extension EnvironmentValues {
    @Entry var panelGlass: PanelGlass = .off
}

/// ウィンドウの背後の色を取り込み、タイトルバーまで連続した背景にする。
struct PanelBackground: View {
    let glass: PanelGlass
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        if glass.showsBackdrop(contrast: contrast) {
            let dark = scheme == .dark
            let tint = dark ? Color.black : Color.white
            PanelBackdrop()
                // 標準タイトルは本文より淡いため、上端の保護色だけを濃くしてなだらかに薄める。
                .overlay {
                    LinearGradient(
                        stops: [
                            .init(color: tint.opacity(dark ? 0.70 : 0.60), location: 0),
                            .init(color: tint.opacity(dark ? 0.53 : 0.32), location: 0.18)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
                .ignoresSafeArea()
        } else {
            Color(nsColor: .windowBackgroundColor).ignoresSafeArea()
        }
    }
}

private struct PanelBackdrop: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        view.material = .underWindowBackground
        view.alphaValue = 0.38
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        // 外観の変化は AppKit が反映し、効果の停止時はビュー自体を取り外す。
    }
}

/// ポップオーバーやシートの枠と矢印はシステムに任せ、独自の本文だけに適用する。
struct PanelPresentation: ViewModifier {
    @Environment(\.panelGlass) private var glass
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content.background {
            if glass.showsBackdrop(contrast: contrast) {
                Rectangle().fill(.thinMaterial)
            } else {
                Color(nsColor: .windowBackgroundColor)
            }
        }
    }
}

/// ナビゲーションや操作部と区別するため、本文には標準マテリアルを使う。
struct PanelSurface: ViewModifier {
    @Environment(\.panelGlass) private var glass

    func body(content: Content) -> some View {
        let active = glass == .active
        let shape = RoundedRectangle(cornerRadius: active ? 22 : 0, style: .continuous)
        content
            .scrollContentBackground(active ? .hidden : .automatic)
            .clipShape(shape)
            .background {
                if active {
                    shape.fill(.thinMaterial)
                        .overlay(shape.strokeBorder(.separator, lineWidth: 0.5))
                }
            }
            .padding(active ? 8 : 0)
    }
}

struct PanelGlassGroup: ViewModifier {
    @Environment(\.panelGlass) private var glass

    func body(content: Content) -> some View {
        if #available(macOS 26, *), glass == .active {
            GlassEffectContainer(spacing: 0) { content }
        } else {
            content
        }
    }
}

struct PanelGlassButton: ViewModifier {
    @Environment(\.panelGlass) private var glass

    func body(content: Content) -> some View {
        if #available(macOS 26, *), glass == .active {
            content.buttonStyle(.glass)
        } else {
            content
        }
    }
}

/// 一覧の行で使う角丸サムネイル。画像がない場合はプレースホルダーを表示する
struct RoundedThumbnail: View {
    /// 一覧の行の標準サイズ
    static let rowSize: CGFloat = 40
    /// 1行に複数並べるときのサイズ
    static let compactSize: CGFloat = 36
    private static let cornerRadius: CGFloat = 6

    let image: NSImage?
    var size: CGFloat = Self.rowSize
    var iconFont: Font?

    var body: some View {
        content
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: Self.cornerRadius))
    }

    @ViewBuilder
    private var content: some View {
        if let image {
            Image(nsImage: image)
                .resizable()
                .scaledToFit()
                .accessibilityHidden(true)
        } else {
            Rectangle()
                .fill(.quaternary)
                .overlay {
                    Image(systemName: "photo")
                        .font(iconFont)
                        .accessibilityHidden(true)
                        .foregroundStyle(.secondary)
                }
        }
    }
}

/// ツールバーのアイコンボタン
struct ToolbarIconButton: View {
    private static let iconSize: CGFloat = 16

    let systemImage: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(help, systemImage: systemImage)
                .labelStyle(.iconOnly)
                .frame(width: Self.iconSize, height: Self.iconSize)
        }
        .help(help)
        .modifier(PanelGlassButton())
    }
}

/// 不透明度のスライダーと割合表示
struct OpacitySliderRow: View {
    private static let valueLabelWidth: CGFloat = 40

    @Binding var value: CGFloat
    let range: ClosedRange<CGFloat>
    var accessibilityTitle: String = L("management.opacity")
    var leadingSystemImage: String?
    var valueFont: Font = .caption.monospaced()

    var body: some View {
        HStack {
            if let leadingSystemImage {
                Image(systemName: leadingSystemImage)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            Slider(value: $value, in: range)
                .accessibilityLabel(accessibilityTitle)
            Text(FormatUtils.formatOpacity(value))
                .font(valueFont)
                .frame(width: Self.valueLabelWidth, alignment: .trailing)
        }
    }
}

/// 詳細画面の基本情報（名前・番号・寸法）
struct DetailInfoLabels: View {
    let name: String
    let number: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text(name)
                    .font(.headline)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .help(name)
            } icon: {
                Image(systemName: "photo")
            }

            Label {
                Text(number)
                    .font(.caption.monospaced())
            } icon: {
                Image(systemName: "number")
            }

            Label {
                Text(detail)
                    .font(.caption)
            } icon: {
                Image(systemName: "ruler")
            }
        }
    }
}

/// 未選択時の空状態表示
struct EmptySelectionView: View {
    let message: String
    var icon: String = "square.on.square.dashed"
    var hint: String?
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 48))
                .accessibilityHidden(true)
                .foregroundStyle(.secondary)
            Text(message)
                .font(.title3)
                .foregroundStyle(.primary)
            if let hint {
                Text(hint)
                    .font(.caption)
                    .foregroundStyle(PanelPalette.supportingText)
            }
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// 画像プレビュー: 画像がある場合は表示、ない場合はプレースホルダーアイコン
struct ImagePreviewBox: View {
    let image: NSImage?
    var maxHeight: CGFloat = AppConstants.managementPreviewMaxHeight

    var body: some View {
        GroupBox {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .accessibilityLabel(L("management.image_preview"))
                    .frame(maxWidth: .infinity, maxHeight: maxHeight)
            } else {
                Image(systemName: "photo")
                    .font(.system(size: 48))
                    .accessibilityLabel(L("management.preview_unavailable"))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: maxHeight)
            }
        }
    }
}

// MARK: - Hover Row Highlight

/// リストの行にマウスが乗っている間、行の背景を強調する。
///
/// ホバー状態を行ごとに持つため、ホバーの移動で他の行が再描画されない。
private struct HoverRowHighlight: ViewModifier {
    @State private var isHovered = false

    func body(content: Content) -> some View {
        content
            .onRowHover { isHovered = $0 }
            .listRowBackground(
                isHovered ? Color(nsColor: .unemphasizedSelectedContentBackgroundColor) : nil
            )
    }
}

extension View {
    /// スクロールで行が消えるとポインタの退出通知が届かない場合がある。
    func onRowHover(perform update: @escaping (Bool) -> Void) -> some View {
        onHover(perform: update)
            .onDisappear { update(false) }
    }

    func hoverRowHighlight() -> some View {
        modifier(HoverRowHighlight())
    }
}

// MARK: - HSplitView Panel Modifier

extension View {
    /// HSplitViewの各パネルに適用し、コンテンツの最小幅が親に伝播するのを遮断する。
    /// GeometryReaderの最小サイズがゼロである性質を利用して、HSplitViewがidealWidthのみで分割を決定するようにする。
    func splitPanelFrame(minWidth: CGFloat = 260) -> some View {
        GeometryReader { _ in
            self.frame(maxWidth: .infinity, maxHeight: .infinity)
                .modifier(PanelSurface())
        }
        .frame(minWidth: minWidth, idealWidth: AppConstants.managementSplitIdealWidth)
    }
}
