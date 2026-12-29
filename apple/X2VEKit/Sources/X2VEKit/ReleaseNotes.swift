import SwiftSoup

extension PageParser {
    /// The points listed on a GitHub release page.
    public static func releaseNotes(_ html: String) throws -> [String] {
        try SwiftSoup.parse(html).select(".markdown-body").first()?.select("li").array().map { try $0.text() } ?? []
    }
}
