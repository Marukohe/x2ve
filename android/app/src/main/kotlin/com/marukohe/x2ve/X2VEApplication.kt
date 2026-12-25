package com.marukohe.x2ve

import android.app.Application
import android.content.Context
import android.content.SharedPreferences
import android.content.res.Configuration
import coil3.ImageLoader
import coil3.SingletonImageLoader
import coil3.disk.DiskCache
import coil3.disk.directory
import coil3.memory.MemoryCache
import coil3.request.crossfade
import coil3.svg.SvgDecoder
import com.marukohe.x2ve.core.Storage
import com.marukohe.x2ve.core.V2EXClient

lateinit var client: V2EXClient
    private set
lateinit var settings: Settings
    private set
lateinit var account: AccountModel
    private set
lateinit var app: AppModel
    private set

class X2VEApplication : Application(), SingletonImageLoader.Factory {
    override fun onCreate() {
        super.onCreate()
        val preferences = getSharedPreferences("x2ve", Context.MODE_PRIVATE)
        Strings.load(this)
        settings = Settings(preferences)
        settings.apply(resources.configuration)
        start(preferences, null)
    }

    /** Tests start over with an empty app that talks to the fake site. */
    fun start(preferences: SharedPreferences, testHost: String?) {
        val storage = object : Storage {
            override fun read(key: String) = preferences.getString(key, null)
            override fun write(key: String, value: String?) { preferences.edit().putString(key, value).apply() }
        }
        client = V2EXClient(cacheDir.resolve(if (testHost == null) "pages" else "test-pages"), storage, testHost)
        account = AccountModel(storage)
        app = AppModel(storage)
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        settings.apply(newConfig)
    }

    override fun newImageLoader(context: Context) = ImageLoader.Builder(context)
        .components { add(SvgDecoder.Factory()) }
        .memoryCache { MemoryCache.Builder().maxSizePercent(context, 0.2).build() }
        .diskCache { DiskCache.Builder().directory(cacheDir.resolve("images")).maxSizeBytes(200L * 1024 * 1024).build() }
        .crossfade(150)
        .build()
}
