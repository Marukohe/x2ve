@file:OptIn(ExperimentalMaterial3Api::class)

package com.marukohe.x2ve

import androidx.compose.animation.core.animateDpAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.SheetValue
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.ExperimentalTextApi
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontVariation
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.em
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import coil3.compose.AsyncImage
import kotlinx.coroutines.launch

@OptIn(ExperimentalTextApi::class)
private fun symbols(fill: Float) = FontFamily(Font(R.font.symbols, variationSettings = FontVariation.Settings(FontVariation.Setting("FILL", fill))))
private val outlined = symbols(0f)
private val filled = symbols(1f)

/** A thin-line icon. The names are those of Material Symbols; run scripts/icons.py after using a new one. */
@Composable
fun Symbol(name: String, size: Int = 22, color: Color = Palette.ink, isFilled: Boolean = false, modifier: Modifier = Modifier) {
    Text(String(Character.toChars(symbolCodes[name] ?: 0x25A1)), modifier.clearAndSetSemantics {}, color = color, maxLines = 1, softWrap = false,
        style = TextStyle(fontFamily = if (isFilled) filled else outlined, fontSize = fixed(size), lineHeight = 1.em, letterSpacing = 0.em))
}

@Composable
fun RoundButton(icon: String, label: String, modifier: Modifier = Modifier, color: Color = Palette.ink, onClick: () -> Unit) {
    Box(modifier.size(44.dp).floating(CircleShape).clickable(role = Role.Button, onClick = onClick).semantics { contentDescription = label },
        contentAlignment = Alignment.Center) { Symbol(icon, 21, color) }
}

/** For buttons that lie on top of content: a bright surface with a fine edge, lifted a little. */
@Composable
fun Modifier.floating(shape: Shape): Modifier =
    shadow(3.dp, shape, ambientColor = Color(0x40000000), spotColor = Color(0x40000000)).background(Palette.card, shape).border(0.7.dp, Palette.line, shape).clip(shape)

/** An icon without a surface, for bars. */
@Composable
fun BarButton(icon: String, label: String, modifier: Modifier = Modifier, color: Color = Palette.ink, isFilled: Boolean = false, isEnabled: Boolean = true, onClick: () -> Unit) {
    Box(modifier.size(48.dp).clip(CircleShape).clickable(isEnabled, role = Role.Button, onClick = onClick).semantics { contentDescription = label },
        contentAlignment = Alignment.Center) { Symbol(icon, 23, color, isFilled) }
}

@Composable
fun Avatar(url: String?, size: Dp, modifier: Modifier = Modifier) {
    AsyncImage(url, null, modifier.size(size).clip(RoundedCornerShape(size * 0.23f)).background(Palette.subtle), contentScale = ContentScale.Crop)
}

@Composable
fun Hairline(modifier: Modifier = Modifier) = Box(modifier.fillMaxWidth().height(0.6.dp).background(Palette.line))

@Composable
fun Loading(padding: Dp = 160.dp) {
    Box(Modifier.fillMaxWidth().padding(vertical = padding), contentAlignment = Alignment.Center) {
        CircularProgressIndicator(Modifier.size(24.dp), color = Palette.soft, strokeWidth = 2.dp)
    }
}

@Composable
fun SmallButton(title: String, onClick: () -> Unit) {
    Text(title, Modifier.clip(CircleShape).background(Palette.subtle).clickable(role = Role.Button, onClick = onClick).padding(horizontal = 18.dp, vertical = 10.dp),
        color = Palette.ink, style = font(15, FontWeight.Medium))
}

/** Fills a page that has nothing to show. Offers signing in instead of retrying where that is what is missing. */
@Composable
fun Status(title: String, signIn: Boolean = false, retry: (() -> Unit)? = null) {
    Column(Modifier.fillMaxWidth().padding(horizontal = 40.dp, vertical = 110.dp), Arrangement.spacedBy(14.dp), Alignment.CenterHorizontally) {
        Text(title, color = Palette.soft, style = font(16), textAlign = TextAlign.Center)
        if (retry != null) SmallButton(if (signIn) tr("Sign in") else tr("Retry")) { if (signIn) app.showsSignIn = true else retry() }
    }
}

/** Closes a sheet with its animation and then does something. */
class SheetControl(val close: (then: () -> Unit) -> Unit)

