@file:OptIn(ExperimentalTestApi::class)

package com.marukohe.x2ve

import android.content.Context
import android.graphics.Bitmap
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputConnection
import android.webkit.CookieManager
import androidx.activity.compose.setContent
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.platform.InterceptPlatformTextInput
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.SemanticsNodeInteraction
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsFocused
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.assertIsNotFocused
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertIsOff
import androidx.compose.ui.test.assertIsOn
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.click
import androidx.compose.ui.test.getBoundsInRoot
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.hasAnyDescendant
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasScrollToKeyAction
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isDialog
import androidx.compose.ui.test.isFocused
import androidx.compose.ui.test.isRoot
import androidx.compose.ui.test.isToggleable
import androidx.compose.ui.test.junit4.v2.createEmptyComposeRule
import androidx.compose.ui.test.longClick
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onFirst
import androidx.compose.ui.test.onLast
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performImeAction
import androidx.compose.ui.test.performKeyInput
import androidx.compose.ui.test.performScrollToKey
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.performTextInputSelection
import androidx.compose.ui.test.performTextReplacement
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.pressKey
import androidx.compose.ui.test.withKeyDown
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.unit.dp
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import androidx.test.core.app.ActivityScenario
import androidx.test.platform.app.InstrumentationRegistry
import com.marukohe.x2ve.core.ReplyStyle
import kotlinx.coroutines.awaitCancellation
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TestWatcher
import org.junit.runner.Description
import java.net.URL
import java.util.concurrent.atomic.AtomicReference

/** Account features against apple/scripts/mock-v2ex.py; scripts/test.sh starts it. Nothing here reaches the real site. */
class AccountTest {
    @get:Rule val rule = createEmptyComposeRule()
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private var scenario: ActivityScenario<MainActivity>? = null

    private fun get(path: String) = URL(HOST + path).readText()

    private fun launch(route: Route? = null, reset: String = "/reset") {
        get(reset)
        val context = instrumentation.targetContext.applicationContext as X2VEApplication
        instrumentation.runOnMainSync {
            val preferences = context.getSharedPreferences("test", Context.MODE_PRIVATE)
            preferences.edit().clear().commit()
            context.cacheDir.resolve("test-pages").deleteRecursively()
            InstrumentationRegistry.getArguments().getString("appearance")?.let { settings.appearance = Appearance.valueOf(it) }
            settings.language = Language.Simplified
            settings.replyStyle = ReplyStyle.Tree
            context.start(preferences, HOST)
        }
        scenario = ActivityScenario.launch(MainActivity::class.java)
        if (route != null) instrumentation.runOnMainSync { app.open(route) }
    }

    /** Keeps a picture of where a test stopped. */
    @get:Rule(order = 1) val watcher = object : TestWatcher() {
        override fun failed(e: Throwable, description: Description) {
            // A launch failure may leave no window to capture. Preserve the original failure.
            runCatching { shot("failed-${description.methodName}") }.onFailure { e.addSuppressed(it) }
        }
        override fun finished(description: Description) { scenario?.close() }
    }

    private fun either(text: String): SemanticsMatcher = hasText(text) or hasContentDescription(text)
    private fun see(text: String) = rule.waitUntilAtLeastOneExists(hasText(text, substring = true) or hasContentDescription(text), 20_000)
    private fun gone(text: String) = rule.waitUntilDoesNotExist(either(text), 10_000)
    private fun tap(text: String) { rule.waitUntilAtLeastOneExists(either(text), 15_000); rule.onAllNodes(either(text)).onLast().performClick() }

    private fun shot(name: String) {
        val folder = instrumentation.targetContext.getExternalFilesDir("shots")!!.apply { mkdirs() }
        // Capture only our Compose window, excluding the keyboard, notifications and other apps.
        val dialogs = rule.onAllNodes(isDialog())
        val window = if (dialogs.fetchSemanticsNodes().isNotEmpty()) dialogs.onFirst() else rule.onAllNodes(isRoot()).onFirst()
        val image = window.captureToImage().asAndroidBitmap()
        folder.resolve("$name.png").outputStream().use { assertTrue(image.compress(Bitmap.CompressFormat.PNG, 100, it)) }
    }

    private fun field(label: String) = rule.onNode(hasSetTextAction() and hasContentDescription(label))

    private fun text(node: SemanticsNodeInteraction) = node.fetchSemanticsNode().config[SemanticsProperties.EditableText].text

    private fun signIn(name: String = "me", password: String = "right") {
        see("用户名")
        rule.waitUntil(20_000) { SignInModel.current?.captcha is SignInModel.Captcha.Ready }
        field("用户名").performTextReplacement(name)
        field("密码").performTextReplacement(password)
        field("图中的验证码").performTextReplacement("abcd")
        // Test credentials belong to the mock server. A prompt to save them can steal focus from the reply field.
        scenario!!.onActivity { it.getSystemService(android.view.autofill.AutofillManager::class.java)?.cancel() }
        shot("sign-in")
        rule.onAllNodesWithText("登录").onLast().performClick()
    }

