import SwiftUI
import UIKit

/// Color values match spec/tokens.json.
extension Color {
    private static func pair(_ light: UInt32, _ dark: UInt32) -> Color {
        func make(_ hex: UInt32) -> UIColor {
            UIColor(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                    blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }
        return Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? make(dark) : make(light) })
    }
    static let canvas = pair(0xFCFCFC, 0x141414)
    static let grouped = pair(0xF7F7F7, 0x1E1E1E)
    static let card = pair(0xFFFFFF, 0x2A2A2C)
    static let selected = pair(0xE9E9EA, 0x3B3B3D)
    /// The groove and the knob of a switch between options.
    static let track = pair(0xE9E9EC, 0x202022)
    static let thumb = pair(0xFFFFFF, 0x4A4A4E)
    static let subtle = pair(0xF2F2F3, 0x202022)
    /// Under a Mac's pointer; must stay weaker than `selected`.
    static let hover = Color.primary.opacity(0.045)
    static let hairline = pair(0xE8E8EA, 0x2C2C2E)
    static let ink = pair(0x18181B, 0xF2F2F5)
    static let soft = pair(0x6E6E76, 0x9C9CA5)
    static let brand = pair(0x3B80F0, 0x5B9BFF)
}

/// Sets light or dark on the window, so the main screen and any open sheets change together.
/// preferredColorScheme is not used: it does not update open sheets when switched back to following the system.
struct WindowAppearance: UIViewRepresentable {
    let style: UIUserInterfaceStyle

    func makeUIView(context: Context) -> Probe { Probe() }
    func updateUIView(_ view: Probe, context: Context) { view.style = style }

    final class Probe: UIView {
        var style: UIUserInterfaceStyle = .unspecified { didSet { window?.overrideUserInterfaceStyle = style } }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            window?.overrideUserInterfaceStyle = style
            #if targetEnvironment(macCatalyst)
            window?.windowScene?.sizeRestrictions?.minimumSize = CGSize(width: 820, height: 560)
            window?.windowScene?.titlebar?.toolbarStyle = .unifiedCompact
            #endif
        }
    }
}

extension Font {
    /// Follows the system text size, multiplied by the in-app text size setting.
    @MainActor
    static func app(_ size: CGFloat, _ weight: Font.Weight = .regular, design: Font.Design = .default) -> Font {
        .system(size: UIFontMetrics.default.scaledValue(for: Platform.textSize(size) * Settings.shared.textScale), weight: weight, design: design)
    }
}

enum Platform {
    #if targetEnvironment(macCatalyst)
    static let isMac = true
    #else
    static let isMac = false
    #endif

    /// A Mac is used from farther away than a hand but with a precise pointer, so everything is drawn smaller there.
    static let textScale: CGFloat = isMac ? 0.88 : 1
    /// Small text would get too small to read.
    static func textSize(_ size: CGFloat) -> CGFloat { isMac ? max(size * textScale, min(size, 12)) : size }
    /// Picks the size for a finger or for a pointer.
    static func size(_ touch: CGFloat, mac: CGFloat) -> CGFloat { isMac ? mac : touch }
}

@MainActor
enum Haptics {
    private static let selectionGenerator = UISelectionFeedbackGenerator()
    private static let lightGenerator = UIImpactFeedbackGenerator(style: .light)

    static func selection() {
        guard Settings.shared.haptics else { return }
        selectionGenerator.selectionChanged()
    }
    static func prepare() {
        guard Settings.shared.haptics else { return }
        lightGenerator.prepare()
    }
    static func light() {
        guard Settings.shared.haptics else { return }
        lightGenerator.impactOccurred(intensity: 0.8)
    }
}

extension View {
    @ViewBuilder
    func glassCircle() -> some View {
        if #available(iOS 26, *) {
            glassEffect(.regular.interactive(), in: Circle())
        } else {
            background(.regularMaterial, in: Circle())
                .overlay(Circle().strokeBorder(Color.hairline, lineWidth: 0.75))
        }
    }

    @ViewBuilder
    func glassCapsule() -> some View {
        if #available(iOS 26, *) {
            glassEffect(.regular.interactive(), in: Capsule())
        } else {
            background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.hairline, lineWidth: 0.75))
        }
    }

    /// For the reply bar. While writing it is less clear, so the topic behind does not mix with the text. It reacts to touches only while it is a button; stretching under a text cursor would get in the way.
    @ViewBuilder
    func glassBar(isWriting: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        if #available(iOS 26, *) {
            glassEffect(isWriting ? .regular.tint(Color.card.opacity(0.2)) : .regular.interactive(), in: shape)
        } else {
            background(.regularMaterial, in: shape).overlay(shape.strokeBorder(Color.hairline, lineWidth: 0.75))
        }
    }

    func cardSurface() -> some View {
        background(Color.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    /// Since iOS 26 a short sheet floats just inside the screen edge, and the system matches its corners to the screen's.
    /// A fixed radius would leave the bottom corners cut off by the display.
    @ViewBuilder
    func sheetStyle() -> some View {
        if #available(iOS 26, *) {
            presentationBackground(Color.grouped)
        } else {
            presentationCornerRadius(32).presentationBackground(Color.grouped)
        }
    }
}

