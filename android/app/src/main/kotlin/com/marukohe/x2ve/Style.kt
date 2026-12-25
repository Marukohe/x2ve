package com.marukohe.x2ve

import android.view.HapticFeedbackConstants
import android.view.View
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.LocalTextStyle
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.LineBreak
import androidx.compose.ui.text.style.LineHeightStyle
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.em
import androidx.compose.ui.unit.sp

/** The colors of spec/tokens.json. */
class Colors(
    val canvas: Color, val grouped: Color, val card: Color, val selected: Color, val track: Color, val thumb: Color,
    val subtle: Color, val line: Color, val ink: Color, val soft: Color, val accent: Color, val error: Color,
)

private val light = Colors(
    canvas = Color(0xFFFCFCFC), grouped = Color(0xFFF7F7F7), card = Color(0xFFFFFFFF), selected = Color(0xFFE9E9EA), track = Color(0xFFE9E9EC),
    thumb = Color(0xFFFFFFFF), subtle = Color(0xFFF2F2F3), line = Color(0xFFE8E8EA), ink = Color(0xFF18181B), soft = Color(0xFF6E6E76),
    accent = Color(0xFF3B80F0), error = Color(0xFFD93A3A),
)
private val dark = Colors(
    canvas = Color(0xFF141414), grouped = Color(0xFF1E1E1E), card = Color(0xFF2A2A2C), selected = Color(0xFF3B3B3D), track = Color(0xFF202022),
    thumb = Color(0xFF4A4A4E), subtle = Color(0xFF202022), line = Color(0xFF2C2C2E), ink = Color(0xFFF2F2F5), soft = Color(0xFF9C9CA5),
    accent = Color(0xFF5B9BFF), error = Color(0xFFFF7A74),
)

private val LocalColors = staticCompositionLocalOf { light }
val Palette: Colors @Composable @ReadOnlyComposable get() = LocalColors.current

/** Dark enough for white text and icons in both appearances. */
val filledAccent = Color(0xFF2E70D9)

val cardShape = RoundedCornerShape(18.dp)
val sheetShape = RoundedCornerShape(topStart = 32.dp, topEnd = 32.dp)

@Composable
fun X2VETheme(content: @Composable () -> Unit) {
    val colors = if (settings.isDark) dark else light
    val scheme = (if (settings.isDark) darkColorScheme() else lightColorScheme()).copy(
        primary = colors.accent, background = colors.canvas, onBackground = colors.ink, surface = colors.canvas, onSurface = colors.ink,
        onSurfaceVariant = colors.soft, surfaceContainerLow = colors.grouped, surfaceContainerHigh = colors.card, outlineVariant = colors.line,
    )
    CompositionLocalProvider(LocalColors provides colors) {
        MaterialTheme(colorScheme = scheme) {
            CompositionLocalProvider(LocalTextStyle provides LocalTextStyle.current.copy(letterSpacing = 0.em), content = content)
        }
    }
}

/** Follows the system text size, multiplied by the in-app text size setting. */
@Composable
@ReadOnlyComposable
fun font(size: Int, weight: FontWeight = FontWeight.Normal, spacing: Float = 1.3f, family: FontFamily? = null) = TextStyle(
    fontSize = (size * settings.textSize.scale).sp, fontWeight = weight, lineHeight = spacing.em, fontFamily = family, letterSpacing = 0.em,
    lineHeightStyle = LineHeightStyle(LineHeightStyle.Alignment.Center, LineHeightStyle.Trim.Both), lineBreak = LineBreak.Simple,
)

/** Text that belongs to an icon and keeps its size. */
@Composable
@ReadOnlyComposable
fun fixed(size: Int): TextUnit = with(LocalDensity.current) { size.dp.toSp() }

/** A light touch for things that were done or chosen. */
fun View.tick() { if (settings.haptics) performHapticFeedback(HapticFeedbackConstants.CLOCK_TICK) }