    @Test fun signInNotificationsAndSignOut() {
        launch()
        see("Mock topic")
        tap("打开侧栏")
        tap("登录")
        signIn(password = "wrong")
        see("Wrong password")
        signIn()
        gone("用户名")
        see("账号, 2 条未读")
        tap("账号, 2 条未读")
        shot("account")
        tap("提醒")
        see("回复了你")
        see("Nice work")
        shot("notifications")
        assertEquals(0, account.unread)
        tap("返回")
        tap("打开侧栏")
        tap("账号")
        tap("退出登录")
        rule.waitUntil(10_000) { account.current == null }
    }

    @Test fun humanCheckAndTwoStep() {
        launch(Route.Topic(8), "/reset?check=1")
        see("这里需要登录后才能查看")
        rule.onAllNodesWithText("登录").onFirst().performClick()  // The hidden sidebar has another one
        see("真人验证")
        shot("human-check")
        tap("真人验证")
        rule.waitUntil(10_000) { SignInModel.current?.step == SignInModel.Step.Page }
        instrumentation.runOnMainSync { SignInModel.current!!.web.evaluateJavascript("document.querySelector('a[href=\"/signin/human\"]').click()", null) }
        signIn(name = "twostep")
        see("两步验证码")
        field("两步验证码").performTextInput("123456")
        rule.onAllNodesWithText("登录").onLast().performClick()
        gone("两步验证码")
        see("Members only")
        see("Body of the topic")
    }

    @Test fun actions() {
        launch(Route.Topic(7))
        see("Body of the topic")
        tap("写回复")  // Signed out, so this asks to sign in first
        signIn()
        gone("用户名")
        rule.waitUntil(10_000) { account.current != null }

        tap("更多"); tap("加入收藏"); see("已加入收藏")
        tap("更多"); see("取消收藏"); shot("topic-actions"); tap("感谢作者"); see("无法撤销"); shot("thank"); tap("取消")
        assertFalse(get("/log").contains("/thank/"))
        tap("更多"); tap("感谢作者"); tap("感谢"); see("感谢已发送")
        tap("更多"); see("已感谢"); tap("关闭"); gone("已感谢")

        tap("第 2 楼的操作"); see("屏蔽 bob"); shot("reply-actions"); tap("感谢"); see("无法撤销"); tap("感谢")
        rule.waitUntil(10_000) { get("/log").contains("/thank/reply/12") }

        tap("第 2 楼的操作"); tap("回复")
        waitForKeyboard()
        val editor = field("写回复")
        assertTrue(rule.onNode(hasContentDescription("第 2 楼的操作")).getBoundsInRoot().bottom <= editor.getBoundsInRoot().top)
        editor.performTextInput("too fast")
        shot("composer")
        tap("发送"); see("You are replying too fast")
        editor.performTextReplacement("a & 50% + b")
        tap("发送"); see("回复已发送"); see("a & 50% + b")
        shot("replied")

        val sent = get("/log").trim().lines()
        assertEquals(1, sent.count { "/favorite/topic/7" in it })
        assertEquals(1, sent.count { "/thank/topic/7" in it })
        assertEquals(1, sent.count { "/thank/reply/12" in it })
        assertTrue(sent.last(), "\"content\": \"@bob a & 50% + b\", \"parent\": \"12\"" in sent.last())
    }

    private fun answer(topic: Int, floor: Int) {
        launch(Route.Topic(topic))
        see("Body of the topic")
        tap("写回复"); signIn(); gone("用户名")
        rule.waitUntil(10_000) { account.current != null }
        // Wait for the sign-in window to release the IME before opening the floor menu.
        rule.waitUntil(10_000) { !isKeyboardVisible && hasWindowFocus }
        tap("第 $floor 楼的操作"); tap("回复")
        waitForKeyboard()
    }

    private fun recipient(name: String) = rule.onNode(isToggleable() and hasText(name))

    private fun postedReplies() = get("/log").lineSequence().filter { it.isNotBlank() }.map { JSONObject(it) }
        .filter { it.getString("path").startsWith("/t/") }.map { it.getString("content") to it.getString("parent") }.toList()

    private fun signInToMention() {
        launch(Route.Topic(201))
        see("Body of the topic")
        tap("写回复"); signIn(); gone("用户名")
        rule.waitUntil(10_000) { account.current != null && !isKeyboardVisible && hasWindowFocus }
    }

    private fun mention(name: String) = rule.onNode(hasContentDescription("提及 $name"))

