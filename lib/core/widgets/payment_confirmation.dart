import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:hudhud_delivery_driver/core/di/service_locator.dart';
import 'package:hudhud_delivery_driver/core/services/app_lock_service.dart';

/// Asks for fingerprint / face / device PIN before money moves, when the
/// optional app lock is on (a no-op otherwise). Shows "Payment cancelled"
/// and returns false when the check is dismissed or fails.
Future<bool> confirmPaymentWithAppLock(BuildContext context) async {
  final ok = await getIt<AppLockService>().confirmPayment(
    reason: 'app_lock.confirm_payment'.tr(),
  );
  if (!ok && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('app_lock.payment_cancelled'.tr())),
    );
  }
  return ok;
}
