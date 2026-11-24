import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hudhud_delivery_driver/core/models/package_photo.dart';
import 'package:hudhud_delivery_driver/features/delivery/presentation/widgets/package_photos.dart';

const _signed =
    'https://deliveryapi.hudhudexpress.com/api/parcel-proofs/1/file?expires=1&signature=abc';

void main() {
  group('PackagePhoto.fromDelivery', () {
    test('reads the photos the API sends', () {
      final photos = PackagePhoto.fromDelivery({
        'package_photos': [
          {'id': 1, 'url': _signed, 'url_expires_in_seconds': 600},
          {'id': '2', 'url': '$_signed&x=2'},
        ],
      });

      expect(photos.map((p) => p.id), [1, 2]);
      expect(photos.first.url, _signed);
    });

    test('caches by photo id, not by the signed url that changes every poll', () {
      final a = PackagePhoto.fromDelivery({
        'package_photos': [
          {'id': 7, 'url': '$_signed&poll=1'},
        ],
      }).single;
      final b = PackagePhoto.fromDelivery({
        'package_photos': [
          {'id': 7, 'url': '$_signed&poll=2'},
        ],
      }).single;

      expect(a.cacheKey, b.cacheKey);
    });

    test('older servers and malformed rows give no photos instead of throwing', () {
      expect(PackagePhoto.fromDelivery(null), isEmpty);
      expect(PackagePhoto.fromDelivery({}), isEmpty);
      expect(PackagePhoto.fromDelivery({'package_photos': null}), isEmpty);
      expect(PackagePhoto.fromDelivery({'package_photos': 'nope'}), isEmpty);
      expect(
        PackagePhoto.fromDelivery({
          'package_photos': [
            'nope',
            {'id': 1},
            {'url': _signed},
            {'id': 2, 'url': 'not a url'},
            {'id': 3, 'url': '/relative/path.jpg'},
          ],
        }),
        isEmpty,
      );
    });
  });

  group('PackagePhotoStrip', () {
    testWidgets('renders nothing when the delivery has no photos', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: PackagePhotoStrip.fromDelivery(const {})),
      ));

      expect(find.byType(GestureDetector), findsNothing);
    });

    testWidgets('one thumbnail per photo', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: PackagePhotoStrip.fromDelivery(const {
            'package_photos': [
              {'id': 1, 'url': _signed},
              {'id': 2, 'url': '$_signed&x=2'},
            ],
          }),
        ),
      ));

      expect(find.byType(GestureDetector), findsNWidgets(2));
    });
  });

  test('every package_photo key exists in en.json and ar.json', () {
    for (final lang in ['en', 'ar']) {
      final json = jsonDecode(File('assets/lang/$lang.json').readAsStringSync())
          as Map<String, dynamic>;
      final section = json['package_photo'] as Map<String, dynamic>?;
      expect(section, isNotNull, reason: '$lang.json package_photo');
      for (final key in ['title', 'tap_to_enlarge', 'unavailable']) {
        expect(section!.containsKey(key), isTrue, reason: '$lang.json package_photo.$key');
      }
    }
  });
}