    @Test fun mentionSeveralPeopleInTopicReply() {
        signInToMention()
        tap("写回复"); waitForKeyboard()
        val editor = field("写回复")
        // Insert twice before existing text. The first space must leave the cursor before "thanks".
        editor.performTextInput("thanks")
        editor.performTextInputSelection(TextRange(0))
        editor.performTextInput("@")
        see("可提及 6 人")
        assertEquals("@thanks", text(editor))
        shot("mention-all")
        val first = mention("dan").assertIsDisplayed().getBoundsInRoot()
        val next = mention("cat").assertIsDisplayed().getBoundsInRoot()
        assertTrue(first.bottom <= editor.getBoundsInRoot().top)
        if (app.isWide) assertTrue(first.bottom <= next.top) else assertTrue(first.right <= next.left)
        editor.performTextInput("AN")
        see("可提及 2 人")
        mention("dan").assertIsDisplayed()
        shot("mention-filter")
        mention("ann").performTouchInput { click() }
        editor.assertIsFocused()
        assertTrue(isKeyboardVisible)
        assertEquals("@ann thanks", text(editor))
        editor.performTextInput("@b")
        mention("bob").performClick()
        assertEquals("@ann @bob thanks", text(editor))
        shot("mention-inserted")
        tap("预览")
        rule.waitUntilAtLeastOneExists(hasText("@ann @bob thanks") and !hasSetTextAction(), 10_000)
        tap("发送"); see("回复已发送")
        assertEquals(listOf("@ann @bob thanks" to ""), postedReplies())
    }

    @Test fun mentionInFloorReply() {
        answer(201, 4)
        val editor = field("写回复")
        editor.performTextInput("too fast @b")
        mention("bob").assertDoesNotExist()  // Already named by the floor target.
        editor.performTextReplacement("too fast @fa")
        mention("fay").performClick()
        tap("发送"); see("You are replying too fast")
        assertEquals("too fast @fay ", text(editor))
        see("#4 bob：")
        editor.performTextReplacement("see @fay")
        mention("fay").assertIsDisplayed()
        tap("预览"); see("继续编辑")
        mention("fay").assertDoesNotExist()
        tap("发送"); see("回复已发送")
        assertEquals(listOf("@bob too fast @fay" to "305", "@bob see @fay" to "305"), postedReplies())
    }

    @Test fun mentionsExcludeBlockedAuthorsAndSelf() {
        signInToMention()
        tap("写回复"); waitForKeyboard()
        val editor = field("写回复")
        editor.performTextInput("me@")
        mention("dan").assertDoesNotExist()
        editor.performTextInput("b.c @")
        see("可提及 6 人")
        editor.performTextInput("ann")
        mention("ann").assertExists()
        instrumentation.runOnMainSync { account.block("ann"); account.block("spammer") }
        gone("提及 ann")
        editor.performTextReplacement("@")
        see("可提及 4 人")
        editor.performTextInput("sp")
        mention("spammer").assertDoesNotExist()
        editor.performTextReplacement("@me")
        mention("me").assertDoesNotExist()
        editor.performTextReplacement("me@b.c @nobody")
        tap("发送"); see("回复已发送")
        assertEquals(listOf("me@b.c @nobody" to ""), postedReplies())
    }

    @Test fun mentionKeysAndUndo() {
        signInToMention()
        tap("写回复")
        val editor = field("写回复")
        rule.waitUntilAtLeastOneExists(hasSetTextAction() and isFocused(), 10_000)
        editor.performTextInput("@")
        editor.performKeyInput { pressKey(Key.DirectionDown) }
        mention("cat").assertIsSelected()
        editor.performKeyInput { pressKey(Key.DirectionDown); pressKey(Key.DirectionUp); pressKey(Key.Enter) }
        assertEquals("@cat ", text(editor))
        editor.performKeyInput { withKeyDown(Key.CtrlLeft) { pressKey(Key.Z) } }
        assertEquals("@", text(editor))
        editor.performKeyInput { pressKey(Key.Escape) }
        editor.assertIsFocused().performTextInput("c")
        mention("cat").assertDoesNotExist()
        editor.performTextInput(" @fa")
        mention("fay").assertIsDisplayed()
        editor.performKeyInput { pressKey(Key.Tab) }
        assertEquals("@c @fay ", text(editor))
        editor.performKeyInput { pressKey(Key.Enter) }
        assertEquals("@c @fay \n", text(editor))
        editor.performTextInput("@b")
        mention("bob").assertIsDisplayed()
        editor.performKeyInput { withKeyDown(Key.CtrlLeft) { pressKey(Key.Enter) } }
        see("回复已发送")
        assertEquals(listOf("@c @fay \r\n@b" to ""), postedReplies())
    }

    /** Feed composing text through the editor's real InputConnection without changing the phone's IME. */
    @Test fun mentionWhileComposing() {
        signInToMention()
        val input = AtomicReference<InputConnection>()
        scenario!!.onActivity { activity ->
            activity.setContent {
                InterceptPlatformTextInput({ request, _ ->
                    input.set(request.createInputConnection(EditorInfo()))
                    awaitCancellation()
                }) { X2VETheme { TopicScreen(201, isRoot = true) } }
            }
        }
        see("第 1 楼的操作")
        tap("写回复")
        rule.waitUntil(10_000) { input.get() != null }
        val editor = field("写回复")
        instrumentation.runOnMainSync {
            input.get().commitText("你好 @", 1)
            input.get().setComposingText("a'n", 1)
        }
        see("提及 ann")
        mention("ann").performTouchInput { click() }
        assertEquals("你好 @ann ", text(editor))
        // The pick itself must end composition, or this commit will replace part of the mention.
        instrumentation.runOnMainSync { input.get().commitText("谢谢", 1) }
        assertEquals("你好 @ann 谢谢", text(editor))
    }

