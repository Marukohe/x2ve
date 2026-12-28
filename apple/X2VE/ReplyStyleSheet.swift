import SwiftUI
import X2VEKit

extension ReplyStyle {
    var title: String {
        switch self {
        case .flat: tr("Flat")
        case .strip: tr("Quoted line")
        case .chips: tr("Links with preview")
        case .nested: tr("Nested box")
        case .tree: tr("Tree")
        case .lines: tr("Conversation lines")
        case .quotes: tr("Quoted replies")
        }
    }
}

/// Every choice is a small drawing of what it does.
struct ReplyStyleSheet: View {
    @Bindable private var settings = Settings.shared

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: tr("Reply layout"))
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible())], spacing: 18) {
                    ForEach(ReplyStyle.allCases, id: \.self) { style in
                        let isSelected = settings.replyStyle == style
                        Button { Haptics.selection(); settings.replyStyle = style } label: {
                            VStack(spacing: 9) {
                                ReplyStyleDrawing(style: style).frame(height: 112).cardSurface()
                                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(isSelected ? Color.brand : .clear, lineWidth: 2))
                                Text(style.title).font(.app(14, isSelected ? .semibold : .regular)).foregroundStyle(isSelected ? Color.ink : .soft).lineLimit(1)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).accessibilityLabel(style.title).accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 30)
            }
        }
    }
}

private struct ReplyStyleDrawing: View {
    let style: ReplyStyle
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Canvas { context, size in
            let gray = GraphicsContext.Shading.color(.soft.opacity(0.32)), name = GraphicsContext.Shading.color(.soft.opacity(0.6)), accent = GraphicsContext.Shading.color(.brand)
            let faint = GraphicsContext.Shading.color(.brand.opacity(0.14)), box = GraphicsContext.Shading.color(.subtle), edge = GraphicsContext.Shading.color(.selected)
            let right = size.width - 16
            func bar(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ color: GraphicsContext.Shading, height: CGFloat = 4) {
                context.fill(Path(roundedRect: CGRect(x: x, y: y, width: min(width, right - x), height: height), cornerRadius: 2), with: color)
            }
            func reply(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, size: CGFloat = 13) {
                context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: size, height: size)), with: name)
                bar(x + size + 7, y + 1, 24, name)
                bar(x + size + 7, y + 9, width, gray)
            }
            func stroke(_ color: GraphicsContext.Shading, _ width: CGFloat = 1, _ make: (inout Path) -> Void) { context.stroke(Path(make), with: color, lineWidth: width) }
            func divider(_ y: CGFloat) { stroke(edge, 0.7) { $0.move(to: CGPoint(x: 16, y: y)); $0.addLine(to: CGPoint(x: right, y: y)) } }
            switch style {
            case .flat:
                for (index, width) in [90.0, 66, 80].enumerated() { reply(16, 14 + CGFloat(index) * 32, width) }
                divider(37); divider(69)
            case .strip:
                reply(16, 14, 86); divider(36); reply(16, 45, 0); divider(82)
                bar(36, 54, 90, faint, height: 9); bar(36, 54, 2, accent, height: 9); bar(42, 57, 20, accent, height: 3); bar(36, 69, 76, gray)
                reply(16, 90, 60)
            case .chips:
                reply(16, 14, 86); bar(36, 31, 18, faint, height: 8); bar(58, 31, 18, faint, height: 8); divider(46)
                reply(16, 55, 70); bar(64, 54, 20, faint, height: 8); bar(68, 57, 12, accent, height: 3)
                let card = CGRect(x: 72, y: 66, width: max(right - 72, 40), height: 34)
                context.fill(Path(roundedRect: card, cornerRadius: 6), with: box)
                context.stroke(Path(roundedRect: card, cornerRadius: 6), with: edge, lineWidth: 1)
                reply(79, 74, 40, size: 10)
            case .nested:
                reply(16, 12, 86)
                context.fill(Path(roundedRect: CGRect(x: 36, y: 32, width: right - 36, height: 68), cornerRadius: 7), with: box)
                for (index, width) in [60.0, 44, 54].enumerated() { reply(43, 38 + CGFloat(index) * 21, width, size: 11) }
            case .tree:
                stroke(edge, 1.3) {
                    $0.move(to: CGPoint(x: 22.5, y: 28)); $0.addLine(to: CGPoint(x: 22.5, y: 90)); $0.addQuadCurve(to: CGPoint(x: 28, y: 95), control: CGPoint(x: 22.5, y: 95))
                    $0.move(to: CGPoint(x: 22.5, y: 38)); $0.addQuadCurve(to: CGPoint(x: 28, y: 44), control: CGPoint(x: 22.5, y: 44))
                    $0.move(to: CGPoint(x: 38.5, y: 53)); $0.addLine(to: CGPoint(x: 38.5, y: 64)); $0.addQuadCurve(to: CGPoint(x: 44, y: 70), control: CGPoint(x: 38.5, y: 70))
                }
                reply(16, 12, 80); reply(32, 38, 60); reply(48, 63, 50); reply(32, 88, 66)
            case .lines:
                let colors = [0, 1].map { GraphicsContext.Shading.color(RailLines.color($0, scheme)) }
                let stops: [(lane: Int, y: CGFloat)] = [(0, 18), (1, 38), (0, 58), (1, 78), (0, 98)]
                for lane in 0...1 {
                    let ys = stops.filter { $0.lane == lane }.map(\.y), x: CGFloat = lane == 0 ? 25 : 16
                    stroke(colors[lane], 1.8) { $0.move(to: CGPoint(x: x, y: ys.first!)); $0.addLine(to: CGPoint(x: x, y: ys.last!)) }
                }
                for (index, stop) in stops.enumerated() {
                    let x: CGFloat = stop.lane == 0 ? 25 : 16
                    stroke(colors[stop.lane], 1.8) { $0.move(to: CGPoint(x: x, y: stop.y)); $0.addLine(to: CGPoint(x: 34, y: stop.y)) }
                    context.fill(Path(ellipseIn: CGRect(x: x - 2.5, y: stop.y - 2.5, width: 5, height: 5)), with: colors[stop.lane])
                    reply(36, stop.y - 6, [76, 54, 70, 48, 62][index], size: 12)
                }
            case .quotes:
                reply(16, 14, 0)
                let outer = CGRect(x: 36, y: 26, width: right - 36, height: 54), inner = outer.insetBy(dx: 7, dy: 0)
                context.fill(Path(roundedRect: outer, cornerRadius: 6), with: box)
                bar(43, 32, 24, name)
                let bright = CGRect(x: inner.minX, y: 40, width: inner.width, height: 22)
                context.fill(Path(roundedRect: bright, cornerRadius: 5), with: .color(.card))
                context.stroke(Path(roundedRect: bright, cornerRadius: 5), with: edge, lineWidth: 0.7)
                bar(49, 45, 18, name); bar(49, 53, 50, gray); bar(43, 69, 60, gray)
                bar(36, 88, 90, gray); bar(36, 96, 60, gray)
            }
        }
        .accessibilityHidden(true)
    }
}
