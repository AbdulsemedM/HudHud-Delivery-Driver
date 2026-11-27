import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:hudhud_delivery_driver/core/auth/logout_helper.dart';
import 'package:hudhud_delivery_driver/core/di/service_locator.dart';
import 'package:hudhud_delivery_driver/core/routes/app_router.dart';
import 'package:hudhud_delivery_driver/core/services/app_lock_service.dart';
import 'package:hudhud_delivery_driver/core/services/secure_storage_service.dart';

/// Covers the whole app with an unlock screen while the optional app lock is
/// engaged (see [AppLockService]).
///
/// Locks on cold start and after [AppLockService.relockAfter] in the
/// background, but only when the lock is on, someone is signed in and the
/// device can still authenticate (so a removed fingerprint can never strand
/// a driver). The app underneath keeps its state but cannot be seen or
/// touched until unlocked.
class AppLockGate extends StatefulWidget {
  const AppLockGate({super.key, required this.child});

  final Widget child;

  @override
  State<AppLockGate> createState() => _AppLockGateState();
}

class _AppLockGateState extends State<AppLockGate> with WidgetsBindingObserver {
  bool _locked = false;
  bool _authenticating = false;
  DateTime? _backgroundedAt;

  AppLockService get _appLock => getIt<AppLockService>();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _lockIfRequired();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The system biometric prompt itself pauses and resumes the app; that
    // round trip must not count as leaving it.
    if (_authenticating) return;

    switch (state) {
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
        _backgroundedAt ??= DateTime.now();
        break;
      case AppLifecycleState.resumed:
        final since = _backgroundedAt;
        _backgroundedAt = null;
        if (since != null &&
            DateTime.now().difference(since) >= AppLockService.relockAfter) {
          _lockIfRequired();
        }
        break;
      case AppLifecycleState.inactive:
      case AppLifecycleState.detached:
        break;
    }
  }

  Future<void> _lockIfRequired() async {
    if (_locked) return;
    final required = await _appLock.isEnabled() &&
        await getIt<SecureStorageService>().hasToken() &&
        await _appLock.isDeviceSupported();
    if (!required || !mounted) return;
    setState(() => _locked = true);
    // Prompt straight away; the Unlock button is there if it is dismissed.
    WidgetsBinding.instance.addPostFrameCallback((_) => _unlock());
  }

  Future<void> _unlock() async {
    if (_authenticating || !_locked) return;
    setState(() => _authenticating = true);
    final ok = await _appLock.authenticate(reason: 'app_lock.unlock_reason'.tr());
    if (!mounted) return;
    setState(() {
      _authenticating = false;
      if (ok) _locked = false;
    });
  }

  Future<void> _signOut() async {
    await LogoutHelper.logout();
    if (!mounted) return;
    setState(() => _locked = false);
    AppRouter.router.goNamed(AppRouter.login);
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        // Kept mounted (state survives) but inert and hidden while locked.
        ExcludeSemantics(
          excluding: _locked,
          child: AbsorbPointer(absorbing: _locked, child: widget.child),
        ),
        if (_locked)
          Positioned.fill(
            child: _LockScreen(
              busy: _authenticating,
              onUnlock: _unlock,
              onSignOut: _signOut,
            ),
          ),
      ],
    );
  }
}

class _LockScreen extends StatelessWidget {
  const _LockScreen({
    required this.busy,
    required this.onUnlock,
    required this.onSignOut,
  });

  final bool busy;
  final VoidCallback onUnlock;
  final VoidCallback onSignOut;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surface,
      child: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(20),
                  child: Image.asset(
                    'assets/images/logo.jpg',
                    width: 96,
                    height: 96,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => Icon(
                      Icons.lock_outline,
                      size: 72,
                      color: theme.colorScheme.primary,
                    ),
                  ),
                ),
                const SizedBox(height: 24),
                Text(
                  'app_lock.unlock_title'.tr(),
                  style: theme.textTheme.titleLarge,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 32),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: busy ? null : onUnlock,
                    icon: const Icon(Icons.fingerprint),
                    label: Text('app_lock.unlock'.tr()),
                  ),
                ),
                const SizedBox(height: 12),
                TextButton(
                  onPressed: busy ? null : onSignOut,
                  child: Text('app_lock.sign_out'.tr()),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