    @Test fun multipleRecipients() {
        answer(7, 2)
        val editor = field("写回复")
        editor.performTextInput("too fast")
        tap("加人"); see("完成")
        rule.waitUntil(10_000) { !isKeyboardVisible }
        recipient("bob").assertIsOn().assertIsNotEnabled()
        recipient("ann").performClick()
        recipient("ann").assertIsOn()
        shot("reply-people")
        tap("完成"); gone("完成"); waitForKeyboard()
        see("回复 2 人：bob、ann")
        assertEquals("too fast", text(editor))
        tap("发送"); see("You are replying too fast")
        assertEquals("too fast", text(editor))
        see("回复 2 人：bob、ann")
        editor.performTextReplacement("- good idea")
        tap("预览"); see("@bob @ann"); see("good idea")
        tap("继续编辑")
        waitForKeyboard()
        shot("reply-multiple")
        tap("发送"); see("回复已发送"); gone("加人")
        assertEquals(listOf("@bob @ann too fast" to "", "@bob @ann\r\n\r\n- good idea" to ""), postedReplies())
    }

    @Test fun chooseBeforeTypingAndReturnToOneRecipient() {
        answer(7, 2)
        tap("加人"); see("完成")
        rule.waitUntil(10_000) { !isKeyboardVisible }
        recipient("ann").performClick()
        tap("完成"); gone("完成"); waitForKeyboard()
        see("回复 2 人：bob、ann")
        val editor = field("写回复")
        editor.performTextInput("thanks")
        tap("加人"); see("完成")
        recipient("ann").assertIsOn()
        recipient("bob").performClick()
        recipient("ann").assertIsOn().assertIsNotEnabled()
        tap("关闭"); gone("完成"); waitForKeyboard()
        see("#1 ann：First reply")
        assertEquals("thanks", text(editor))
        tap("发送"); see("回复已发送")
        assertEquals(listOf("@ann thanks" to "11"), postedReplies())
    }

    @Test fun reselectingTheOriginalAuthorRestoresTheAnsweredFloor() {
        answer(201, 5)
        see("#5 ann：")
        tap("加人"); see("完成")
        // Ann answered me on floor 3, but my draft answers her other comment on floor 5.
        rule.onNode(isToggleable() and hasText("ann") and hasText("第 3 楼")).assertIsOn()
        recipient("me").assertDoesNotExist()
        recipient("bob").performClick()
        recipient("ann").performClick()
        recipient("ann").assertIsOff()
        recipient("ann").performClick()
        recipient("bob").performClick()
        recipient("ann").assertIsOn().assertIsNotEnabled()
        tap("完成"); gone("完成"); waitForKeyboard()
        see("#5 ann：")
        field("写回复").performTextInput("yes")
        tap("发送"); see("回复已发送")
        assertEquals(listOf("@ann yes" to "306"), postedReplies())
    }

    @Test fun hidingTheKeyboardWithAnEmptyReply() {
        answer(7, 2)
        tap("加人"); see("完成")
        rule.waitUntil(10_000) { !isKeyboardVisible }
        recipient("bob").assertIsOn()
        recipient("ann").performClick()
        tap("完成"); gone("完成"); waitForKeyboard()
        tap("收起键盘")
        rule.waitUntil(10_000) { !isKeyboardVisible }
        see("回复 2 人：bob、ann")
        tap("加人"); see("完成")
        recipient("ann").performClick()
        tap("完成"); gone("完成"); waitForKeyboard()
        see("#2 bob：")
        tap("收起键盘")
        rule.waitUntil(10_000) { !isKeyboardVisible }
        gone("加人"); field("写回复").assertDoesNotExist()
    }

    @Test fun blockingARecipientUpdatesTheDraftBeforeSending() {
        answer(7, 2)
        field("写回复").performTextInput("both")
        tap("加人"); see("完成")
        recipient("ann").performClick()
        recipient("spammer").performClick()
        tap("完成"); gone("完成"); waitForKeyboard()
        see("回复 3 人：bob、ann、spammer")
        tap("预览"); see("@bob @ann @spammer")
        tap("收起键盘")
        rule.waitUntil(10_000) { !isKeyboardVisible }
        gone("收起键盘")
        field("写回复").assertIsNotFocused()
        shot("reply-before-block")
        // A real touch must reach the floor menu while the reply bar is still open.
        rule.onNode(hasContentDescription("第 1 楼的操作")).performTouchInput { click() }
        tap("屏蔽 ann"); see("已屏蔽 ann")
        see("回复 2 人：bob、spammer")
        gone("继续编辑")
        assertEquals("both", text(field("写回复")))
        shot("reply-after-block")
        tap("发送"); see("回复已发送")
        assertEquals(listOf("@bob @spammer both" to ""), postedReplies())
    }

