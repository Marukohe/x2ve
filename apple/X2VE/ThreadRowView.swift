import SwiftUI
import X2VEKit

/// Where things are in the reply list. The avatars of first comments are 32 points wide, those of answers in a tree or box 24.
enum ReplyPlace {
    static let step: CGFloat = 24
    /// Room inside the box around nested answers.
    static let box: CGFloat = 12
    static let lane: CGFloat = 9

    static func avatar(_ depth: Int) -> CGFloat { depth == 0 ? 0 : 44 + CGFloat(depth - 1) * step }
    static func line(_ level: Int) -> CGFloat { level == 0 ? 16 : avatar(level) + 12 }
    /// The lanes partly use the page's margin.
    static func gutter(_ lanes: Int) -> CGFloat { lanes == 0 ? 0 : CGFloat(lanes - 1) * lane + 5 }
    static func rail(_ lane: Int, lanes: Int) -> CGFloat { gutter(lanes) - 9 - CGFloat(lane) * ReplyPlace.lane }
}

extension ThreadRow {
    /// What the indent, avatar and gap take from the width of the text.
    func inset(_ style: ReplyStyle) -> CGFloat {
        switch style {
        case .tree where depth > 0: ReplyPlace.avatar(depth) + 24 + 10
        case .nested where depth > 0: 44 + ReplyPlace.box * 2 + 24 + 10
        case .lines: ReplyPlace.gutter(lanes) + 32 + 12
        default: 32 + 12
        }
    }
}

struct ThreadRowView: View, Equatable {
    let row: ThreadRow
    let style: ReplyStyle
    let stamp: Int
    let openThread: () -> Void
    let more: (CGRect) -> Void
    let fold: () -> Void

    /// The actions only set state on the screen, so they never differ.
    nonisolated static func == (a: Self, b: Self) -> Bool { a.row == b.row && a.style == b.style && a.stamp == b.stamp }

    var body: some View {
        VStack(spacing: 0) {
            if row.depth == 0 { Rectangle().fill(Color.hairline).frame(height: 0.5) }
            switch style {
            case .tree: tree
            case .nested: nested
            case .lines: lines
            case .flat: content().padding(.top, 16).padding(.bottom, 18)
            case .strip: content(quoted: row.parent).padding(.top, 16).padding(.bottom, 18)
            case .chips: content(chip: row.parent, answers: row.answers).padding(.top, 16).padding(.bottom, 18)
            case .quotes: content(ancestors: row.ancestors).padding(.top, 16).padding(.bottom, 18)
            }
        }
    }

    private func content(quoted: Reply? = nil, target: Reply? = nil, chip: Reply? = nil, answers: [Reply] = [], ancestors: [Reply] = []) -> some View {
        ReplyRow(reply: row.reply, quoted: quoted, target: target, chip: chip, answers: answers, ancestors: ancestors,
                 hidden: row.isFolded ? row.descendants : 0, unfold: fold, avatarSize: row.depth > 0 ? 24 : 32, openThread: openThread, more: more)
    }

    /// The parent of a first comment is on another page. An answer's position says whom it answers, except below the deepest level.
    private var threaded: some View {
        content(quoted: row.depth == 0 ? row.parent : nil, target: row.depth > 0 && !row.isUnderParent ? row.parent : nil)
    }

