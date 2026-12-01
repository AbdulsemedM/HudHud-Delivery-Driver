import 'package:audioplayers/audioplayers.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hudhud_delivery_driver/core/notifications/job_offer_alert_sound_service.dart';
import 'package:hudhud_delivery_driver/core/notifications/job_offer_alert_store.dart';
import 'package:hudhud_delivery_driver/core/notifications/notification_events.dart';
import 'package:hudhud_delivery_driver/core/utils/logger.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('JobOfferAlertSoundService.shouldAlertForData', () {
    test('returns true for new_order', () {
      expect(
        JobOfferAlertSoundService.shouldAlertForData({
          'event': NotificationEvents.newOrder,
          'title': 'New order',
        }),
        isTrue,
      );
    });

    /// THE ONE THAT WAS MISSING. `notifyNearbyDrivers()` dispatches
    /// AvailableOrderNotification, whose payload is `type: available_order` -
    /// and that was not a job-offer event, so a rider sitting online with the
    /// app open got no alert when an order arrived. It fell through to a
    /// single default notification sound. `new_order` was on the list, but
    /// nothing sends that for food dispatch.
    ///
    /// Asserted through `type`, not `event`, because that is the key the
    /// server actually sends.
    test(
      'returns true for available_order, which is what the server sends',
      () {
        expect(
          JobOfferAlertSoundService.shouldAlertForData({
            'type': 'available_order',
            'title': 'New order available',
          }),
          isTrue,
        );
      },
    );

    test('returns true for proximity_delivery_offer', () {
      expect(
        JobOfferAlertSoundService.shouldAlertForData({
          'event': NotificationEvents.proximityDeliveryOffer,
          'title': 'Nearby delivery',
        }),
        isTrue,
      );
    });

    /// ProximityDispatchService sends `type` with no `event` key. The test
    /// above passed while real "New delivery nearby" pushes never rang.
    test('rings for the proximity offers exactly as the server sends them', () {
      for (final type in ['proximity_delivery_offer', 'proximity_ride_offer']) {
        expect(
          JobOfferAlertSoundService.shouldAlertForData({
            'type': type,
            'job_id': '42',
            'title': 'New delivery nearby',
          }),
          isTrue,
          reason: type,
        );
      }
    });

    test('returns false for wallet_low', () {
      expect(
        JobOfferAlertSoundService.shouldAlertForData({
          'event': NotificationEvents.walletLow,
          'title': 'Low balance',
        }),
        isFalse,
      );
    });

    test('returns false for otp_required', () {
      expect(
        JobOfferAlertSoundService.shouldAlertForData({
          'event': NotificationEvents.otpRequired,
          'title': 'OTP required',
        }),
        isFalse,
      );
    });
  });

  group('JobOfferAlertSoundService.shouldAlertForMessage', () {
    test('returns true for job offer messages', () {
      expect(
        JobOfferAlertSoundService.shouldAlertForMessage(
          RemoteMessage(data: {'event': NotificationEvents.nearbyJobAvailable}),
        ),
        isTrue,
      );
    });
  });

  group('JobOfferAlertSoundService.acknowledge', () {
    test('clears pending store flag', () async {
      SharedPreferences.setMockInitialValues({'job_offer_alert_pending': true});
      final store = JobOfferAlertStore(
        preferences: await SharedPreferences.getInstance(),
      );
      final service = JobOfferAlertSoundService(
        store: store,
        logger: AppLogger(),
      );

      expect(await store.isPending(), isTrue);

      await service.acknowledge();

      expect(await store.isPending(), isFalse);
      expect(service.isPlaying, isFalse);
    });
  });

  group('JobOfferAlertSoundService vibration', () {
    late List<String> vibrationCalls;
    late int hapticBuzzes;

    setUp(() {
      vibrationCalls = [];
      hapticBuzzes = 0;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        JobOfferAlertSoundService.vibrationChannel,
        (call) async {
          vibrationCalls.add(call.method);
          return true;
        },
      );
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'HapticFeedback.vibrate') hapticBuzzes++;
        return null;
      });
    });

    tearDown(() {
      debugDefaultTargetPlatformOverride = null;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        JobOfferAlertSoundService.vibrationChannel,
        null,
      );
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    });

    Future<JobOfferAlertSoundService> newService() async {
      SharedPreferences.setMockInitialValues({});
      return JobOfferAlertSoundService(
        store: JobOfferAlertStore(
          preferences: await SharedPreferences.getInstance(),
        ),
        logger: AppLogger(),
        player: _FakePlayer(),
      );
    }

    test(
      'Android: starts the looping vibration and stops it on answer',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        final service = await newService();

        await service.startLoop();
        expect(vibrationCalls, ['start']);

        await service.acknowledge();
        expect(vibrationCalls, ['start', 'stop']);
      },
    );

    test('iOS: buzzes as soon as an offer rings', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final service = await newService();

      await service.startLoop();
      await Future<void>.delayed(Duration.zero);
      expect(hapticBuzzes, 1);
      expect(vibrationCalls, isEmpty);

      await service.acknowledge();
    });
  });
}

/// Stands in for audioplayers, which has no plugin under `flutter test`.
class _FakePlayer extends Fake implements AudioPlayer {
  @override
  Future<void> setAudioContext(AudioContext ctx) async {}

  @override
  Future<void> setReleaseMode(ReleaseMode releaseMode) async {}

  @override
  Future<void> setVolume(double volume) async {}

  @override
  Future<void> play(
    Source source, {
    double? volume,
    double? balance,
    AudioContext? ctx,
    Duration? position,
    PlayerMode? mode,
  }) async {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() async {}
}
