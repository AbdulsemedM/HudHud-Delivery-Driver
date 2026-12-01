package com.hudhud.admin

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioManager
import android.os.Build
import android.os.VibrationAttributes
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    private val configChannel = "hudhud_delivery_driver/config"
    private val alarmVolumeChannel = "hudhud_delivery_driver/alarm_volume"
    private val alarmVibrationChannel = "hudhud_delivery_driver/alarm_vibration"

    /// Job-offer buzz: wait, long buzz, short gap, long buzz, rest - repeated
    /// from index 0 until the driver answers.
    private val alarmVibrationPattern = longArrayOf(0, 800, 400, 800, 1200)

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
        // Job-offer alarm: vibrate on a loop alongside the ring, so a phone on
        // silent or in a pocket is still noticed.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, alarmVibrationChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "start" -> result.success(startAlarmVibration())
                    "stop" -> result.success(stopAlarmVibration())
                    else -> result.notImplemented()
                }
            }
    }

    private fun vibrator(): Vibrator? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            (getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager)
                ?.defaultVibrator
        } else {
            @Suppress("DEPRECATION")
            getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
        }

    /// Alarm usage, so it keeps buzzing with the app in the background
    /// (Android drops background vibrations of ordinary usages).
    private fun startAlarmVibration(): Boolean {
        val vibrator = vibrator() ?: return false
        if (!vibrator.hasVibrator()) return false
        return try {
            vibrator.cancel()
            when {
                Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU -> vibrator.vibrate(
                    VibrationEffect.createWaveform(alarmVibrationPattern, 0),
                    VibrationAttributes.createForUsage(VibrationAttributes.USAGE_ALARM),
                )
                Build.VERSION.SDK_INT >= Build.VERSION_CODES.O -> {
                    @Suppress("DEPRECATION")
                    vibrator.vibrate(
                        VibrationEffect.createWaveform(alarmVibrationPattern, 0),
                        AudioAttributes.Builder()
                            .setUsage(AudioAttributes.USAGE_ALARM)
                            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                            .build(),
                    )
                }
                else -> {
                    @Suppress("DEPRECATION")
                    vibrator.vibrate(alarmVibrationPattern, 0)
                }
            }
            true
        } catch (e: SecurityException) {
            false
        }
    }

    private fun stopAlarmVibration(): Boolean {
        vibrator()?.cancel()
        return true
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
        stopAlarmVibration()
        restoreAlarmVolume()
        super.onDestroy()
    }
}
