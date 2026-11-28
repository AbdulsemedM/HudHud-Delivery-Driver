import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:hudhud_delivery_driver/core/models/food_dispatch_offer.dart';
import 'package:hudhud_delivery_driver/core/routes/app_router.dart';
import 'package:hudhud_delivery_driver/core/services/api_service.dart';
import 'package:hudhud_delivery_driver/core/services/food_offer_coordinator.dart';
import 'package:hudhud_delivery_driver/core/services/secure_storage_service.dart';
import 'package:mockito/mockito.dart';

class _Storage extends Mock implements SecureStorageService {
  @override
  Future<bool> hasToken() async => true;
  @override
  Future<String?> getUserType() async => 'driver';
}

class _Api extends Mock implements ApiService {
  final polls = <Completer<FoodDispatchPoll>>[];
  @override
  Future<FoodDispatchPoll> getCurrentFoodDispatchOffer() {
    final c = Completer<FoodDispatchPoll>();
    polls.add(c);
    return c.future;
  }
}

void main() {
  test('offers never open over splash, login or account gates', () {
    for (final path in [
      AppRouter.splashPath,
      AppRouter.loginPath,
      AppRouter.applicationPendingPath,
      AppRouter.applicationSuspendedPath,
      AppRouter.forceUpdatePath,
      null,
      '',
    ]) {
      expect(
        FoodOfferCoordinator.isOfferBlockedPath(path),
        isTrue,
        reason: '$path',
      );
    }
  });

  test('offers open on the work screens', () {
    for (final path in [
      AppRouter.deliveryHomePath,
      AppRouter.rideHomePath,
      AppRouter.deliveryWalletPath,
      AppRouter.availableDeliveriesPath,
    ]) {
      expect(
        FoodOfferCoordinator.isOfferBlockedPath(path),
        isFalse,
        reason: path,
      );
    }
  });

  // Tester report: food offers arrived without a sound. A push that came in
  // while a poll was running was dropped, so the card (and its alarm) only
  // showed on the next scheduled poll.
  test('a push during a running poll polls again straight after', () async {
    final api = _Api();
    final coordinator = FoodOfferCoordinator(api: api, storage: _Storage());

    final first = coordinator.pollNow();
    await pumpEventQueue();
    expect(api.polls, hasLength(1));

    await coordinator.handlePush({'type': FoodDispatchOffer.pushType});
    expect(api.polls, hasLength(1), reason: 'not two polls at once');

    api.polls.first.complete(const FoodDispatchPoll());
    await first;
    await pumpEventQueue();
    expect(api.polls, hasLength(2), reason: 'the push is not lost');
    api.polls.last.complete(const FoodDispatchPoll());
  });
}
