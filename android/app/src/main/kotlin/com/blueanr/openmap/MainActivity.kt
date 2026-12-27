package com.blueanr.openmap

import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.OpenableColumns
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.security.MessageDigest
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private var location: ForegroundLocation? = null
    private var output: GuidanceAudio? = null
    private var picker: MethodChannel.Result? = null
    private val worker = Executors.newSingleThreadExecutor()
    private val imageRequest = 4301
    private val audioRequest = 4302

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        location = ForegroundLocation(this, flutterEngine.dartExecutor.binaryMessenger) {
            output?.stop()
        }
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "openmap/media")
        val audio = GuidanceAudio(this, channel)
        output = audio
        channel.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "identity" -> {
                        val signatures = packageManager.getPackageInfo(
                            packageName, PackageManager.GET_SIGNING_CERTIFICATES
                        ).signingInfo?.apkContentsSigners
                        val sha1 = signatures?.firstOrNull()?.let { signature ->
                            MessageDigest.getInstance("SHA-1").digest(signature.toByteArray())
                                .joinToString(":") { "%02X".format(it) }
                        }
                        result.success(mapOf("id" to packageName, "sha1" to sha1.orEmpty()))
                    }
                    "directory" -> result.success(noBackupFilesDir.absolutePath)
                    "pickImage", "pickAudio" -> {
                        audio.stop()
                        chooseFile(call.method == "pickImage", result)
                    }
                    "voices" -> audio.listVoices(result)
                    "speak" -> result.success(audio.speak(
                        call.argument<String>("text").orEmpty(),
                        call.argument<String>("voice"),
                        call.argument<Double>("rate")?.toFloat() ?: 1f
                    ))
                    "play" -> result.success(audio.play(requireNotNull(call.arguments as? ByteArray)))
                    "stop" -> {
                        audio.stop()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (_: Exception) {
                audio.stop()
                result.error("media", "无法使用本机媒体服务", null)
            }
        }
    }

    private fun chooseFile(image: Boolean, result: MethodChannel.Result) {
        if (picker != null) {
            result.error("busy", "请先完成上次选择", null)
            return
        }
        val filter = if (image) arrayOf("image/png", "image/webp", "image/jpeg")
            else arrayOf("audio/mpeg", "audio/mp4", "audio/x-m4a", "audio/x-wav", "audio/wav")
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = if (image) "image/*" else "audio/*"
            putExtra(Intent.EXTRA_MIME_TYPES, filter)
            putExtra(Intent.EXTRA_LOCAL_ONLY, true)
        }
        startActivityForResult(intent, if (image) imageRequest else audioRequest)
        picker = result
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != imageRequest && requestCode != audioRequest) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val callback = picker ?: return
        picker = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            callback.success(null)
            return
        }
        worker.execute {
            try {
                val image = requestCode == imageRequest
                val content = readLimited(uri, (if (image) 5 else 2) * 1024 * 1024)
                val duration = if (image) null else GuidanceAudio.duration(content)
                val response = mapOf("bytes" to content, "ms" to duration)
                runOnUiThread { if (!isDestroyed) callback.success(response) }
            } catch (_: TooLarge) {
                runOnUiThread { if (!isDestroyed) callback.error("size", "文件超出大小限制", null) }
            } catch (_: Exception) {
                runOnUiThread { if (!isDestroyed) callback.error("file", "文件损坏或格式不受支持", null) }
            }
        }
    }

    private class TooLarge : Exception()

    // A document provider may omit SIZE, or return a value that changes during the read.
    private fun readLimited(uri: Uri, limit: Int): ByteArray {
        require(uri.scheme == "content")
        contentResolver.query(uri, arrayOf(OpenableColumns.SIZE), null, null, null)?.use {
            if (it.moveToFirst() && !it.isNull(0) && it.getLong(0) > limit) throw TooLarge()
        }
        val output = ByteArrayOutputStream()
        requireNotNull(contentResolver.openInputStream(uri)).use { stream ->
            val buffer = ByteArray(16384)
            while (true) {
                val count = stream.read(buffer)
                if (count <= 0) break
                if (output.size() + count > limit) throw TooLarge()
                output.write(buffer, 0, count)
            }
        }
        return output.toByteArray()
    }

    override fun onStart() {
        super.onStart()
        location?.foreground = true
    }

    override fun onStop() {
        location?.leaveForeground()
        super.onStop()
    }

    override fun onRequestPermissionsResult(
        requestCode: Int, permissions: Array<out String>, grantResults: IntArray
    ) {
        when (requestCode) {
            ForegroundLocation.REQUEST -> location?.permissionResult()
            NavigationConnection.REQUEST -> location?.notificationResult()
            else -> super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        }
    }

    override fun onPause() {
        if (location?.navigating != true) output?.stop()
        super.onPause()
    }

    override fun onDestroy() {
        location?.close()
        output?.close()
        worker.shutdownNow()
        super.onDestroy()
    }
}
