package com.hudhud.admin

import android.content.Context
import android.media.AudioManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    private val configChannel = "hudhud_delivery_driver/config"
    private val alarmVolumeChannel = "hudhud_delivery_driver/alarm_volume"

    /// Alarm volume before a job offer started ringing; null when not boosted.
    private var savedAlarmVolume: Int? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, configChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getGoogleMapsApiKey" -> result.success(BuildConfig.GOOGLE_MAPS_API_KEY)
                    // Deliberately a different key from the one above: the Maps
                    // SDK key carries an Android application restriction, and
                    // Google does not apply those to the maps.googleapis.com
                    // web services, so sending it to Places/Geocoding/Directions
                    // earns a REQUEST_DENIED. See android/app/build.gradle.
                    "getGoogleMapsWebKey" -> {
                        val web = BuildConfig.GOOGLE_MAPS_WEB_KEY ?: ""
                        result.success(
                            if (web.isNotEmpty()) web else BuildConfig.GOOGLE_MAPS_API_KEY
                        )
                    }
                    else -> result.notImplemented()
                }
            }
        // Job-offer alarm: turn the alarm stream to max while an offer rings,
        // then put the driver's own volume back.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, alarmVolumeChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "boost" -> result.success(boostAlarmVolume())
                    "restore" -> result.success(restoreAlarmVolume())
                    else -> result.notImplemented()
                }
            }
    }

    private fun audioManager(): AudioManager? =
        getSystemService(Context.AUDIO_SERVICE) as? AudioManager

    private fun boostAlarmVolume(): Boolean {
        val audio = audioManager() ?: return false
        return try {
            val max = audio.getStreamMaxVolume(AudioManager.STREAM_ALARM)
            if (savedAlarmVolume == null) {
                savedAlarmVolume = audio.getStreamVolume(AudioManager.STREAM_ALARM)
            }
            audio.setStreamVolume(AudioManager.STREAM_ALARM, max, 0)
            true
        } catch (e: SecurityException) {
            // Do Not Disturb can forbid volume changes; ring at the current level.
            false
        }
    }

    private fun restoreAlarmVolume(): Boolean {
        val audio = audioManager() ?: return false
        val saved = savedAlarmVolume ?: return true
        savedAlarmVolume = null
        return try {
            audio.setStreamVolume(AudioManager.STREAM_ALARM, saved, 0)
            true
        } catch (e: SecurityException) {
            false
        }
    }

    override fun onDestroy() {
        restoreAlarmVolume()
        super.onDestroy()
    }
}
