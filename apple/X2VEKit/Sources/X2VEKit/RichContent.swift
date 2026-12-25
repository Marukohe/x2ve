import Foundation
import SwiftSoup

public struct Span: Equatable, Hashable, Sendable {
    public var text: String
    public var bold = false
    public var italic = false
    public var code = false
    public var strike = false
    public var link: String?
}

public indirect enum Block: Equatable, Hashable, Sendable {
    case paragraph([Span])
    case heading(level: Int, spans: [Span])
    case quote([Block])
    case list(ordered: Bool, items: [[Block]])
    case code(String)
    case image(url: String, link: String?)
    case table([[[Span]]])
    case divider
}

extension [Block] {
    /// For quote previews and finding @mentions; carries no formatting.
    public var plainText: String { plainText(image: "[image]") }

    public func plainText(image: String) -> String {
        map { block in
            switch block {
            case .paragraph(let spans), .heading(_, let spans): spans.map(\.text).joined()
            case .quote(let blocks): blocks.plainText(image: image)
            case .list(_, let items): items.map { $0.plainText(image: image) }.joined(separator: "\n")
            case .code(let text): text
            case .image: image
            case .table(let rows): rows.map { $0.map { $0.map(\.text).joined() }.joined(separator: " ") }.joined(separator: "\n")
            case .divider: ""
            }
        }.joined(separator: "\n")
    }
}

extension Span: Encodable {
    private enum Key: CodingKey { case text, bold, italic, code, strike, link }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(text, forKey: .text)
        if bold { try c.encode(true, forKey: .bold) }
        if italic { try c.encode(true, forKey: .italic) }
        if code { try c.encode(true, forKey: .code) }
        if strike { try c.encode(true, forKey: .strike) }
        try c.encodeIfPresent(link, forKey: .link)
    }
}

extension Block: Encodable {
    private enum Key: CodingKey { case type, spans, level, blocks, ordered, items, text, url, link, rows }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        switch self {
        case .paragraph(let spans):
            try c.encode("paragraph", forKey: .type)
            try c.encode(spans, forKey: .spans)
        case .heading(let level, let spans):
            try c.encode("heading", forKey: .type)
            try c.encode(level, forKey: .level)
            try c.encode(spans, forKey: .spans)
        case .quote(let blocks):
            try c.encode("quote", forKey: .type)
            try c.encode(blocks, forKey: .blocks)
        case .list(let ordered, let items):
            try c.encode("list", forKey: .type)
            try c.encode(ordered, forKey: .ordered)
            try c.encode(items, forKey: .items)
        case .code(let text):
            try c.encode("code", forKey: .type)
            try c.encode(text, forKey: .text)
        case .image(let url, let link):
            try c.encode("image", forKey: .type)
            try c.encode(url, forKey: .url)
            try c.encodeIfPresent(link, forKey: .link)
        case .table(let rows):
            try c.encode("table", forKey: .type)
            try c.encode(rows, forKey: .rows)
        case .divider:
            try c.encode("divider", forKey: .type)
        }
    }
}

struct RichParser {
    private struct Style { var bold = false, italic = false, code = false, strike = false, link: String? }

    private var blocks: [Block] = []
    private var spans: [Span] = []

    static func parse(_ element: Element) -> [Block] {
        var parser = RichParser()
        for node in element.getChildNodes() { parser.walk(node, Style()) }
        parser.flush()
        return parser.blocks
    }

    static func absolute(_ url: String) -> String {
        if url.hasPrefix("//") { return "https:" + url }
        if url.hasPrefix("/") { return "https://www.v2ex.com" + url }
        return url
    }

    private mutating func append(_ text: String, _ style: Style) {
        var text = text
        let previous = spans.last?.text.last
        if text != "\n" {
            text = text.replacingOccurrences(of: "[ \\t\\r\\n]+", with: " ", options: .regularExpression)
            if previous == nil || previous == "\n" || previous == " ", text.hasPrefix(" ") { text.removeFirst() }
        } else if previous == " " {
            spans[spans.count - 1].text.removeLast()
            if spans[spans.count - 1].text.isEmpty { spans.removeLast() }
        }
        guard !text.isEmpty else { return }
        let span = Span(text: text, bold: style.bold, italic: style.italic, code: style.code,
                        strike: style.strike, link: style.link)
        if var last = spans.last {
            let joined = last.text + text
            last.text = text
            if last == span {
                spans[spans.count - 1].text = joined
                return
            }
        }
        spans.append(span)
    }

