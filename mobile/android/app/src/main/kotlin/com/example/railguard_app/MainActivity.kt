package com.example.railguard_app

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.os.Build
import android.os.Bundle
import android.speech.tts.TextToSpeech
import com.eyedeadevelopment.fluttertts.FlutterTtsPlugin
import io.flutter.Log
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "railguard/tts_audio"
        private const val TAG = "RG_TTS_AUDIO"
    }

    private var alarmFocusRequest: AudioFocusRequest? = null

    private val alarmAudioAttributes: AudioAttributes by lazy {
        AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_ALARM)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
            .build()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        AppCloser.attach(this) // after super: that is what starts the bubble's engine

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "setAlarmStream" -> {
                        val applied = applyAlarmAttributesToFlutterTts(flutterEngine)
                        result.success(applied)
                    }
                    "requestAlarmFocus" -> {
                        requestAlarmAudioFocus()
                        result.success(true)
                    }
                    "abandonAlarmFocus" -> {
                        abandonAlarmAudioFocus()
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    /**
     * Routes FlutterTtsPlugin's underlying [TextToSpeech] and speak [Bundle] to
     * Android's alarm stream ([AudioAttributes.USAGE_ALARM] /
     * [AudioAttributes.CONTENT_TYPE_SONIFICATION] + [AudioManager.STREAM_ALARM]).
     *
     * Note: FlutterTts's built-in `setAudioAttributesForNavigation()` uses
     * `USAGE_ASSISTANCE_NAVIGATION_GUIDANCE`, which Android maps to
     * `STREAM_MUSIC` (media volume) — muting media would silence warnings.
     *
     * Fields are matched by Android SDK framework type rather than field name
     * so R8 minification in release builds cannot break lookup.
     */
    private fun applyAlarmAttributesToFlutterTts(
        flutterEngine: FlutterEngine
    ): Map<String, Any> {
        val plugin = flutterEngine.plugins.get(FlutterTtsPlugin::class.java)
        var ttsApplied = false
        var bundleApplied = false

        if (plugin != null) {
            for (field in plugin.javaClass.declaredFields) {
                try {
                    if (TextToSpeech::class.java.isAssignableFrom(field.type)) {
                        field.isAccessible = true
                        val tts = field.get(plugin) as? TextToSpeech
                        if (tts != null) {
                            val rc = tts.setAudioAttributes(alarmAudioAttributes)
                            ttsApplied = (rc == TextToSpeech.SUCCESS)
                        }
                    } else if (Bundle::class.java.isAssignableFrom(field.type)) {
                        field.isAccessible = true
                        val bundle = field.get(plugin) as? Bundle
                        if (bundle != null) {
                            bundle.putInt(
                                TextToSpeech.Engine.KEY_PARAM_STREAM,
                                AudioManager.STREAM_ALARM
                            )
                            bundleApplied = true
                        }
                    }
                } catch (e: Exception) {
                    Log.w(TAG, "Failed inspecting FlutterTtsPlugin field: ${e.message}")
                }
            }
        } else {
            Log.w(TAG, "FlutterTtsPlugin not registered on engine")
        }

        Log.i(
            TAG,
            "Configured TTS alarm stream (ttsApplied=$ttsApplied, bundleApplied=$bundleApplied)"
        )
        return mapOf(
            "stream" to "alarm",
            "usage" to AudioAttributes.USAGE_ALARM,
            "contentType" to AudioAttributes.CONTENT_TYPE_SONIFICATION,
            "streamType" to AudioManager.STREAM_ALARM,
            "ttsApplied" to ttsApplied,
            "bundleApplied" to bundleApplied
        )
    }

    private fun requestAlarmAudioFocus() {
        val am = getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val req = alarmFocusRequest ?: AudioFocusRequest.Builder(
                AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK
            )
                .setAudioAttributes(alarmAudioAttributes)
                .setOnAudioFocusChangeListener { }
                .build()
                .also { alarmFocusRequest = it }
            am.requestAudioFocus(req)
        } else {
            @Suppress("DEPRECATION")
            am.requestAudioFocus(
                null,
                AudioManager.STREAM_ALARM,
                AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK
            )
        }
    }

    private fun abandonAlarmAudioFocus() {
        val am = getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            alarmFocusRequest?.let { am.abandonAudioFocusRequest(it) }
        } else {
            @Suppress("DEPRECATION")
            am.abandonAudioFocus(null)
        }
    }
}