struct RoundButton: View {
    let icon: String
    let label: String
    var tint = Color.ink
    /// Only the icon, without the round glass around it. Always so on a Mac.
    var isPlain = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            if Platform.isMac {
                Image(systemName: icon).font(.system(size: 14)).foregroundStyle(tint)
                    .frame(width: 30, height: 30).hoverFill(radius: 8)
            } else if isPlain {
                Image(systemName: icon).font(.system(size: 18)).foregroundStyle(tint)
                    .frame(width: 44, height: 44).contentShape(Rectangle()).hoverEffect()
            } else {
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(tint)
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
                    .glassCircle()
            }
        }
        .buttonStyle(.plain)
        .help(Platform.isMac ? label : "")
        .accessibilityLabel(label)
    }
}

/// Lights up what a Mac's pointer is over. Touch screens have no use for it.
private struct HoverFill: ViewModifier {
    let radius: CGFloat
    let inset: CGFloat
    @State private var isOver = false

    func body(content: Content) -> some View {
        content.contentShape(Rectangle())
            .background { if isOver { RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Color.hover).padding(.horizontal, inset) } }
            .onHover { isOver = $0 }
    }
}

extension View {
    @ViewBuilder
    func hoverFill(radius: CGFloat, inset: CGFloat = 0) -> some View {
        if Platform.isMac { modifier(HoverFill(radius: radius, inset: inset)) } else { self }
    }
}

struct SheetHeader<Trailing: View>: View {
    let title: String
    @ViewBuilder let trailing: Trailing
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isPopover) private var isPopover

    var body: some View { if !isPopover { header } }

    private var header: some View {
        ZStack {
            Text(title).font(.app(17, .semibold)).foregroundStyle(Color.ink)
                .accessibilityAddTraits(.isHeader)
            HStack {
                RoundButton(icon: "xmark", label: tr("Close")) { dismiss() }
                Spacer()
                trailing
            }
        }
        .padding(.horizontal, Platform.size(18, mac: 12)).padding(.top, Platform.size(18, mac: 12)).padding(.bottom, Platform.size(10, mac: 8))
    }
}

extension SheetHeader where Trailing == EmptyView {
    init(title: String) { self.init(title: title) { EmptyView() } }
}

struct MenuGlyph: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Capsule().frame(width: 17, height: 1.8)
            Capsule().frame(width: 11, height: 1.8)
        }
        .foregroundStyle(Color.ink)
    }
}

struct StatusView: View {
    let title: String
    /// Offers signing in instead of retrying.
    var signIn = false
    @Environment(AppModel.self) private var app: AppModel?
    var retry: (() -> Void)?

    var body: some View {
        VStack(spacing: 14) {
            Text(title).font(.app(16)).foregroundStyle(Color.soft).multilineTextAlignment(.center)
            if let retry {
                Button(signIn ? tr("Sign in") : tr("Retry")) { if signIn, let app { app.showsSignIn = true } else { retry() } }
                    .font(.app(15, .medium)).foregroundStyle(Color.ink)
                    .padding(.horizontal, 18).padding(.vertical, 9)
                    .background(Color.subtle, in: Capsule())
                    .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity).padding(.horizontal, 40).padding(.vertical, 120)
    }
}

extension Date {
    /// The current minute, as fine as ages are shown.
    static var minute: Int { Int(Date().timeIntervalSince1970 / 60) }

    var ago: String {
        let seconds = Date().timeIntervalSince(self)
        switch seconds {
        case ..<60: return tr("Just now")
        case ..<3600: return tr("\(Int(seconds / 60)) min ago")
        case ..<86400: return tr("\(Int(seconds / 3600)) hr ago")
        case ..<(30 * 86400): return tr("\(Int(seconds / 86400)) days ago")
        default: return formatted(.iso8601.year().month().day())
        }
    }
}
