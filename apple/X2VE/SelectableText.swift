import SwiftUI
import UIKit
import X2VEKit

/// Puts consecutive text blocks in one UITextView so a selection can span paragraphs, lists and quotes.
struct SelectableText: UIViewRepresentable {
    let blocks: [Block]
    let size: CGFloat
    let color: Color
    @Environment(\.openURL) private var openURL

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> ProseView {
        let view = ProseView()
        view.delegate = context.coordinator
        return view
    }

    func updateUIView(_ view: ProseView, context: Context) {
        context.coordinator.openURL = openURL
        let scale = UIFontMetrics.default.scaledValue(for: 1000) / 1000 * Settings.shared.textScale
        let source = Prose.Source(blocks: blocks, size: size, scale: scale, color: UIColor(color))
        if view.source != source { view.show(source) }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: ProseView, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0, width.isFinite else { return nil }
        return CGSize(width: width, height: uiView.height(for: width))
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var openURL: OpenURLAction?

        func textView(_ textView: UITextView, primaryActionFor textItem: UITextItem, defaultAction: UIAction) -> UIAction? {
            guard case .link(let url) = textItem.content else { return defaultAction }
            return UIAction { [weak self] _ in self?.openURL?(url) }
        }

        func textView(_ textView: UITextView, menuConfigurationFor textItem: UITextItem, defaultMenu: UIMenu) -> UITextItem.MenuConfiguration? {
            UITextItem.MenuConfiguration(preview: nil, menu: defaultMenu)
        }
    }
}

extension Block {
    /// Whether the block can share a text view with its neighbours. Images, code blocks and tables need their own views.
    var isProse: Bool {
        switch self {
        case .paragraph, .heading: true
        case .quote(let blocks): blocks.allSatisfy(\.isProse)
        case .list(_, let items): items.allSatisfy { $0.allSatisfy(\.isProse) }
        case .code, .image, .table, .divider: false
        }
    }
}

final class ProseView: UITextView {
    private(set) var source: Prose.Source?
    private let prose = ProseLayoutManager()
    private var measured: (width: CGFloat, height: CGFloat)?

    init() {
        let storage = NSTextStorage()
        let container = NSTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.widthTracksTextView = true
        storage.addLayoutManager(prose)
        prose.addTextContainer(container)
        super.init(frame: .zero, textContainer: container)
        isEditable = false
        isScrollEnabled = false
        backgroundColor = .clear
        textContainerInset = .zero
        clipsToBounds = false  // Selection handles extend past the edges
        textDragInteraction?.isEnabled = false
        linkTextAttributes = [.foregroundColor: UIColor(Color.brand)]
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }
    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func show(_ source: Prose.Source) {
        self.source = source
        measured = nil
        let result = Prose.build(source)
        prose.bars = result.bars
        attributedText = result.text
        setNeedsDisplay()
    }

    func height(for width: CGFloat) -> CGFloat {
        if let measured, measured.width == width { return measured.height }
        let height = ceil(sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height)
        measured = (width, height)
        return height
    }

    /// Tabs around list markers are only for layout; replace them with plain spaces when copying.
    override func copy(_ sender: Any?) {
        guard let range = selectedTextRange, let text = text(in: range) else { return super.copy(sender) }
        UIPasteboard.general.string = Prose.plain(text)
    }
}

/// Draws the vertical bar to the left of quotes.
private final class ProseLayoutManager: NSLayoutManager {
    var bars: [Prose.Bar] = []

    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: CGPoint) {
        super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
        UIColor(Color.selected).setFill()
        for bar in bars {
            let glyphs = glyphRange(forCharacterRange: bar.range, actualCharacterRange: nil)
            guard NSIntersectionRange(glyphs, glyphsToShow).length > 0 else { continue }
            var area = CGRect.null
            enumerateLineFragments(forGlyphRange: glyphs) { _, used, _, _, _ in area = area.union(used) }
            guard !area.isNull else { continue }
            let rect = CGRect(x: origin.x + bar.x, y: origin.y + area.minY, width: 3, height: area.height)
            UIBezierPath(roundedRect: rect, cornerRadius: 1.5).fill()
        }
    }
}

@MainActor
enum Prose {
    struct Source: Equatable {
        let blocks: [Block]
        let size: CGFloat
        let scale: CGFloat
        let color: UIColor
    }
    struct Bar {
        let range: NSRange
        let x: CGFloat
    }

    static func build(_ source: Source) -> (text: NSAttributedString, bars: [Bar]) {
        var builder = Builder(scale: source.scale)
        builder.add(source.blocks, size: source.size, color: source.color, indent: 0, gap: 0)
        return (builder.text, builder.bars)
    }

