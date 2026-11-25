import 'dart:async';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:hudhud_delivery_driver/core/utils/image_upload_utils.dart';
import 'package:hudhud_delivery_driver/core/di/service_locator.dart';
import 'package:hudhud_delivery_driver/core/models/delivery_otp.dart';
import 'package:hudhud_delivery_driver/core/models/driver_food_order.dart';
import 'package:hudhud_delivery_driver/core/notifications/notification_events.dart';
import 'package:hudhud_delivery_driver/core/models/delivery_pricing.dart';
import 'package:hudhud_delivery_driver/core/models/parcel_extras.dart';
import 'package:hudhud_delivery_driver/core/models/driver_earnings_summary.dart';
import 'package:hudhud_delivery_driver/core/models/driver_current_status.dart';
import 'package:hudhud_delivery_driver/core/models/trip_progress.dart';
import 'package:hudhud_delivery_driver/core/routes/app_router.dart';
import 'package:hudhud_delivery_driver/core/services/api_service.dart';
import 'package:hudhud_delivery_driver/core/services/location_service.dart';
import 'package:hudhud_delivery_driver/core/services/notification_service.dart';
import 'package:hudhud_delivery_driver/core/utils/app_currency.dart';
import 'package:hudhud_delivery_driver/core/utils/json_parse.dart';
import 'package:hudhud_delivery_driver/core/utils/error_handler.dart';
import 'package:hudhud_delivery_driver/features/delivery/presentation/widgets/delivery_payment_collection_card.dart';
import 'package:hudhud_delivery_driver/features/delivery/presentation/widgets/parcel_courier_widgets.dart';
import 'package:hudhud_delivery_driver/features/delivery/presentation/widgets/parcel_stops_flow.dart';
import 'package:hudhud_delivery_driver/features/delivery/presentation/widgets/slide_to_confirm_button.dart';
import 'package:hudhud_delivery_driver/core/utils/driver_error_messages.dart';

class DeliveryCompletionPage extends StatefulWidget {
  const DeliveryCompletionPage({
    super.key,
    required this.deliveryId,
    this.estimatedDistance,
    this.estimatedDuration,
    this.estimatedCost,
    this.pickupLocation,
    this.dropoffLocation,
    this.otpRequired = true,
    this.resumeOtp = false,
    this.otpDigitLength = DeliveryOtp.defaultDigitLength,
    this.initialAttemptsRemaining,
    this.initialLocked = false,
    this.receiverPhone,
    this.isStreetPickup = false,
  });

  final int deliveryId;
  final double? estimatedDistance;
  final int? estimatedDuration;
  final double? estimatedCost;
  final String? pickupLocation;
  final String? dropoffLocation;
  final bool otpRequired;
  final bool resumeOtp;
  final int otpDigitLength;
  final int? initialAttemptsRemaining;
  final bool initialLocked;
  final String? receiverPhone;
  final bool isStreetPickup;

  /// Popped instead of `true` when the job was cancelled while this page
  /// was open; the home page then shows its "Delivery cancelled" dialog.
  static const String cancelledResult = 'cancelled';

  @override
  State<DeliveryCompletionPage> createState() => _DeliveryCompletionPageState();
}

/// What the server says about the job this page is completing.
enum _JobState { active, cancelled, completed, unknown }

