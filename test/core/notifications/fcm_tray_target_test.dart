import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hudhud_delivery_driver/core/notifications/fcm_local_notification.dart';

RemoteMessage _push({String? tag}) => RemoteMessage(
      data: const {'type': 'proximity_delivery_offer', 'job_id': '42'},
      notification: RemoteNotification(
        title: 'New delivery nearby',
        android: AndroidNotification(tag: tag),
      ),
    );

void main() {
  group('FcmLocalNotification.trayTarget', () {
    test(
        'a tagged push goes in the entry Android already posted (id 0, same tag) '
        'so the background handler replaces it instead of adding a second alarm',
        () {
      final target = FcmLocalNotification.trayTarget(_push(tag: 'hudhud_abc'));

      expect(target.id, 0);
      expect(target.tag, 'hudhud_abc');
    });

    test('an untagged push keeps a fresh entry per message, as before', () {
      final message = _push();
      final target = FcmLocalNotification.trayTarget(message);

      expect(target.id, message.hashCode);
      expect(target.tag, isNull);
    });

    test('an explicit id from the caller still wins', () {
      expect(FcmLocalNotification.trayTarget(_push(tag: 'x'), id: 7).id, 7);
      expect(FcmLocalNotification.trayTarget(_push(), id: 7).id, 7);
    });
  });
}