    private var tree: some View {
        let top: CGFloat = row.depth > 0 ? 10 : 16, size: CGFloat = row.depth > 0 ? 24 : 32
        return threaded
            .padding(.leading, ReplyPlace.avatar(row.depth)).padding(.top, top).padding(.bottom, row.continues ? 10 : 18)
            .background {
                TreeLines(depth: row.depth, levels: row.levels)
                    .stroke(Color.selected, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                    .accessibilityHidden(true)
            }
            .overlay(alignment: .topLeading) {
                if row.levels.contains(row.depth) {
                    Button(action: fold) {
                        Color.clear.contentShape(Rectangle())
                            .overlay(alignment: .top) {
                                // Further down, the line alone is enough and keeps the page quiet.
                                if row.depth == 0 {
                                    Image(systemName: "minus").font(.system(size: 8, weight: .bold)).foregroundStyle(Color.soft)
                                        .frame(width: 15, height: 15).background(Color.canvas, in: Circle())
                                        .overlay(Circle().strokeBorder(Color.selected, lineWidth: 1)).padding(.top, 6)
                                }
                            }
                    }
                    .buttonStyle(.plain).frame(width: size + 8)
                    .padding(.top, top + size).offset(x: ReplyPlace.avatar(row.depth) - 4)
                    .accessibilityLabel(tr("Fold the replies to floor \(row.reply.floor)"))
                }
            }
    }

    @ViewBuilder
    private var nested: some View {
        if row.depth == 0 {
            threaded.padding(.top, 16).padding(.bottom, row.continues ? 12 : 18)
        } else {
            threaded.padding(.vertical, 12)
                .overlay(alignment: .top) { if !row.opens { Rectangle().fill(Color.selected).frame(height: 0.5) } }
                .padding(.horizontal, ReplyPlace.box)
                .background(Color.subtle, in: UnevenRoundedRectangle(topLeadingRadius: row.opens ? 14 : 0, bottomLeadingRadius: row.continues ? 0 : 14,
                                                                    bottomTrailingRadius: row.continues ? 0 : 14, topTrailingRadius: row.opens ? 14 : 0, style: .continuous))
                .padding(.leading, 44).padding(.bottom, row.continues ? 0 : 18)
        }
    }

    private var lines: some View {
        // Joined to an earlier reply on this page, the line says whom this answers unless another reply lies between.
        let isJoined = row.rails.contains { $0.isStation && ($0.above || $0.pausesAbove) }
        return content(quoted: isJoined ? nil : row.parent, target: row.jumps ? row.parent : nil)
            .padding(.leading, ReplyPlace.gutter(row.lanes)).padding(.top, 16).padding(.bottom, 18)
            .background { if !row.rails.isEmpty { RailLines(rails: row.rails, lanes: row.lanes).accessibilityHidden(true) } }
    }
}

private struct TreeLines: Shape {
    let depth: Int
    let levels: [Int]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        if depth > 0 {
            let x = ReplyPlace.line(depth - 1), y: CGFloat = 10 + 12, radius: CGFloat = depth == 1 ? 10 : 7  // Center line of this avatar
            path.move(to: CGPoint(x: x, y: 0))
            path.addLine(to: CGPoint(x: x, y: y - radius))
            path.addQuadCurve(to: CGPoint(x: x + radius, y: y), control: CGPoint(x: x, y: y))
            path.addLine(to: CGPoint(x: max(x + radius, ReplyPlace.avatar(depth) - 6), y: y))
        }
        for level in levels {
            let x = ReplyPlace.line(level)
            path.move(to: CGPoint(x: x, y: level < depth ? 0 : depth == 0 ? 16 + 32 + 6 : 10 + 24 + 4))
            path.addLine(to: CGPoint(x: x, y: rect.maxY))
        }
        return path
    }
}

/// The colored lines beside one row, joined to its avatar if it is on one of them.
struct RailLines: View {
    let rails: [Rail]
    let lanes: Int
    @Environment(\.colorScheme) private var scheme

    private static let light: [UInt32] = [0x485CC7, 0x28845B, 0xAC6319, 0x8E5CC7, 0x217F93, 0xC64773]
    private static let dark: [UInt32] = [0x7B8FE8, 0x4FC08D, 0xF0A050, 0xB08BE8, 0x5CC4DD, 0xE07AA0]

