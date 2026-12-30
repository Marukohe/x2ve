package com.marukohe.x2ve

import android.content.SharedPreferences
import android.content.res.Configuration
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.marukohe.x2ve.core.Account
import com.marukohe.x2ve.core.Feed
import com.marukohe.x2ve.core.HomeTab
import com.marukohe.x2ve.core.NodeRef
import com.marukohe.x2ve.core.ReplyStyle
import com.marukohe.x2ve.core.SearchResults
import com.marukohe.x2ve.core.Storage
import com.marukohe.x2ve.core.TopicSummary
import com.marukohe.x2ve.core.V2EXError
import com.marukohe.x2ve.core.mergeNodes
import java.time.Instant
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json

@Serializable
sealed interface Route {
    /** The feed chosen in the sidebar. */
    @Serializable data object Home : Route
    @Serializable data class Topic(val id: Int) : Route
    @Serializable data class Node(val node: NodeRef) : Route
    @Serializable data class Search(val query: String) : Route {
        // Stay with the route as it moves between the phone stack and the tablet's list column.
        val results by lazy { SearchResults(query, client.search::find) }
    }
    @Serializable data object Favorites : Route
    @Serializable data object Notifications : Route
    @Serializable data class Member(val name: String) : Route

    /** Shown in the list column of wide windows. */
    val isList get() = this is Node || this is Search || this == Favorites || this == Notifications
}

enum class Appearance(private val key: String) {
    System("System"), Light("Light"), Dark("Dark");
    val title get() = tr(key)
}

enum class TextSize(private val key: String, val scale: Float) {
    Small("Small", 0.9f), Default("Default", 1f), Large("Large", 1.12f), ExtraLarge("X-Large", 1.25f);
    val title get() = tr(key)
}

class Settings(private val preferences: SharedPreferences) {
    private var system by mutableStateOf(Configuration())
    private inline fun <reified T : Enum<T>> saved(key: String, default: T): T =
        enumValues<T>().firstOrNull { it.name == preferences.getString(key, null) } ?: default
    private fun save(key: String, value: String) = preferences.edit().putString(key, value).apply()

    private val appearanceState = mutableStateOf(saved("appearance", Appearance.System))
    var appearance: Appearance
        get() = appearanceState.value
        set(value) { appearanceState.value = value; save("appearance", value.name) }

    private val textSizeState = mutableStateOf(saved("textSize", TextSize.Default))
    var textSize: TextSize
        get() = textSizeState.value
        set(value) { textSizeState.value = value; save("textSize", value.name) }

    private val languageState = mutableStateOf(saved("language", Language.System))
    var language: Language
        get() = languageState.value
        set(value) { languageState.value = value; save("language", value.name); Strings.choose(value, system.locales[0]) }

    private val hapticsState = mutableStateOf(preferences.getBoolean("haptics", true))
    var haptics: Boolean
        get() = hapticsState.value
        set(value) { hapticsState.value = value; preferences.edit().putBoolean("haptics", value).apply() }

    // The default used to be the tree. Whoever has opened a topic before has data here and keeps it.
    private val replyStyleState = mutableStateOf(saved("replyStyle", if (preferences.all.isEmpty()) ReplyStyle.Nested else ReplyStyle.Tree))
    init { if (!preferences.contains("replyStyle")) save("replyStyle", replyStyleState.value.name) }
    var replyStyle: ReplyStyle
        get() = replyStyleState.value
        set(value) { replyStyleState.value = value; save("replyStyle", value.name) }

    val isDark: Boolean get() = when (appearance) {
        Appearance.System -> system.uiMode and Configuration.UI_MODE_NIGHT_MASK == Configuration.UI_MODE_NIGHT_YES
        Appearance.Light -> false
        Appearance.Dark -> true
    }

    /** Follows the system's language and appearance. */
    fun apply(configuration: Configuration) {
        system = Configuration(configuration)
        Strings.choose(language, configuration.locales[0])
    }
}

private inline fun <reified T> Storage.load(key: String): T? = read(key)?.let {
    try { Json.decodeFromString<T>(it) } catch (_: SerializationException) { null } catch (_: IllegalArgumentException) { null }
}
private inline fun <reified T> Storage.save(key: String, value: T?) = write(key, value?.let { Json.encodeToString(it) })

