package com.marukohe.x2ve.core

import okhttp3.Cookie
import okhttp3.CookieJar
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

/** Keeps the session between launches. */
class SavedCookies(private val storage: Storage) : CookieJar {
    private class Entry(val origin: HttpUrl, val cookie: Cookie)
    private val entries = mutableListOf<Entry>()

    init {
        for (line in storage.read(KEY).orEmpty().lines()) {
            val origin = line.substringBefore('\t').toHttpUrlOrNull() ?: continue
            Cookie.parse(origin, line.substringAfter('\t'))?.let { entries += Entry(origin, it) }
        }
    }

    @Synchronized
    override fun loadForRequest(url: HttpUrl): List<Cookie> {
        val now = System.currentTimeMillis()
        entries.removeAll { it.cookie.persistent && it.cookie.expiresAt < now }
        return entries.filter { it.cookie.matches(url) }.map { it.cookie }
    }

    @Synchronized
    override fun saveFromResponse(url: HttpUrl, cookies: List<Cookie>) {
        if (cookies.isEmpty()) return
        for (cookie in cookies) {
            // Those copied from the web view do not say which domain they belong to, so the name decides.
            entries.removeAll { it.cookie.name == cookie.name && it.cookie.matches(url) }
            if (cookie.expiresAt > System.currentTimeMillis()) entries += Entry(url, cookie)
        }
        save()
    }

    /** Takes over a web view's cookies, written as "a=1; b=2". */
    @Synchronized
    fun import(origin: String, line: String) {
        val url = origin.toHttpUrl()
        saveFromResponse(url, line.split(';').mapNotNull { Cookie.parse(url, "${it.trim()}; Path=/") })
    }

    /** The session for a web view, one "a=1" each. */
    fun export(address: String): List<String> = loadForRequest(address.toHttpUrl()).map { "${it.name}=${it.value}" }

    @Synchronized
    fun clear() { entries.clear(); save() }

    private fun save() = storage.write(KEY, entries.joinToString("\n") { "${it.origin}\t${it.cookie}" }.ifEmpty { null })

    private companion object { const val KEY = "cookies" }
}