class _DeliveryCompletionPageState extends State<DeliveryCompletionPage>
    with WidgetsBindingObserver {
  bool _loading = true;
  bool _submitting = false;

  /// Street pickup drop-off photo. The server asks for it with 422
  /// DELIVERY_PROOF_REQUIRED when `delivery.require_photo_proof` is on;
  /// from then on the slide opens the camera first.
  File? _proofPhoto;
  bool _photoRequired = false;
  bool _resending = false;
  String? _error;

  double? _distance;
  int? _duration;
  double? _fare;
  String? _pickupLocation;
  String? _dropoffLocation;
  DeliveryEarningBreakdown? _earningBreakdown;

  late int _digitLength;
  int? _attemptsRemaining;
  bool _locked = false;
  bool _supportRequired = false;
  int _resendCooldownSeconds = 0;
  Timer? _resendTimer;

  String? _receiverPhone;
  String? _paymentStatus;
  double? _paymentAmount;
  String _paymentCurrency = 'ETB';
  bool _requiresDropOffPayment = false;
  bool _paymentConfirmed = false;
  bool _otpVerified = false;
  bool _verifyingOtp = false;
  bool _cashFallbackAllowed = true;

  /// Street pickup: the rider chose "Receiver can't give the code?" and gave
  /// this reason. Stands in for the code: the payment card shows, and the
  /// slide submits with the reason (plus the photo) instead of a code.
  String? _overrideReason;
  bool get _overriding => _overrideReason != null;

  late List<TextEditingController> _otpControllers;
  late List<FocusNode> _otpFocusNodes;
  final ScrollController _scrollController = ScrollController();
  final GlobalKey _paymentSectionKey = GlobalKey();

  final LocationService _locationService = LocationService();

  /// Phase 10 parcel extras (v2 parcels only; null otherwise).
  ParcelExtras? _parcel;
  bool _failing = false;

  /// While open, re-check the job so an admin/customer cancellation closes
  /// this page instead of leaving the driver on a screen whose every action
  /// fails. Push events trigger an immediate check; this is the fallback.
  ///
  /// This was 20 seconds. One poll of `current-status` now serves two
  /// purposes - the cancellation check and the measured trip - so shortening
  /// it also means a cancelled job closes this screen four times sooner
  /// instead of leaving the courier up to 20 seconds on a dead page.
  static const Duration _statusCheckInterval = Duration(seconds: 5);
  Timer? _statusTimer;
  bool _checkingStatus = false;
  bool _closing = false;

  /// The trip the server has measured, refreshed by the poll above.
  TripProgress? _trip;

  /// Local clock, so the elapsed time moves every second instead of stepping
  /// once a minute whenever a poll happens to straddle the boundary. Costs
  /// nothing: it counts from the server's own start time.
  Timer? _tripTicker;
  DateTime _now = DateTime.now();

  /// Confirming a vanished job hits the expensive detail endpoint, so at a
  /// five-second cadence it needs its own floor.
  DateTime? _lastHeavyConfirm;
  static const Duration _heavyConfirmFloor = Duration(seconds: 20);

  @override
  void initState() {
    super.initState();
    _digitLength = widget.otpDigitLength;
    _attemptsRemaining = widget.initialAttemptsRemaining;
    _locked = widget.initialLocked;
    _receiverPhone = widget.receiverPhone;
    _distance = widget.estimatedDistance;
    _duration = widget.estimatedDuration;
    _fare = widget.estimatedCost;
    _pickupLocation = widget.pickupLocation;
    _dropoffLocation = widget.dropoffLocation;
    _initOtpFields();
    WidgetsBinding.instance.addObserver(this);
    getIt<NotificationService>().homeRefreshTick.addListener(_onPush);
    _statusTimer = Timer.periodic(
      _statusCheckInterval,
      (_) => unawaited(_closeIfJobEnded()),
    );
    _tripTicker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || _trip?.startedAt == null) return;
      setState(() => _now = DateTime.now());
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _bootstrap());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_closeIfJobEnded());
  }

  void _onPush() {
    final push = getIt<NotificationService>().lastDeliveryPush.value;
    if (push == null || push.deliveryId != widget.deliveryId) return;
    if (NotificationEvents.isCancelledStatus(push.status)) {
      _closeForEndedJob(_JobState.cancelled);
    } else {
      unawaited(_closeIfJobEnded());
    }
  }

  static String _rawStatus(Map<String, dynamic> m) {
    final status = m['status']?.toString().toLowerCase().trim() ?? '';
    if (status.isNotEmpty) return status;
    return m['current_status']?.toString().toLowerCase().trim() ?? '';
  }

  static _JobState _stateFromMap(Map<String, dynamic> m) {
    final raw = _rawStatus(m);
    if (raw.isEmpty) return _JobState.unknown;
    if (raw.contains('cancel')) return _JobState.cancelled;
    if (raw == 'delivered' || raw == 'completed' || raw == 'complete') {
      return _JobState.completed;
    }
    return _JobState.active;
  }

  /// Asks the server whether this job is still the driver's active job.
  /// Network/server errors return [_JobState.unknown] so a flaky connection
  /// never closes the page.
  Future<_JobState> _fetchJobState() async {
    final api = getIt<ApiService>();
    try {
      final current = await api.getDriverCurrentStatus();
      if (current.deliveryId == widget.deliveryId) {
        _absorbTrip(current);
        final stub = current.delivery ?? current.order;
        if (stub == null) return _JobState.active;
        final s = _stateFromMap(stub);
        return s == _JobState.unknown ? _JobState.active : s;
      }
    } catch (_) {
      return _JobState.unknown;
    }
    // Not the active job any more: find out whether it was cancelled or
    // already completed. Street pickups go through the same check: treating
    // any current-status mismatch as "cancelled" closed this page on a live
    // order whenever current-status lagged or flickered. The detail endpoint
    // answers for street pickups (410 cancelled, else the order's status).

    // This branch reads the detail endpoint, which rebuilds pricing and the
    // earning breakdown. At a five-second cadence that is far too often, and
    // the "current-status disagrees but detail says active" case below returns
    // `unknown`, which means we would keep landing here every five seconds.
    // Confirming a vanished job is not urgent, so give it its own floor.
    final lastConfirm = _lastHeavyConfirm;
    if (lastConfirm != null &&
        DateTime.now().difference(lastConfirm) < _heavyConfirmFloor) {
      return _JobState.unknown;
    }
    _lastHeavyConfirm = DateTime.now();
    try {
      final detail = await api.getDeliveryDetail(widget.deliveryId);
      final s = _stateFromMap(detail);
      // Detail still says active while current-status disagrees: don't guess.
      return s == _JobState.active ? _JobState.unknown : s;
    } on GoneException {
      return _JobState.cancelled;
    } on NotFoundException {
      return _JobState.cancelled;
    } on ForbiddenException {
      return _JobState.cancelled;
    } catch (_) {
      return _JobState.unknown;
    }
  }

  /// Read the measured trip once, without the cancellation check attached.
  /// Used on open so the card shows real numbers from the first frame.
  Future<void> _refreshTrip() async {
    try {
      final current = await getIt<ApiService>().getDriverCurrentStatus();
      if (current.deliveryId == widget.deliveryId) _absorbTrip(current);
    } catch (_) {
      // Keep the estimate on screen; the poll will try again.
    }
  }

  /// Take the measured trip off a status response we already fetched.
  ///
  /// Null against an older backend, in which case the card keeps showing the
  /// estimate rather than going blank.
  void _absorbTrip(DriverCurrentStatus current) {
    final trip = current.trip;
    if (trip == null || !mounted) return;
    setState(() {
      _trip = trip;
      _now = DateTime.now();
    });
  }

  /// Returns true when the page was closed because the job has ended.
  Future<bool> _closeIfJobEnded() async {
    if (_closing || _checkingStatus || !mounted) return _closing;
    // Mid completion the job turns "delivered" on the server: that is our
    // own success, not something to close the page over.
    if (_submitting) return false;
    _checkingStatus = true;
    try {
      final state = await _fetchJobState();
      if (!mounted) return false;
      if (state == _JobState.cancelled || state == _JobState.completed) {
        _closeForEndedJob(state);
        return true;
      }
      return false;
    } finally {
      _checkingStatus = false;
    }
  }

  void _closeForEndedJob(_JobState state) {
    if (_closing || !mounted) return;
    _closing = true;
    _statusTimer?.cancel();
    _tripTicker?.cancel();
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    // A cancellation is announced by the home page's dialog.
    if (state == _JobState.completed) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text('This delivery is already completed.'),
          backgroundColor: Colors.green,
        ),
      );
    }
    final navigator = Navigator.of(context);
    final route = ModalRoute.of(context);
    // Close any dialog / sheet opened from this page first.
    if (route != null && !route.isCurrent) {
      navigator.popUntil((r) => r == route);
    }
    // Either result tells the home page to drop the active delivery.
    navigator.pop(
      state == _JobState.cancelled
          ? DeliveryCompletionPage.cancelledResult
          : true,
    );
  }

  void _initOtpFields() {
    _otpControllers =
        List.generate(_digitLength, (_) => TextEditingController());
    _otpFocusNodes = List.generate(_digitLength, (_) => FocusNode());
  }

  void _rebuildOtpFields(int length) {
    if (length == _digitLength) return;
    for (final c in _otpControllers) {
      c.dispose();
    }
    for (final n in _otpFocusNodes) {
      n.dispose();
    }
    _digitLength = length;
    _initOtpFields();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    getIt<NotificationService>().homeRefreshTick.removeListener(_onPush);
    _statusTimer?.cancel();
    _tripTicker?.cancel();
    _resendTimer?.cancel();
    _scrollController.dispose();
    for (final c in _otpControllers) {
      c.clear();
      c.dispose();
    }
    for (final n in _otpFocusNodes) {
      n.dispose();
    }
    super.dispose();
  }

  String get _otpValue => _otpControllers.map((c) => c.text).join();

  /// A street pickup's code is the ORDER handover code, texted to the
  /// receiver. It is not checked by a separate verify call (the parcel OTP
  /// endpoints know nothing about orders): the rider types it, and it goes
  /// with the completion, where the server checks it.
  bool get _streetCode => widget.isStreetPickup && widget.otpRequired;

  bool get _canComplete {
    if (_submitting || _loading || _failing) return false;
    if (_locked && !_overriding) return false;
    if (_parcel?.deliveryPhotoMissing == true) return false;
    if (widget.otpRequired && !_otpVerified && !_overriding) return false;
    if (_requiresDropOffPayment && !_paymentConfirmed) return false;
    return true;
  }

  Future<void> _bootstrap() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    unawaited(_loadParcelExtras());
    unawaited(_refreshTrip());
    try {
      await _loadEstimatesFromDetail();
      if (!mounted) return;
      // Fall back to widget estimates or 0 so the screen stays usable.
      _distance ??= widget.estimatedDistance ?? 0;
      _duration ??= widget.estimatedDuration ?? 0;
      _fare ??= widget.estimatedCost;
      setState(() => _loading = false);
      if (widget.otpRequired && !_locked && !_otpVerified) {
        Future.delayed(const Duration(milliseconds: 300), () {
          if (mounted && _otpFocusNodes.isNotEmpty) {
            _otpFocusNodes[0].requestFocus();
          }
        });
      }
    } catch (e) {
      if (!mounted) return;
      if (await _closeIfJobEnded()) return;
      if (!mounted) return;
      _distance ??= widget.estimatedDistance ?? 0;
      _duration ??= widget.estimatedDuration ?? 0;
      setState(() {
        _loading = false;
        _error = DriverErrorMessages.message(e);
      });
    }
  }

  Future<void> _loadParcelExtras() async {
    try {
      final extras = ParcelExtras.fromResponse(
        await getIt<ApiService>().getParcelExtras(widget.deliveryId),
      );
      // A delivery with several drop-offs is completed stop by stop, whoever
      // booked it. The gate used to be isV2 alone, which meant only a parcels
      // v2 booking got this screen — a classic courier delivery with three
      // drop-offs showed the single-drop screen, the rider completed it once,
      // and the other two stops simply never happened.
      //
      // The driver API never had that restriction: /driver/parcels/{id} and
      // the four stop endpoints check only that this rider is assigned. The UI
      // was stricter than the thing it talks to.
      if (!mounted || extras == null || !(extras.isV2 || extras.isMultiStop)) {
        return;
      }
      setState(() => _parcel = extras);
    } catch (_) {
      // Older backend or a legacy delivery: keep the classic screen.
    }
  }

  Future<void> _couldNotDeliver() async {
    setState(() => _failing = true);
    final closed = await runParcelFailFlow(context, widget.deliveryId);
    if (!mounted) return;
    setState(() => _failing = false);
    if (closed) Navigator.pop(context, true);
  }

  Future<void> _loadEstimatesFromDetail() async {
    final delivery =
        await getIt<ApiService>().getDeliveryDetail(widget.deliveryId);
    if (!mounted) return;

    final otp = DeliveryOtp.fromDelivery(delivery);
    if (otp != null) {
      _rebuildOtpFields(otp.digitLength);
      _attemptsRemaining ??= otp.attemptsRemaining;
      // Never unlock from here: this also runs after a payment sync, and the
      // detail response does not report a lock the completion call found.
      _locked = _locked || otp.locked;
      _supportRequired = otp.supportRequired;
      if (otp.verified) {
        _otpVerified = true;
      }
    }
    if (!widget.otpRequired) {
      _otpVerified = true;
    }

    final pickup = delivery['pickup'];
    final dropoff = delivery['dropoff'];

    _distance ??= _asDouble(delivery['estimated_distance']);
    _duration ??= _asInt(delivery['estimated_duration']);
    _fare ??= DeliveryPricing.serverQuoteAmount(delivery);
    _earningBreakdown ??= DeliveryEarningBreakdown.fromDelivery(delivery);

    if (pickup is Map && (_pickupLocation == null || _pickupLocation!.isEmpty)) {
      _pickupLocation = pickup['address']?.toString();
    }
    if (dropoff is Map &&
        (_dropoffLocation == null || _dropoffLocation!.isEmpty)) {
      _dropoffLocation = dropoff['address']?.toString();
    }

    _receiverPhone ??= delivery['receiver_phone']?.toString();
    final payment = delivery['payment'];
    if (payment is Map) {
      _paymentStatus = payment['status']?.toString();
      final paymentAmount = _asDouble(payment['amount']);
      if (paymentAmount != null) _paymentAmount = paymentAmount;
      _paymentCurrency = AppCurrency.resolve(payment['currency']?.toString());
    }

    final collectAmount = _asDouble(delivery['collectable_amount']) ??
        _asDouble(delivery['collection_amount']) ??
        _paymentAmount ??
        _fare ??
        0;
    if (_paymentAmount == null && collectAmount > 0) {
      _paymentAmount = collectAmount;
    }

    final statusLower = _paymentStatus?.toLowerCase();
    final collectionStatus = delivery['collection_status']?.toString().toLowerCase() ??
        delivery['settlement_status']?.toString().toLowerCase();
    _paymentConfirmed = statusLower == 'completed' ||
        statusLower == 'paid' ||
        statusLower == 'settled' ||
        collectionStatus == 'settled' ||
        collectionStatus == 'completed';

    final collectionRequiredFlag = delivery['collection_required'] == true ||
        delivery['requires_collection'] == true ||
        delivery['settlement_version']?.toString() == 'v2' ||
        delivery['settlement_v2'] == true;
    _requiresDropOffPayment =
        (collectionRequiredFlag || collectAmount > 0) && !_paymentConfirmed;
    _cashFallbackAllowed =
        delivery['cash_fallback_allowed'] != false;
  }

  void _startResendCooldown(int seconds) {
    _resendTimer?.cancel();
    setState(() => _resendCooldownSeconds = seconds);
    _resendTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_resendCooldownSeconds <= 1) {
        timer.cancel();
        setState(() => _resendCooldownSeconds = 0);
      } else {
        setState(() => _resendCooldownSeconds -= 1);
      }
    });
  }

  Future<void> _resendOtp() async {
    if (_resending || _resendCooldownSeconds > 0) return;
    // A new street pickup code resets the server's attempts, so it is the
    // way out of a lock rather than something a lock should block.
    if (_streetCode) return _sendStreetPickupCode();
    if (_locked) return;
    setState(() => _resending = true);
    try {
      final res =
          await getIt<ApiService>().resendDeliveryOtp(widget.deliveryId);
      if (!mounted) return;
      final code = res['code']?.toString() ??
          (res['data'] is Map
              ? (res['data'] as Map)['code']?.toString()
              : null);
      final isInApp = code == DeliveryOtp.inAppReadyCode;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isInApp
                ? 'The verification code is ready in the recipient\'s HudHud app. '
                    'Ask them to open the app and share the code when you are physically present.'
                : res['message']?.toString() ??
                    'A new code was sent to the customer by SMS.',
          ),
          backgroundColor: Colors.green,
        ),
      );
      _startResendCooldown(60);
    } catch (e) {
      if (!mounted) return;
      final otpError =
          e is AppException ? DeliveryOtpError.fromException(e) : null;
      if (otpError?.code == DeliveryOtp.inAppReadyCode) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'The verification code is ready in the recipient\'s HudHud app. '
              'Ask them to open the app and share the code when you are physically present.',
            ),
            backgroundColor: Colors.green,
          ),
        );
        _startResendCooldown(60);
        return;
      }
      if (otpError?.isResendCooldown == true &&
          otpError!.retryAfterSeconds != null) {
        _startResendCooldown(otpError.retryAfterSeconds!);
      }
      if (otpError?.isLockedOut == true ||
          otpError?.code == DeliveryOtpError.phoneMissingCode) {
        setState(() {
          _locked = true;
          _supportRequired = true;
        });
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            DriverErrorMessages.message(e),
          ),
          backgroundColor: Colors.orange.shade800,
        ),
      );
    } finally {
      if (mounted) setState(() => _resending = false);
    }
  }

  Future<void> _verifyOtp() async {
    if (!widget.otpRequired || _locked || _otpVerified || _verifyingOtp) return;
    if (_otpValue.length < _digitLength) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Please enter the full $_digitLength-digit code'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }
    if (_streetCode) {
      FocusScope.of(context).unfocus();
      setState(() {
        _otpVerified = true;
        _error = null;
      });
      if (_requiresDropOffPayment) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _scrollToPaymentSection();
        });
      }
      return;
    }

    setState(() {
      _verifyingOtp = true;
      _error = null;
    });

    try {
      await getIt<ApiService>().verifyDeliveryOtp(widget.deliveryId, _otpValue);
      if (!mounted) return;
      setState(() {
        _otpVerified = true;
        _verifyingOtp = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _requiresDropOffPayment
                ? 'Handover verified. Collect payment to enable complete.'
                : 'Handover verified. You can complete the delivery.',
          ),
          backgroundColor: Colors.green,
        ),
      );
      if (_requiresDropOffPayment) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _scrollToPaymentSection();
        });
      }
    } catch (e) {
      if (!mounted) return;
      final otpError =
          e is AppException ? DeliveryOtpError.fromException(e) : null;
      if (otpError != null) {
        if (otpError.attemptsRemaining != null) {
          _attemptsRemaining = otpError.attemptsRemaining;
        }
        if (otpError.isLockedOut || otpError.supportRequired) {
          setState(() {
            _locked = true;
            _supportRequired = true;
          });
        }
      } else if (await _closeIfJobEnded()) {
        return;
      }
      if (!mounted) return;
      setState(() {
        _verifyingOtp = false;
        _error = DriverErrorMessages.message(e);
      });
      _clearOtpFields();
      if (_otpFocusNodes.isNotEmpty) {
        _otpFocusNodes[0].requestFocus();
      }
    }
  }

  /// Street pickup: text the receiver a (new) code. The response never
  /// carries the digits.
  Future<void> _sendStreetPickupCode() async {
    setState(() => _resending = true);
    try {
      final res =
          await getIt<ApiService>().requestDeliveryCode(widget.deliveryId);
      if (!mounted) return;
      setState(() {
        // A new code resets the server's attempts.
        _attemptsRemaining = null;
        _locked = false;
        _supportRequired = false;
        _otpVerified = false;
        _overrideReason = null;
        _error = null;
      });
      _clearOtpFields();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            res['message']?.toString() ??
                'A new code was texted to the receiver.',
          ),
          backgroundColor: Colors.green,
        ),
      );
      _startResendCooldown(60);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(DriverErrorMessages.message(e)),
          backgroundColor: Colors.orange.shade800,
        ),
      );
    } finally {
      if (mounted) setState(() => _resending = false);
    }
  }

  /// The receiver cannot give the code (phone off, someone else takes it).
  /// The server then needs a photo and a reason, and records the override.
  Future<void> _completeWithoutCode() async {
    if (_submitting) return;
    final controller = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Finish without the code'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Say why the receiver could not give you the code. '
              'You will also take a photo of the handover. This is recorded.',
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('street-pickup-unavailable-reason'),
              controller: controller,
              autofocus: true,
              maxLength: 255,
              decoration: const InputDecoration(
                hintText: 'e.g. phone off, left with the guard',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Back'),
          ),
          TextButton(
            key: const ValueKey('street-pickup-unavailable-confirm'),
            onPressed: () => Navigator.of(context).pop(controller.text.trim()),
            child: const Text('Continue'),
          ),
        ],
      ),
    );
    if (reason == null || reason.isEmpty || !mounted) return;
    if (_proofPhoto == null) {
      if (!await _takeProofPhoto() || !mounted) return;
    }
    setState(() {
      _overrideReason = reason;
      _error = null;
    });
    // Street pickups are usually paid at drop-off: the payment card only
    // used to appear after a code, so this path stopped at "collect payment
    // after OTP" with no card to collect on. Show it, and let the slide
    // finish once payment is in.
    if (_requiresDropOffPayment && !_paymentConfirmed) {
      FocusScope.of(context).unfocus();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _scrollToPaymentSection();
      });
      return;
    }
    await _submitCompletion(unavailableReason: reason);
  }

  void _cancelOverride() {
    setState(() {
      _overrideReason = null;
      _error = null;
    });
  }

  void _scrollToPaymentSection() {
    final ctx = _paymentSectionKey.currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeOut,
        alignment: 0.1,
      );
      return;
    }
    if (_scrollController.hasClients) {
      _scrollController.animateTo(
        _scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeOut,
      );
    }
  }

  Future<void> _submitCompletion({String? unavailableReason}) async {
    unavailableReason ??= _overrideReason;
    final overriding =
        unavailableReason != null && unavailableReason.isNotEmpty;
    // The old guard blocked completion unless the app had a distance and a
    // duration to send. It no longer sends either - the backend measures the
    // trip from the GPS trail - so refusing to complete a delivered parcel
    // over a missing estimate would strand the courier for no reason.

    if (widget.otpRequired && !_otpVerified && !overriding) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Verify the recipient OTP before completing delivery.'),
          backgroundColor: Colors.orange,
        ),
      );
      return;
    }

    if (_requiresDropOffPayment && !_paymentConfirmed) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Collect and settle payment before completing delivery.',
          ),
          backgroundColor: Colors.orange,
        ),
      );
      return;
    }

    if (widget.isStreetPickup && _photoRequired && _proofPhoto == null) {
      if (!await _takeProofPhoto()) return;
      if (!mounted) return;
    }

    setState(() {
      _submitting = true;
      _error = null;
    });

    try {
      await _locationService.ensureWhenInUseLocation(context);
      final position = await _locationService.getCurrentPositionDetails(
        highAccuracy: true,
      );
      var gpsWarning = false;
      if (widget.otpRequired && position == null) {
        gpsWarning = true;
      }

      final api = getIt<ApiService>();
      // No actual_distance / actual_duration: these used to carry the
      // ESTIMATE, which the backend then stored as the actual. The server
      // measures the trip from the location packets this app already sends.
      final res = widget.isStreetPickup
          ? await api.completeDriverOrderById(
              orderId: widget.deliveryId,
              completionLatitude: position?['latitude'] as double?,
              completionLongitude: position?['longitude'] as double?,
              completionAccuracy: position?['accuracy'] as double?,
              completionCapturedAt: position?['recorded_at'] as String?,
              proofPhoto: _proofPhoto,
              otp: _streetCode && !overriding ? _otpValue : null,
              customerUnavailableReason: overriding ? unavailableReason : null,
            )
          : await api.completeDeliveryRequest(
              deliveryId: widget.deliveryId,
              completionLatitude: position?['latitude'] as double?,
              completionLongitude: position?['longitude'] as double?,
              completionAccuracy: position?['accuracy'] as double?,
              completionCapturedAt: position?['recorded_at'] as String?,
            );
      if (!mounted) return;

      if (gpsWarning) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Delivery completed using your last known location. '
              'Enable GPS for more accurate proof of delivery.',
            ),
            backgroundColor: Colors.orange,
          ),
        );
      }

      await _showSuccessDialog(res);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      // The server wants a photo of the drop-off: open the camera and try
      // again with it, instead of a dead end the rider cannot act on.
      if (widget.isStreetPickup &&
          GiftDeliveryCode.classify(e, codeWasSent: false) ==
              GiftDeliveryCodeError.proofRequired) {
        setState(() {
          _submitting = false;
          _photoRequired = true;
          _proofPhoto = null;
        });
        if (await _takeProofPhoto() && mounted) {
          await _submitCompletion(unavailableReason: unavailableReason);
        }
        return;
      }
      // The order code was refused: reopen the entry with the reason, rather
      // than a red snackbar and a screen that looks ready to complete.
      if (_streetCode && !overriding) {
        final kind = GiftDeliveryCode.classify(e, codeWasSent: true);
        if (kind != null && kind != GiftDeliveryCodeError.proofRequired) {
          setState(() {
            _submitting = false;
            _otpVerified = false;
            switch (kind) {
              case GiftDeliveryCodeError.locked:
                _locked = true;
                _error = 'Too many wrong codes. Finish without the code '
                    '(photo and reason), or contact support.';
                break;
              case GiftDeliveryCodeError.invalid:
                _attemptsRemaining =
                    ((_attemptsRemaining ?? 5) - 1).clamp(0, 5).toInt();
                _error = 'That code is not correct. Ask the receiver to '
                    'check the SMS.';
                break;
              case GiftDeliveryCodeError.required:
              case GiftDeliveryCodeError.proofRequired:
                _error = 'No code was sent yet. Tap "Send code to receiver".';
                break;
            }
          });
          _clearOtpFields();
          return;
        }
      }
      final otpError =
          e is AppException ? DeliveryOtpError.fromException(e) : null;
      if (otpError != null) {
        if (otpError.attemptsRemaining != null) {
          _attemptsRemaining = otpError.attemptsRemaining;
        }
        if (otpError.isLockedOut || otpError.supportRequired) {
          setState(() {
            _locked = true;
            _supportRequired = true;
            _submitting = false;
          });
          _clearOtpFields();
          return;
        }
      }
      setState(() => _submitting = false);
      // A cancelled job makes the API reject completion (sometimes as a 500);
      // close the page instead of offering a retry that can never succeed.
      if (otpError == null && await _closeIfJobEnded()) return;
      if (!mounted) return;
      // Lost connection / timeout / 503 EXCHANGE_RATE_MISSING: completion is
      // idempotent on the API ("already completed"), so offer a safe retry.
      final retryable = DriverErrorMessages.isRetryable(e);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            DriverErrorMessages.message(e),
          ),
          backgroundColor: Colors.red,
          duration: Duration(seconds: retryable ? 8 : 4),
          action: retryable
              ? SnackBarAction(
                  label: 'common.retry'.tr(),
                  textColor: Colors.white,
                  onPressed: () {
                    if (mounted && !_submitting) _submitCompletion();
                  },
                )
              : null,
        ),
      );
    }
  }

  /// Camera only: a gallery pick is not proof of having been at the drop-off.
  /// False when the rider backs out or the camera fails.
  Future<bool> _takeProofPhoto() async {
    try {
      final picked = await ImagePicker().pickImage(
        source: ImageSource.camera,
        // Bounded on both sides: a proof photo, not a print.
        // Over ~1 MB the API's front nginx answered 413 and the
        // rider saw "Could not update the order".
        maxWidth: 1280,
        maxHeight: 1280,
        imageQuality: 70,
      );
      if (picked == null || !mounted) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Take a photo of where you left the order to complete this delivery.',
              ),
              backgroundColor: Colors.orange,
            ),
          );
        }
        return false;
      }
      final photo = await compressProofPhoto(File(picked.path));
      if (!mounted) return false;
      setState(() => _proofPhoto = photo);
      return true;
    } catch (_) {
      if (!mounted) return false;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not open the camera. Try again.'),
          backgroundColor: Colors.red,
        ),
      );
      return false;
    }
  }

  Widget _buildProofPhotoCard() {
    final photo = _proofPhoto;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: photo == null ? Colors.orange.shade300 : Colors.green.shade300,
        ),
      ),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: SizedBox(
              width: 56,
              height: 56,
              child: photo == null
                  ? ColoredBox(
                      color: Colors.orange.shade50,
                      child: Icon(
                        Icons.photo_camera_outlined,
                        color: Colors.orange.shade700,
                      ),
                    )
                  : Image.file(photo, fit: BoxFit.cover),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              photo == null
                  ? 'Photo of the drop-off required'
                  : 'Drop-off photo ready',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
          TextButton(
            onPressed: _submitting ? null : _takeProofPhoto,
            child: Text(photo == null ? 'Take photo' : 'Retake'),
          ),
        ],
      ),
    );
  }

  void _clearOtpFields() {
    for (final c in _otpControllers) {
      c.clear();
    }
  }

  /// Distance and duration as recorded, read back off the completion
  /// response. Falls back to what the card was showing if an older backend
  /// does not return them.
  List<Widget> _completedTripLines(Map<String, dynamic> res) {
    final delivery = JsonParse.toMap(res['delivery']) ??
        JsonParse.toMap(JsonParse.toMap(res['data'])?['delivery']);
    final distance = JsonParse.toDouble(delivery?['actual_distance']) ??
        _trip?.distanceKm ??
        _distance;
    final duration = JsonParse.toInt(delivery?['actual_duration']) ??
        _trip?.durationMinutes ??
        _duration;
    final source = delivery?['distance_source']?.toString() ?? _trip?.source;
    final measured = source == TripProgress.sourceGps;

    return [
      if (distance != null)
        Text(
          'Distance: ${AppCurrency.formatDecimal(distance)} km'
          '${measured ? '' : ' (estimated)'}',
        ),
      if (duration != null) Text('Duration: $duration min'),
    ];
  }

  Future<void> _showSuccessDialog(Map<String, dynamic> res) async {
    final serverFinalCost = _extractServerFinalCost(res);
    final serverPricing = _extractServerPricing(res);
    final earningBreakdown = _extractEarningBreakdown(res);

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.check_circle, color: Colors.green, size: 56),
        title: const Text('Delivery Completed'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              res['message']?.toString() ?? 'Delivery completed successfully.',
            ),
            const SizedBox(height: 12),
            // What the server recorded, not what this screen was showing: the
            // completion response carries the measured trip, and the courier
            // should close the job seeing the number their pay is based on.
            ..._completedTripLines(res),
            const SizedBox(height: 10),
            Text(
              serverFinalCost != null
                  ? 'Final amount: ${AppCurrency.format(serverFinalCost, currency: _paymentCurrency)}'
                  : 'Final amount: —',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            ..._earningBreakdownRows(earningBreakdown),
            if (serverPricing?.zone != null ||
                serverPricing?.routeBasis != null) ...[
              const SizedBox(height: 8),
              Text(
                [
                  if (serverPricing?.zone?.name != null)
                    '${serverPricing!.zone!.name}${serverPricing.zone!.version != null ? ' v${serverPricing.zone!.version}' : ''}',
                  if (serverPricing?.routeBasis != null)
                    serverPricing!.routeBasis,
                ].where((s) => s != null && s.toString().isNotEmpty).join(' · '),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  void _openSupport() {
    context.pushNamed(AppRouter.supportChat);
  }

  void _handleOtpPaste(String value) {
    final digits = value.replaceAll(RegExp(r'\D'), '');
    if (digits.isEmpty) return;
    _clearOtpFields();
    for (var i = 0; i < _digitLength && i < digits.length; i++) {
      _otpControllers[i].text = digits[i];
    }
    setState(() {});
    if (digits.length >= _digitLength) {
      FocusScope.of(context).unfocus();
    } else if (digits.length < _digitLength) {
      _otpFocusNodes[digits.length].requestFocus();
    }
  }

  static double? _asDouble(dynamic value) {
    if (value == null) return null;
    if (value is num) return value.toDouble();
    return double.tryParse(value.toString());
  }

  static int? _asInt(dynamic value) {
    if (value == null) return null;
    if (value is int) return value;
    if (value is num) return value.round();
    return int.tryParse(value.toString());
  }

  double? _extractServerFinalCost(Map<String, dynamic> res) {
    final delivery = res['delivery'];
    if (delivery is Map) {
      return _asDouble(delivery['final_cost']);
    }
    return _asDouble(res['final_cost']);
  }

  DeliveryPricing? _extractServerPricing(Map<String, dynamic> res) {
    final delivery = res['delivery'];
    if (delivery is Map) {
      return DeliveryPricing.fromDelivery(Map<String, dynamic>.from(delivery));
    }
    return null;
  }

  DeliveryEarningBreakdown? _extractEarningBreakdown(Map<String, dynamic> res) {
    final delivery = res['delivery'];
    if (delivery is Map) {
      return DeliveryEarningBreakdown.fromDelivery(
        Map<String, dynamic>.from(delivery),
      );
    }
    return null;
  }

  List<Widget> _earningBreakdownRows(DeliveryEarningBreakdown? breakdown) {
    if (breakdown == null) return const [];
    final rows = <Widget>[];
    if (breakdown.platformCommission != null) {
      rows.add(const SizedBox(height: 6));
      rows.add(Text(
        'Platform commission: ${AppCurrency.format(breakdown.platformCommission, currency: _paymentCurrency)}',
      ));
    }
    if (breakdown.driverNetEarning != null) {
      rows.add(Text(
        'Your earning: ${AppCurrency.format(breakdown.driverNetEarning, currency: _paymentCurrency)}',
        style: const TextStyle(fontWeight: FontWeight.w600),
      ));
    }
    return rows;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF5F5F5),
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.black),
          onPressed: _submitting ? null : () => Navigator.pop(context),
        ),
        title: const Text(
          'Complete Delivery',
          style: TextStyle(
            color: Colors.black,
            fontSize: 18,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      body: SafeArea(
        // Phase 11: a multi-stop parcel is completed stop by stop.
        child: _parcel?.isMultiStop == true
            ? ParcelStopsFlow(
                deliveryId: widget.deliveryId,
                initial: _parcel!,
                // The last stop turns the job "delivered" server side, so the
                // status check / push can close this page first. Whichever
                // close runs first wins; the other must not pop again.
                onFinished: () {
                  if (_closing || !mounted) return;
                  _closing = true;
                  _statusTimer?.cancel();
                  Navigator.pop(context, true);
                },
              )
            : _loading
            ? Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircularProgressIndicator(color: Colors.orange.shade700),
                    const SizedBox(height: 16),
                    Text(
                      'Loading trip details…',
                      style: TextStyle(fontSize: 15, color: Colors.grey.shade700),
                    ),
                  ],
                ),
              )
            : SingleChildScrollView(
                controller: _scrollController,
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_pickupLocation != null || _dropoffLocation != null)
                      _buildRouteCard(),
                    const SizedBox(height: 20),
                    _buildTripDetailsCard(),
                    if (_parcel != null) ...[
                      const SizedBox(height: 16),
                      ParcelExtrasCard(extras: _parcel!),
                    ],
                    if (widget.otpRequired) ...[
                      const SizedBox(height: 24),
                      _buildOtpSection(),
                    ],
                    if (_requiresDropOffPayment &&
                        (_otpVerified || _overriding)) ...[
                      const SizedBox(height: 20),
                      KeyedSubtree(
                        key: _paymentSectionKey,
                        child: DeliveryPaymentCollectionCard(
                          deliveryId: widget.deliveryId,
                          amount: _paymentAmount ?? _fare ?? 0,
                          currency: _paymentCurrency,
                          receiverPhone: _receiverPhone,
                          initialPaymentStatus: _paymentStatus,
                          cashFallbackAllowed: _cashFallbackAllowed,
                          onSettlementSynced: _loadEstimatesFromDetail,
                          onPaymentConfirmed: (confirmed) {
                            setState(() {
                              _paymentConfirmed = confirmed;
                            });
                          },
                        ),
                      ),
                    ],
                    if (_error != null) ...[
                      const SizedBox(height: 16),
                      _buildErrorBanner(_error!),
                    ],
                    const SizedBox(height: 24),
                    if (_locked && _supportRequired) ...[
                      SizedBox(
                        width: double.infinity,
                        height: 52,
                        child: OutlinedButton.icon(
                          onPressed: _openSupport,
                          icon: const Icon(Icons.support_agent),
                          label: const Text('Contact Support'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.deepOrange.shade800,
                            side: BorderSide(color: Colors.deepOrange.shade300),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (widget.otpRequired &&
                        !_otpVerified &&
                        !_locked &&
                        !_overriding) ...[
                      SizedBox(
                        width: double.infinity,
                        height: 52,
                        child: ElevatedButton(
                          onPressed: _verifyingOtp ? null : _verifyOtp,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.orange.shade700,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                            elevation: 0,
                          ),
                          child: _verifyingOtp
                              ? const SizedBox(
                                  width: 24,
                                  height: 24,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : Text(
                                  _streetCode ? 'Use this code' : 'Verify OTP',
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (_parcel != null) ...[
                      ParcelProofPhotoButton(
                        deliveryId: widget.deliveryId,
                        kind: 'delivery',
                        count: _parcel!.deliveryPhotos,
                        required: _parcel!.deliveryPhotoRequired,
                        onUploaded: (count) => setState(() {
                          _parcel = _parcel?.withDeliveryPhotos(count);
                        }),
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (widget.isStreetPickup &&
                        (_photoRequired || _proofPhoto != null)) ...[
                      _buildProofPhotoCard(),
                      const SizedBox(height: 12),
                    ],
                    SlideToConfirmButton(
                      enabled: _canComplete,
                      loading: _submitting,
                      label: _requiresDropOffPayment &&
                              (_otpVerified || _overriding) &&
                              !_paymentConfirmed
                          ? 'Slide after payment'
                          : 'Slide to complete delivery',
                      onConfirmed: _canComplete ? _submitCompletion : null,
                    ),
                    if (_parcel != null) ...[
                      const SizedBox(height: 8),
                      Center(
                        child: TextButton.icon(
                          onPressed: _submitting || _failing
                              ? null
                              : _couldNotDeliver,
                          icon: const Icon(Icons.assignment_return_outlined),
                          label: Text('parcel.could_not_deliver'.tr()),
                          style: TextButton.styleFrom(
                            foregroundColor: Colors.red.shade700,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
      ),
    );
  }

  Widget _buildRouteCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.04),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        children: [
          if (_pickupLocation != null)
            _buildRouteRow(
              Icons.radio_button_checked,
              Colors.green,
              'Pickup',
              _pickupLocation!,
            ),
          if (_pickupLocation != null && _dropoffLocation != null)
            Padding(
              padding: const EdgeInsets.only(left: 11),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Container(
                  width: 2,
                  height: 16,
                  color: Colors.grey.shade300,
                ),
              ),
            ),
          if (_dropoffLocation != null)
            _buildRouteRow(
              Icons.location_on,
              Colors.red,
              'Dropoff',
              _dropoffLocation!,
            ),
        ],
      ),
    );
  }

  Widget _buildTripDetailsCard() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.04),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Trip Details',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 16),
          ..._tripRows(),
          const SizedBox(height: 12),
          _buildReadOnlyRow(
            Icons.payments_outlined,
            'Customer delivery',
            _fare != null
                ? AppCurrency.format(_fare, currency: _paymentCurrency)
                : '—',
          ),
          ..._earningBreakdownRows(_earningBreakdown),
        ],
      ),
    );
  }

  Widget _buildOtpSection() {
    if (_overriding) {
      return Container(
        key: const ValueKey('street-pickup-override-banner'),
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Colors.orange.shade50,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: Colors.orange.shade200),
        ),
        child: Column(
          children: [
            Text(
              'Finishing without the code: $_overrideReason\n'
              'Collect payment if due, then slide.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.orange.shade900,
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
            ),
            TextButton(
              onPressed: _submitting ? null : _cancelOverride,
              child: const Text('Use the code instead'),
            ),
          ],
        ),
      );
    }
    if (_otpVerified) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Colors.green.shade50,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: Colors.green.shade200),
        ),
        child: Text(
          _streetCode
              ? 'Code entered - it is checked when you complete. '
                  'Collect payment if due, then slide.'
              : 'OTP verified. Proceed to payment collection if required.',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: Colors.green.shade900,
            fontSize: 13,
            fontWeight: FontWeight.w500,
          ),
        ),
      );
    }

    final lastIndex = _digitLength - 1;
    final otpEnabled = !_locked;
    return Column(
      children: [
        Icon(Icons.verified_user_outlined,
            size: 56, color: Colors.orange.shade700),
        const SizedBox(height: 16),
        const Text(
          'Customer verification code',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 8),
        Text(
          _streetCode
              ? 'Ask the receiver for the $_digitLength-digit code that was '
                  'texted to them. Only once you are at the drop-off.'
              : 'Ask the package recipient for the $_digitLength-digit code '
                  'after you have physically arrived at the drop-off location.',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 14,
            color: Colors.grey.shade600,
            height: 1.5,
          ),
        ),
        if (_attemptsRemaining != null && !_locked) ...[
          const SizedBox(height: 8),
          Text(
            '${_attemptsRemaining!} attempt${_attemptsRemaining == 1 ? '' : 's'} remaining',
            style: TextStyle(
              fontSize: 13,
              color: Colors.grey.shade700,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
        if (_locked) ...[
          const SizedBox(height: 8),
          Text(
            _streetCode
                ? 'Too many wrong codes. Send a new code, or finish '
                    'without the code.'
                : 'OTP attempts are locked. Contact support for assistance.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              color: Colors.red.shade700,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
        const SizedBox(height: 24),
        AutofillGroup(
          onDisposeAction: AutofillContextAction.cancel,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: List.generate(_digitLength, (i) {
              return Container(
                width: _digitLength > 4 ? 48 : 56,
                height: 56,
                margin: EdgeInsets.only(left: i == 0 ? 0 : 6),
                child: TextField(
                  controller: _otpControllers[i],
                  focusNode: _otpFocusNodes[i],
                  enabled: otpEnabled,
                  keyboardType: TextInputType.number,
                  textAlign: TextAlign.center,
                  maxLength: 1,
                  enableSuggestions: false,
                  autocorrect: false,
                  autofillHints: const <String>[],
                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.bold,
                  ),
                  decoration: InputDecoration(
                    counterText: '',
                    filled: true,
                    fillColor: _locked ? Colors.grey.shade100 : Colors.white,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(color: Colors.grey.shade300),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide:
                          BorderSide(color: Colors.orange.shade700, width: 2),
                    ),
                  ),
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  onChanged: (value) {
                    if (value.length > 1) {
                      _handleOtpPaste(value);
                      return;
                    }
                    if (value.isNotEmpty && i < lastIndex) {
                      _otpFocusNodes[i + 1].requestFocus();
                    }
                    if (value.isEmpty && i > 0) {
                      _otpFocusNodes[i - 1].requestFocus();
                    }
                    if (_otpValue.length == _digitLength) {
                      FocusScope.of(context).unfocus();
                    }
                  },
                ),
              );
            }),
          ),
        ),
        const SizedBox(height: 16),
        TextButton(
          onPressed: ((_locked && !_streetCode) ||
                  _resending ||
                  _resendCooldownSeconds > 0 ||
                  _submitting)
              ? null
              : _resendOtp,
          child: _resending
              ? SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.orange.shade700,
                  ),
                )
              : Text(
                  _resendCooldownSeconds > 0
                      ? 'Resend code in ${_resendCooldownSeconds}s'
                      : (_streetCode
                          ? 'Send code to receiver'
                          : 'Resend code to customer'),
                ),
        ),
        if (_streetCode)
          TextButton(
            key: const ValueKey('street-pickup-complete-without-code'),
            onPressed: _submitting ? null : _completeWithoutCode,
            child: const Text("Receiver can't give the code?"),
          ),
      ],
    );
  }

  Widget _buildErrorBanner(String message) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.red.shade50,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.red.shade200),
      ),
      child: Text(message, style: TextStyle(color: Colors.red.shade800)),
    );
  }

  /// Distance and time for the Trip Details card.
  ///
  /// Two cases. With a measured trip from the server, this shows what the
  /// courier actually drove and a clock that ticks - and says so, because a
  /// driver querying their pay needs to know whether the number came from
  /// their GPS or from the quote. Without one (older backend, or too few
  /// usable points to measure), it falls back to the estimate and labels it
  /// as an estimate instead of passing it off as the real thing, which is
  /// exactly what this screen used to do.
  List<Widget> _tripRows() {
    final trip = _trip;
    final measured = trip != null && trip.isMeasured;

    final distanceValue = measured
        ? '${AppCurrency.formatDecimal(trip!.distanceKm)} km'
        : (_distance != null
            ? '${AppCurrency.formatDecimal(_distance)} km'
            : '—');

    final String timeValue;
    if (trip?.startedAt != null) {
      timeValue = TripProgress.formatElapsed(trip!.elapsedSecondsAt(_now));
    } else if (trip != null) {
      timeValue = '${trip.durationMinutes} min';
    } else {
      timeValue = _duration != null ? '$_duration min' : '—';
    }

    return [
      _buildReadOnlyRow(
        Icons.straighten,
        measured ? 'Distance driven' : 'Distance (estimated)',
        distanceValue,
      ),
      const SizedBox(height: 12),
      _buildReadOnlyRow(
        Icons.schedule,
        trip?.startedAt != null ? 'Time since pickup' : 'Duration (estimated)',
        timeValue,
      ),
      if (measured && _distance != null) ...[
        const SizedBox(height: 6),
        Padding(
          // Lines up under the label, past the icon and its gap.
          padding: const EdgeInsets.only(left: 32),
          child: Text(
            'Quoted ${AppCurrency.formatDecimal(_distance)} km'
            '${_duration != null ? ' · $_duration min' : ''}',
            style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
          ),
        ),
      ],
    ];
  }

  Widget _buildReadOnlyRow(IconData icon, String label, String value) {
    return Row(
      children: [
        Icon(icon, size: 20, color: Colors.grey.shade600),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            label,
            style: TextStyle(fontSize: 14, color: Colors.grey.shade700),
          ),
        ),
        Text(
          value,
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
      ],
    );
  }

  Widget _buildRouteRow(
    IconData icon,
    Color color,
    String label,
    String location,
  ) {
    return Row(
      children: [
        Icon(icon, size: 20, color: color),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                  color: Colors.grey.shade500,
                  letterSpacing: 1,
                ),
              ),
              Text(
                location,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ],
    );
  }
}