/** The signed-in user, and the people whose posts are hidden on this device. */
class AccountModel(private val storage: Storage) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val site = client
    var current: Account? by mutableStateOf(storage.load<Account>("account"))
        private set
    var unread by mutableIntStateOf(0)
    /** Usernames in lowercase. */
    var blocked: List<String> by mutableStateOf(storage.load<List<String>>("blocked") ?: emptyList())
        private set
    /** When the session last changed; page results requested before that say nothing about it. */
    private var changed = 0L

    init {
        scope.launch {
            site.status.collect { status ->
                if (current == null || status.requested <= changed) return@collect
                if (!status.signedIn) { set(null); unread = 0 }  // The session expired
                else status.unread?.let { unread = it }
            }
        }
    }

    private fun set(account: Account?) { current = account; storage.save("account", account) }

    /** Call after the site's cookies are in place. Returns false if no host accepts them. */
    suspend fun finishSignIn(landing: String?): Boolean {
        val found = site.findAccount(landing) ?: return false
        site.clearCache()
        changed = System.currentTimeMillis()
        set(found)
        return true
    }

    fun signOut() {
        changed = Long.MAX_VALUE  // Ignore every page until this is over
        set(null)
        unread = 0
        scope.launch { site.signOut(); changed = System.currentTimeMillis() }
    }

    fun isMe(name: String) = current?.username.equals(name, ignoreCase = true)
    fun isBlocked(name: String) = name.lowercase() in blocked
    fun block(name: String) { if (!isBlocked(name)) { blocked = blocked + name.lowercase(); storage.save("blocked", blocked) } }
    fun unblock(name: String) { blocked = blocked - name.lowercase(); storage.save("blocked", blocked) }
}

/** Where the user is, and what they have read and pinned. */
@Serializable
data class TopicDraft(val title: String = "", val content: String = "", val node: NodeRef? = null)

class AppModel(private val storage: Storage) {
    var feed: Feed by mutableStateOf(storage.load<Feed>("feed") ?: Feed.Tab(HomeTab.Hot))
        private set
    /** Everything opened on top of the feed. */
    val path = mutableStateListOf<Route>()
    /** What the list column shows instead of the feed. Only used in wide windows. */
    var list: Route? by mutableStateOf(null)
    var isWide by mutableStateOf(false)
    var pinned: List<NodeRef> by mutableStateOf(storage.load<List<NodeRef>>("pinned") ?: emptyList())
        private set
    /** Names of the pinned nodes that are favorites on the site, as of the last visit. */
    var siteNodes: Set<String> by mutableStateOf(storage.load<Set<String>>("siteNodes") ?: emptySet())
        private set
    /** Why the site did not take the last change to the favorite nodes. */
    var nodeProblem: String? by mutableStateOf(null)
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val site = client
    private var nodesRead = 0L
    private var nodeChanges = 0
    private var nodeTask: Job? = null
    var drawerOpen by mutableStateOf(false)
    var showsNodes by mutableStateOf(false)
    var showsSettings by mutableStateOf(false)
    var showsSignIn by mutableStateOf(false)
    var showsAccount by mutableStateOf(false)
    var composes by mutableStateOf(false)
    /** The unfinished new topic, kept on the device until it is posted. */
    var topicDraft: TopicDraft = storage.load<TopicDraft>("topicDraft") ?: TopicDraft()
        set(value) { field = value; storage.save("topicDraft", value) }
    /** Unsent replies, kept until the app quits. */
    val drafts = mutableMapOf<String, String>()
    private val read = (storage.load<List<Int>>("read") ?: emptyList()).toMutableList()  // In the order they were read
    private val readIDs = mutableStateMapOf<Int, Unit>().apply { read.forEach { put(it, Unit) } }

    fun select(feed: Feed) {
        if (!isWide) path.clear()  // Beside a list, the open page can stay
        list = null
        this.feed = feed
        storage.save("feed", feed)
        drawerOpen = false
    }

