import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:hudhud_delivery_driver/core/notifications/fcm_local_notification.dart';
import 'package:hudhud_delivery_driver/core/notifications/job_offer_alert_store.dart';
import 'package:hudhud_delivery_driver/core/notifications/legacy_notification_mapper.dart';
import 'package:hudhud_delivery_driver/core/notifications/notification_events.dart';
import 'package:hudhud_delivery_driver/core/utils/logger.dart';

/// Rings the job-offer alarm on a loop, like a phone alarm, until the driver
/// accepts, declines or opens the offer ([acknowledge]).
class JobOfferAlertSoundService {
  JobOfferAlertSoundService({
    required JobOfferAlertStore store,
    required AppLogger logger,
    AudioPlayer? player,
    this.maxRingDuration = const Duration(seconds: 60),
  }) : _store = store,
       _logger = logger,
       _player = player ?? AudioPlayer();

  static const assetPath = 'sound/job_offer_alarm.wav';

  /// Android only: raises the alarm stream to max while ringing and restores
  /// the driver's volume afterwards (see MainActivity.kt).
  static const _volumeChannel = MethodChannel(
    'hudhud_delivery_driver/alarm_volume',
  );

  /// Android only: a looping alarm-usage vibration (see MainActivity.kt).
  static const vibrationChannel = MethodChannel(
    'hudhud_delivery_driver/alarm_vibration',
  );

  /// iOS has no looping vibration API, so the app buzzes on this beat.
  static const iosVibrationInterval = Duration(milliseconds: 1500);

  /// Alarm stream on Android (loud even when media volume is down) and the
  /// playback category on iOS (rings even with the silent switch on).
  static final AudioContext alarmContext = AudioContext(
    android: const AudioContextAndroid(
      contentType: AndroidContentType.sonification,
      usageType: AndroidUsageType.alarm,
      audioFocus: AndroidAudioFocus.gainTransientMayDuck,
      stayAwake: true,
    ),
    iOS: AudioContextIOS(
      category: AVAudioSessionCategory.playback,
      options: const {AVAudioSessionOptions.duckOthers},
    ),
  );

  /// Safety cap: stop ringing if nobody answers (e.g. the offer vanished).
  final Duration maxRingDuration;

  final JobOfferAlertStore _store;
  final AppLogger _logger;
  final AudioPlayer _player;

  bool _playing = false;
  Timer? _capTimer;
  Timer? _iosVibrationTimer;

  bool get isPlaying => _playing;

  static bool shouldAlertForData(Map<String, dynamic> data) {
    final event = LegacyNotificationMapper.resolveEvent(data);
    if (event == NotificationEvents.otpRequired ||
        data['screen']?.toString() == NotificationEvents.screenVerifyDelivery) {
      return false;
    }
    // Food offers ring too. They are kept out of isJobOfferEvent because a
    // tap opens the offer card rather than the available-jobs list, but that
    // also kept them out of the alarm: a food offer got one ordinary tone at
    // notification volume while a parcel offer rang the looping alarm.
    return NotificationEvents.isJobOfferEvent(event) ||
        event == NotificationEvents.foodDispatchOffer;
  }

  static bool shouldAlertForMessage(RemoteMessage message) =>
      shouldAlertForData(message.data);

  Future<void> handleJobOfferMessage(RemoteMessage message) async {
    if (!shouldAlertForMessage(message)) return;
    await _store.setPending(true);
    await startLoop();
  }

  Future<void> handleJobOfferData(Map<String, dynamic> data) async {
    if (!shouldAlertForData(data)) return;
    await _store.setPending(true);
  }

  /// App back in the foreground with an unanswered offer.
  Future<void> resumePendingAlert() async {
    if (!await _store.isPending()) return;
    await startLoop();
  }

  /// Starts ringing in-app. Any insistent tray alarm is silenced first so
  /// the two never ring over each other. The phone vibrates with the ring
  /// (even if the sound fails to start), so a phone on silent or in a pocket
  /// is still noticed.
  Future<void> startLoop() async {
    if (_playing) return;
    _playing = true;
    await FcmLocalNotification.silenceJobOfferAlarms();
    await _startVibration();
    _capTimer?.cancel();
    _capTimer = Timer(maxRingDuration, () => unawaited(acknowledge()));
    await _setAlarmVolumeBoost(true);
    try {
      await _player.setAudioContext(alarmContext);
      await _player.setReleaseMode(ReleaseMode.loop);
      await _player.setVolume(1.0);
      await _player.play(AssetSource(assetPath));
    } catch (e, stackTrace) {
      _playing = false;
      await _setAlarmVolumeBoost(false);
      _logger.error('Failed to start job-offer alert sound', e, stackTrace);
    }
  }

  Future<void> _startVibration() async {
    if (kIsWeb) return;
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        try {
          await vibrationChannel.invokeMethod<bool>('start');
        } catch (_) {
          // Background isolate / tests: no activity channel.
        }
      case TargetPlatform.iOS:
        _iosVibrationTimer?.cancel();
        unawaited(_buzzOnce());
        _iosVibrationTimer = Timer.periodic(
          iosVibrationInterval,
          (_) => unawaited(_buzzOnce()),
        );
      default:
        break;
    }
  }

  Future<void> _buzzOnce() async {
    try {
      await HapticFeedback.vibrate();
    } catch (_) {}
  }

  Future<void> _stopVibration() async {
    _iosVibrationTimer?.cancel();
    _iosVibrationTimer = null;
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await vibrationChannel.invokeMethod<bool>('stop');
    } catch (_) {}
  }

  Future<void> _setAlarmVolumeBoost(bool boost) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _volumeChannel.invokeMethod<bool>(boost ? 'boost' : 'restore');
    } catch (_) {
      // Background isolate / tests: no activity channel, ring as-is.
    }
  }

  /// The driver answered (accept / decline / opened the offer) or the offer
  /// expired: stop ringing everywhere.
  Future<void> acknowledge() async {
    _playing = false;
    _capTimer?.cancel();
    _capTimer = null;
    try {
      await _player.stop();
    } catch (e, stackTrace) {
      _logger.error('Failed to stop job-offer alert sound', e, stackTrace);
    }
    await _stopVibration();
    await _setAlarmVolumeBoost(false);
    await FcmLocalNotification.silenceJobOfferAlarms();
    await _store.clearPending();
  }

  Future<void> dispose() async {
    await acknowledge();
    await _player.dispose();
  }
}
