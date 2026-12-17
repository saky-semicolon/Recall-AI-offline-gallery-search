package com.recallai.recall_media

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.net.Uri
import android.os.Build
import android.util.Log
import com.google.android.gms.tasks.Tasks
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.TextRecognizer
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.util.concurrent.TimeUnit

class RecallMediaPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private lateinit var context: Context
    private lateinit var channel: MethodChannel
    private var recognizer: TextRecognizer? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        val messenger = binding.binaryMessenger
        // A serial background queue: the handler may block, and at most one
        // photo is ever held in memory.
        channel = MethodChannel(
            messenger,
            "recall_media",
            StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue(),
        )
        channel.setMethodCallHandler(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
        closeRecognizer()
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "analyze" -> analyze(call, result)
            "access" -> result.success(access())
            "watchGallery" -> {
                GalleryWatcher.start(context, call.argument("task")!!, call.argument("chargingOnly")!!)
                result.success(null)
            }
            "unwatchGallery" -> {
                GalleryWatcher.stop(context)
                result.success(null)
            }
            "release" -> {
                closeRecognizer()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    /** How many photos the user shares. Works without an activity. */
    private fun access(): String {
        fun granted(permission: String) =
            context.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED
        val sdk = Build.VERSION.SDK_INT
        return when {
            sdk < 33 ->
                if (granted(Manifest.permission.READ_EXTERNAL_STORAGE)) "full" else "none"
            granted(Manifest.permission.READ_MEDIA_IMAGES) -> "full"
            sdk >= 34 && granted(Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED) -> "selected"
            else -> "none"
        }
    }

    private fun analyze(call: MethodCall, result: MethodChannel.Result) {
        val uri = Uri.parse(call.argument<String>("uri")!!)
        val side = call.argument<Int>("side")!!
        val ocr = call.argument<Boolean>("ocr")!!
        var bitmap: Bitmap? = null
        try {
            bitmap = PhotoDecoder.decode(context, uri, side, ocr)
            val rgb = PhotoDecoder.squareRgb(bitmap, side)
            // A photo is still worth indexing by its looks if OCR fails.
            var text = ""
            var textError: String? = null
            if (ocr) {
                try {
                    text = recognize(bitmap)
                } catch (e: Exception) {
                    Log.w(TAG, "Text recognition failed", e)
                    textError = (e.cause ?: e).toString()
                }
            }
            result.success(mapOf("rgb" to rgb, "text" to text, "textError" to textError))
        } catch (e: SecurityException) {
            result.error("no_access", e.message, null)
        } catch (e: java.io.FileNotFoundException) {
            result.error("not_found", e.message, null)
        } catch (e: OutOfMemoryError) {
            result.error("out_of_memory", "Not enough memory to decode the photo", null)
        } catch (e: Exception) {
            Log.w(TAG, "Could not decode a photo", e)
            result.error("decode_failed", e.message ?: e.javaClass.simpleName, null)
        } finally {
            bitmap?.recycle()
        }
    }

    private companion object {
        const val TAG = "RecallMedia"
    }

    private fun recognize(bitmap: Bitmap): String {
        // ML Kit rejects images smaller than 32 pixels on a side.
        if (bitmap.width < 32 || bitmap.height < 32) return ""
        val client = synchronized(this) {
            recognizer ?: TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS)
                .also { recognizer = it }
        }
        val task = client.process(InputImage.fromBitmap(bitmap, 0))
        return Tasks.await(task, 60, TimeUnit.SECONDS).text
    }

    @Synchronized
    private fun closeRecognizer() {
        recognizer?.close()
        recognizer = null
    }
}
