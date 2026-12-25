package com.marukohe.x2ve

import android.annotation.SuppressLint
import android.content.Context
import android.content.MutableContextWrapper
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.util.Base64
import android.view.ViewGroup
import android.webkit.CookieManager
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicSecureTextField
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.input.KeyboardActionHandler
import androidx.compose.foundation.text.input.TextFieldDecorator
import androidx.compose.foundation.text.input.TextFieldLineLimits
import androidx.compose.foundation.text.input.TextFieldState
import androidx.compose.foundation.text.input.clearText
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.autofill.ContentType
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.contentType
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.net.toUri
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
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlin.coroutines.resume

/**
 * Runs V2EX's own sign-in page behind a native form. The page is shown only when it needs something the form
 * cannot do, such as Cloudflare's human check, which is always left to the user.
 * The password goes straight into the page and is never stored or logged.
 *
 * Nobody should wait for the page: the form shows at once, and the page loads as soon as the sidebar opens.
 */
@SuppressLint("SetJavaScriptEnabled")
class SignInModel private constructor(private val context: MutableContextWrapper) : WebViewClient() {
    enum class Step { Form, Code, Page, Failed }
    sealed interface Captcha {
        data object Waiting : Captcha
        data object Missing : Captcha
        data object Broken : Captcha
        class Ready(val image: Bitmap) : Captcha
    }

    var step by mutableStateOf(Step.Form)
        private set
    var captcha: Captcha by mutableStateOf(Captcha.Waiting)
        private set
    /** The page has its form, so there is something to submit to. */
    var isReady by mutableStateOf(false)
        private set
    /** The page shows something other than a form, usually Cloudflare's check. */
    var needsPage by mutableStateOf(false)
        private set
    var isSending by mutableStateOf(false)
        private set
    /** The site's message about the last attempt, or why it failed. */
    var problem: String? by mutableStateOf(null)
        private set
    /** The user asked for the web page. */
    private var prefersPage = false
    var isDone by mutableStateOf(false)
        private set

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val cookies = CookieManager.getInstance()
    private var landing: String? = null
    private var visit = 0
    private var loaded = 0L
    private var failures = 0
    val web = WebView(context).apply {
        settings.javaScriptEnabled = true
        settings.domStorageEnabled = true
        webViewClient = this@SignInModel
    }

    fun load() {
        loaded = System.currentTimeMillis()
        failures = 0
        step = if (prefersPage) Step.Page else Step.Form
        captcha = Captcha.Waiting
        isReady = false
        needsPage = false
        isSending = false
        problem = null
        landing = null
        forgetSession()
        web.loadUrl(client.signInURL)
    }

    fun retry() { if (landing != null) scope.launch { finish() } else load() }

    /** The session lives in the app, not in this browser. Only Cloudflare's own cookies stay. */
    private fun forgetSession() {
        for (host in client.hosts) for (part in cookies.getCookie(host).orEmpty().split(';')) {
            val name = part.substringBefore('=').trim()
            if (name.isEmpty() || name in setOf("cf_clearance", "__cf_bm")) continue
            cookies.setCookie(host, "$name=; Max-Age=0; Path=/")
            cookies.setCookie(host, "$name=; Max-Age=0; Path=/; Domain=v2ex.com")
        }
    }

    fun showPage(asked: Boolean = false) { if (asked) prefersPage = true; step = Step.Page }

    private suspend fun run(script: String): String? = suspendCancellableCoroutine { continuation ->
        web.evaluateJavascript("(() => { $script })()") { answer ->
            val value = answer?.let { runCatching { Json.parseToJsonElement(it) }.getOrNull() }
            if (continuation.isActive) continuation.resume((value as? JsonPrimitive)?.contentOrNull)
        }
    }

    private fun quoted(text: String) = JsonPrimitive(text).toString()

    fun submit(name: String, password: String, captcha: String) = send("""
        const secret = document.querySelector('form input[type=password]');
        if (!secret) return '';
        const texts = [...secret.form.querySelectorAll('input[type=text]')];
        texts[0].value = ${quoted(name)};
        secret.value = ${quoted(password)};
        if (texts.length > 1) texts[texts.length - 1].value = ${quoted(captcha)};
        secret.form.querySelector('[type=submit]').click();
        return 'sent';
    """)

    fun submit(code: String) = send("""
        const field = document.querySelector('form[action^="/2fa"] input:not([type=hidden]):not([type=submit])');
        if (!field) return '';
        field.value = ${quoted(code)};
        field.form.querySelector('[type=submit]').click();
        return 'sent';
    """)

