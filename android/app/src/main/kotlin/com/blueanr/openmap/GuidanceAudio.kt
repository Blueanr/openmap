package com.blueanr.openmap

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaDataSource
import android.media.MediaMetadataRetriever
import android.media.MediaPlayer
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.speech.tts.Voice
import io.flutter.plugin.common.MethodChannel

/** All output shares one focus lease. Callbacks refer to that lease's generation. */
internal class GuidanceAudio(
    private val context: Context,
    private val channel: MethodChannel
) {
    private val ui = Handler(Looper.getMainLooper())
    private val manager = context.getSystemService(AudioManager::class.java)
    private val attributes = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_ASSISTANCE_NAVIGATION_GUIDANCE)
        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
        .build()
    private var focus: AudioFocusRequest? = null
    private var player: MediaPlayer? = null
    private var speech: TextToSpeech? = null
    private var ready = false
    private val awaiting = mutableListOf<MethodChannel.Result>()
    private var generation = 0L
    private val unplug = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) = stop()
    }

    init {
        val filter = IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY)
        if (Build.VERSION.SDK_INT >= 33) {
            context.registerReceiver(unplug, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            context.registerReceiver(unplug, filter)
        }
    }

    private fun voices(): List<Voice> {
        if (!ready) return emptyList()
        return runCatching {
            speech?.voices.orEmpty().filter {
                it.locale.language == "zh" && !it.isNetworkConnectionRequired &&
                    !it.features.orEmpty().contains(TextToSpeech.Engine.KEY_FEATURE_NOT_INSTALLED)
            }.sortedByDescending { it.locale.country == "CN" }
        }.getOrDefault(emptyList())
    }

    fun listVoices(result: MethodChannel.Result) {
        if (ready) {
            result.success(voices().associate { it.name to it.name })
            return
        }
        awaiting.add(result)
        if (speech != null) return
        speech = TextToSpeech(context.applicationContext) { status ->
            ui.post {
                if (speech != null) {
                    ready = status == TextToSpeech.SUCCESS
                    if (ready) {
                        speech?.setAudioAttributes(attributes)
                        speech?.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
                            override fun onStart(id: String?) {}
                            override fun onDone(id: String?) = complete(id, false)
                            @Deprecated("Required for legacy TTS engines")
                            override fun onError(id: String?) = complete(id, true)
                        })
                    }
                    publishVoices()
                }
            }
        }
        ui.postDelayed({ if (!ready) publishVoices() }, 3500)
    }

    private fun publishVoices() {
        val names = voices().associate { it.name to it.name }
        awaiting.forEach { it.success(names) }
        awaiting.clear()
        if (!ready) {
            speech?.shutdown()
            speech = null
        }
    }

    private fun startOutput(): Boolean {
        stop()
        val ticket = generation
        val request = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK)
            .setAudioAttributes(attributes)
            .setWillPauseWhenDucked(true)
            .setOnAudioFocusChangeListener({ change ->
                if (ticket == generation && change < 0) stop()
            }, ui)
            .build()
        if (manager.requestAudioFocus(request) != AudioManager.AUDIOFOCUS_REQUEST_GRANTED) return false
        focus = request
        return true
    }

    fun speak(text: String, selected: String?, rate: Float): Boolean {
        val tts = speech ?: return false
        val installed = voices()
        val voice = installed.find { it.name == selected } ?: installed.firstOrNull() ?: return false
        if (!startOutput()) return false
        val options = Bundle().apply {
            putString(TextToSpeech.Engine.KEY_FEATURE_EMBEDDED_SYNTHESIS, "true")
        }
        if (tts.setVoice(voice) != TextToSpeech.SUCCESS ||
            tts.setSpeechRate(rate.coerceIn(.8f, 1.2f)) != TextToSpeech.SUCCESS ||
            tts.speak(text, TextToSpeech.QUEUE_FLUSH, options, generation.toString()) != TextToSpeech.SUCCESS) {
            stop()
            return false
        }
        return true
    }

    fun play(bytes: ByteArray): Boolean {
        if (!startOutput()) return false
        val ticket = generation
        val clip = MediaPlayer()
        player = clip
        clip.setAudioAttributes(attributes)
        clip.setDataSource(MemorySource(bytes))
        clip.setOnPreparedListener {
            if (generation == ticket) runCatching { it.start() }.onFailure { stop() }
        }
        clip.setOnCompletionListener { if (generation == ticket) stop() }
        clip.setOnErrorListener { _, _, _ ->
            if (generation == ticket) stop()
            true
        }
        clip.prepareAsync()
        ui.postDelayed({ if (generation == ticket) stop() }, 5500)
        return true
    }

    private fun complete(id: String?, failed: Boolean) {
        ui.post {
            if (generation.toString() == id) {
                stop()
                if (failed) channel.invokeMethod("unavailable", null)
            }
        }
    }

    fun stop() {
        ++generation
        if (ready) speech?.stop()
        player?.release()
        player = null
        focus?.let { manager.abandonAudioFocusRequest(it) }
        focus = null
    }

    fun close() {
        stop()
        context.unregisterReceiver(unplug)
        ui.removeCallbacksAndMessages(null)
        speech?.shutdown()
        speech = null
        awaiting.clear()
    }

    private class MemorySource(private val bytes: ByteArray) : MediaDataSource() {
        override fun getSize() = bytes.size.toLong()
        override fun close() {}
        override fun readAt(position: Long, buffer: ByteArray, offset: Int, size: Int): Int {
            if (position < 0 || position >= bytes.size) return -1
            val length = minOf(bytes.size - position.toInt(), size)
            bytes.copyInto(buffer, offset, position.toInt(), position.toInt() + length)
            return length
        }
    }

    companion object {
        fun duration(bytes: ByteArray): Long {
            val info = MediaMetadataRetriever()
            try {
                info.setDataSource(MemorySource(bytes))
                require(info.extractMetadata(MediaMetadataRetriever.METADATA_KEY_HAS_AUDIO) == "yes")
                require(info.extractMetadata(MediaMetadataRetriever.METADATA_KEY_HAS_VIDEO) != "yes")
                return requireNotNull(info.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)).toLong()
            } finally {
                info.release()
            }
        }
    }
}