    @Test fun blockingTheOnlyRecipientKeepsTheTargetUntilReplaced() {
        answer(7, 2)
        field("写回复").performTextInput("one")
        tap("收起键盘")
        rule.waitUntil(10_000) { !isKeyboardVisible }
        gone("收起键盘")
        field("写回复").assertIsNotFocused()
        rule.onNode(hasContentDescription("第 2 楼的操作")).performTouchInput { click() }
        tap("屏蔽 bob"); see("已屏蔽 bob")
        see("#2 bob：")
        tap("加人"); see("完成")
        recipient("bob").assertDoesNotExist()
        recipient("ann").performClick()
        tap("完成"); gone("完成"); waitForKeyboard()
        see("#1 ann：")
        tap("发送"); see("回复已发送")
        assertEquals(listOf("@ann one" to "11"), postedReplies())
    }

    @Test fun closingClearsRecipientsButKeepsTheOriginalDraft() {
        launch(Route.Topic(200))
        see("Body of the topic")
        tap("写回复"); signIn(); gone("用户名")
        rule.waitUntil(10_000) { account.current != null }
        instrumentation.runOnMainSync { account.block("dan") }
        tap("第 1 楼的操作"); tap("回复")
        waitForKeyboard()
        field("写回复").performTextInput("Thanks for sharing!")
        tap("加人"); see("完成")
        recipient("dan").assertDoesNotExist()
        // Ann's latest comment represents her in the list, but we are answering her first comment.
        recipient("ann").assertIsOn()
        rule.onNode(isToggleable() and hasText("ann") and hasText("第 10 楼")).assertExists()
        recipient("bob").performClick()
        recipient("eve").performClick()
        shot("reply-authors")
        tap("完成"); gone("完成"); waitForKeyboard()
        see("回复 3 人：ann、bob、eve")
        tap("关闭"); gone("加人")
        rule.waitUntil(10_000) { !isKeyboardVisible }
        tap("第 1 楼的操作"); tap("回复")
        waitForKeyboard()
        see("#1 ann：I write down")
        assertEquals("Thanks for sharing!", text(field("写回复")))
        assertTrue(postedReplies().isEmpty())
    }

    @Test fun formattingPreviewAndHidingTheKeyboard() {
        launch(Route.Topic(7))
        see("Body of the topic")
        tap("写回复"); signIn(); gone("用户名")
        rule.waitUntil(10_000) { account.current != null }
        tap("写回复")
        waitForKeyboard()
        val editor = field("写回复")
        editor.performTextInput("bold")
        editor.performTextInputSelection(TextRange(0, 4))
        tap("粗体")
        rule.onNode(hasSetTextAction() and hasText("**bold**")).assertIsDisplayed()
        editor.performTextInputSelection(TextRange(8))
        editor.performTextInput("\n"); tap("无序列表"); editor.performTextInput("one"); editor.performTextInput("\n"); editor.performTextInput("two")
        assertEquals("**bold**\n\n- one\n- two", text(editor))
        shot("writing")
        tap("预览"); see("继续编辑")
        rule.waitUntilAtLeastOneExists(hasText("bold"), 10_000)
        shot("preview")
        tap("继续编辑")
        // A tap on the topic only hides the keyboard, and what was written stays.
        rule.onAllNodesWithText("ann").onFirst().performClick()
        rule.waitUntil(10_000) { !isKeyboardVisible }
        // Compose applies the IME transition after the platform reports it. Keep the draft until both agree.
        gone("收起键盘")
        editor.assertIsNotFocused()
        assertEquals("**bold**\n\n- one\n- two", text(editor))
        assertEquals(1, app.path.size)
        editor.performTextReplacement("")
        editor.performClick()
        waitForKeyboard()
        tap("收起键盘")
        rule.waitUntil(10_000) { !isKeyboardVisible }
        rule.waitUntil(10_000) { rule.onAllNodes(hasSetTextAction()).fetchSemanticsNodes().isEmpty() }  // Empty, so it is a round button again
    }

    /** Keep real text field focus without opening an IME or changing the device's keyboard settings. */
    @Test fun tappingTheTopicWithAHardwareKeyboard() {
        launch(Route.Topic(7))
        see("Body of the topic")
        tap("写回复"); signIn(); gone("用户名")
        rule.waitUntil(10_000) { account.current != null && !isKeyboardVisible }
        scenario!!.onActivity { activity ->
            activity.setContent {
                InterceptPlatformTextInput({ _, _ -> awaitCancellation() }) {
                    CompositionLocalProvider(LocalSoftwareKeyboardController provides null) {
                        X2VETheme { TopicScreen(7, isRoot = true) }
                    }
                }
            }
        }
        see("第 1 楼的操作")
        fun beginWriting() {
            tap("写回复")
            rule.waitUntilAtLeastOneExists(hasSetTextAction() and isFocused(), 10_000)
            assertFalse(isKeyboardVisible)
        }
        fun tapFloor() = rule.onNode(hasContentDescription("第 1 楼的操作")).performTouchInput { click() }

        beginWriting()
        tapFloor()
        rule.waitUntilDoesNotExist(hasSetTextAction(), 10_000)
        rule.onNode(hasText("屏蔽 ann")).assertDoesNotExist()

        beginWriting()
        val editor = field("写回复")
        editor.performTextReplacement("draft")
        tapFloor()
        editor.assertIsNotFocused()
        assertEquals("draft", text(editor))
        rule.onNode(hasText("屏蔽 ann")).assertDoesNotExist()
        tapFloor()
        see("屏蔽 ann")
    }