    private fun send(script: String) {
        if (isSending || web.url?.let(::isSite) != true) return
        problem = null
        isSending = true
        scope.launch { if (run(script) != "sent") { isSending = false; step = Step.Page } }  // The form is not what we expect
    }

    fun refreshCaptcha() {
        captcha = Captcha.Waiting
        scope.launch {
            run("const image = document.getElementById('captcha-image'); if (image) { image.removeAttribute('src'); image.click(); }")
            captcha = readCaptcha(visit)
        }
    }

    /** Waits for the image and reads it. */
    private suspend fun readCaptcha(current: Int): Captcha {
        repeat(100) {
            if (current != visit) return Captcha.Waiting
            val answer = run("""
                const image = document.getElementById('captcha-image');
                if (!image) return 'missing';
                if (!image.getAttribute('src') || !image.complete) return '';
                if (!image.naturalWidth) return 'broken';
                const canvas = document.createElement('canvas');
                canvas.width = image.naturalWidth; canvas.height = image.naturalHeight;
                canvas.getContext('2d').drawImage(image, 0, 0);
                return canvas.toDataURL('image/png').split(',')[1];
            """)
            when (answer) {
                "missing" -> return Captcha.Missing
                "broken" -> return Captcha.Broken
                "", null -> delay(100)
                else -> {
                    val data = Base64.decode(answer, Base64.DEFAULT)
                    return BitmapFactory.decodeByteArray(data, 0, data.size)?.let(Captcha::Ready) ?: Captcha.Broken
                }
            }
        }
        return Captcha.Broken
    }

    /** Works out what the page asks for, as soon as its markup is there. */
    private suspend fun inspect(current: Int) {
        var waited = 0
        while (current == visit) {
            val answer = run("""
                const box = [...document.querySelectorAll('.problem')].find(e => getComputedStyle(e).display != 'none' && e.innerText.trim());
                const lines = box ? [...box.querySelectorAll('li')].map(e => e.innerText.trim()) : [];
                const kind = document.querySelector('form input[type=password]') && document.querySelector('form [type=submit]') ? 'form'
                    : document.querySelector('form[action^="/2fa"] input:not([type=hidden]):not([type=submit])') ? 'code' : '';
                return JSON.stringify({ kind: kind, isLoaded: document.readyState != 'loading', problem: box ? (lines.length ? lines.join('\n') : box.innerText.trim()) : '' });
            """)?.let { Json.parseToJsonElement(it).jsonObject }
            if (current != visit) return
            val kind = answer?.get("kind")?.jsonPrimitive?.content
            if (kind == "form" || kind == "code") {
                problem = answer["problem"]?.jsonPrimitive?.content?.ifEmpty { null }
                isSending = false
                needsPage = false
                step = if (prefersPage) Step.Page else if (kind == "form") Step.Form else Step.Code
                if (kind == "form") {
                    isReady = true
                    captcha = Captcha.Waiting
                    val image = readCaptcha(current)
                    if (current == visit) captcha = image
                }
                return
            }
            // Usually Cloudflare. It often lets people through by itself, so wait a little before asking for help.
            if (answer?.get("isLoaded")?.jsonPrimitive?.content == "true") waited += 120
            if (waited > 2000 && !needsPage) {
                needsPage = true
                if (isSending) { isSending = false; step = Step.Page }
            }
            delay(120)
        }
    }

    private suspend fun finish() {
        isSending = true
        step = Step.Form
        for (host in client.hosts) cookies.getCookie(host)?.let { client.cookies.import(host, it) }
        try {
            if (account.finishSignIn(landing)) {
                forgetSession()
                isDone = true
                return
            }
            landing = null
            problem = tr("V2EX did not accept the sign-in. Try again.")
        } catch (failure: V2EXError) { problem = failure.text }
        step = Step.Failed
        isSending = false
    }

    // Navigation

    private fun isSite(url: String): Boolean {
        if (client.hosts.any { url.startsWith("$it/") }) return true
        val uri = url.toUri()
        return uri.scheme == "https" && uri.host.orEmpty().let { it == "v2ex.com" || it.endsWith(".v2ex.com") }
    }

    private fun isStep(url: String) = listOf("/signin", "/2fa", "/forgot", "/reset").any { url.toUri().path.orEmpty().startsWith(it) }

