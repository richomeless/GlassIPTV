package com.glass.iptv

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.foundation.layout.width
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.ui.Alignment
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.sp
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.widthIn
import android.graphics.Bitmap
import android.graphics.ColorMatrix
import android.graphics.ColorMatrixColorFilter
import android.graphics.RenderEffect as AndroidRenderEffect
import android.graphics.RuntimeShader
import android.graphics.Shader
import android.os.Build
import android.view.TextureView
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.State
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.GraphicsLayerScope
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.asComposeRenderEffect
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.layout
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.media3.ui.PlayerView
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.draw.shadow

// ───────────────────────────────────────────────────────────────────────────────
// زجاج المشغّل على وصفة Liquid Glass في Nagram/Telegram (أعيد تنفيذها بأسلوبنا، الأرقام من الـ APK):
// التقاط الخلفية مصغّرة ×5، تمويه 7dp، رفع تشبع ×3، ثم انكسار عدسي عند الحافة
// (سماكة min(11dp, أصغر بُعد/5)، معامل انكسار 1.5، شدة 0.75) والتنت يُدمج داخل الشيدر.
// الفرق عندنا: الخلفية فيديو من TextureView لا محتوى مرسوم، فنلتقط لقطة مصغّرة بمزامنة
// إطارات الشاشة (حتى 60/ثانية أثناء التشغيل) بدل إعادة تسجيل RenderNode كل إطار.
// ───────────────────────────────────────────────────────────────────────────────

private const val DOWNSAMPLE = 5          // GLASS_DOWNSAMPLE في Nagram
private const val SNAP_MIN_W = 160
private const val SNAP_MAX_W = 360
private const val FRAME_MIN_NS = 15_000_000L   // سقف ~60 لقطة/ثانية
private const val PAUSED_MS_NS = 250_000_000L  // والفيديو واقف: 4 لقطات/ثانية تكفي (الزوم/التدوير يتحركان بالتحويل الحي)
private const val SATURATION = 3.0f       // getSaturationX3RenderEffect في Nagram
private const val BLUR_DP = 7f            // نصف قطر تمويه الزجاج (لا الـ frosted تبع الشيتات 36dp)
private const val PAD_DP = 28f            // الخلفية تمتد خارج الشكل عشان التمويه والانكسار ما يخفتان عند الحواف
private const val THICKNESS_DP = 11f      // سماكة العدسة القصوى، وتُحصر بأصغر بُعد/5
// تنت المشغّل الداكن (يُدمج premultiplied داخل شيدر الانكسار مثل foreground_color في Nagram)
private val TINT = Color(0xFF14141A).copy(alpha = 0.34f)

// انكسار عدسي: قرب الحافة ينحني سطح الزجاج (سماكة thickness) فتنكسر صورة الخلفية
// بمعامل 1.5 وشدة 0.75، والوسط يبقى مستويًا. أعيدت كتابة الرياضيات بأسلوبنا.
private const val LENS_SRC = """
uniform shader content;
uniform float4 box;
uniform float radius;
uniform float thickness;
uniform float4 tint;
float sdBox(float2 p, float2 halfSize, float r) {
  float2 q = abs(p) - halfSize + r;
  return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}
half4 main(float2 frag) {
  float2 center = (box.xy + box.zw) * 0.5;
  float2 halfSize = (box.zw - box.xy) * 0.5;
  float2 p = frag - center;
  float sd = sdBox(p, halfSize, radius);
  float gx = sdBox(p + float2(1.0, 0.0), halfSize, radius) - sd;
  float gy = sdBox(p + float2(0.0, 1.0), halfSize, radius) - sd;
  float inside = clamp(0.5 - sd, 0.0, 1.0);
  if (inside <= 0.0) return half4(0.0);
  float t = max(thickness, 1.0);
  float cosN = clamp((t + min(sd, 0.0)) / t, 0.0, 1.0);
  float sinN = sqrt(max(0.0, 1.0 - cosN * cosN));
  float3 normal = normalize(float3(gx * cosN, gy * cosN, sinN));
  float3 bent = refract(float3(0.0, 0.0, -1.0), normal, 1.0 / 1.5);
  float h = sd < -t ? t : sqrt(max(0.0, sd * (-2.0 * t - sd)));
  float len = (h + 8.0 * t) / max(0.001, -bent.z);
  float2 uv = frag + bent.xy * len * 0.75;
  uv = clamp(uv, box.xy + 0.5, box.zw - 0.5);
  half4 bg = content.eval(uv);
  half4 outColor = half4(tint.rgb + bg.rgb * (1.0 - tint.a), tint.a + bg.a * (1.0 - tint.a));
  return outColor * inside;
}
"""

