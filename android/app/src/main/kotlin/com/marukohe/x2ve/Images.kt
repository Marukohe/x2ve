package com.marukohe.x2ve

import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.calculateCentroid
import androidx.compose.foundation.gestures.calculatePan
import androidx.compose.foundation.gestures.calculateZoom
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.positionChanged
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.core.content.FileProvider
import coil3.compose.AsyncImagePainter
import coil3.compose.rememberAsyncImagePainter
import coil3.request.ImageRequest
import coil3.size.Precision
import coil3.toBitmap
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** Sizes of images seen before, so that rows keep their height when they come back into view. */
private val sizes = mutableMapOf<String, Size>()

@Composable
fun ContentImage(url: String, link: String?) {
    val context = LocalContext.current
    val open = LocalOpenLink.current
    val show = LocalShowImage.current
    var attempt by remember(url) { mutableStateOf(0) }
    val request = remember(url, attempt) { ImageRequest.Builder(context).data(url).size(1600).precision(Precision.INEXACT).build() }
    val painter = rememberAsyncImagePainter(request)
    val state by painter.state.collectAsState()
    val shape = RoundedCornerShape(12.dp)
    if (state is AsyncImagePainter.State.Error) {
        Box(Modifier.fillMaxWidth().height(64.dp).clip(shape).background(Palette.subtle).clickable { attempt++ }, contentAlignment = Alignment.Center) {
            Text(tr("Image failed to load. Tap to retry."), color = Palette.soft, style = font(13))
        }
        return
    }
    (state as? AsyncImagePainter.State.Success)?.let { sizes[url] = it.painter.intrinsicSize }
    val size = sizes[url]?.takeIf { it.width > 0 && it.height > 0 && it.width.isFinite() }
    if (size == null) {
        // Also draws the painter, which only loads once it is on screen.
        Image(painter, null, Modifier.fillMaxWidth().height(200.dp).clip(shape).background(Palette.subtle))
        return
    }
    val limit = minOf(size.width, 460f * size.width / size.height)
    Image(painter, tr("Image"), Modifier.widthIn(max = limit.dp).fillMaxWidth().aspectRatio(size.width / size.height)
        .clip(if (size.width > 80) shape else RoundedCornerShape(0.dp))
        // Follow the link if it points to another page; otherwise show the full image.
        .clickable { if (link != null && "imgur.com" !in link) open(link) else show(url) })
}

@Composable
fun ImageViewer(url: String, close: () -> Unit) {
    Dialog(close, DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        val context = LocalContext.current
        val scope = rememberCoroutineScope()
        val painter = rememberAsyncImagePainter(remember(url) { ImageRequest.Builder(context).data(url).size(4096).precision(Precision.INEXACT).build() })
        val state by painter.state.collectAsState()
        var scale by remember { mutableFloatStateOf(1f) }
        var offset by remember { mutableStateOf(Offset.Zero) }
        var drag by remember { mutableFloatStateOf(0f) }
        Box(Modifier.fillMaxSize().background(Color.Black).pointerInput(Unit) {
            fun move(to: Offset) {
                val reach = Offset(size.width * (scale - 1) / 2, size.height * (scale - 1) / 2)
                offset = Offset(to.x.coerceIn(-reach.x, reach.x), to.y.coerceIn(-reach.y, reach.y))
            }
            fun zoom(factor: Float, at: Offset) {
                val new = (scale * factor).coerceIn(1f, 6f)
                val center = at - Offset(size.width / 2f, size.height / 2f)
                val moved = center - (center - offset) * (new / scale)
                scale = new
                move(moved)
            }
            coroutineScope {
            launch { detectTapGestures(onDoubleTap = { if (scale > 1f) { scale = 1f; offset = Offset.Zero } else zoom(2.5f, it) }) }
            awaitEachGesture {
                awaitFirstDown(requireUnconsumed = false)
                do {
                    val event = awaitPointerEvent()
                    val pan = event.calculatePan()
                    if (event.changes.size > 1) zoom(event.calculateZoom(), event.calculateCentroid())
                    if (scale > 1f) { move(offset + pan); event.changes.forEach { if (it.positionChanged()) it.consume() } }
                    else if (event.changes.size == 1) drag += pan.y
                } while (event.changes.any { it.pressed })
                // A pull down or up puts the picture away.
                if (scale == 1f && kotlin.math.abs(drag) > 110.dp.toPx()) close()
                drag = 0f
            }
            }
        }) {
            Image(painter, tr("Image"), Modifier.fillMaxSize().graphicsLayer {
                scaleX = scale; scaleY = scale; translationX = offset.x; translationY = offset.y + drag
            }, contentScale = ContentScale.Fit)
            when (state) {
                is AsyncImagePainter.State.Loading -> CircularProgressIndicator(Modifier.align(Alignment.Center), color = Color.White, strokeWidth = 2.dp)
                is AsyncImagePainter.State.Error -> Text(tr("Image failed to load"), Modifier.align(Alignment.Center), color = Color(0xB3FFFFFF), style = font(16))
                else -> {}
            }
            Row(Modifier.fillMaxWidth().safeDrawingPadding().padding(horizontal = 16.dp, vertical = 10.dp), Arrangement.SpaceBetween) {
                RoundButton("close", tr("Close"), onClick = close)
                (state as? AsyncImagePainter.State.Success)?.let { ready ->
                    RoundButton("share", tr("Share image")) { scope.launch { share(context, ready.result.image.toBitmap()) } }
                }
            }
        }
    }
}

private suspend fun share(context: Context, picture: Bitmap) {
    val file = withContext(Dispatchers.IO) {
        context.cacheDir.resolve("shared").apply { mkdirs() }.resolve("image.png").also { file ->
            file.outputStream().use { picture.compress(Bitmap.CompressFormat.PNG, 100, it) }
        }
    }
    val uri = FileProvider.getUriForFile(context, "${context.packageName}.files", file)
    val intent = Intent(Intent.ACTION_SEND).setType("image/png").putExtra(Intent.EXTRA_STREAM, uri).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    intent.clipData = ClipData.newRawUri(null, uri)
    context.startActivity(Intent.createChooser(intent, null).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
}