    /** The sheet that is closing must not take the keyboard away again. */
    @Test fun answeringOpensTheKeyboard() {
        launch(Route.Topic(7))
        see("Body of the topic")
        tap("写回复"); signIn(); gone("用户名")
        rule.waitUntil(10_000) { account.current != null }
        repeat(6) {
            tap("第 ${it % 3 + 1} 楼的操作"); tap("回复")
            waitForKeyboard()
            Thread.sleep(700)
            assertTrue("round $it", isKeyboardVisible)
            tap("关闭")
            rule.waitUntil(10_000) { !isKeyboardVisible }
        }
    }

    @Test fun newTopic() {
        launch()
        see("Mock topic")
        tap("新主题")  // Signed out, so this asks to sign in first
        signIn(); gone("用户名")
        rule.waitUntil(10_000) { account.current != null }
        tap("新主题")
        waitForKeyboard()
        field("标题").performTextInput("too soon")
        field("正文（可不填）").performTextInput("**bold** & 50% + b")
        shot("compose")
        tap("选择节点")
        val input = field("搜索节点")
        input.performClick()
        input.performTextInput("c++")
        see("没有找到这个节点")
        rule.onNode(hasText("搜索包含", substring = true)).assertDoesNotExist()
        waitForKeyboard()
        input.performImeAction()
        rule.waitUntil(10_000) { !isKeyboardVisible }
        assertEquals("c++", text(input))
        rule.onNode(hasText("没有找到这个节点")).assertIsDisplayed()
        assertTrue(searchRequests().isEmpty())
        shot("compose-node-empty")
        input.performTextReplacement("python")
        gone("节点 5")
        rule.onNode(hasText("搜索包含", substring = true)).assertDoesNotExist()
        input.performImeAction()
        assertTrue(searchRequests().isEmpty())
        shot("compose-node")
        tap("节点 0"); gone("搜索节点")
        tap("预览"); see("bold & 50% + b"); shot("compose-preview"); tap("继续编辑")
        tap("发布"); see("You posted a moment ago"); shot("compose-refused")
        // Closing keeps the draft.
        tap("关闭"); gone("标题")
        tap("新主题"); see("标题")
        assertEquals("**bold** & 50% + b", text(field("正文（可不填）")))
        field("标题").performTextReplacement("Hello")
        tap("发布"); gone("发布"); see("**bold** & 50% + b")
        assertEquals(listOf(Route.Topic(50)), app.path.toList())
        shot("compose-posted")
        assertEquals(TopicDraft(), app.topicDraft)
        val sent = get("/log").trim().lines().filter { "/write" in it }
        assertEquals(2, sent.size)
        assertTrue(sent[1], "\"ok\": true, \"title\": \"Hello\", \"content\": \"**bold** & 50% + b\", \"node\": \"python\", \"syntax\": \"markdown\"" in sent[1])
    }

    @Test fun codeInTheTopicAndNestedReplies() {
        launch(Route.Topic(300))
        instrumentation.runOnMainSync { settings.replyStyle = ReplyStyle.Nested }
        see("fun labels")
        val list = rule.onNode(hasScrollToKeyAction() and hasAnyDescendant(hasText("fun labels", substring = true)))
        shot("code-topic")
        rule.onAllNodes(hasText("fun labels", substring = true)).onFirst().performTouchInput {
            longClick(androidx.compose.ui.geometry.Offset(width * 0.15f, 10.dp.toPx()))
        }
        rule.waitUntil(5_000) { rule.onAllNodes(isRoot()).fetchSemanticsNodes().size > 1 }
        shot("code-selection")
        list.performTouchInput { click() }
        list.performScrollToKey(403)
        see("No spaces:")
        rule.onNode(hasContentDescription("第 3 楼的操作")).assertIsDisplayed()
        shot("code-replies")
    }

    private fun searchRequests() = get("/log").lineSequence().filter { it.isNotBlank() }.map { org.json.JSONObject(it) }
        .filter { it.getString("path") == "/api/search" }.toList()

    private fun openSearch() {
        launch()
        see("Mock topic")
        if (rule.onAllNodes(hasContentDescription("打开侧栏")).fetchSemanticsNodes().isNotEmpty()) tap("打开侧栏")
        tap("搜索")
        see("搜索节点和主题")
    }

    private fun searchList(words: String) =
        rule.onNode(hasScrollToKeyAction() and hasAnyDescendant(hasText("about $words", substring = true)))

    private fun scrollToLastResult(words: String) {
        rule.waitUntil(10_000) {
            val search = (app.list ?: app.path.firstOrNull()) as? Route.Search
            search?.results?.state?.value?.hits?.lastOrNull()?.id == 324
        }
        searchList(words).performScrollToKey(324)
        see("24 about $words")
    }