    override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
        val url = request.url.toString()
        // Only a tapped link leaves the sign-in flow; redirects after signing in must go through.
        val isTap = request.hasGesture() && !request.isRedirect
        if (!request.isForMainFrame || (isSite(url) && (isStep(url) || !isTap))) return false
        if (isTap) openOutside(context, url)
        return true
    }

    override fun onPageStarted(view: WebView, url: String, favicon: Bitmap?) {
        val current = ++visit
        if (landing != null || !isSite(url)) return
        if (isStep(url)) { scope.launch { inspect(current) }; return }
        // Signed in. The cookies came with this answer, so the page itself is not needed.
        landing = client.hosts.firstOrNull { url.startsWith("$it/") } ?: client.hosts[0]
        view.stopLoading()
        scope.launch { finish() }
    }

    override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) {
        if (!request.isForMainFrame || landing != null) return
        visit++
        // Asking for the form again is harmless, unlike sending it again.
        if (!isSending && !isReady && failures++ < 2) {
            val current = visit
            scope.launch { delay(400); if (current == visit) view.loadUrl(client.signInURL) }
            return
        }
        isSending = false
        captcha = Captcha.Broken
        problem = V2EXError.Offline().text
        if (step == Step.Page) step = Step.Form
    }

    companion object {
        /** The one being prepared or used. */
        private var prepared: SignInModel? = null
        internal val current get() = prepared

        /** Loads the page ahead of time. */
        fun prepare(context: Context) {
            if (account.current != null || prepared != null) return
            prepared = SignInModel(MutableContextWrapper(context.applicationContext)).also { it.load() }
        }

        /** Hands over the prepared page, or starts one. The form's token does not last forever, so old pages load again. */
        fun take(context: Context): SignInModel {
            val model = prepared ?: SignInModel(MutableContextWrapper(context.applicationContext)).also { prepared = it; it.load() }
            model.context.baseContext = context
            if (model.captcha == Captcha.Broken || System.currentTimeMillis() - model.loaded > 300_000) model.load()
            return model
        }

        fun discard(model: SignInModel) {
            if (prepared === model) prepared = null
            model.scope.cancel()
            (model.web.parent as? ViewGroup)?.removeView(model.web)
            model.web.destroy()
        }
    }
}

@Composable
fun SignInSheet(close: () -> Unit) {
    val context = LocalContext.current
    val open = LocalOpenLink.current
    val model = remember { SignInModel.take(context) }
    val name = remember { TextFieldState() }
    val password = remember { TextFieldState() }
    val captcha = remember { TextFieldState() }
    val code = remember { TextFieldState() }
    DisposableEffect(model) { onDispose { SignInModel.discard(model) } }
    // The image changes after every attempt.
    LaunchedEffect(model.captcha) { if (model.captcha == SignInModel.Captcha.Waiting) captcha.clearText() }

    Sheet(tr("Sign in to V2EX"), close, isTall = model.step == SignInModel.Step.Page) { sheet ->
        LaunchedEffect(model.isDone) { if (model.isDone) sheet.close {} }
        if (model.step == SignInModel.Step.Page) {
            Text(tr("This is V2EX's own page. Google sign-in does not work inside apps."), Modifier.padding(horizontal = 20.dp, vertical = 6.dp), color = Palette.soft, style = font(13, spacing = 1.45f))
            AndroidView({ model.web.also { web -> (web.parent as? ViewGroup)?.removeView(web) } }, Modifier.weight(1f).fillMaxWidth().imePadding())
            return@Sheet
        }
        Column(Modifier.weight(1f, fill = false).imePadding().verticalScroll(rememberScrollState()).padding(start = 18.dp, end = 18.dp, bottom = 18.dp), Arrangement.spacedBy(14.dp)) {
            val isCode = model.step == SignInModel.Step.Code
            val isReady = !model.isSending && if (isCode) code.text.isNotEmpty()
                else model.isReady && name.text.isNotEmpty() && password.text.isNotEmpty() && (model.captcha == SignInModel.Captcha.Missing || captcha.text.isNotEmpty())
            fun submit() { if (isReady) { if (isCode) model.submit(code.text.trim().toString())
                else model.submit(name.text.trim().toString(), password.text.toString(), captcha.text.trim().toString()) } }
            if (model.step == SignInModel.Step.Failed) {
                Text(model.problem.orEmpty(), Modifier.fillMaxWidth().padding(vertical = 30.dp), color = Palette.soft, textAlign = TextAlign.Center, style = font(16))
                Submit(tr("Retry"), true, false) { model.retry() }
                return@Column
            }
            if (model.needsPage) Column(Modifier.fillMaxWidth().background(Palette.card, cardShape).padding(16.dp), Arrangement.spacedBy(12.dp)) {
                Text(tr("V2EX needs you to finish this step on its page. The form comes back afterwards."), color = Palette.ink, style = font(15, spacing = 1.45f))
                SmallButton(tr("Human check")) { model.showPage() }
            }
            Column(Modifier.clip(cardShape).background(Palette.card)) {
                if (isCode) Field(tr("Two-step code"), code, KeyboardType.Number, ContentType.SmsOtpCode, ImeAction.Go, ::submit)
                else {
                    Field(tr("Username"), name, KeyboardType.Email, ContentType.Username, ImeAction.Next)
                    Hairline(Modifier.padding(start = 16.dp))
                    Field(tr("Password"), password, KeyboardType.Password, ContentType.Password, ImeAction.Next)
                    val image = model.captcha
                    if (image != SignInModel.Captcha.Missing) {
                        Hairline(Modifier.padding(start = 16.dp))
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Field(tr("Code in the image"), captcha, KeyboardType.Ascii, null, ImeAction.Go, ::submit, Modifier.weight(1f))
                            val label = tr("New image")
                            Box(Modifier.padding(end = 10.dp).size(136.dp, 40.dp).clip(RoundedCornerShape(10.dp)).background(Palette.subtle)
                                .clickable(image != SignInModel.Captcha.Waiting, role = Role.Button) { if (model.isReady) model.refreshCaptcha() else model.load() }.semantics { contentDescription = label },
                                contentAlignment = Alignment.Center) {
                                when (image) {
                                    is SignInModel.Captcha.Ready -> Image(image.image.asImageBitmap(), null, Modifier.fillMaxWidth(), contentScale = ContentScale.Crop)
                                    SignInModel.Captcha.Broken -> Symbol("refresh", 20, Palette.soft)
                                    else -> if (!model.needsPage) CircularProgressIndicator(Modifier.size(18.dp), Palette.soft, 2.dp)
                                }
                            }
                        }
                    }
                }
            }
            model.problem?.let { Text(it, Modifier.padding(horizontal = 4.dp), color = Palette.error, style = font(14, spacing = 1.45f)) }
            Submit(tr("Sign in"), isReady, model.isSending, ::submit)
            Text(tr("Your password is sent only to V2EX. x2ve does not save it."), Modifier.padding(horizontal = 4.dp), color = Palette.soft, style = font(13, spacing = 1.45f))
            Row(Modifier.fillMaxWidth().padding(horizontal = 4.dp), Arrangement.SpaceBetween) {
                Text(tr("Forgot password"), Modifier.clickable(role = Role.Button) { sheet.close { open("https://www.v2ex.com/forgot") } }.padding(vertical = 8.dp), color = Palette.accent, style = font(14))
                Text(tr("Use the web page"), Modifier.clickable(role = Role.Button) { model.showPage(asked = true) }.padding(vertical = 8.dp), color = Palette.accent, style = font(14))
            }
        }
    }
}

