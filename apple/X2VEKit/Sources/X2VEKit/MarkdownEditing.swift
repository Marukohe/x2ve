import Foundation

/// A change to the text being written, and where the selection goes afterwards.
public struct TextEdit: Equatable, Sendable {
    public let range: NSRange
    public let text: String
    public let selection: NSRange
}

/// What the formatting buttons do. V2EX renders every reply as Markdown.
public enum MarkdownEditing {
    public enum LineStyle: Sendable { case quote, bullets, numbers }

    /// Puts a marker such as ** around the selection, or takes it away if it is already there.
    public static func wrap(_ text: String, _ selection: NSRange, with marker: String) -> TextEdit {
        let source = text as NSString, length = (marker as NSString).length
        let outer = NSRange(location: selection.location - length, length: selection.length + length * 2)
        let selected = source.substring(with: selection)
        if outer.location >= 0, NSMaxRange(outer) <= source.length, source.substring(with: outer) == marker + selected + marker,
           // One * next to another belongs to bold, not to italic.
           !(marker == "*" && isStar(source, outer.location - 1)) {
            return TextEdit(range: outer, text: selected, selection: NSRange(location: outer.location, length: selection.length))
        }
        return TextEdit(range: selection, text: marker + selected + marker,
                        selection: NSRange(location: selection.location + length, length: selection.length))
    }

    private static func isStar(_ source: NSString, _ index: Int) -> Bool {
        index >= 0 && index < source.length && source.substring(with: NSRange(location: index, length: 1)) == "*"
    }

    /// Inline code, or a fenced block if the selection spans lines.
    public static func code(_ text: String, _ selection: NSRange) -> TextEdit {
        let source = text as NSString
        guard source.substring(with: selection).contains("\n") else { return wrap(text, selection, with: "`") }
        let lines = source.lineRange(for: selection)
        var body = source.substring(with: lines)
        if !body.hasSuffix("\n") { body += "\n" }
        let start = "```\n"
        return TextEdit(range: lines, text: start + body + "```\n",
                        selection: NSRange(location: lines.location + (start as NSString).length, length: (body as NSString).length - 1))
    }

    /// Leaves the cursor in the part that is still missing.
    public static func link(_ text: String, _ selection: NSRange) -> TextEdit {
        let selected = (text as NSString).substring(with: selection)
        let isAddress = selected.hasPrefix("http://") || selected.hasPrefix("https://")
        let result = isAddress ? "[](\(selected))" : "[\(selected)]()"
        let cursor = isAddress || selected.isEmpty ? 1 : (result as NSString).length - 1
        return TextEdit(range: selection, text: result, selection: NSRange(location: selection.location + cursor, length: 0))
    }

    /// Turns the selected lines into a quote or list, or back if they all are one already.
    public static func toggle(_ style: LineStyle, _ text: String, _ selection: NSRange) -> TextEdit {
        let source = text as NSString
        var range = source.lineRange(for: selection)
        if range.length > 0, source.substring(with: range).hasSuffix("\n") { range.length -= 1 }
        let lines = source.substring(with: range).components(separatedBy: "\n")
        let isOn = lines.allSatisfy { marker(of: $0)?.style == style }
        var result = lines.enumerated().map { index, line in
            let plain = marker(of: line).map { String(line.dropFirst($0.text.count)) } ?? line
            if isOn { return plain }
            switch style {
            case .quote: return "> " + plain
            case .bullets: return "- " + plain
            case .numbers: return "\(index + 1). " + plain
            }
        }.joined(separator: "\n")
        // Right after a paragraph, the first line would be read as part of it.
        if !isOn, range.location > 0 {
            let before = source.substring(with: source.lineRange(for: NSRange(location: range.location - 1, length: 0)))
            if !before.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, marker(of: before)?.style != style { result = "\n" + result }
        }
        let end = range.location + (result as NSString).length
        return TextEdit(range: range, text: result, selection: NSRange(location: end, length: 0))
    }

    /// What Enter does in a quote or list: starts the next item, or ends the list on an empty one. nil for a plain line break.
    public static func newline(_ text: String, _ selection: NSRange) -> TextEdit? {
        guard selection.length == 0 else { return nil }
        let source = text as NSString
        var range = source.lineRange(for: selection)
        if range.length > 0, source.substring(with: range).hasSuffix("\n") { range.length -= 1 }
        let line = source.substring(with: range)
        guard let marker = marker(of: line), selection.location - range.location >= (marker.text as NSString).length else { return nil }
        if line == marker.text { return TextEdit(range: range, text: "", selection: NSRange(location: range.location, length: 0)) }
        var next = marker.text
        if let number = marker.number { next = marker.indent + "\(number + 1). " }
        return TextEdit(range: selection, text: "\n" + next, selection: NSRange(location: selection.location + 1 + (next as NSString).length, length: 0))
    }

    /// Whether the text starts with something that only works at the start of a line.
    static func startsWithBlock(_ text: String) -> Bool {
        marker(of: text.components(separatedBy: "\n")[0]) != nil || text.hasPrefix("```") || text.firstMatch(of: #/^(?:#{1,6} |\|)/#) != nil
    }

    private static func marker(of line: String) -> (style: LineStyle, text: String, indent: String, number: Int?)? {
        guard let match = line.firstMatch(of: #/^(\s*)(?:(>|[-*+])|(\d{1,9})\.) /#) else { return nil }
        let indent = String(match.1), text = String(match.0)
        if let number = match.3 { return (.numbers, text, indent, Int(number)) }
        return (match.2 == ">" ? .quote : .bullets, text, indent, nil)
    }
}