    static func color(_ index: Int, _ scheme: ColorScheme) -> Color {
        let hex = (scheme == .dark ? dark : light)[index % light.count]
        return Color(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }

    var body: some View {
        // The canvas is as wide as the gutter, and starts in the page's margin.
        Canvas { context, size in
            let y: CGFloat = 16 + 16, solid = StrokeStyle(lineWidth: 2, lineCap: .butt), dotted = StrokeStyle(lineWidth: 2, lineCap: .round, dash: [0, 4.5])
            let station = rails.first(where: \.isStation)
            func x(_ rail: Rail) -> CGFloat { ReplyPlace.rail(rail.lane, lanes: lanes) + 20 }
            for rail in rails {
                let color = GraphicsContext.Shading.color(Self.color(rail.color, scheme)), x = x(rail)
                func line(_ from: CGFloat, _ to: CGFloat, _ style: StrokeStyle) {
                    context.stroke(Path { $0.move(to: CGPoint(x: x, y: from)); $0.addLine(to: CGPoint(x: x, y: to)) }, with: color, style: style)
                }
                // Lines between a station and its avatar are cut, so that it is clear which one it belongs to.
                let isCrossed = station.map { rail.lane < $0.lane } ?? false, gap: CGFloat = isCrossed ? 4 : 0
                if rail.above { line(0, y - gap, solid) }
                if rail.below { line(y + gap, size.height, solid) }
                if rail.pausesAbove { line(y - 20, y - 6, dotted) }
                if rail.pausesBelow { line(y + 7, y + 20, dotted) }
            }
            if let station {
                let color = GraphicsContext.Shading.color(Self.color(station.color, scheme)), x = x(station)
                context.stroke(Path { $0.move(to: CGPoint(x: x, y: y)); $0.addLine(to: CGPoint(x: size.width - 1, y: y)) }, with: color, style: solid)
                context.fill(Path(ellipseIn: CGRect(x: x - 3.5, y: y - 3.5, width: 7, height: 7)), with: color)
            }
        }
        .frame(width: ReplyPlace.gutter(lanes) + 20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .offset(x: -20)
        .allowsHitTesting(false)
    }
}

/// A reply inside another, with the one it answers inside it in turn.
struct ReplyQuote: View {
    let chain: ArraySlice<Reply>

    var body: some View {
        if let reply = chain.first {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(reply.author).font(.app(13, .medium)).foregroundStyle(Color.ink).lineLimit(1)
                    Text("#\(reply.floor)").font(.app(12)).monospacedDigit().foregroundStyle(Color.soft).fixedSize()
                }
                if chain.count > 1 { AnyView(ReplyQuote(chain: chain.dropFirst())) }
                Text(reply.content.plainText(image: tr("[image]"))).font(.app(14)).lineSpacing(3).foregroundStyle(Color.soft).lineLimit(6)
                    .multilineTextAlignment(.leading)
            }
            .padding(.horizontal, 12).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading)
            // Every other one is bright.
            .background(chain.startIndex.isMultiple(of: 2) ? Color.subtle : Color.canvas, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.hairline, lineWidth: 0.5))
            .contentShape(Rectangle())
        }
    }
}

/// Names a reply and shows it in place when tapped.
struct ReplyChip: View {
    let reply: Reply
    var isParent = false
    @State private var isShown = false
    @Environment(AppModel.self) private var app

    var body: some View {
        Button { isShown = true } label: {
            HStack(spacing: 3) {
                if isParent { Image(systemName: "arrow.turn.up.left").font(.system(size: 9, weight: .semibold)) } else { Text(reply.author) }
                Text("#\(reply.floor)").monospacedDigit()
            }
            .font(.app(12)).foregroundStyle(Color.brand).fixedSize()
            .padding(.horizontal, 7).padding(.vertical, 4).background(Color.brand.opacity(0.1), in: Capsule())
            .padding(.vertical, 8).contentShape(Rectangle())
        }
        .buttonStyle(.plain).padding(.vertical, -8)
        .accessibilityLabel(isParent ? tr("Reply to floor \(reply.floor), \(reply.author)") : "\(reply.author) #\(reply.floor)")
        .accessibilityIdentifier(isParent ? "parent" : "answer")
        .popover(isPresented: $isShown) {
            let card = ReplyRow(reply: reply).padding(16)
            ViewThatFits(in: .vertical) { card; ScrollView { card } }
                .frame(width: 330).frame(maxHeight: 340)
                .contentLinks { isShown = false; app.path.append($0) }
                .presentationCompactAdaptation(.popover)
        }
    }
}

struct ReplyAnswers: View {
    let replies: [Reply]

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                Text(tr("Answers")).font(.app(12)).foregroundStyle(Color.soft)
                ForEach(replies) { ReplyChip(reply: $0) }
            }
        }
        .scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize, axes: .horizontal)
    }
}