    @Test fun searchTopics() {
        openSearch()
        // The two services share the mock host, so using the site's HTTP client would leak this cookie.
        client.cookies.import(HOST, "mock=site")
        val input = field("搜索节点和主题")
        input.performClick()
        input.performTextReplacement("   ")
        input.performImeAction()
        rule.onNode(hasText("搜索包含", substring = true)).assertDoesNotExist()
        input.performTextReplacement("python")
        see("节点 0")
        see("搜索包含“python”的主题")
        input.performTextReplacement("  c++  ")
        see("搜索包含“c++”的主题")
        gone("节点 0")
        rule.onNode(hasText("没有找到这个节点")).assertDoesNotExist()
        shot("search-sheet")
        assertTrue(searchRequests().isEmpty())
        input.performImeAction()
        see("Topic 0 about c++")
        see("搜索结果由 sov2ex.com 提供")
        see("Some c++ & more <b>")
        see("回复 · A reply with c++ in it")
        shot("search-results")
        tap("最新")
        see("New 0 about c++")
        searchList("c++").performScrollToKey(319)
        scrollToLastResult("c++")
        searchList("c++").performScrollToKey(7)
        tap("New 0 about c++")
        see("Body of the topic")
        if (!app.isWide) tap("返回")
        see("New 0 about c++")
        val requests = searchRequests()
        assertEquals(listOf("sumup", "created", "created"), requests.map { it.getString("sort") })
        assertEquals(listOf(0, 0, 20), requests.map { it.getInt("start") })
        assertTrue(requests.all { it.getString("q") == "c++" && it.isNull("cookie") })
    }

    @Test fun searchFailuresAndRetry() {
        openSearch()
        field("搜索节点和主题").performTextReplacement("halfway")
        tap("搜索包含“halfway”的主题")
        see("Topic 0 about halfway")
        searchList("halfway").performScrollToKey(319)
        see("搜索暂时不可用，过一会儿再试")
        see("Topic 19 about halfway")
        tap("重试")
        scrollToLastResult("halfway")
        assertEquals(listOf(0, 20, 20), searchRequests().map { it.getInt("start") })

        fun search(words: String) = instrumentation.runOnMainSync { app.show(Route.Search(words)) }
        search("nothing")
        see("没有找到相关主题")
        rule.onNode(hasText("重试")).assertDoesNotExist()
        search("busy")
        see("请求太频繁，过一会儿再试")
        tap("重试")
        see("Topic 0 about busy")
        search("broken")
        see("搜索暂时不可用，过一会儿再试")
        tap("重试")
        see("Topic 0 about broken")
        search("offline")
        see("连不上 sov2ex.com，请检查网络")
        see("重试")
    }

    @Test fun searchOrderAndBlockedAuthors() {
        launch()
        see("Mock topic")
        instrumentation.runOnMainSync {
            account.block("spammer")
            app.show(Route.Search("slow"))
        }
        rule.waitUntil(10_000) { searchRequests().isNotEmpty() }
        tap("最新")
        see("New 0 about slow")
        Thread.sleep(4500) // The mock's first answer takes four seconds.
        see("New 2 about slow")
        rule.onNode(hasText("New 1 about slow")).assertDoesNotExist()
        rule.onNode(hasText("Topic 0 about slow")).assertDoesNotExist()
    }

    @Test fun memberPageAndBlocking() {
        launch(Route.Topic(7))
        see("First reply")
        rule.onAllNodes(hasContentDescription("ann 的主页")).onLast().performClick()
        see("Hello there"); see("ann-hub"); shot("member")
        tap("回复"); see("Written by ann")
        tap("返回")
        see("Buy my things")
        tap("第 3 楼的操作"); tap("屏蔽 spammer")
        gone("Buy my things")
        if (!app.isWide) tap("返回")
        see("Members only")
        gone("Spam topic")
    }

    /** Cloudflare may guard the page of the daily reward. The check is the user's; the rest goes on by itself. */
    @Test fun dailyRewardBehindHumanCheck() {
        // Signing in imports WebView cookies, including the mock's check from the previous run.
        instrumentation.runOnMainSync {
            CookieManager.getInstance().setCookie(HOST, "cf_clearance=; Max-Age=0; Path=/")
        }
        launch()
        tap("打开侧栏")
        tap("登录")
        signIn()
        gone("用户名")
        get("/guard")
        tap("账号, 2 条未读")
        tap("每日签到")
        see("验证通过后会自动完成签到")
        Thread.sleep(3000)
        shot("daily-check")
        assertFalse(get("/log").contains("/mission/daily/redeem"))
        // The link is right below the sheet's note; web pages are out of reach for the usual matchers.
        val note = rule.onNode(hasText("验证通过后会自动完成签到", substring = true)).fetchSemanticsNode()
        val y = note.positionOnScreen.y + note.size.height + 40 * instrumentation.targetContext.resources.displayMetrics.density
        instrumentation.uiAutomation.executeShellCommand("input tap ${note.positionOnScreen.x.toInt() + 60} ${y.toInt()}").close()
        see("+12 铜币"); see("1 银币 · 62 铜币"); shot("daily-checked")
        assertEquals(1, get("/log").lines().count { "/mission/daily/redeem" in it })
    }

