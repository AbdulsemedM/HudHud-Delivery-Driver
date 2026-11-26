import 'dart:convert';
import 'dart:typed_data';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:hudhud_delivery_driver/core/models/food_dispatch_offer.dart';
import 'package:hudhud_delivery_driver/core/notifications/legacy_notification_mapper.dart';
import 'package:hudhud_delivery_driver/core/notifications/notification_events.dart';
import 'package:hudhud_delivery_driver/core/utils/logger.dart';

/// Shared FCM tray presentation for foreground and background isolates.
///
/// Channel id must match AndroidManifest
/// `com.google.firebase.messaging.default_notification_channel_id`.
class FcmLocalNotification {
  FcmLocalNotification._();

  /// Bumped when channel sound settings change (Android channels are immutable).
  static const channelId = 'transactional_v3';
  static const channelName = 'Orders & Wallet';
  static const channelDescription =
      'Order updates, job offers, and wallet movements';
  static const androidSoundResource = 'notification_sound';
  static const iosSoundFile = 'notification_sound.caf';

  /// Job offers ring a loud alarm on their own channel. Channel sound can't
  /// change after creation, so bump the id if the sound ever changes.
  static const jobOfferChannelId = 'job_offers_v1';
  static const jobOfferChannelName = 'New job offers';
  static const jobOfferChannelDescription =
      'Rings until you accept or decline a new job offer';
  static const jobOfferAndroidSound = 'job_offer_alarm';
  static const jobOfferIosSound = 'job_offer_alarm.wav';

  /// Android `Notification.FLAG_INSISTENT`: the sound repeats until the
  /// notification is opened, dismissed or cancelled.
  static const _flagInsistent = 4;

  static FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  static bool _initialized = false;

  /// Use the same plugin instance as [NotificationService] so tap routing works.
  static void bindPlugin(FlutterLocalNotificationsPlugin plugin) {
    _plugin = plugin;
  }

  static Future<void> ensureReady({
    void Function(NotificationResponse response)? onTap,
  }) async {
    if (!_initialized) {
      const androidSettings =
          AndroidInitializationSettings('@mipmap/ic_launcher');
      const settings = InitializationSettings(
        android: androidSettings,
        iOS: DarwinInitializationSettings(),
      );
      await _plugin.initialize(
        settings,
        onDidReceiveNotificationResponse: onTap,
      );
      _initialized = true;
    }

    const channel = AndroidNotificationChannel(
      channelId,
      channelName,
      description: channelDescription,
      importance: Importance.high,
      playSound: true,
      sound: RawResourceAndroidNotificationSound(androidSoundResource),
    );
    const jobOfferChannel = AndroidNotificationChannel(
      jobOfferChannelId,
      jobOfferChannelName,
      description: jobOfferChannelDescription,
      importance: Importance.max,
      playSound: true,
      sound: RawResourceAndroidNotificationSound(jobOfferAndroidSound),
      audioAttributesUsage: AudioAttributesUsage.alarm,
      enableVibration: true,
    );
    final androidPlugin = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    await androidPlugin?.createNotificationChannel(channel);
    await androidPlugin?.createNotificationChannel(jobOfferChannel);
  }

  /// Stops insistent job-offer alarms in the tray (the driver answered, or
  /// the app took over ringing in the foreground).
  static Future<void> silenceJobOfferAlarms() async {
    try {
      final active = await _plugin.getActiveNotifications();
      for (final n in active) {
        if (n.channelId == jobOfferChannelId && n.id != null) {
          await _plugin.cancel(n.id!, tag: n.tag);
        }
      }
    } catch (_) {
      // Not initialised yet / unsupported platform: nothing is ringing.
    }
  }

  /// Which tray entry a message's notification goes in, as (id, tag).
  ///
  /// When the app is in the background, a push with a `notification` block is
  /// posted by Android itself, as id 0 under the push's Android `tag`, and then
  /// [show] posted a second entry from the background handler: two entries,
  /// and for a job offer two alarms. The server now names a tag on every
  /// push, so posting under that same tag and id 0 REPLACES Android's entry
  /// with ours (the one with the insistent alarm) instead of adding to it.
  /// Without a tag (an older server) nothing changes.
  static ({int id, String? tag}) trayTarget(RemoteMessage message, {int? id}) {
    final tag = message.notification?.android?.tag?.trim();
    if (tag != null && tag.isNotEmpty) {
      return (id: id ?? 0, tag: tag);
    }
    return (id: id ?? message.hashCode, tag: null);
  }

  /// Shows a tray notification. Returns false when the payload should stay silent.
  ///
  /// Backend should send data-only FCM payloads so this is the single tray path
  /// and custom sound is always applied. See [FcmPayloadSpec].
  ///
  /// [id] replaces an earlier tray entry with the same id; defaults to a
  /// fresh entry per message.
  static Future<bool> show(
    RemoteMessage message, {
    bool playSound = true,
    int? id,
  }) async {
    final event = LegacyNotificationMapper.resolveEvent(message.data);
    if (event == NotificationEvents.otpRequired ||
        message.data['screen']?.toString() ==
            NotificationEvents.screenVerifyDelivery) {
      return false;
    }

    final notification = message.notification;
    final title = notification?.title ??
        message.data['title']?.toString() ??
        message.data['notification_title']?.toString();
    final body = notification?.body ??
        message.data['body']?.toString() ??
        message.data['message']?.toString() ??
        message.data['notification_body']?.toString();
    if (title == null && body == null) return false;

    await ensureReady();

    final isJobOffer = NotificationEvents.isJobOfferEvent(event) ||
        FoodDispatchOffer.isOfferPush(message.data);

    final redacted = AppLogger.redactSensitive(message.data);
    final payload = jsonEncode(
      redacted is Map ? Map<String, dynamic>.from(redacted) : message.data,
    );

    final target = trayTarget(message, id: id);

    await _plugin.show(
      target.id,
      title,
      body,
      NotificationDetails(
        android: isJobOffer
            ? AndroidNotificationDetails(
                jobOfferChannelId,
                jobOfferChannelName,
                channelDescription: jobOfferChannelDescription,
                importance: Importance.max,
                priority: Priority.max,
                category: AndroidNotificationCategory.alarm,
                playSound: playSound,
                silent: !playSound,
                sound: playSound
                    ? const RawResourceAndroidNotificationSound(
                        jobOfferAndroidSound,
                      )
                    : null,
                audioAttributesUsage: AudioAttributesUsage.alarm,
                // Ring like an alarm until the driver reacts.
                additionalFlags: playSound
                    ? Int32List.fromList(const [_flagInsistent])
                    : null,
                tag: target.tag,
              )
            : AndroidNotificationDetails(
                channelId,
                channelName,
                channelDescription: channelDescription,
                importance: Importance.high,
                priority: Priority.high,
                playSound: playSound,
                silent: !playSound,
                sound: playSound
                    ? const RawResourceAndroidNotificationSound(
                        androidSoundResource,
                      )
                    : null,
                tag: target.tag,
              ),
        iOS: DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: true,
          presentSound: playSound,
          sound: playSound
              ? (isJobOffer ? jobOfferIosSound : iosSoundFile)
              : null,
        ),
      ),
      payload: payload,
    );
    return true;
  }
}
