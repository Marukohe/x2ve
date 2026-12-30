import SafariServices
import SwiftUI
import X2VEKit

/// Renders the content blocks defined in the spec.
struct RichContent: View {
    let blocks: [Block]
    let size: CGFloat
    var color: Color = .ink

    var body: some View {
        VStack(alignment: .leading, spacing: size * 0.9) {
            ForEach(Array(Self.sections(blocks).enumerated()), id: \.offset) { _, section in
                if section[0].isProse { SelectableText(blocks: section, size: size, color: color) }
                else { view(section[0]) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Adjacent text blocks form one group; every other block is its own group.
    nonisolated private static func sections(_ blocks: [Block]) -> [[Block]] {
        blocks.reduce(into: []) { result, block in
            if block.isProse, result.last?[0].isProse == true { result[result.count - 1].append(block) }
            else { result.append([block]) }
        }
    }

    /// Does the slow part of showing these blocks ahead of time. Call it away from the main thread.
    nonisolated static func prepare(_ blocks: [Block], size: CGFloat, scale: CGFloat, width: CGFloat) {
        for section in sections(blocks) where section[0].isProse {
            Prose.prepare(Prose.Source(blocks: section, size: size, scale: scale, color: .ink), width: width)
        }
    }

    // Quotes and lists nest, so AnyView breaks the recursive type.
    private func view(_ block: Block) -> AnyView {
        switch block {
        case .paragraph, .heading:
            AnyView(SelectableText(blocks: [block], size: size, color: color))
        case .quote(let inner):
            AnyView(RichContent(blocks: inner, size: size - 1, color: .soft)
                .padding(.leading, 14)
                .overlay(alignment: .leading) { Capsule().fill(Color.selected).frame(width: 3) })
        case .list(let ordered, let items):
            AnyView(VStack(alignment: .leading, spacing: size * 0.45) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(ordered ? "\(index + 1)." : "•").font(.app(size)).monospacedDigit()
                            .foregroundStyle(Color.soft).frame(minWidth: 18, alignment: .trailing)
                        RichContent(blocks: item, size: size, color: color)
                    }
                }
            })
        case .code(let source):
            AnyView(Text(source).font(.app(14, design: .monospaced)).lineSpacing(4).foregroundStyle(Color.ink)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading).padding(14)
                .background(Color.subtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous)))
        case .image(let url, let link):
            AnyView(ContentImage(url: url, link: link))
        case .table(let rows):
            AnyView(ScrollView(.horizontal) {
                Grid(alignment: .topLeading, horizontalSpacing: 18, verticalSpacing: 10) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                        GridRow {
                            ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                                text(cell, .app(size - 2, index == 0 ? .semibold : .regular)).frame(maxWidth: 220, alignment: .leading)
                            }
                        }
                        if index < rows.count - 1 { Divider().gridCellUnsizedAxes(.horizontal) }
                    }
                }
                .padding(14)
            }
            .scrollIndicators(.hidden)
            .background(Color.subtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous)))
        case .divider:
            AnyView(Rectangle().fill(Color.hairline).frame(height: 1).padding(.vertical, 4))
        }
    }

    private func text(_ spans: [Span], _ font: Font) -> some View {
        Text(attributed(spans)).font(font).lineSpacing(size * 0.36).foregroundStyle(color)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func attributed(_ spans: [Span]) -> AttributedString {
        spans.reduce(into: AttributedString()) { result, span in
            var part = AttributedString(span.text)
            var intent: InlinePresentationIntent = []
            if span.bold { intent.insert(.stronglyEmphasized) }
            if span.italic { intent.insert(.emphasized) }
            if span.code {
                intent.insert(.code)
                part.backgroundColor = .subtle
            }
            if !intent.isEmpty { part.inlinePresentationIntent = intent }
            if span.strike { part.strikethroughStyle = .single }
            if let link = span.link, let url = URL(string: link) {
                part.link = url
                part.foregroundColor = .brand
            }
            result += part
        }
    }
}

// MARK: Opening links and images

private struct ShowImageKey: EnvironmentKey {
    static let defaultValue: @MainActor (URL) -> Void = { _ in }
}
extension EnvironmentValues {
    var showImage: @MainActor (URL) -> Void {
        get { self[ShowImageKey.self] }
        set { self[ShowImageKey.self] = newValue }
    }
}

private struct Identified: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

private struct ContentLinks: ViewModifier {
    let open: (Route) -> Void
    @State private var page: Identified?
    @State private var image: Identified?

    func body(content: Content) -> some View {
        content
            .environment(\.showImage) { image = Identified(url: $0) }
            .environment(\.openURL, OpenURLAction { url in
                if let route = route(url) { open(route); return .handled }
                guard ["http", "https"].contains(url.scheme?.lowercased()) else { return .systemAction }
                // On a Mac the browser is right there.
                if Platform.isMac { return .systemAction }
                page = Identified(url: url)
                return .handled
            })
            .sheet(item: $page) { SafariView(url: $0.url).ignoresSafeArea() }
            .fullScreenCover(item: $image) { ImageViewer(url: $0.url) }
    }

    /// Open topics, nodes and members on the site directly in the app.
    private func route(_ url: URL) -> Route? {
        guard let host = url.host(), host == "v2ex.com" || host.hasSuffix(".v2ex.com") else { return nil }
        let parts = url.pathComponents.dropFirst()
        guard parts.count == 2, let kind = parts.first, let value = parts.last else { return nil }
        if kind == "t", let id = Int(value) { return .topic(id) }
        if kind == "go" { return .node(NodeRef(name: value, title: value)) }
        if kind == "member" { return .member(value) }
        return nil
    }
}

extension View {
    func contentLinks(open: @escaping (Route) -> Void) -> some View { modifier(ContentLinks(open: open)) }
}

private struct SafariView: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}