    /** Starts a new topic, in [node] if the user is looking at one. */
    fun compose(node: NodeRef?) {
        if (account.current == null) { showsSignIn = true; return }
        if (node != null) topicDraft = topicDraft.copy(node = node)
        composes = true
    }

    /** From the list column a page replaces the open one; anywhere else it goes on top. */
    fun open(route: Route, fromList: Boolean = false) {
        if (fromList && isWide) { if (path.toList() != listOf(route)) { path.clear(); path += route } }
        else if (path.lastOrNull() != route) path += route
    }

    /** Opens a page from outside the current one, such as a sheet. */
    fun show(route: Route) {
        drawerOpen = false
        if (isWide && route.isList) list = route else { path.clear(); path += route }
    }

    fun back() { path.removeLastOrNull() }

    /** Moves lists between the stack and their own column, so resizing the window keeps the user's place. */
    fun layoutChanged(wide: Boolean) {
        if (wide == isWide) return
        isWide = wide
        drawerOpen = false
        if (wide) path.firstOrNull()?.takeIf { it.isList }?.let { list = it; path.removeAt(0) }
        else list?.let { path.add(0, it); list = null }
    }

    fun isPinned(node: NodeRef) = pinned.any { it.name == node.name }
    fun togglePin(node: NodeRef) {
        val add = !isPinned(node)
        pin(node, add)
        if (account.current == null || (!add && node.name !in siteNodes)) return
        nodeChanges++
        val previous = nodeTask
        // One after the other, so that the last tap decides.
        nodeTask = scope.launch {
            previous?.join()
            try {
                val isFavorite = site.setFavorite(add, node)
                keep(if (isFavorite) siteNodes + node.name else siteNodes - node.name)
                if (isFavorite != add) throw V2EXError.Uncertain()
            } catch (_: V2EXError.LoginRequired) {  // Signed out meanwhile, so this is only about the device
            } catch (error: V2EXError) {
                if (isPinned(node) == add) pin(node, !add)
                nodeProblem = error.text
            }
        }
    }

    private fun pin(node: NodeRef, add: Boolean) {
        pinned = pinned.filter { it.name != node.name } + if (add) listOf(node) else emptyList()
        storage.save("pinned", pinned)
    }

    private fun keep(names: Set<String>) { siteNodes = names; storage.save("siteNodes", names) }

    /** Takes over the favorite nodes from the site. Nodes pinned only on this device stay and are never sent there by themselves. */
    suspend fun syncNodes(force: Boolean = false) {
        nodeTask?.join()
        val user = account.current?.username ?: return
        if (!force && System.currentTimeMillis() - nodesRead < 600_000) return
        val changes = nodeChanges
        val nodes = try { site.favoriteNodes() } catch (_: V2EXError) { return }
        if (changes != nodeChanges || !account.isMe(user)) return
        nodesRead = System.currentTimeMillis()
        pinned = mergeNodes(pinned, siteNodes, nodes)
        storage.save("pinned", pinned)
        keep(nodes.mapTo(mutableSetOf()) { it.name })
    }

    fun isRead(id: Int) = id in readIDs
    fun markRead(id: Int) {
        if (id in readIDs) return
        read += id
        readIDs[id] = Unit
        while (read.size > 1000) readIDs.remove(read.removeAt(0))
        storage.save("read", read.toList())
    }
}

/** What a list already shows of a topic, so that its page has a heading before it has loaded. */
data class TopicHeading(val title: String, val author: String = "", val avatar: String? = null, val node: NodeRef? = null, val date: Instant? = null) {
    companion object {
        private val known = mutableMapOf<Int, TopicHeading>()
        fun of(id: Int) = known[id]
        fun remember(topics: List<TopicSummary>) =
            topics.forEach { known[it.id] = TopicHeading(it.title, it.author, it.avatar ?: MemberAvatars.known[it.author], it.node) }
        /** From places that only name the topic; a list knows more, so it wins. */
        fun remember(id: Int, title: String, node: NodeRef? = null) { if (title.isNotEmpty()) known.getOrPut(id) { TopicHeading(title, node = node) } }
    }
}

/** Avatars already on screen, shown on a member's page before it has loaded. */
object MemberAvatars { val known = mutableMapOf<String, String>() }