    nonisolated static func plain(_ text: String) -> String {
        text.replacing(#/(?m)^\t([^\t\n]+)\t/#) { "\($0.1) " }.replacingOccurrences(of: "\t", with: " ")
    }

    @MainActor
    private struct Builder {
        let scale: CGFloat
        let text = NSMutableAttributedString()
        var bars: [Bar] = []
        private var marker: (text: String, width: CGFloat)?

        init(scale: CGFloat) { self.scale = scale }

        /// gap is the space between the first block and the preceding text, decided by the caller.
        mutating func add(_ blocks: [Block], size: CGFloat, color: UIColor, indent: CGFloat, gap: CGFloat) {
            for (index, block) in blocks.enumerated() {
                let gap = index == 0 ? gap : size * 0.9
                switch block {
                case .paragraph(let spans):
                    line(spans, font: size, weight: .regular, size: size, color: color, indent: indent, gap: gap)
                case .heading(let level, let spans):
                    line(spans, font: size + max(1, 6 - CGFloat(level) * 1.5), weight: .semibold, size: size,
                         color: color, indent: indent, gap: gap + 4, heading: level)
                case .quote(let inner):
                    // The newline before the first paragraph belongs to the previous one, so leave it out of the bar.
                    let start = text.length + (text.length > 0 ? 1 : 0)
                    add(inner, size: size - 1, color: UIColor(Color.soft), indent: indent + 14, gap: gap)
                    if text.length > start {
                        bars.append(Bar(range: NSRange(location: start, length: text.length - start), x: indent))
                    }
                case .list(let ordered, let items):
                    let labels = items.indices.map { ordered ? "\($0 + 1)." : "•" }
                    let font = Self.font(size * scale, .regular)
                    let width = max(18, labels.map { ceil(($0 as NSString).size(withAttributes: [.font: font]).width) }.max() ?? 0)
                    for (position, item) in items.enumerated() {
                        marker = (labels[position], width)
                        let gap = position == 0 ? gap : size * 0.45
                        add(item.isEmpty ? [.paragraph([])] : item, size: size, color: color, indent: indent + width + 8, gap: gap)
                    }
                case .code, .image, .table, .divider:
                    break  // Excluded by isProse
                }
            }
        }

        private mutating func line(_ spans: [Span], font: CGFloat, weight: UIFont.Weight, size: CGFloat, color: UIColor,
                                   indent: CGFloat, gap: CGFloat, heading: Int? = nil) {
            let style = NSMutableParagraphStyle()
            style.lineSpacing = size * 0.36
            style.firstLineHeadIndent = indent
            style.headIndent = indent
            let base: [NSAttributedString.Key: Any] = [.font: Self.font(font * scale, weight), .foregroundColor: color]
            let part = NSMutableAttributedString()
            if let marker {
                let left = indent - marker.width - 8
                style.firstLineHeadIndent = left
                style.tabStops = [NSTextTab(textAlignment: .right, location: left + marker.width),
                                  NSTextTab(textAlignment: .left, location: indent)]
                part.append(NSAttributedString(string: "\t\(marker.text)\t",
                                               attributes: [.font: Self.font(size * scale, .regular), .foregroundColor: UIColor(Color.soft)]))
                self.marker = nil
            }
            for span in spans { part.append(attributed(span, font: font * scale, weight: weight, base: base)) }
            let whole = NSRange(location: 0, length: part.length)
            part.addAttribute(.paragraphStyle, value: style, range: whole)
            if let heading { part.addAttribute(.accessibilityTextHeadingLevel, value: heading, range: whole) }

            // A \n in the content starts a new paragraph: the following lines get no list marker and no spacing before.
            let string = part.string as NSString
            let firstBreak = string.range(of: "\n").location
            if firstBreak != NSNotFound {
                let rest = style.mutableCopy() as! NSMutableParagraphStyle
                rest.firstLineHeadIndent = indent
                part.addAttribute(.paragraphStyle, value: rest, range: NSRange(location: firstBreak + 1, length: part.length - firstBreak - 1))
            }
            if text.length > 0 {
                // Line spacing already covers part of the paragraph gap.
                let first = style.mutableCopy() as! NSMutableParagraphStyle
                first.paragraphSpacingBefore = max(0, gap - style.lineSpacing)
                let end = firstBreak == NSNotFound ? part.length : firstBreak + 1
                part.addAttribute(.paragraphStyle, value: first, range: NSRange(location: 0, length: end))
                text.append(NSAttributedString(string: "\n", attributes: text.attributes(at: text.length - 1, effectiveRange: nil)))
            }
            text.append(part)
        }

        private func attributed(_ span: Span, font: CGFloat, weight: UIFont.Weight,
                                base: [NSAttributedString.Key: Any]) -> NSAttributedString {
            var attributes = base
            let weight = span.bold ? UIFont.Weight.semibold : weight
            var face = span.code ? UIFont.monospacedSystemFont(ofSize: font * 0.94, weight: weight) : Self.font(font, weight)
            if span.italic, let slanted = face.fontDescriptor.withSymbolicTraits(face.fontDescriptor.symbolicTraits.union(.traitItalic)) {
                face = UIFont(descriptor: slanted, size: 0)
            }
            attributes[.font] = face
            if span.code { attributes[.backgroundColor] = UIColor(Color.subtle) }
            if span.strike { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            if let link = span.link, let url = URL(string: link) { attributes[.link] = url }
            return NSAttributedString(string: span.text, attributes: attributes)
        }

        private static func font(_ size: CGFloat, _ weight: UIFont.Weight) -> UIFont { .systemFont(ofSize: size, weight: weight) }
    }
}
