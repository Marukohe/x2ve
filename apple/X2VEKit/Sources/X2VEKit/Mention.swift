import Foundation

/// Naming members of a topic while writing: `@` offers them, more letters narrow them down. See spec/README.md for the rules.
public enum Mention {
    /// Somebody who can be named.
    public struct Person: Identifiable, Equatable, Sendable {
        public let name: String
        public let avatar: URL?
        public var id: String { name.lowercased() }

        public init(name: String, avatar: URL?) {
            self.name = name
            self.avatar = avatar
        }
    }

    /// An `@` being written, with the part of a name up to the cursor.
    public struct Query: Equatable, Sendable {
        /// From the `@` to the cursor.
        public let range: NSRange
        public let name: String
    }

    /// What is being written at the cursor, or nil. `marked` is the text an input method is still working on:
    /// Pinyin splits the letters in it into syllables, which do not belong to the name.
    public static func query(in text: String, _ selection: NSRange, marked: NSRange? = nil) -> Query? {
        let source = text as NSString
        guard selection.length == 0 || marked != nil else { return nil }
        // An input method may select a part of its own text, but all of it has been typed.
        let end = marked.map(NSMaxRange) ?? selection.location
        guard end <= source.length else { return nil }
        var name: [unichar] = [], index = end
        while index > 0 {
            index -= 1
            let unit = source.character(at: index)
            if unit == at {
                if index > 0, isWord(source.character(at: index - 1)) { return nil }  // An email address
                return Query(range: NSRange(location: index, length: end - index), name: String(utf16CodeUnits: name.reversed(), count: name.count))
            }
            if isWord(unit) || unit == hyphen || unit == dot { name.append(unit) }
            else if let marked, NSLocationInRange(index, marked), separators.contains(unit) { continue }
            else { return nil }
        }
        return nil
    }

    /// Everyone who wrote in the topic, once each: whoever replied last comes first, an author who never replied last.
    public static func people(author: Person?, replies: [Reply]) -> [Person] {
        var known: Set<String> = [], people: [Person] = []
        for reply in replies.sorted(by: { $0.floor > $1.floor }) where known.insert(reply.author.lowercased()).inserted {
            people.append(Person(name: reply.author, avatar: reply.avatar))
        }
        if let author, !author.name.isEmpty, !known.contains(author.id) { people.append(author) }
        return people
    }

    /// Leaves out whoever is being answered, since they are named already, and whoever `isHidden`: the user and everyone they blocked.
    public static func offered(_ people: [Person], answering: [String], isHidden: (String) -> Bool) -> [Person] {
        let answered = Set(answering.map { $0.lowercased() })
        return people.filter { !answered.contains($0.id) && !isHidden($0.name) }
    }

    /// Those with `name` in theirs, whatever the case. Names that start with it come first; otherwise the order stays.
    public static func matches(_ name: String, in people: [Person]) -> [Person] {
        guard !name.isEmpty else { return people }
        let name = name.lowercased()
        return people.filter { $0.id.hasPrefix(name) } + people.filter { !$0.id.hasPrefix(name) && $0.id.contains(name) }
    }

    /// Puts the whole name and a space in place of what was typed in `range`. A space that is already there is used instead of a second one.
    public static func insert(_ person: Person, replacing range: NSRange, in text: String) -> TextEdit {
        let source = text as NSString, name = "@\(person.name) "
        var range = range
        if NSMaxRange(range) < source.length, source.character(at: NSMaxRange(range)) == space { range.length += 1 }
        return TextEdit(range: range, text: name, selection: NSRange(location: range.location + (name as NSString).length, length: 0))
    }

    private static let at = unichar(UInt8(ascii: "@")), hyphen = unichar(UInt8(ascii: "-")), dot = unichar(UInt8(ascii: ".")), space = unichar(UInt8(ascii: " "))
    /// A space, an apostrophe, and the narrow space of the iPhone's keyboard.
    private static let separators: Set<unichar> = [space, unichar(UInt8(ascii: "'")), 0x2019, 0x2006]

    /// An English letter, a digit or an underscore.
    private static func isWord(_ unit: unichar) -> Bool {
        guard let byte = UInt8(exactly: unit) else { return false }
        switch byte {
        case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "_"): return true
        default: return false
        }
    }
}