@Composable
private fun Submit(title: String, isEnabled: Boolean, isBusy: Boolean, submit: () -> Unit) {
    Box(Modifier.fillMaxWidth().height(50.dp).clip(CircleShape).background(if (isEnabled) filledAccent else Palette.selected).clickable(isEnabled, role = Role.Button, onClick = submit),
        contentAlignment = Alignment.Center) {
        if (isBusy) CircularProgressIndicator(Modifier.size(20.dp), Palette.soft, 2.dp)
        else Text(title, color = if (isEnabled) Color.White else Palette.soft, style = font(16, FontWeight.SemiBold))
    }
}

@Composable
private fun Field(label: String, state: TextFieldState, keyboard: KeyboardType, type: ContentType?, action: ImeAction, go: () -> Unit = {}, modifier: Modifier = Modifier) {
    val fill = modifier.fillMaxWidth().semantics { contentDescription = label; if (type != null) contentType = type }
    val style = font(16).copy(color = Palette.ink)
    val options = KeyboardOptions(KeyboardCapitalization.None, autoCorrectEnabled = false, keyboardType = keyboard, imeAction = action)
    val onAction = KeyboardActionHandler { default -> if (action == ImeAction.Go) go() else default() }
    val brush = SolidColor(Palette.accent)
    val box = TextFieldDecorator { inner ->
        Box(Modifier.heightIn(min = 54.dp).padding(horizontal = 16.dp), contentAlignment = Alignment.CenterStart) {
            if (state.text.isEmpty()) Text(label, color = Palette.soft, style = font(16))
            inner()
        }
    }
    if (keyboard == KeyboardType.Password) BasicSecureTextField(state, fill, textStyle = style, keyboardOptions = options, onKeyboardAction = onAction, cursorBrush = brush, decorator = box)
    else BasicTextField(state, fill, textStyle = style, keyboardOptions = options, onKeyboardAction = onAction, lineLimits = TextFieldLineLimits.SingleLine, cursorBrush = brush, decorator = box)
}
