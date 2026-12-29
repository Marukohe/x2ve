package com.marukohe.x2ve

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Bitmap
import android.view.ViewGroup
import android.webkit.CookieManager
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.net.toUri
import com.marukohe.x2ve.core.DailyReward
import com.marukohe.x2ve.core.V2EXClient
import com.marukohe.x2ve.core.V2EXError
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlin.coroutines.resume

/**
 * Collects the daily reward on V2EX's own page, for when Cloudflare guards it with a human check. The check is always
 * left to the user. The app only does what they asked for before it: it follows the page's button, once.
 */
@SuppressLint("SetJavaScriptEnabled")
class DailyCheckModel(private val context: Context) : WebViewClient() {
    sealed interface Result {
        class Collected(val reward: DailyReward, val gained: Int) : Result
        class Failed(val error: V2EXError) : Result
    }

    var result: Result? by mutableStateOf(null)
        private set
    var isLoading by mutableStateOf(true)
        private set
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val address = client.origin + V2EXClient.DAILY
    private var before: DailyReward? = null
    private var visit = 0
    private var hasAsked = false
    private var hasReturned = false
    val web = WebView(context).apply {
        settings.javaScriptEnabled = true
        settings.domStorageEnabled = true
        webViewClient = this@DailyCheckModel
    }

    init {
        forgetSession()
        for (cookie in client.cookies.export(address)) CookieManager.getInstance().setCookie(client.origin, "$cookie; Path=/")
        web.loadUrl(address)
    }

    fun close() {
        scope.cancel()
        (web.parent as? ViewGroup)?.removeView(web)
        web.destroy()
        forgetSession()
    }

    /** The page's markup, or null while it is still coming in. */
    private suspend fun markup(): String? = suspendCancellableCoroutine { continuation ->
        web.evaluateJavascript("document.readyState == 'loading' ? null : document.documentElement.outerHTML") { answer ->
            val value = answer?.let { runCatching { Json.parseToJsonElement(it) }.getOrNull() }
            if (continuation.isActive) continuation.resume((value as? JsonPrimitive)?.contentOrNull)
        }
    }

    override fun onPageStarted(view: WebView, url: String, favicon: Bitmap?) {
        val current = ++visit
        if (result != null || !isSite(url)) return
        val path = url.toUri().path.orEmpty()
        if (path.startsWith("/signin")) { result = Result.Failed(V2EXError.LoginRequired()); return }
        if (!path.startsWith(V2EXClient.DAILY)) {
            // The site leads home when the button's token was too old. Its page then has a new one, for the user to press.
            if (hasAsked && !hasReturned) { hasReturned = true; view.post { view.loadUrl(address) } }
            return
        }
        scope.launch {
            var html = markup()
            while (html == null && current == visit) { delay(100); html = markup() }
            if (current == visit && html != null) read(html)
        }
    }

    override fun onPageCommitVisible(view: WebView, url: String) { isLoading = false }

    private fun read(html: String) {
        val reward = client.dailyReward(html) ?: return
        val claim = reward.claim
        if (claim == null) {
            val old = before?.balance?.total
            val new = reward.balance?.total
            result = Result.Collected(reward, if (old != null && new != null) maxOf(0, new - old) else 0)
        } else if (!hasAsked) {  // If the first time did not work, the page stays open with its own button.
            hasAsked = true
            before = reward
            web.evaluateJavascript("location.href = ${JsonPrimitive(claim)}", null)
        }
    }

    override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
        val url = request.url.toString()
        val isTap = request.hasGesture() && !request.isRedirect
        if (!request.isForMainFrame || (isSite(url) && (!isTap || request.url.path.orEmpty().startsWith(V2EXClient.DAILY)))) return false
        if (isTap) openOutside(context, url)
        return true
    }

    override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) {
        if (request.isForMainFrame && result == null) result = Result.Failed(V2EXError.Offline())
    }
}

@Composable
fun DailyCheckSheet(close: () -> Unit, finish: (DailyCheckModel.Result) -> Unit) {
    val context = LocalContext.current
    val model = remember { DailyCheckModel(context) }
    DisposableEffect(model) { onDispose { model.close() } }
    Sheet(tr("Daily reward"), close, isTall = true) { sheet ->
        LaunchedEffect(model.result) { model.result?.let { result -> sheet.close { finish(result) } } }
        Text(tr("V2EX wants to check that you are human. After that, the reward is collected by itself."), Modifier.padding(start = 20.dp, end = 20.dp, bottom = 12.dp), color = Palette.soft, style = font(13, spacing = 1.45f))
        Box(Modifier.weight(1f).fillMaxWidth()) {
            AndroidView({ model.web }, Modifier.fillMaxSize())
            if (model.isLoading) Loading(60.dp)
        }
    }
}
