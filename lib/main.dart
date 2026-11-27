import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:hudhud_delivery_driver/core/auth/logout_helper.dart';
import 'package:hudhud_delivery_driver/core/config/google_maps_api_key_provider.dart';
import 'package:hudhud_delivery_driver/core/di/service_locator.dart';
import 'package:hudhud_delivery_driver/core/notifications/firebase_background_handler.dart';
import 'package:hudhud_delivery_driver/core/routes/app_router.dart';
import 'package:hudhud_delivery_driver/core/services/api_service.dart';
import 'package:hudhud_delivery_driver/core/services/app_lock_service.dart';
import 'package:hudhud_delivery_driver/core/services/client_error_reporter.dart';
import 'package:hudhud_delivery_driver/core/services/food_offer_coordinator.dart';
import 'package:hudhud_delivery_driver/core/services/notification_service.dart';
import 'package:hudhud_delivery_driver/core/services/wallet_topup_recovery_service.dart';
import 'package:hudhud_delivery_driver/core/utils/app_localizations.dart';
import 'package:hudhud_delivery_driver/core/widgets/app_lock_gate.dart';
import 'package:hudhud_delivery_driver/firebase_options.dart';
import 'package:image_picker_android/image_picker_android.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Runtime config (BASE_URL, ...) from the bundled project-root `.env`.
  await dotenv.load(fileName: '.env', isOptional: true);
  // Installed first so start-up failures are queued; sent after DI below.
  ClientErrorReporter.instance.installGlobalHandlers();

  // Use Android Photo Picker on all API levels (no READ_MEDIA_IMAGES needed).
  final imagePickerImpl = ImagePickerPlatform.instance;
  if (imagePickerImpl is ImagePickerAndroid) {
    imagePickerImpl.useAndroidPhotoPicker = true;
  }
  await EasyLocalization.ensureInitialized();
  await _initFirebase();
  await GoogleMapsApiKeyProvider.getApiKey();
  await setupServiceLocator();
  // The old biometric login kept the user's password on the device; wipe it.
  await getIt<AppLockService>().purgeLegacyBiometricLogin();
  ClientErrorReporter.instance.attach(
    api: getIt<ApiService>(),
    contextProvider: () => {
      'route': AppRouter.router.routeInformationProvider.value.uri.path,
    },
  );
  LogoutHelper.registerLoginRedirect(() {
    final location = AppRouter.router.routeInformationProvider.value.uri.path;
    if (location == AppRouter.loginPath) return;
    AppRouter.router.goNamed(AppRouter.login);
  });
  await getIt<NotificationService>().initialize();
  runApp(
    EasyLocalization(
      supportedLocales: AppLocalizations.supportedLocales,
      path: AppLocalizations.translationsPath,
      fallbackLocale: AppLocalizations.fallbackLocale,
      child: const MyApp(),
    ),
  );
}

Future<void> _initFirebase() async {
  try {
    final options = DefaultFirebaseOptions.maybeCurrentPlatform;
    if (options == null) {
      debugPrint(
        'Firebase is not configured for this platform; continuing without FCM.',
      );
      return;
    }
    await Firebase.initializeApp(options: options);
    FirebaseMessaging.onBackgroundMessage(firebaseBackgroundMessageHandler);
  } catch (e, stackTrace) {
    debugPrint('Firebase init skipped: $e\n$stackTrace');
  }
}

class MyApp extends StatefulWidget {
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    getIt<WalletTopUpRecoveryService>().attach();
    getIt<FoodOfferCoordinator>().attach();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    getIt<WalletTopUpRecoveryService>().detach();
    getIt<FoodOfferCoordinator>().detach();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      getIt<NotificationService>().resumePendingAlert();
    }
  }

  @override
  Widget build(BuildContext context) {
    ClientErrorReporter.instance.updateLocale(context.locale.toLanguageTag());
    return MaterialApp.router(
      title: 'HudHud Admin',
      debugShowCheckedModeBanner: false,
      locale: context.locale,
      supportedLocales: context.supportedLocales,
      localizationsDelegates: context.localizationDelegates,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF6F81BF)),
        useMaterial3: true,
        appBarTheme: const AppBarTheme(
          centerTitle: true,
          elevation: 0,
        ),
      ),
      routerConfig: AppRouter.router,
      builder: (context, child) =>
          AppLockGate(child: child ?? const SizedBox.shrink()),
    );
  }
}