/** A bottom sheet on phones, a small card in the middle of wide windows. */
@Composable
fun Sheet(title: String, onClose: () -> Unit, isTall: Boolean = false, canClose: () -> Boolean = { true }, end: @Composable (SheetControl) -> Unit = {},
          content: @Composable ColumnScope.(SheetControl) -> Unit) {
    if (app.isWide) {
        val control = remember(onClose) { SheetControl { then -> onClose(); then() } }
        Dialog({ if (canClose()) onClose() }, DialogProperties(usePlatformDefaultWidth = false)) {
            Column(Modifier.width(if (isTall) 480.dp else 420.dp).then(if (isTall) Modifier.fillMaxHeight(0.8f) else Modifier.heightIn(max = 700.dp))
                .clip(RoundedCornerShape(28.dp)).background(Palette.grouped)) {
                SheetHeader(title, { end(control) }) { if (canClose()) control.close {} }
                content(control)
            }
        }
        return
    }
    val state = rememberModalBottomSheetState(skipPartiallyExpanded = true) { it != SheetValue.Hidden || canClose() }
    val scope = rememberCoroutineScope()
    val control = remember(onClose) { SheetControl { then -> scope.launch { state.hide() }.invokeOnCompletion { onClose(); then() } } }
    ModalBottomSheet(onClose, sheetState = state, shape = sheetShape, containerColor = Palette.grouped, dragHandle = null, scrimColor = Color(0x59000000),
        contentWindowInsets = { WindowInsets(0, 0, 0, 0) }) {
        Column(if (isTall) Modifier.fillMaxHeight(0.88f) else Modifier.navigationBarsPadding()) {
            SheetHeader(title, { end(control) }) { if (canClose()) control.close {} }
            content(control)
        }
    }
}

@Composable
private fun SheetHeader(title: String, end: @Composable () -> Unit, close: () -> Unit) {
    Box(Modifier.fillMaxWidth().padding(start = 18.dp, end = 18.dp, top = 18.dp, bottom = 12.dp), contentAlignment = Alignment.Center) {
        Text(title, Modifier.padding(horizontal = 56.dp).semantics { heading() }, color = Palette.ink, maxLines = 1, overflow = TextOverflow.Ellipsis,
            style = font(17, FontWeight.SemiBold))
        RoundButton("close", tr("Close"), Modifier.align(Alignment.CenterStart), onClick = close)
        Box(Modifier.align(Alignment.CenterEnd)) { end() }
    }
}

/** Says why something the user asked for did not happen. */
@Composable
fun Problem(text: String, close: () -> Unit) {
    AlertDialog(close, containerColor = Palette.card, title = { Text(tr("That did not work"), style = font(19, FontWeight.SemiBold)) },
        text = { Text(text, color = Palette.soft, style = font(15, spacing = 1.45f)) }, confirmButton = { TextButton(close) { Text(tr("OK"), style = font(15)) } })
}

class ActionItem(val icon: String, val title: String, val detail: String? = null, val isFilled: Boolean = false, val action: () -> Unit)

/** The card of tappable rows used in sheets. */
@Composable
fun ActionList(items: List<ActionItem>) {
    Column(Modifier.padding(start = 18.dp, end = 18.dp, bottom = 22.dp).clip(cardShape).background(Palette.card)) {
        items.forEachIndexed { index, item ->
            if (index > 0) Hairline(Modifier.padding(start = 54.dp))
            Row(Modifier.fillMaxWidth().clickable(role = Role.Button, onClick = item.action).heightIn(min = 52.dp).padding(horizontal = 16.dp),
                Arrangement.spacedBy(16.dp), Alignment.CenterVertically) {
                Symbol(item.icon, 22, isFilled = item.isFilled)
                Text(item.title, Modifier.weight(1f), color = Palette.ink, style = font(16))
                if (item.detail != null) Text(item.detail, color = Palette.accent, style = font(15))
            }
        }
    }
}

/** One of a few choices, as a bright thumb on a darker track. */
@Composable
fun <T> Pills(options: List<Pair<String, T>>, selection: T, modifier: Modifier = Modifier, choose: (T) -> Unit) {
    val view = LocalView.current
    BoxWithConstraints(modifier.fillMaxWidth().clip(CircleShape).background(Palette.track).padding(4.dp)) {
        val width = maxWidth / options.size
        val x by animateDpAsState(width * options.indexOfFirst { it.second == selection }.coerceAtLeast(0), label = "thumb")
        Box(Modifier.offset(x = x).width(width).height(36.dp).padding(horizontal = 1.dp).shadow(2.dp, CircleShape).background(Palette.thumb, CircleShape))
        Row {
            for ((title, value) in options) {
                val isSelected = value == selection
                Box(Modifier.weight(1f).height(36.dp).clip(CircleShape).selectable(isSelected, role = Role.Tab) { view.tick(); choose(value) }, contentAlignment = Alignment.Center) {
                    Text(title, color = Palette.ink, maxLines = 1, style = font(14, if (isSelected) FontWeight.SemiBold else FontWeight.Normal))
                }
            }
        }
    }
}

/** Keeps lines short and the page centred in wide windows. */
fun Modifier.readable(): Modifier = widthIn(max = 740.dp)