@androidx.annotation.RequiresApi(33)
private fun lensOn(inner: AndroidRenderEffect, w: Int, h: Int, pad: Int, corner: Float, thickness: Float): AndroidRenderEffect {
    val sh = RuntimeShader(LENS_SRC)
    sh.setFloatUniform("box", pad.toFloat(), pad.toFloat(), (pad + w).toFloat(), (pad + h).toFloat())
    sh.setFloatUniform("radius", corner)
    sh.setFloatUniform("thickness", thickness)
    val a = TINT.alpha
    sh.setFloatUniform("tint", TINT.red * a, TINT.green * a, TINT.blue * a, a)
    return AndroidRenderEffect.createChainEffect(AndroidRenderEffect.createRuntimeShaderEffect(sh, "content"), inner)
}

// تمويه 7dp أولاً ثم تشبع ×3، وفوقهما الانكسار العدسي من أندرويد 13 (قبلها يبقى التمويه والتشبع)
@androidx.annotation.RequiresApi(31)
private fun frostFx(blur: Float, w: Int, h: Int, pad: Int, corner: Float): androidx.compose.ui.graphics.RenderEffect {
    val cm = ColorMatrix().apply { setSaturation(SATURATION) }
    val sat = AndroidRenderEffect.createColorFilterEffect(ColorMatrixColorFilter(cm))
    val bl = AndroidRenderEffect.createBlurEffect(blur, blur, Shader.TileMode.CLAMP)
    var fx = AndroidRenderEffect.createChainEffect(sat, bl)
    if (Build.VERSION.SDK_INT >= 33) {
        try { fx = lensOn(fx, w, h, pad, corner, minOf(THICKNESS_DP * blur / BLUR_DP, minOf(w, h) / 5f)) } catch (_: Throwable) { }
    }
    return fx.asComposeRenderEffect()
}

// طبقة الزجاج فوق الخلفية المموّهة المنكسرة: لمعة من فوق تتلاشى + حد رفيع لامع + ظل 1dp
// (التنت الداكن صار داخل شيدر الانكسار، فلا يُرسم هنا حتى لا يتضاعف)
fun Modifier.frostPill(shape: Shape): Modifier = this
    .shadow(1.dp, shape, clip = false)
    .background(Brush.verticalGradient(listOf(Color.White.copy(0.20f), Color.White.copy(0.03f))), shape)
    .border(1.dp, Brush.linearGradient(listOf(Color.White.copy(0.62f), Color.White.copy(0.10f), Color.White.copy(0.36f))), shape)

// عنصر زجاجي: rect مكانه بالشاشة، cornerDp نصف القطر (سالب = كبسولة كاملة)،
// alphaFn شفافية حية من حالة الواجهة، live مكانه الحي (يتبع انزلاق وتصغير الزر وقت الضغط)
class FrostItem(
    val rect: Rect?,
    val cornerDp: Float,
    val alpha: Float,
    val alphaFn: ((Float) -> Float)? = null,
    val live: (() -> Rect?)? = null
)

// سجل أزرار التحكم الزجاجية: كل زر يسجل مكانه، والخلفية المموّهة تنرسم خلفه من FrostBackdrop
class FrostCtl {
    val rects = mutableStateMapOf<String, Rect>()
    val coords = HashMap<String, LayoutCoordinates>()
    val corners = HashMap<String, Float>()
    val scales = HashMap<String, State<Float>>()
    fun remove(id: String) { rects.remove(id); coords.remove(id); corners.remove(id); scales.remove(id) }
}

val LocalFrostCtl = compositionLocalOf<FrostCtl?> { null }

// لو الزر داخل واجهة المشغّل (فيه FrostCtl) يصير فروستد جلاس، وإلا الزجاج العادي
@Composable
fun Modifier.glassOrFrost(r: Dp, frostId: String?, scale: State<Float>? = null): Modifier {
    val ctl = LocalFrostCtl.current
    if (frostId == null || ctl == null) return this.glass(r)
    DisposableEffect(ctl, frostId) { onDispose { ctl.remove(frostId) } }
    ctl.corners[frostId] = r.value
    if (scale != null) ctl.scales[frostId] = scale
    return this
        .onGloballyPositioned { ctl.coords[frostId] = it; ctl.rects[frostId] = it.boundsInRoot() }
        .frostPill(RoundedCornerShape(r))
}