    @Test fun dailyRewardAndFavoriteNodes() {
        launch()
        see("Mock topic")
        tap("打开侧栏")
        tap("登录")
        signIn()
        gone("用户名")
        see("Alpha")
        shot("synced-sidebar")
        tap("账号, 2 条未读")
        see("1 银币 · 50 铜币"); see("领取"); shot("daily")
        tap("每日签到")
        see("+12 铜币"); see("1 银币 · 62 铜币"); shot("daily-collected")
        tap("收藏")
        tap("节点")
        see("取消收藏Beta"); shot("favorite-nodes")
        tap("取消收藏Beta"); gone("取消收藏Beta")
        // The hidden sidebar has the node too.
        rule.onNode(hasText("Alpha") and hasAnyAncestor(hasScrollToKeyAction())).performClick()
        tap("从侧栏移除"); tap("固定到侧栏")
        rule.waitUntil(15_000) { "/favorite/node/1\"" in get("/log").substringAfter("/unfavorite/node/1", "") }
        val log = get("/log")
        assertEquals(1, log.lines().count { "/mission/daily/redeem" in it })
        assertTrue(log, "/unfavorite/node/2" in log)
    }

    private val hasWindowFocus: Boolean get() {
        var focused = false
        scenario!!.onActivity { focused = it.hasWindowFocus() }
        return focused
    }

    private val isKeyboardVisible: Boolean get() {
        var isVisible = false
        scenario!!.onActivity { isVisible = ViewCompat.getRootWindowInsets(it.window.decorView)?.isVisible(WindowInsetsCompat.Type.ime()) == true }
        return isVisible
    }
    private fun waitForKeyboard() = rule.waitUntil(10_000) { isKeyboardVisible }

    /** Every way of showing replies, on the mock site's topic made for it. */
    @Test fun replyLayouts() {
        launch(Route.Topic(200))
        see("第 1 楼的操作")
        val list = rule.onNode(hasScrollToKeyAction() and hasAnyDescendant(hasContentDescription("楼的操作", substring = true)))
        // Topic 200 starts at reply ID 301. The two floors can be a whole thread apart,
        // so compare their positions in the lazy list, not coordinates in different viewports.
        fun index(floor: Int): Int {
            val key = 300 + floor
            val label = "第 $floor 楼的操作"
            list.performScrollToKey(key)
            see(label)
            rule.onNode(hasContentDescription(label)).assertIsDisplayed()
            return list.fetchSemanticsNode().config[SemanticsProperties.IndexForKey](key)
        }
        for (style in ReplyStyle.entries) {
            instrumentation.runOnMainSync { settings.replyStyle = style }
            rule.waitForIdle()
            Thread.sleep(900)
            shot("layout-$style")
            val third = index(3)
            val second = index(2)
            assertTrue("$style: #3=$third, #2=$second", third >= 0 && second >= 0 && third != second)
            assertEquals(style.name, style.isThreaded, third < second)
        }
    }

    @Test fun treeFolds() {
        launch(Route.Topic(200))
        tap("收起第 1 楼的回复")
        gone("第 3 楼的操作")
        see("6 条回复")
        // Naming two members answers neither, so floor 5 is not among the replies to floor 2.
        fun top(floor: Int) = rule.onNode(hasContentDescription("第 $floor 楼的操作")).getUnclippedBoundsInRoot().top
        assertTrue(top(5) > top(9))
        Thread.sleep(600)
        shot("layout-folded")
        tap("6 条回复")
        see("第 3 楼的操作")
    }

    @Test fun replyPreview() {
        launch(Route.Topic(200))
        instrumentation.runOnMainSync { settings.replyStyle = ReplyStyle.Chips }
        tap("cat #3")
        rule.waitUntil(5_000) { rule.onAllNodesWithText("How long does it take", substring = true).fetchSemanticsNodes().size == 2 }
        Thread.sleep(500)
        shot("layout-preview")
    }

    /** New installations start with the nested box; updates change nothing. */
    @Test fun defaultLayout() {
        val preferences = instrumentation.targetContext.getSharedPreferences("test", Context.MODE_PRIVATE)
        fun style(vararg data: Pair<String, String>): ReplyStyle {
            preferences.edit().clear().apply { data.forEach { putString(it.first, it.second) } }.commit()
            Settings(preferences)
            preferences.edit().putString("read", "[100]").commit()
            return Settings(preferences).replyStyle  // As after a restart
        }
        assertEquals(ReplyStyle.Nested, style())
        assertEquals(ReplyStyle.Tree, style("read" to "[1]"))
        assertEquals(ReplyStyle.Chips, style("replyStyle" to "Chips"))
    }

    @Test fun choosingLayout() {
        launch()
        tap("打开侧栏")
        tap("设置")
        tap("回复显示方式")
        see("引用楼层")
        Thread.sleep(700)
        shot("layout-choices")
        tap("楼中楼")
        rule.waitUntil(5_000) { settings.replyStyle == ReplyStyle.Nested }
        rule.onAllNodes(hasContentDescription("关闭")).onLast().performClick()
        gone("引用楼层")
        see("楼中楼")
        shot("layout-settings")
    }

    private companion object {
        val HOST = "http://127.0.0.1:" + (InstrumentationRegistry.getArguments().getString("port")?.toInt() ?: 8378)
    }
}