    private mutating func takeSpans() -> [Span] {
        defer { spans = [] }
        while let first = spans.first {
            let trimmed = String(first.text.drop(while: \.isWhitespace))
            if trimmed.isEmpty { spans.removeFirst() } else { spans[0].text = trimmed; break }
        }
        while let last = spans.last {
            var trimmed = last.text
            while trimmed.last?.isWhitespace == true { trimmed.removeLast() }
            if trimmed.isEmpty { spans.removeLast() } else { spans[spans.count - 1].text = trimmed; break }
        }
        return spans
    }

    private mutating func flush() {
        let line = takeSpans()
        if !line.isEmpty { blocks.append(.paragraph(line)) }
    }

    private static func rawText(_ node: Node) -> String {
        if let text = node as? TextNode { return text.getWholeText() }
        if node.nodeName() == "br" { return "\n" }
        return node.getChildNodes().map(rawText).joined()
    }

    private static func inline(_ element: Element) -> [Span] {
        parse(element).flatMap { block -> [Span] in
            switch block {
            case .paragraph(let spans), .heading(_, let spans): spans
            default: [Span(text: [block].plainText)]
            }
        }
    }

    private mutating func walk(_ node: Node, _ style: Style) {
        if let text = node as? TextNode { return append(text.getWholeText(), style) }
        guard let element = node as? Element else { return }
        var style = style
        let tag = element.tagName().lowercased()
        switch tag {
        case "script", "style", "button", "svg": return
        case "br": return append("\n", style)
        case "hr":
            flush()
            blocks.append(.divider)
            return
        case "h1", "h2", "h3", "h4", "h5", "h6":
            flush()
            let line = Self.inline(element)
            if !line.isEmpty { blocks.append(.heading(level: Int(String(tag.last!))!, spans: line)) }
            return
        case "blockquote":
            flush()
            let inner = Self.parse(element)
            if !inner.isEmpty { blocks.append(.quote(inner)) }
            return
        case "ul", "ol":
            flush()
            let items = element.children().array().filter { $0.tagName() == "li" }.map(Self.parse)
            if !items.isEmpty { blocks.append(.list(ordered: tag == "ol", items: items)) }
            return
        case "pre":
            flush()
            var text = Self.rawText(element)
            while text.last?.isNewline == true { text.removeLast() }
            if !text.isEmpty { blocks.append(.code(text)) }
            return
        case "table":
            flush()
            let rows = ((try? element.select("tr").array()) ?? []).map { $0.children().array().map(Self.inline) }
            if !rows.isEmpty { blocks.append(.table(rows)) }
            return
        case "img":
            guard let src = try? element.attr("src"), !src.isEmpty else { return }
            flush()
            let url = Self.absolute(src)
            blocks.append(.image(url: url, link: style.link == url ? nil : style.link))
            return
        case "iframe":
            guard let src = try? element.attr("src"), !src.isEmpty else { return }
            flush()
            let url = Self.absolute(src)
            blocks.append(.paragraph([Span(text: url, link: url)]))
            return
        case "strong", "b": style.bold = true
        case "em", "i": style.italic = true
        case "del", "s", "strike": style.strike = true
        case "code": style.code = true
        case "a":
            if let href = try? element.attr("href"), !href.isEmpty, !href.hasPrefix("javascript:") {
                style.link = Self.absolute(href)
            }
        default: break
        }
        let isBlock = ["p", "div", "section", "article", "li", "dl", "dt", "dd", "figure"].contains(tag)
        if isBlock { flush() }
        for child in element.getChildNodes() { walk(child, style) }
        if isBlock { flush() }
    }
}