@Composable
private fun FrostLayer(
    item: FrostItem, r: Rect, origin: Offset, full: IntSize, ctlH: Float,
    img: ImageBitmap, tick: () -> Int, tvW: Int, tvH: Int,
    xf: GraphicsLayerScope.() -> Unit
) {
    val density = LocalDensity.current
    val lx = Math.round(r.left - origin.x); val ly = Math.round(r.top - origin.y)
    val w = Math.round(r.width).coerceAtLeast(1); val h = Math.round(r.height).coerceAtLeast(1)
    val pad = with(density) { PAD_DP.dp.roundToPx() }
    val half = minOf(w, h) / 2f
    val cr = (if (item.cornerDp >= 0f) with(density) { item.cornerDp.dp.toPx() } else half).coerceAtMost(half)
    val blurPx = with(density) { BLUR_DP.dp.toPx() }
    val fx = remember(w, h, cr, pad, blurPx) {
        if (Build.VERSION.SDK_INT >= 31) frostFx(blurPx, w, h, pad, cr) else null
    }
    if (fx == null) return
    Box(
        Modifier.offset { IntOffset(lx, ly) }
            .size(with(density) { w.toDp() }, with(density) { h.toDp() })
            .graphicsLayer {
                val lv = item.live?.invoke()
                if (lv != null && r.width > 0f && r.height > 0f) {
                    scaleX = lv.width / r.width; scaleY = lv.height / r.height
                    translationX = lv.center.x - r.center.x; translationY = lv.center.y - r.center.y
                }
                alpha = item.alpha * (item.alphaFn?.invoke(ctlH) ?: 1f)
            }
            .clip(RoundedCornerShape(cr))
    ) {
        Box(
            Modifier.layout { m, c ->
                val p = m.measure(Constraints.fixed(w + 2 * pad, h + 2 * pad))
                layout(c.maxWidth, c.maxHeight) { p.place(-pad, -pad) }
            }.graphicsLayer { renderEffect = fx; clip = true }
        ) {
            Box(
                Modifier.layout { m, c ->
                    val p = m.measure(Constraints.fixed(full.width, full.height))
                    layout(c.maxWidth, c.maxHeight) { p.place(-(lx - pad), -(ly - pad)) }
                }
            ) {
                Box(Modifier.fillMaxSize().graphicsLayer(xf).drawBehind {
                    tick()
                    val dx = ((size.width - tvW) / 2f).toInt(); val dy = ((size.height - tvH) / 2f).toInt()
                    drawImage(img, dstOffset = IntOffset(dx, dy), dstSize = IntSize(tvW, tvH),
                        filterQuality = FilterQuality.High)
                })
            }
        }
    }
}

// الخلفية الحية: لقطة مصغّرة من الفيديو بمزامنة الإطارات تُرسم بنفس تحويل الفيديو (تدوير/تكبير) ثم تتموّه وتنكسر وتُقصّ على شكل كل عنصر
@Composable
fun FrostBackdrop(
    pv: PlayerView?, items: List<FrostItem>,
    xf: GraphicsLayerScope.() -> Unit, ctlRotated: Boolean = false
) {
    val live = items.filter { it.rect != null && it.alpha > 0.01f }
    val on = pv != null && live.isNotEmpty() && Build.VERSION.SDK_INT >= 31
    var bmp by remember { mutableStateOf(Bitmap.createBitmap(192, 108, Bitmap.Config.ARGB_8888)) }
    var img by remember { mutableStateOf(bmp.asImageBitmap()) }
    var tick by remember { mutableIntStateOf(0) }
    var tvW by remember { mutableIntStateOf(0) }
    var tvH by remember { mutableIntStateOf(0) }
    LaunchedEffect(on, pv) {
        if (!on) return@LaunchedEffect
        var last = 0L
        while (true) {
            withFrameNanos { now ->
                val playing = pv?.player?.isPlaying == true
                if (now - last >= if (playing) FRAME_MIN_NS else PAUSED_MS_NS) {
                    val tv = pv?.videoSurfaceView as? TextureView
                    if (tv != null && tv.isAvailable && tv.width > 0 && tv.height > 0) {
                        // لقطة مصغّرة ×5 مثل التقاط Nagram، بعرض محصور حتى لا تكبر على الشاشات العريضة
                        val sw = (tv.width / DOWNSAMPLE).coerceIn(SNAP_MIN_W, SNAP_MAX_W)
                        val sh = (sw.toLong() * tv.height / tv.width).toInt().coerceAtLeast(1)
                        if (bmp.width != sw || bmp.height != sh) {
                            bmp = Bitmap.createBitmap(sw, sh, Bitmap.Config.ARGB_8888)
                            img = bmp.asImageBitmap()
                        }
                        val ok = try { tv.getBitmap(bmp); true } catch (_: Throwable) { false }
                        if (ok) { tvW = tv.width; tvH = tv.height; tick++; last = now }
                    }
                }
            }
        }
    }
    var origin by remember { mutableStateOf(Offset.Zero) }
    var full by remember { mutableStateOf(IntSize.Zero) }
    Box(Modifier.fillMaxSize().onGloballyPositioned { origin = it.positionInRoot(); full = it.size }) {
        if (on && full.width > 0 && tvW > 0) {
            val ctlH = if (ctlRotated && full.height > full.width) full.width.toFloat() else full.height.toFloat()
            live.forEach { item -> FrostLayer(item, item.rect!!, origin, full, ctlH, img, { tick }, tvW, tvH, xf) }
        }
    }
}
