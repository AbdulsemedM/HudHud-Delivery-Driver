import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:hudhud_delivery_driver/core/di/service_locator.dart';
import 'package:hudhud_delivery_driver/core/services/app_lock_service.dart';

/// Profile switch for the optional app lock. Hidden when the device cannot
/// authenticate. Both turning it on and turning it off need a successful
/// check, so someone holding an unlocked phone cannot quietly disable it.
class AppLockToggle extends StatefulWidget {
  const AppLockToggle({super.key});

  @override
  State<AppLockToggle> createState() => _AppLockToggleState();
}

class _AppLockToggleState extends State<AppLockToggle> {
  bool _loading = true;
  bool _visible = false;
  bool _enabled = false;
  bool _busy = false;
  bool _prefersFace = false;

  AppLockService get _appLock => getIt<AppLockService>();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final supported = await _appLock.isDeviceSupported();
    final enabled = supported && await _appLock.isEnabled();
    final prefersFace = supported && await _appLock.prefersFaceIcon();
    if (!mounted) return;
    setState(() {
      _visible = supported;
      _enabled = enabled;
      _prefersFace = prefersFace;
      _loading = false;
    });
  }

  Future<void> _onChanged(bool value) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final ok = await _appLock.authenticate(
        reason: 'app_lock.toggle_reason'.tr(),
      );
      if (!ok) return;
      await _appLock.setEnabled(value);
      if (mounted) setState(() => _enabled = value);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading || !_visible) return const SizedBox.shrink();

    return SwitchListTile(
      secondary: Icon(_prefersFace ? Icons.face_rounded : Icons.fingerprint),
      title: Text('app_lock.title'.tr()),
      subtitle: Text('app_lock.subtitle'.tr()),
      value: _enabled,
      onChanged: _busy ? null : _onChanged,
    );
  }
}
