package com.recallai.recall_media

import android.content.ContentResolver
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.ColorSpace
import android.graphics.ImageDecoder
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.RectF
import android.media.ExifInterface
import android.net.Uri
import android.os.Build
import androidx.annotation.RequiresApi
import java.io.FileNotFoundException
import java.io.IOException
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sqrt

internal object PhotoDecoder {
    private const val OCR_LONG_SIDE = 1600.0
    private const val OCR_SHORT_SIDE = 720.0
    private const val MAX_PIXELS = 4_000_000.0

    /** Decodes [uri] upright, in software memory, no larger than is useful. */
    fun decode(context: Context, uri: Uri, side: Int, ocr: Boolean): Bitmap {
        val resolver = context.contentResolver
        return if (Build.VERSION.SDK_INT >= 28) {
            decodeModern(resolver, uri, side, ocr)
        } else {
            decodeLegacy(resolver, uri, side, ocr)
        }
    }

    /**
     * How much to shrink a [width] x [height] photo.
     *
     * Text stays legible in long screenshots because the short side is kept at
     * [OCR_SHORT_SIDE] or more, within a limit on total pixels.
     */
    private fun scaleFor(width: Int, height: Int, side: Int, ocr: Boolean): Double {
        val long = max(width, height).toDouble()
        val short = min(width, height).toDouble()
        val wanted = if (ocr) {
            max(OCR_LONG_SIDE / long, OCR_SHORT_SIDE / short)
        } else {
            2.0 * side / short
        }
        val limit = sqrt(MAX_PIXELS / (long * short))
        return min(1.0, min(wanted, limit))
    }

    @RequiresApi(28)
    private fun decodeModern(
        resolver: ContentResolver,
        uri: Uri,
        side: Int,
        ocr: Boolean,
    ): Bitmap {
        val decoded = ImageDecoder.decodeBitmap(ImageDecoder.createSource(resolver, uri)) { decoder, info, _ ->
            val scale = scaleFor(info.size.width, info.size.height, side, ocr)
            decoder.setTargetSize(
                max(1, (info.size.width * scale).roundToInt()),
                max(1, (info.size.height * scale).roundToInt()),
            )
            decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
            // The model was trained on sRGB; phones often save Display P3.
            decoder.setTargetColorSpace(ColorSpace.get(ColorSpace.Named.SRGB))
            // A truncated file still yields whatever could be read.
            decoder.setOnPartialImageListener { true }
        }
        // High-bit-depth photos decode to formats ML Kit does not accept.
        if (decoded.config == Bitmap.Config.ARGB_8888) return decoded
        val converted = decoded.copy(Bitmap.Config.ARGB_8888, false)
        decoded.recycle()
        return converted
    }

    private fun decodeLegacy(
        resolver: ContentResolver,
        uri: Uri,
        side: Int,
        ocr: Boolean,
    ): Bitmap {
        fun open() = resolver.openInputStream(uri) ?: throw FileNotFoundException(uri.toString())

        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        open().use { BitmapFactory.decodeStream(it, null, options) }
        if (options.outWidth <= 0) throw IOException("Unsupported image format")

        val scale = scaleFor(options.outWidth, options.outHeight, side, ocr)
        options.inJustDecodeBounds = false
        options.inSampleSize = Integer.highestOneBit(max(1, (1 / scale).toInt()))
        val raw = open().use { BitmapFactory.decodeStream(it, null, options) }
            ?: throw IOException("Unsupported image format")

        val orientation = try {
            open().use {
                ExifInterface(it).getAttributeInt(
                    ExifInterface.TAG_ORIENTATION,
                    ExifInterface.ORIENTATION_NORMAL,
                )
            }
        } catch (_: IOException) {
            ExifInterface.ORIENTATION_NORMAL
        }
        val matrix = Matrix()
        when (orientation) {
            ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> matrix.setScale(-1f, 1f)
            ExifInterface.ORIENTATION_ROTATE_180 -> matrix.setRotate(180f)
            ExifInterface.ORIENTATION_FLIP_VERTICAL -> matrix.setScale(1f, -1f)
            ExifInterface.ORIENTATION_TRANSPOSE -> {
                matrix.setRotate(90f)
                matrix.postScale(-1f, 1f)
            }
            ExifInterface.ORIENTATION_ROTATE_90 -> matrix.setRotate(90f)
            ExifInterface.ORIENTATION_TRANSVERSE -> {
                matrix.setRotate(-90f)
                matrix.postScale(-1f, 1f)
            }
            ExifInterface.ORIENTATION_ROTATE_270 -> matrix.setRotate(-90f)
        }
        if (matrix.isIdentity) return raw
        val upright = Bitmap.createBitmap(raw, 0, 0, raw.width, raw.height, matrix, true)
        if (upright !== raw) raw.recycle()
        return upright
    }

    /**
     * Squeezes the whole photo into a square and returns RGB bytes.
     *
     * Cropping to the centre instead would hide whatever is near the edges;
     * see docs/MODEL_EVALUATION.md.
     */
    fun squareRgb(source: Bitmap, side: Int): ByteArray {
        // Halving first averages every source pixel. One large bilinear step
        // would skip pixels and alias fine detail, which shifts embeddings.
        var current = source
        while (current.width >= side * 2 || current.height >= side * 2) {
            val width = if (current.width >= side * 2) current.width / 2 else current.width
            val height = if (current.height >= side * 2) current.height / 2 else current.height
            val half = Bitmap.createScaledBitmap(current, width, height, true)
            if (current !== source) current.recycle()
            current = half
        }

        val output = Bitmap.createBitmap(side, side, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(output)
        canvas.drawColor(Color.WHITE) // Behind transparent PNGs.
        canvas.drawBitmap(
            current,
            null,
            RectF(0f, 0f, side.toFloat(), side.toFloat()),
            Paint(Paint.FILTER_BITMAP_FLAG),
        )
        if (current !== source) current.recycle()

        val pixels = IntArray(side * side)
        output.getPixels(pixels, 0, side, 0, 0, side, side)
        output.recycle()
        val rgb = ByteArray(pixels.size * 3)
        var o = 0
        for (pixel in pixels) {
            rgb[o++] = (pixel shr 16).toByte()
            rgb[o++] = (pixel shr 8).toByte()
            rgb[o++] = pixel.toByte()
        }
        return rgb
    }
}
