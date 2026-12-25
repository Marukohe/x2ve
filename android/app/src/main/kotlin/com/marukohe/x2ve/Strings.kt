package com.marukohe.x2ve

import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.marukohe.x2ve.core.Feed
import com.marukohe.x2ve.core.HomeTab
import com.marukohe.x2ve.core.V2EXError
import kotlinx.serialization.json.Json
import java.time.Instant
import java.time.ZoneId
import java.util.Locale

enum class Language(val code: String, private val ownName: String?) {
    System("", null), Simplified("zh-Hans", "简体中文"), Traditional("zh-Hant", "繁體中文"), English("en", "English");

    /** Each language is written in itself, so that anyone can find theirs. */
    val title get() = ownName ?: tr("System")

    companion object {
        fun of(locale: Locale): Language = when {
            locale.language != "zh" -> English
            locale.script == "Hant" || (locale.script.isEmpty() && locale.country in setOf("TW", "HK", "MO")) -> Traditional
            else -> Simplified
        }
    }
}

/**
 * Interface text from assets/strings.json, keyed by the English text. Android's own string resources would restart the
 * screen when the language changes; here everything on screen just changes with it.
 */
object Strings {
    private var table: Map<String, Map<String, String>> = emptyMap()
    var language by mutableStateOf(Language.English)
        private set

    fun load(context: Context) {
        table = Json.decodeFromString(context.assets.open("strings.json").use { it.readBytes().decodeToString() })
    }

    fun choose(choice: Language, system: Locale) { language = if (choice == Language.System) Language.of(system) else choice }

    fun find(key: String, values: Array<out Any>): String {
        val entry = table[key]
        val text = entry?.get(if (language == Language.English && values.firstOrNull() == 1) "one" else language.code) ?: key
        return if (values.isEmpty()) text else text.format(Locale.ROOT, *values)
    }
}

fun tr(key: String, vararg values: Any): String = Strings.find(key, values)

val HomeTab.title: String get() = when (this) {
    HomeTab.Hot -> tr("Hot")
    HomeTab.All -> tr("All")
    HomeTab.Tech -> tr("Tech")
    HomeTab.Creative -> tr("Creative")
    HomeTab.Play -> tr("Play")
    HomeTab.Apple -> "Apple"
    HomeTab.Jobs -> tr("Jobs")
    HomeTab.Deals -> tr("Deals")
    HomeTab.City -> tr("City")
    HomeTab.Qna -> tr("Q&A")
    HomeTab.R2 -> "R2"
}

val Feed.title: String get() = when (this) {
    is Feed.Tab -> tab.title
    is Feed.Node -> node.title
    Feed.Favorites -> tr("Favorites")
    is Feed.Member -> name
}

val V2EXError.text: String get() = when (this) {
    is V2EXError.Offline -> tr("Cannot reach V2EX. Check your network")
    is V2EXError.LoginRequired -> tr("Log in to view this")
    is V2EXError.NotFound -> tr("This does not exist or you do not have access")
    is V2EXError.RateLimited -> tr("Too many requests. Try again later")
    is V2EXError.Server -> tr("V2EX has a problem right now (%s)", code)
    is V2EXError.Challenged -> tr("V2EX wants to check that you are human, which cannot be done here. Try again later or use the browser")
    is V2EXError.Hidden -> tr("This user keeps their topics hidden")
    is V2EXError.Rejected -> text.ifEmpty { tr("V2EX refused this. Try again later") }
    is V2EXError.Uncertain -> tr("The connection broke, so this may already have gone through. Refresh and check before trying again")
    is V2EXError.Unreadable -> tr("The page layout changed and cannot be read for now")
}

val Instant.day: String get() = atZone(ZoneId.systemDefault()).toLocalDate().toString()

val Instant.ago: String get() {
    val seconds = Instant.now().epochSecond - epochSecond
    return when {
        seconds < 60 -> tr("Just now")
        seconds < 3600 -> tr("%s min ago", (seconds / 60).toInt())
        seconds < 86_400 -> tr("%s hr ago", (seconds / 3600).toInt())
        seconds < 30 * 86_400 -> tr("%s days ago", (seconds / 86_400).toInt())
        else -> day
    }
}
