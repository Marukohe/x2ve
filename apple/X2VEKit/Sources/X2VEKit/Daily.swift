import Foundation
import SwiftSoup

/// The coins of the signed-in user. A hundred of one kind make one of the next.
public struct Balance: Equatable, Sendable {
    public let gold: Int, silver: Int, bronze: Int
    public init(gold: Int, silver: Int, bronze: Int) { self.gold = gold; self.silver = silver; self.bronze = bronze }
    public var total: Int { (gold * 100 + silver) * 100 + bronze }
}

/// The coins V2EX gives once a day for signing in, on request.
public struct DailyReward: Equatable, Sendable {
    /// The address that collects the reward; nil once it has been collected today.
    public let claim: String?
    public var isClaimed: Bool { claim == nil }
    /// Days in a row, if the page says so.
    public let days: Int?
    public let balance: Balance?
}

extension PageParser {
    static func daily(_ html: String) throws -> DailyReward {
        let main = try SwiftSoup.parse(html).select("#Main").first()
        let claim = html.firstMatch(of: #/\/mission\/daily\/redeem\?once=\d+/#).map { String($0.0) }
        // Afterwards the button leads to the balance and a message has a check mark.
        guard let main, try claim != nil || !main.select(".fa-ok-sign, [onclick*=/balance]").isEmpty() else { throw V2EXError.unreadable }
        let days = try main.text().firstMatch(of: #/(\d+)\s*(?:天|days?\b)/#).flatMap { Int($0.1) }
        return DailyReward(claim: claim, days: days, balance: balance(html))
    }

    /// Every page of a signed-in user has it, as numbers in front of pictures of coins.
    static func balance(_ html: String) -> Balance? {
        guard let doc = try? SwiftSoup.parse(html), let area = try? doc.select(".balance_area").first()?.html() else { return nil }
        var coins: [String: Int] = [:]
        for match in area.matches(of: #/(\d+)\s*<img[^>]*?(gold|silver|bronze)/#) { coins[String(match.2)] = Int(match.1) }
        return coins.isEmpty ? nil : Balance(gold: coins["gold"] ?? 0, silver: coins["silver"] ?? 0, bronze: coins["bronze"] ?? 0)
    }

    static func favoriteNodes(_ html: String) throws -> [NodeRef] {
        guard let list = try SwiftSoup.parse(html).select("#my-nodes").first() else { throw V2EXError.unreadable }
        return try list.select("a[href^=/go/]").array().map { link in
            let name = try link.attr("href").dropFirst("/go/".count).prefix { $0 != "?" && $0 != "#" }
            let label = try link.select(".fav-node-name").first() ?? link
            // The number of topics can be inside the label.
            let own = label.ownText().trimmingCharacters(in: .whitespacesAndNewlines)
            return NodeRef(name: String(name), title: own.isEmpty ? try label.text() : own)
        }
    }

    /// Finds the address that adds or removes the node a page is about. The site numbers nodes only there.
    static func nodeAction(_ name: String, in html: String) -> String? {
        guard let pattern = try? Regex("/\(name)/node/\\d+\\?(?:once|t|token)=[A-Za-z0-9]+"), let match = html.firstMatch(of: pattern) else { return nil }
        return String(html[match.range])
    }
}

extension NodeRef {
    /// Brings the nodes in the sidebar in line with the favorites on the site. Those only on this device stay.
    /// - Parameter known: names that were favorites on the site the last time.
    public static func merge(_ pinned: [NodeRef], known: Set<String>, site: [NodeRef]) -> [NodeRef] {
        let names = Set(site.map(\.name)), here = Set(pinned.map(\.name))
        return pinned.filter { names.contains($0.name) || !known.contains($0.name) } + site.filter { !here.contains($0.name) }
    }
}
