package com.marukohe.x2ve.core

import org.jsoup.Jsoup

/** The coins of the signed-in user. A hundred of one kind make one of the next. */
data class Balance(val gold: Int, val silver: Int, val bronze: Int) {
    val total get() = (gold * 100 + silver) * 100 + bronze
}

/**
 * The coins V2EX gives once a day for signing in, on request.
 * @param claim the address that collects the reward; null once it has been collected today.
 * @param days days in a row, if the page says so.
 */
data class DailyReward(internal val claim: String?, val days: Int?, val balance: Balance?) {
    val isClaimed get() = claim == null
}

internal fun PageParser.daily(html: String): DailyReward {
    val main = Jsoup.parse(html).selectFirst("#Main")
    val claim = Regex("/mission/daily/redeem\\?once=\\d+").find(html)?.value
    // Afterwards the button leads to the balance and a message has a check mark.
    if (main == null || (claim == null && main.selectFirst(".fa-ok-sign, [onclick*=/balance]") == null)) throw V2EXError.Unreadable()
    return DailyReward(claim, Regex("(\\d+)\\s*(?:天|days?\\b)").find(main.text())?.groupValues?.get(1)?.toIntOrNull(), balance(html))
}

/** Every page of a signed-in user has it, as numbers in front of pictures of coins. */
internal fun PageParser.balance(html: String): Balance? {
    val area = Jsoup.parse(html).selectFirst(".balance_area")?.html() ?: return null
    val coins = Regex("(\\d+)\\s*<img[^>]*?(gold|silver|bronze)").findAll(area).associate { it.groupValues[2] to it.groupValues[1].toInt() }
    return if (coins.isEmpty()) null else Balance(coins["gold"] ?: 0, coins["silver"] ?: 0, coins["bronze"] ?: 0)
}

internal fun PageParser.favoriteNodes(html: String): List<NodeRef> {
    val list = Jsoup.parse(html).selectFirst("#my-nodes") ?: throw V2EXError.Unreadable()
    return list.select("a[href^=/go/]").map { link ->
        val label = link.selectFirst(".fav-node-name") ?: link
        // The number of topics can be inside the label.
        NodeRef(link.attr("href").removePrefix("/go/").takeWhile { it != '?' && it != '#' }, label.ownText().trim().ifEmpty { label.text() })
    }
}

/** Finds the address that adds or removes the node a page is about. The site numbers nodes only there. */
internal fun PageParser.nodeAction(name: String, html: String): String? = Regex("/$name/node/\\d+\\?(?:once|t|token)=[A-Za-z0-9]+").find(html)?.value

/**
 * Brings the nodes in the sidebar in line with the favorites on the site. Those only on this device stay.
 * @param known names that were favorites on the site the last time.
 */
fun mergeNodes(pinned: List<NodeRef>, known: Set<String>, site: List<NodeRef>): List<NodeRef> {
    val names = site.mapTo(mutableSetOf()) { it.name }
    val here = pinned.mapTo(mutableSetOf()) { it.name }
    return pinned.filter { it.name in names || it.name !in known } + site.filter { it.name !in here }
}
