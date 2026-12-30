package com.marukohe.x2ve.core

import kotlinx.serialization.Serializable
import java.time.Instant

@Serializable
data class NodeRef(val name: String, val title: String)

@Serializable
data class NodeInfo(val name: String, val title: String, val topics: Int, val aliases: List<String>? = null) {
    val ref get() = NodeRef(name, title)
}

data class TopicSummary(
    val id: Int, val title: String, val author: String, val avatar: String?,
    /** Missing in the topic list on node pages. */
    val node: NodeRef?,
    val replies: Int, val lastActive: Instant?,
)

data class TopicPage(val topics: List<TopicSummary>, val pageCount: Int)

data class Supplement(val date: Instant?, val content: List<Block>)

data class Reply(
    val id: Int, val floor: Int, val author: String, val avatar: String?, val isOP: Boolean, val date: Instant?,
    val thanks: Int, val content: List<Block>,
    /** The reply this one answers, when the site says so. */
    val parentID: Int? = null,
    /** Whether the signed-in user has thanked it. */
    val thanked: Boolean = false,
)

/** What the signed-in user has done with a topic. Missing when signed out. */
data class TopicAccess(val favorited: Boolean, val thanked: Boolean, val canReport: Boolean, val linksReplies: Boolean)

data class TopicDetail(
    val id: Int, val title: String, val node: NodeRef?, val author: String, val avatar: String?, val date: Instant?,
    val content: List<Block>, val supplements: List<Supplement>, val replyCount: Int, val replies: List<Reply>,
    val pageCount: Int, val access: TopicAccess? = null,
)

data class MemberLink(/** The service, such as GitHub. */ val title: String, val text: String, val url: String)

data class Member(
    val name: String, val avatar: String?, val number: Int?, val joined: Instant?, val isModerator: Boolean, val isPro: Boolean,
    val tagline: String, /** Company and job title. */ val work: String, val links: List<MemberLink>, val bio: List<Block>,
)

/** One of a member's replies, with the topic it belongs to. V2EX gives no id or floor for these. */
data class MemberReply(
    val topicID: Int, val topicTitle: String, val node: NodeRef?,
    /** The site's wording, such as "3 天前", or a date. */
    val ago: String,
    /** The same as seconds, when it can be read. */
    val age: Int?,
    val content: List<Block>,
)

data class MemberReplyPage(val replies: List<MemberReply>, val total: Int, val pageCount: Int)

@Serializable
data class Account(val username: String, val avatar: String?)

data class AccountNotification(
    val id: Int, val kind: Kind, val author: String, val avatar: String?, val topicID: Int?, val topicTitle: String, val date: Instant?,
    /** The site's own wording of the time, for when there is no absolute date. */
    val ago: String,
    val content: List<Block>,
) {
    enum class Kind { Reply, Mention, Thank, Favorite, Other }
}

data class NotificationPage(val items: List<AccountNotification>, val pageCount: Int)

/** What any loaded page says about the session. */
data class PageStatus(
    val signedIn: Boolean, val unread: Int?,
    /** When the request started, so that answers from before a sign-in or sign-out can be ignored. */
    val requested: Long,
)

enum class HomeTab { Hot, All, Tech, Creative, Play, Apple, Jobs, Deals, City, Qna, R2 }

@Serializable
sealed interface Feed {
    @Serializable data class Tab(val tab: HomeTab) : Feed
    @Serializable data class Node(val node: NodeRef) : Feed
    /** The signed-in user's favorite topics. */
    @Serializable data object Favorites : Feed
    /** Topics started by this user. */
    @Serializable data class Member(val name: String) : Feed

    fun path(page: Int): String = when (this) {
        is Tab -> "/?tab=${tab.name.lowercase()}"
        is Node -> "/go/${node.name}?p=$page"
        Favorites -> "/my/topics?p=$page"
        is Member -> "/member/${name}/topics?p=$page"
    }
}

sealed class V2EXError(message: String) : Exception(message) {
    /** Cloudflare wants a person to confirm in a browser before this request. */
    class Challenged : V2EXError("challenged")
    class Offline : V2EXError("offline")
    class LoginRequired : V2EXError("login required")
    class NotFound : V2EXError("not found")
    class RateLimited : V2EXError("rate limited")
    class Server(val code: Int) : V2EXError("server $code")
    class Unreadable : V2EXError("unreadable")
    /** The user does not show their topics to others. */
    class Hidden : V2EXError("hidden")
    /** The site refused, with its own message. */
    class Rejected(val text: String) : V2EXError("rejected")
    /** The connection broke after sending, so the action may or may not have gone through. */
    class Uncertain : V2EXError("uncertain")
}
