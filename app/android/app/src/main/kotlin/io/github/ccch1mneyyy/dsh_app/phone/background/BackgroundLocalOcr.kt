package io.github.ccch1mneyyy.dsh_app.phone.background

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.os.SystemClock
import io.github.ccch1mneyyy.dsh_app.phone.a11y.LocalOcr
import io.github.ccch1mneyyy.dsh_app.phone.a11y.LocalOcrBoundary
import io.github.ccch1mneyyy.dsh_app.phone.a11y.LocalOcrResult
import io.github.ccch1mneyyy.dsh_app.phone.a11y.LocalOcrVisual
import java.io.ByteArrayOutputStream

/** Decodes only the JPEG of this strict observation receipt, never a preview or another capture. */
internal object BackgroundLocalOcr {
    // Existing fixed presets plus the legacy 1080 x 3240 bound; not the SDK's clone budget.
    private const val MAX_PIXELS = 1080L * 3240
    private const val MAX_BYTES = MAX_PIXELS * 4

    /** Same dimensions and JPEG MIME as the receipt; null withholds a frame that could not be masked. */
    data class Read(val text: LocalOcrResult, val jpeg: ByteArray?)

    internal fun acceptsDimensions(width: Int, height: Int): Boolean = width > 0 && height > 0 &&
        minOf(width, height) <= 1080 && maxOf(width, height).toLong() <= minOf(width, height).toLong() * 3 &&
        width.toLong() * height.toLong() <= MAX_PIXELS

    fun read(jpeg: ByteArray, receipt: BackgroundCoordinateImage.Receipt, localOcr: LocalOcr,
             deadline: Long, cancelled: () -> Boolean): Read {
        fun unchanged(result: LocalOcrResult) = Read(result, jpeg)
        localOcr.unavailableReason?.let { return unchanged(LocalOcrResult.Unavailable(it)) }
        if (cancelled()) return unchanged(LocalOcrResult.Unavailable(LocalOcrResult.Reason.CANCELLED))
        if (SystemClock.uptimeMillis() >= deadline) return unchanged(LocalOcrResult.Unavailable(LocalOcrResult.Reason.DEADLINE))
        if (!acceptsDimensions(receipt.width, receipt.height))
            return unchanged(LocalOcrResult.Failed(LocalOcrResult.Failure.RESULT_LIMIT))
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(jpeg, 0, jpeg.size, bounds)
        if (bounds.outMimeType != "image/jpeg" || bounds.outWidth != receipt.width || bounds.outHeight != receipt.height)
            return unchanged(LocalOcrResult.Failed(LocalOcrResult.Failure.INVALID_RESULT))
        if (cancelled()) return unchanged(LocalOcrResult.Unavailable(LocalOcrResult.Reason.CANCELLED))
        if (SystemClock.uptimeMillis() >= deadline) return unchanged(LocalOcrResult.Unavailable(LocalOcrResult.Reason.DEADLINE))
        val options = BitmapFactory.Options().apply {
            inPreferredConfig = Bitmap.Config.ARGB_8888
            inScaled = false
            inSampleSize = 1
            inMutable = true
        }
        val bitmap = BitmapFactory.decodeByteArray(jpeg, 0, jpeg.size, options)
            ?: return unchanged(LocalOcrResult.Failed(LocalOcrResult.Failure.INVALID_RESULT))
        try {
            if (bitmap.width != receipt.width || bitmap.height != receipt.height)
                return unchanged(LocalOcrResult.Failed(LocalOcrResult.Failure.INVALID_RESULT))
            if (bitmap.allocationByteCount.toLong() > MAX_BYTES)
                return unchanged(LocalOcrResult.Failed(LocalOcrResult.Failure.RESULT_LIMIT))
            val result = LocalOcrBoundary.read(true, true, bitmap.width, bitmap.height, deadline,
                SystemClock::uptimeMillis, cancelled) { localOcr.recognize(bitmap, deadline, cancelled) }
            val redactions = LocalOcrVisual.redactions(result, bitmap.width, bitmap.height, bitmap.width, bitmap.height)
            if (redactions.omitImage) return Read(result, null)
            if (redactions.redactedBounds.isEmpty()) return unchanged(result)
            // The OCR engine has returned its borrowed frame. Mask that exact decoded image;
            // never capture or recognize again, and never return its unmasked bytes on failure.
            return try {
                val writable = bitmap.takeIf { it.isMutable } ?: bitmap.copy(Bitmap.Config.ARGB_8888, true)
                    ?: return Read(result, null)
                try {
                    val canvas = Canvas(writable)
                    val grey = Paint().apply { color = Color.rgb(128, 128, 128) }
                    for (box in redactions.redactedBounds)
                        canvas.drawRect(box.left.toFloat(), box.top.toFloat(), box.right.toFloat(), box.bottom.toFloat(), grey)
                    val out = ByteArrayOutputStream()
                    Read(result, if (writable.compress(Bitmap.CompressFormat.JPEG, 80, out)) out.toByteArray() else null)
                } finally { if (writable !== bitmap) writable.recycle() }
            } catch (_: Exception) { Read(result, null) }
        } finally {
            // The synchronous LocalOcr contract borrows this frame; ML Kit owns a separate clone.
            bitmap.recycle()
        }
    }
}
