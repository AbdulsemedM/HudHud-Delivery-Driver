import 'dart:async';
import 'package:hudhud_delivery_driver/features/delivery/food_trip.dart';
import 'package:hudhud_delivery_driver/features/delivery/presentation/widgets/food_active_delivery_card.dart';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:hudhud_delivery_driver/features/calls/call_presenter.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:image_picker/image_picker.dart';
import 'package:latlong2/latlong.dart' as latlong;
import 'package:go_router/go_router.dart';
import 'package:hudhud_delivery_driver/core/utils/image_upload_utils.dart';
import 'package:hudhud_delivery_driver/core/utils/heading_marker_icon.dart';
import 'package:hudhud_delivery_driver/core/utils/vehicle_motion.dart';
import 'package:hudhud_delivery_driver/core/auth/application_status_gate.dart';
import 'package:hudhud_delivery_driver/core/constants/application_status.dart';
import 'package:hudhud_delivery_driver/core/di/service_locator.dart';
import 'package:hudhud_delivery_driver/core/models/available_driver_requests.dart';
import 'package:hudhud_delivery_driver/core/notifications/delivery_notification_deduper.dart';
import 'package:hudhud_delivery_driver/core/notifications/fcm_local_notification.dart';
import 'package:hudhud_delivery_driver/core/notifications/job_offer_alert_sound_service.dart';
import 'package:hudhud_delivery_driver/core/notifications/notification_events.dart';
import 'package:hudhud_delivery_driver/core/routes/app_router.dart';
import 'package:hudhud_delivery_driver/core/services/api_service.dart';
import 'package:hudhud_delivery_driver/core/services/directions_service.dart';
import 'package:hudhud_delivery_driver/core/services/driver_location_heartbeat.dart';
import 'package:hudhud_delivery_driver/core/services/location_service.dart';
import 'package:hudhud_delivery_driver/core/services/notification_service.dart';
import 'package:hudhud_delivery_driver/core/services/secure_storage_service.dart';
import 'package:hudhud_delivery_driver/core/utils/vehicle_display.dart';
import 'package:hudhud_delivery_driver/core/utils/app_currency.dart';
import 'package:hudhud_delivery_driver/core/models/parcel_extras.dart';
import 'package:hudhud_delivery_driver/core/utils/error_handler.dart';
import 'package:hudhud_delivery_driver/core/utils/json_parse.dart';
import 'package:hudhud_delivery_driver/core/utils/phone_launcher.dart';
import 'package:hudhud_delivery_driver/core/models/active_job.dart';
import 'package:hudhud_delivery_driver/core/models/branch_handoff.dart';
import 'package:hudhud_delivery_driver/core/models/delivery_otp.dart';
import 'package:hudhud_delivery_driver/core/models/delivery_pricing.dart';
import 'package:hudhud_delivery_driver/core/models/delivery_reference.dart';
import 'package:hudhud_delivery_driver/core/models/driver_navigation.dart';
import 'package:hudhud_delivery_driver/core/models/driver_heatmap.dart';
import 'package:hudhud_delivery_driver/core/models/driver_food_order.dart';
import 'package:hudhud_delivery_driver/core/models/driver_quest.dart';
import 'package:hudhud_delivery_driver/core/services/active_delivery_cache.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:hudhud_delivery_driver/features/delivery/presentation/pages/assigned_orders_page.dart';
import 'package:hudhud_delivery_driver/features/delivery/presentation/pages/available_food_orders_page.dart';
import 'package:hudhud_delivery_driver/features/delivery/presentation/pages/available_deliveries_screen.dart';
import 'package:hudhud_delivery_driver/features/delivery/presentation/pages/street_pickup_form_page.dart';
import 'package:hudhud_delivery_driver/features/delivery/presentation/pages/food_order_detail_page.dart';
import 'package:hudhud_delivery_driver/features/delivery/presentation/widgets/assigned_orders_banner.dart';
import 'package:hudhud_delivery_driver/features/delivery/presentation/widgets/branch_handoff_card.dart';
import 'package:hudhud_delivery_driver/features/delivery/presentation/widgets/parcel_courier_widgets.dart';
import 'package:hudhud_delivery_driver/features/delivery/presentation/widgets/slide_to_confirm_button.dart';
import 'package:hudhud_delivery_driver/features/delivery/presentation/widgets/dispatch_message_banner.dart';
import 'package:hudhud_delivery_driver/features/delivery/presentation/widgets/new_delivery_request_dialog.dart';
import 'package:hudhud_delivery_driver/features/finance/presentation/pages/driver_finance_hub_page.dart';
import 'package:hudhud_delivery_driver/features/delivery/presentation/pages/delivery_profile_page.dart';
import 'package:hudhud_delivery_driver/features/delivery/presentation/pages/delivery_completion_page.dart';
import 'package:hudhud_delivery_driver/features/notifications/presentation/widgets/notifications_bell_button.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:firebase_messaging/firebase_messaging.dart' show RemoteMessage;
import 'package:hudhud_delivery_driver/core/utils/driver_error_messages.dart';
import 'package:hudhud_delivery_driver/core/models/street_pickup.dart';
import 'package:hudhud_delivery_driver/core/models/trip_payment.dart';
import 'package:hudhud_delivery_driver/features/delivery/presentation/widgets/trip_payment_badge.dart';
import 'package:hudhud_delivery_driver/features/delivery/presentation/widgets/item_check_dialog.dart';
import 'package:hudhud_delivery_driver/features/delivery/presentation/widgets/street_pickup_cancel_sheet.dart';

class DeliveryHomePage extends StatefulWidget {
  const DeliveryHomePage({
    Key? key,
    this.initialDeliveryId,
    this.showCancelledMessage = false,
  }) : super(key: key);

  final int? initialDeliveryId;
  final bool showCancelledMessage;

  @override
  State<DeliveryHomePage> createState() => _DeliveryHomePageState();
}

class _DeliveryHomePageState extends State<DeliveryHomePage>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  bool _isOnline = false;
  bool _canWork = true;
  bool _isUpdatingAvailability = false;
  int _availableDeliveries = 0;
  String? _dispatchMessage;
  bool _locationAlwaysGranted = true;
  GoogleMapController? _googleMapController;
  final SecureStorageService _secureStorage = SecureStorageService();
  final LocationService _locationService = LocationService();
  final GlobalKey _mapChromeTopKey = GlobalKey();
  final GlobalKey _mapChromeBottomKey = GlobalKey();
  final latlong.Distance _mapDistance = const latlong.Distance();

  /// Food / gift orders assigned to this driver (GET /driver/orders/active).
  List<DriverFoodOrder> _assignedFoodOrders = const [];

  /// `id:leg` of the food order the route was last drawn for.
  String? _foodRouteKey;

  /// A food order runs on this map like a parcel (route + one step at a
  /// time in the bottom card) whenever no parcel is active. The one the
  /// rider last accepted or picked comes first, then one already picked up.
  DriverFoodOrder? get _activeFood {
    if (_hasActiveDelivery) return null;
    final live = _assignedFoodOrders
        .where((o) => o.canStart || o.canComplete)
        .toList(growable: false);
    if (live.isEmpty) return null;
    final focused = FoodTrip.focusedOrderId;
    for (final order in live) {
      if (order.id == focused) return order;
    }
    for (final order in live) {
      if (order.canComplete) return order;
    }
    return live.first;
  }

  /// A parcel or a food order is on the map.
  bool get _onTrip => _hasActiveDelivery || _activeFood != null;

  static LatLng? _foodPickupLatLng(DriverFoodOrder order) =>
      order.pickupLatitude != null && order.pickupLongitude != null
          ? LatLng(order.pickupLatitude!, order.pickupLongitude!)
          : null;

  static LatLng? _foodDropoffLatLng(DriverFoodOrder order) =>
      order.deliveryLatitude != null && order.deliveryLongitude != null
          ? LatLng(order.deliveryLatitude!, order.deliveryLongitude!)
          : null;

  String _userName = 'Courier';
  String _vehicleDisplay = '—';
  IconData _vehicleIcon = Icons.local_shipping;
  String _walletBalance = '0';
  String _walletCurrency = AppCurrency.code;
  String? _profilePictureUrl;
  latlong.LatLng? _userPosition;

  /// Walks the rider's own marker between position reads instead of
  /// teleporting it, and turns it to face the way they are riding. See
  /// VehicleMotion for why it is linear, when it snaps, and how it turns.
  late final VehicleMotion _selfMotion;

  bool _hasActiveDelivery = false;
  int? _activeDeliveryId;
  String _deliveryStatus = 'accepted';
  /// Street-pickup orders skip Arrive and go straight to Start.
  bool _isStreetPickup = false;
  String? _pickupAddress;
  String? _dropoffAddress;
  LatLng? _pickupLatLng;
  LatLng? _dropoffLatLng;
  List<LatLng> _routePoints = const [];
  int _routeRequestId = 0;
  bool _userMovedCamera = false;
  double _mapTopPadding = 96;
  double _mapBottomPadding = 220;
  DateTime? _lastRouteReloadAt;

  static const double _minMoveMetersForMarker = 5;

  /// Default camera (Addis Ababa) until the first GPS fix arrives.
  static const LatLng _defaultMapCenter = LatLng(9.0300, 38.7400);
  static const double _defaultMapZoom = 12;

  /// Beyond this straight-line distance the driver/target pair is treated as
  /// bogus (stale GPS, emulator, bad coordinates) and no straight connector
  /// is drawn or framed.
  static const double _maxStraightLineFallbackMeters = 100000;

  bool _isPlausibleStraightLine(LatLng from, LatLng to) {
    final meters = _mapDistance.as(
      latlong.LengthUnit.Meter,
      latlong.LatLng(from.latitude, from.longitude),
      latlong.LatLng(to.latitude, to.longitude),
    );
    return meters <= _maxStraightLineFallbackMeters;
  }

  static const double _minMoveMetersForRoute = 30;
  static const Duration _routeReloadMinInterval = Duration(seconds: 8);
  String? _customerName;
  int? _customerUserId;
  String? _activeOrderNumber;
  String? _packageDescription;
  String? _senderPhone;
  String? _receiverPhone;
  String? _paymentLabel;

  /// Cash-or-paid reminder on the trip card (see [TripPayment]).
  TripPayment _tripPayment = TripPayment.unknown;
  Map<String, dynamic>? _tripPaymentPayload;
  ParcelExtras? _tripPaymentExtras;
  int? _tripPaymentExtrasFor;
  double? _estimatedDistance;
  int? _estimatedDuration;
  double? _estimatedFare;
  DeliveryPricing? _pricing;
  bool _otpRequired = false;
  int _otpDigitLength = DeliveryOtp.defaultDigitLength;
  int? _otpAttemptsRemaining;
  bool _otpLocked = false;
  bool _otpSheetOpen = false;
  BranchHandoff? _branchHandoff;
  bool _isLoadingBranchHandoff = false;
  bool _isResendingHandoffSms = false;
  bool _handoffResendLimitReached = false;
  int _handoffResendSecondsRemaining = 0;
  Timer? _handoffResendCooldownTimer;
  final DeliveryNotificationDeduper _notificationDeduper =
      DeliveryNotificationDeduper();
  bool _isArrivingPickup = false;
  bool _isStartingDelivery = false;
  bool _isCancellingOrder = false;
  bool _isRestoringActiveDelivery = false;
  DriverNavigation? _serverNavigation;

  /// Deep-link id from the route. Used until the first time the active job is
  /// resolved or cleared — never as a permanent fallback, or a job cancelled
  /// on the portal would be resurrected on every poll.
  int? _pendingInitialDeliveryId;

  /// Set when this device itself accepts / creates a job. For a short window
  /// afterwards current-status and the profile can still lag behind, so an
  /// empty answer from them is not taken as "the job is gone".
  int? _justActivatedId;
  DateTime? _justActivatedAt;
  static const Duration _activationGrace = Duration(seconds: 90);
  bool _cancelNoticeShowing = false;

  /// Cancelled while the completion page was on top: show the dialog when
  /// that page closes rather than a snack the driver may never see.
  bool _pendingCancelNotice = false;

  static const Duration _activeRideCheckInterval = Duration(seconds: 30);
  static const Duration _unreadPollInterval = Duration(seconds: 45);
  static const Duration _availableRequestsInterval = Duration(seconds: 10);
  Timer? _activeRideCheckTimer;
  Timer? _unreadPollTimer;
  Timer? _availableRequestsTimer;

  /// Request ids already announced by the new-request pop-up. Static so a
  /// rebuilt home page does not announce them again this app session.
  static final Set<int> _announcedRequestIds = <int>{};
  bool _newRequestDialogOpen = false;
  int _chatUnreadCount = 0;
  bool _isForeground = true;
  /// Drawn from above, pointing north, so rotating it by the bearing points
  /// it along the road. See HeadingMarkerIcon.
  BitmapDescriptor? _selfIcon;

  // Phase 3 — demand heatmap overlay. Hidden unless the backend answers OK.
  static const Duration _heatmapPollInterval = Duration(seconds: 60);
  static const Color _hudhudOrange = Color(0xFFF55905);

  /// Remembered for the app session only (not persisted).
  static bool _demandOverlayOn = false;
  bool _heatmapAvailable = false;
  bool _heatmapDisabled = false;
  bool _isFetchingHeatmap = false;
  Timer? _heatmapPollTimer;
  Set<Polygon> _heatmapPolygons = const <Polygon>{};
  ModalRoute<dynamic>? _route;

  // Phase 3 — peak quest pill. Hidden unless the backend answers OK.
  static const Duration _questsPollInterval = Duration(minutes: 5);
  bool _questsDisabled = false;
  DriverQuest? _activeQuest;
  Timer? _questsPollTimer;
  DateTime? _lastQuestFetchAt;
  static const Duration _questsMinFetchGap = Duration(seconds: 20);

  @override
  void initState() {
    super.initState();
    // No onChanged: the map listens to it directly, so the moving marker
    // rebuilds the map each frame - not this whole page.
    _selfMotion = VehicleMotion(vsync: this);
    _pendingInitialDeliveryId = widget.initialDeliveryId;
    WidgetsBinding.instance.addObserver(this);
    _loadSelfMarker();
    _loadWorkPermission();
    _loadDriverProfile();
    _requestAndUseLocation();
    _refreshChatUnreadCount();
    _startUnreadPolling();
    unawaited(_initDemandHeatmap());
    unawaited(_refreshActiveQuest());
    _startQuestsPolling();
    unawaited(_refreshAssignedFoodOrders());
    FoodTrip.tick.addListener(_onFoodTripTick);
    getIt<NotificationService>().homeRefreshTick.addListener(_onPushRefresh);
    getIt<DriverLocationHeartbeat>().addListener(_onHeartbeat);
    // Always poll for active job recovery — must not depend on online toggle.
    _startActiveRideCheck();
    unawaited(_restoreActiveDeliveryFromCache());
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _checkActiveDeliveryAndSync();
    });
    if (widget.showCancelledMessage) {
      _pendingInitialDeliveryId = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _clearActiveDelivery();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('This delivery was cancelled.'),
            backgroundColor: Colors.orange,
          ),
        );
      });
    }
  }

  /// Instant first-paint restore from local cache / deep-link id.
  Future<void> _restoreActiveDeliveryFromCache() async {
    // Opened for a cancellation: the cached id is that dead job. The
    // current-status sync still restores any other live job.
    if (widget.showCancelledMessage) return;
    final deepLinkId = _pendingInitialDeliveryId;
    final cachedId = await getIt<ActiveDeliveryCache>().getDeliveryId();
    final id = deepLinkId ?? cachedId;
    if (id == null || !mounted) return;
    if (_hasActiveDelivery && _activeDeliveryId == id && !_isRestoringActiveDelivery) {
      return;
    }
    setState(() {
      _hasActiveDelivery = true;
      _activeDeliveryId = id;
      _isRestoringActiveDelivery = true;
    });
    _stopAvailableRequestsPoll();
    unawaited(
      getIt<DriverLocationHeartbeat>().setHighAccuracy(true),
    );
    // Parallel: current-status + detail for the restored id.
    unawaited(_checkActiveDeliveryAndSync());
  }

  Future<void> _loadSelfMarker() async {
    final icon = await HeadingMarkerIcon.load();
    if (!mounted) return;
    setState(() => _selfIcon = icon);
  }

  @override
  void dispose() {
    _selfMotion.dispose();
    WidgetsBinding.instance.removeObserver(this);
    getIt<NotificationService>().homeRefreshTick.removeListener(_onPushRefresh);
    FoodTrip.tick.removeListener(_onFoodTripTick);
    getIt<DriverLocationHeartbeat>().removeListener(_onHeartbeat);
    _activeRideCheckTimer?.cancel();
    _unreadPollTimer?.cancel();
    _availableRequestsTimer?.cancel();
    _handoffResendCooldownTimer?.cancel();
    _heatmapPollTimer?.cancel();
    _questsPollTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
  }

  /// False while another route covers this page (finance hub, chat, …).
  bool get _isPageVisible => _isForeground && (_route?.isCurrent ?? true);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _isForeground = true;
      _startUnreadPolling();
      _refreshChatUnreadCount();
      unawaited(_locationService.hasAlwaysPermission().then((granted) {
        if (mounted) setState(() => _locationAlwaysGranted = granted);
      }));
      if (_activeDeliveryId != null) {
        _loadDeliveryDetail(_activeDeliveryId!, silent: true);
      } else {
        _checkActiveDeliveryAndSync();
        unawaited(_refreshAvailableOrdersCount());
      }
      if (_heatmapAvailable) {
        _startHeatmapPolling(fetchNow: true);
      } else {
        unawaited(_initDemandHeatmap());
      }
      _startQuestsPolling();
      unawaited(_refreshActiveQuest());
      unawaited(_refreshAssignedFoodOrders());
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      _isForeground = false;
      _unreadPollTimer?.cancel();
      _unreadPollTimer = null;
      _stopHeatmapPolling();
      _questsPollTimer?.cancel();
      _questsPollTimer = null;
    }
  }

  // --- Phase 3: demand heatmap -------------------------------------------

  /// One probe so the "Demand" chip only appears when the backend supports
  /// it. Disabled / 404 / failure → nothing changes on screen.
  Future<void> _initDemandHeatmap() async {
    if (_heatmapAvailable || _heatmapDisabled) return;
    final result = await getIt<ApiService>().getDriverHeatmap();
    if (!mounted) return;
    if (result.isDisabled) _heatmapDisabled = true;
    if (!result.isOk) return;
    setState(() {
      _heatmapAvailable = true;
      if (_demandOverlayOn) {
        _heatmapPolygons = _buildHeatmapPolygons(result.data!);
      }
    });
    if (_demandOverlayOn) _startHeatmapPolling();
  }

  void _toggleDemandOverlay(bool on) {
    setState(() {
      _demandOverlayOn = on;
      if (!on) _heatmapPolygons = const <Polygon>{};
    });
    if (on) {
      _startHeatmapPolling(fetchNow: true);
    } else {
      _stopHeatmapPolling();
    }
  }

  void _startHeatmapPolling({bool fetchNow = false}) {
    _heatmapPollTimer?.cancel();
    _heatmapPollTimer = null;
    if (!_heatmapAvailable || !_demandOverlayOn || !_isForeground) return;
    if (fetchNow) unawaited(_refreshHeatmap());
    _heatmapPollTimer = Timer.periodic(_heatmapPollInterval, (_) {
      unawaited(_refreshHeatmap());
    });
  }

  void _stopHeatmapPolling() {
    _heatmapPollTimer?.cancel();
    _heatmapPollTimer = null;
  }

  Future<void> _refreshHeatmap() async {
    if (!mounted || !_demandOverlayOn || !_heatmapAvailable) return;
    if (!_isPageVisible || _isFetchingHeatmap) return;
    _isFetchingHeatmap = true;
    try {
      final result = await getIt<ApiService>().getDriverHeatmap();
      if (!mounted) return;
      if (result.isDisabled) {
        _stopHeatmapPolling();
        _heatmapDisabled = true;
        setState(() {
          _heatmapAvailable = false;
          _heatmapPolygons = const <Polygon>{};
        });
        return;
      }
      if (!result.isOk || !_demandOverlayOn) return;
      setState(() => _heatmapPolygons = _buildHeatmapPolygons(result.data!));
    } finally {
      _isFetchingHeatmap = false;
    }
  }

  Color? _heatmapColor(DemandLevel level) {
    switch (level) {
      case DemandLevel.low:
        return Colors.amber.shade400;
      case DemandLevel.medium:
        return Colors.orange.shade600;
      case DemandLevel.high:
        return _hudhudOrange;
      case DemandLevel.unknown:
        return null;
    }
  }

  double _heatmapFillAlpha(DemandLevel level) {
    switch (level) {
      case DemandLevel.low:
        return 0.16;
      case DemandLevel.medium:
        return 0.26;
      case DemandLevel.high:
        return 0.36;
      case DemandLevel.unknown:
        return 0;
    }
  }

  /// Square cells centred on each cell's lat/lng, sized by `cell_size_km`.
  Set<Polygon> _buildHeatmapPolygons(DriverHeatmap heatmap) {
    final halfKm = heatmap.cellSizeKm / 2;
    final polygons = <Polygon>{};
    var index = 0;
    for (final cell in heatmap.cells) {
      final color = _heatmapColor(cell.level);
      if (color == null) continue;
      final dLat = halfKm / 110.574;
      final cosLat = math.cos(cell.lat * math.pi / 180).abs();
      final dLng = halfKm / (111.320 * (cosLat < 0.01 ? 0.01 : cosLat));
      polygons.add(
        Polygon(
          polygonId: PolygonId('demand_${index++}'),
          points: <LatLng>[
            LatLng(cell.lat - dLat, cell.lng - dLng),
            LatLng(cell.lat - dLat, cell.lng + dLng),
            LatLng(cell.lat + dLat, cell.lng + dLng),
            LatLng(cell.lat + dLat, cell.lng - dLng),
          ],
          fillColor: color.withValues(alpha: _heatmapFillAlpha(cell.level)),
          strokeColor: color.withValues(alpha: 0.45),
          strokeWidth: 1,
          zIndex: -1,
          consumeTapEvents: false,
        ),
      );
    }
    return polygons;
  }

  // --- Phase 3: peak quest pill -------------------------------------------

  void _startQuestsPolling() {
    _questsPollTimer?.cancel();
    _questsPollTimer = null;
    if (_questsDisabled || !_isForeground) return;
    _questsPollTimer = Timer.periodic(_questsPollInterval, (_) {
      if (_isPageVisible) unawaited(_refreshActiveQuest());
    });
  }

  Future<void> _refreshActiveQuest({bool force = false}) async {
    if (_questsDisabled) return;
    final now = DateTime.now();
    final last = _lastQuestFetchAt;
    if (!force && last != null && now.difference(last) < _questsMinFetchGap) {
      return;
    }
    _lastQuestFetchAt = now;
    final result = await getIt<ApiService>().getDriverQuests();
    if (!mounted) return;
    if (result.isDisabled) {
      _questsDisabled = true;
      _questsPollTimer?.cancel();
      _questsPollTimer = null;
      if (_activeQuest != null) setState(() => _activeQuest = null);
      return;
    }
    if (!result.isOk) return;
    final active = result.data!.activeQuest;
    setState(() => _activeQuest = active);
  }

  /// Phase 6: food / gift orders use the DriverController lifecycle
  /// (start → complete with the recipient's delivery code), not
  /// /services/delivery. Failures keep whatever was shown.
  Future<void> _refreshAssignedFoodOrders() async {
    try {
      final orders = await getIt<ApiService>().getActiveFoodOrders();
      if (!mounted) return;
      setState(() => _assignedFoodOrders = orders);
      _syncFoodRoute();
    } catch (_) {}
  }

  void _onFoodTripTick() {
    if (!mounted) return;
    setState(() {});
    _syncFoodRoute();
    unawaited(_refreshAssignedFoodOrders());
  }

  /// Redraw the route when the food order on the map changes leg
  /// (restaurant -> customer) or another order takes its place.
  void _syncFoodRoute() {
    if (_hasActiveDelivery) return;
    final order = _activeFood;
    final key = order == null ? null : '${order.id}:${order.canStart}';
    if (key == _foodRouteKey) return;
    _foodRouteKey = key;
    setState(() => _routePoints = const []);
    if (order != null) unawaited(_loadActiveDrivingRoute(fitCamera: true));
  }

  void _onFoodOrderChanged(DriverFoodOrder updated) {
    if (!mounted) return;
    setState(() {
      _assignedFoodOrders = [
        for (final order in _assignedFoodOrders)
          order.id == updated.id ? updated : order,
      ];
    });
    _syncFoodRoute();
    unawaited(_refreshAssignedFoodOrders());
  }

  void _onFoodOrderFinished(int orderId) {
    if (!mounted) return;
    if (FoodTrip.focusedOrderId == orderId) FoodTrip.focusedOrderId = null;
    setState(() {
      _assignedFoodOrders = _assignedFoodOrders
          .where((order) => order.id != orderId)
          .toList(growable: false);
    });
    _syncFoodRoute();
    unawaited(_refreshAssignedFoodOrders());
    _refreshAvailableOrdersCount();
  }

  Future<void> _openOtherFoodOrders() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => AssignedOrdersPage(initialOrders: _assignedFoodOrders),
      ),
    );
    if (mounted) unawaited(_refreshAssignedFoodOrders());
  }

  Widget _buildFoodTripCard(DriverFoodOrder order) {
    return FoodActiveDeliveryCard(
      key: ValueKey('food-trip-${order.id}'),
      order: order,
      otherOrders: _assignedFoodOrders.length - 1,
      onOpenOthers: _openOtherFoodOrders,
      onChanged: _onFoodOrderChanged,
      onFinished: () => _onFoodOrderFinished(order.id),
      onRefresh: () => unawaited(_refreshAssignedFoodOrders()),
    );
  }

  Future<void> _openAssignedFoodOrders() async {
    final orders = _assignedFoodOrders;
    if (orders.isEmpty) return;
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => orders.length == 1
            ? FoodOrderDetailPage(order: orders.first)
            : AssignedOrdersPage(initialOrders: orders),
      ),
    );
    if (mounted) unawaited(_refreshAssignedFoodOrders());
  }

  Widget _buildAssignedOrdersBanner() {
    final orders = _assignedFoodOrders;
    DriverFoodOrder? gift;
    for (final order in orders) {
      if (order.isGift) {
        gift = order;
        break;
      }
    }
    final giftName = gift?.contactName;
    return AssignedOrdersBanner(
      title: 'gift.assigned_orders'
          .tr(namedArgs: {'count': '${orders.length}'}),
      subtitle: orders.length == 1 && giftName != null
          ? 'gift.deliver_to'.tr(namedArgs: {'name': giftName})
          : 'gift.assigned_orders_subtitle'.tr(),
      hasGift: gift != null,
      onTap: _openAssignedFoodOrders,
    );
  }

  Future<void> _openQuests() async {
    await context.pushNamed(AppRouter.deliveryQuests);
    if (mounted) unawaited(_refreshActiveQuest(force: true));
  }

  String _questPillLabel(DriverQuest quest) {
    final reward = quest.rewardLabel;
    final base = '${quest.title} ${quest.progressLabel}';
    return reward.isEmpty ? base : '$base \u00b7 $reward';
  }

  bool get _showPhase3Chips =>
      _heatmapAvailable || (_activeQuest != null && !_questsDisabled);

  Widget _buildPhase3Chips() {
    final quest = _questsDisabled ? null : _activeQuest;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Wrap(
        spacing: 8,
        runSpacing: 6,
        children: [
          if (_heatmapAvailable)
            FilterChip(
              label: Text('heatmap.demand'.tr()),
              avatar: Icon(
                Icons.local_fire_department,
                size: 18,
                color: _demandOverlayOn ? Colors.white : _hudhudOrange,
              ),
              selected: _demandOverlayOn,
              showCheckmark: false,
              onSelected: _toggleDemandOverlay,
              backgroundColor: Colors.white,
              selectedColor: _hudhudOrange,
              labelStyle: TextStyle(
                fontWeight: FontWeight.w600,
                color: _demandOverlayOn ? Colors.white : Colors.black87,
              ),
              elevation: 2,
              pressElevation: 3,
              side: BorderSide(
                color: _hudhudOrange.withValues(alpha: 0.5),
              ),
            ),
          if (quest != null)
            Material(
              elevation: 2,
              color: Colors.white,
              borderRadius: BorderRadius.circular(20),
              child: InkWell(
                onTap: _openQuests,
                borderRadius: BorderRadius.circular(20),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: _hudhudOrange.withValues(alpha: 0.6),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.emoji_events_outlined,
                        size: 18,
                        color: _hudhudOrange,
                      ),
                      const SizedBox(width: 6),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 220),
                        child: Text(
                          _questPillLabel(quest),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: Colors.black87,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  void _startUnreadPolling() {
    _unreadPollTimer?.cancel();
    if (!_isForeground) return;
    _unreadPollTimer = Timer.periodic(_unreadPollInterval, (_) {
      _refreshChatUnreadCount();
    });
  }

  Future<void> _refreshChatUnreadCount() async {
    try {
      final api = getIt<ApiService>();
      final count = await api.getDeliveryUnreadCount();
      if (mounted) setState(() => _chatUnreadCount = count);
    } catch (_) {}
  }

  void _openChatInbox() {
    context.pushNamed(AppRouter.deliveryConversations).then((_) {
      _refreshChatUnreadCount();
    });
  }

  Future<void> _loadWorkPermission() async {
    final status = await getIt<SecureStorageService>().getApplicationStatus();
    if (!mounted) return;
    setState(() => _canWork = status == null || ApplicationStatus.canWork(status));
  }

  void _openActiveDeliveryChat() {
    if (_activeDeliveryId == null) return;
    context.pushNamed(
      AppRouter.deliveryChat,
      pathParameters: {'deliveryId': _activeDeliveryId.toString()},
    ).then((_) {
      _refreshChatUnreadCount();
    });
  }

  void _stopWorkPolling() {
    _stopActiveRideCheck();
    _stopAvailableRequestsPoll();
    unawaited(getIt<DriverLocationHeartbeat>().stop());
  }

  void _onHeartbeat() {
    if (!mounted) return;
    final hb = getIt<DriverLocationHeartbeat>();
    final pos = hb.lastLatLng;
    if (pos == null) return;

    final prev = _userPosition;
    final movedMeters = prev == null
        ? double.infinity
        : _mapDistance.as(latlong.LengthUnit.Meter, prev, pos);
    if (movedMeters < _minMoveMetersForMarker) return;

    setState(() => _userPosition = pos);
    _driveSelfTo(pos.latitude, pos.longitude, heading: hb.lastHeading);

    if (!_onTrip || movedMeters < _minMoveMetersForRoute) return;
    final now = DateTime.now();
    final last = _lastRouteReloadAt;
    if (last != null && now.difference(last) < _routeReloadMinInterval) return;
    _lastRouteReloadAt = now;
    unawaited(_loadActiveDrivingRoute());
  }

  void _scheduleMapPaddingUpdate() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final topCtx = _mapChromeTopKey.currentContext;
      final bottomCtx = _mapChromeBottomKey.currentContext;
      final topH = topCtx?.size?.height ?? 0;
      final bottomH = bottomCtx?.size?.height ?? 0;
      final top = topH > 0 ? topH + 8 : _mapTopPadding;
      final bottom = bottomH > 0 ? bottomH + 8 : _mapBottomPadding;
      if ((top - _mapTopPadding).abs() < 1 &&
          (bottom - _mapBottomPadding).abs() < 1) {
        return;
      }
      setState(() {
        _mapTopPadding = top;
        _mapBottomPadding = bottom;
      });
    });
  }

  EdgeInsets get _mapUiPadding => EdgeInsets.only(
        top: _mapTopPadding,
        bottom: _mapBottomPadding,
      );

  Future<bool> _handleWorkForbidden(Object error) async {
    final blocked = await ApplicationStatusGate.handleForbidden(context, error);
    if (!blocked) return false;
    if (!mounted) return true;
    setState(() {
      _canWork = false;
      _isOnline = false;
      _isUpdatingAvailability = false;
    });
    _stopWorkPolling();
    return true;
  }

  bool get _callReceiver => _deliveryStatus == 'in_transit';

  /// A street pickup's only contact is the walk-up customer (the server
  /// used to put the rider's own phone in the pickup contact, so "Call"
  /// before the trip rang the rider). Prefer the customer in both phases.
  String? get _activeCallPhone {
    if (_isStreetPickup) {
      final customer = _receiverPhone;
      return customer != null && customer.isNotEmpty ? customer : _senderPhone;
    }
    return _callReceiver ? _receiverPhone : _senderPhone;
  }

  Future<void> _callActiveContact() async {
    final ok = await PhoneLauncher.call(_activeCallPhone);
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _callReceiver
                ? 'Receiver phone number is not available'
                : 'Sender phone number is not available',
          ),
        ),
      );
    }
  }

  void _onPushRefresh() {
    final push = getIt<NotificationService>().lastDeliveryPush.value;
    final pushDeliveryId = push?.deliveryId;
    final pushStatus = push?.status;
    if (pushDeliveryId != null && pushStatus != null) {
      _notificationDeduper.shouldApply(
        deliveryId: pushDeliveryId,
        status: pushStatus,
      );
    }

    if (pushDeliveryId != null &&
        NotificationEvents.isCancelledStatus(pushStatus) &&
        (_activeDeliveryId == null || _activeDeliveryId == pushDeliveryId)) {
      _clearActiveDelivery(cancelled: true);
      _loadDriverProfile();
      _refreshAvailableOrdersCount();
      _refreshChatUnreadCount();
      return;
    }

    _loadDriverProfile();
    _checkActiveDeliveryAndSync();
    _refreshAvailableOrdersCount();
    _refreshChatUnreadCount();
    unawaited(_refreshActiveQuest());
    unawaited(_refreshAssignedFoodOrders());
    // Only refresh the job on screen. A push about another delivery (a new
    // offer, an old order) must not replace or clear it — genuine new
    // assignments are picked up by the current-status sync above. Street
    // pickups are also left to that sync: delivery-detail 403s for them.
    final activeId = _activeDeliveryId;
    if (activeId != null &&
        !_isStreetPickup &&
        (pushDeliveryId == null || pushDeliveryId == activeId)) {
      _loadDeliveryDetail(activeId, silent: true);
    }
  }

  /// Drops the active job from the home UI.
  ///
  /// [cancelled] tells the driver the job was cancelled (portal / customer)
  /// with a dialog they cannot miss mid-ride, instead of a 4-second snack.
  void _clearActiveDelivery({String? snackMessage, bool cancelled = false}) {
    if (!mounted) return;
    final wasActive = _hasActiveDelivery;
    final cancelledRef = _activeOrderNumber ??
        (_activeDeliveryId != null ? '#$_activeDeliveryId' : null);
    _pendingInitialDeliveryId = null;
    _justActivatedId = null;
    _justActivatedAt = null;
    _handoffResendCooldownTimer?.cancel();
    _handoffResendCooldownTimer = null;
    getIt<ActiveDeliveryCache>().clear();
    unawaited(getIt<DriverLocationHeartbeat>().setHighAccuracy(false));
    setState(() {
      _hasActiveDelivery = false;
      _activeDeliveryId = null;
      _isRestoringActiveDelivery = false;
      _deliveryStatus = 'accepted';
      _isStreetPickup = false;
      _pickupAddress = null;
      _dropoffAddress = null;
      _pickupLatLng = null;
      _dropoffLatLng = null;
      _routePoints = const [];
      _serverNavigation = null;
      _customerName = null;
      _customerUserId = null;
      _activeOrderNumber = null;
      _packageDescription = null;
      _senderPhone = null;
      _receiverPhone = null;
      _paymentLabel = null;
      _tripPayment = TripPayment.unknown;
      _tripPaymentPayload = null;
      _tripPaymentExtras = null;
      _tripPaymentExtrasFor = null;
      _estimatedDistance = null;
      _estimatedDuration = null;
      _estimatedFare = null;
      _pricing = null;
      _otpRequired = false;
      _otpDigitLength = DeliveryOtp.defaultDigitLength;
      _otpAttemptsRemaining = null;
      _otpLocked = false;
      _branchHandoff = null;
      _isLoadingBranchHandoff = false;
      _isResendingHandoffSms = false;
      _handoffResendLimitReached = false;
      _handoffResendSecondsRemaining = 0;
      _userMovedCamera = false;
      _lastRouteReloadAt = null;
    });
    if (cancelled) {
      if (wasActive) _showCancelledNotice(cancelledRef);
    } else if (snackMessage != null && snackMessage.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(snackMessage), backgroundColor: Colors.orange.shade800),
      );
    }
    if (_isOnline && _canWork) {
      _startAvailableRequestsPoll();
    }
  }

  void _showCancelledNotice(String? reference) {
    if (!mounted || _cancelNoticeShowing) return;
    // The completion page closes itself on a cancellation; the dialog
    // follows as soon as it has (see [_openCompletionPage]).
    if (_otpSheetOpen) {
      _pendingCancelNotice = true;
      return;
    }
    // Another screen (chat…) is on top: leave a snack.
    if (_route?.isCurrent == false) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('This delivery was cancelled.'),
          backgroundColor: Colors.orange.shade800,
        ),
      );
      return;
    }
    _cancelNoticeShowing = true;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: Icon(Icons.cancel_outlined, color: Colors.orange.shade800, size: 48),
        title: const Text('Delivery cancelled'),
        content: Text(
          reference != null
              ? 'Delivery $reference was cancelled. You do not need to '
                  'continue with it.'
              : 'Your current delivery was cancelled. You do not need to '
                  'continue with it.',
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('OK'),
          ),
        ],
      ),
    ).whenComplete(() => _cancelNoticeShowing = false);
  }

  /// Remembers that this device just accepted / created [deliveryId].
  void _markJustActivated(int deliveryId) {
    _justActivatedId = deliveryId;
    _justActivatedAt = DateTime.now();
  }

  bool _inActivationGrace(int deliveryId) {
    final at = _justActivatedAt;
    return _justActivatedId == deliveryId &&
        at != null &&
        DateTime.now().difference(at) < _activationGrace;
  }

  /// A 410 whose body says `reason: cancelled` is final — no need to ask
  /// current-status or the profile before dropping the job.
  static bool _isCancelledGone(Object error) {
    if (error is! GoneException) return false;
    final details = error.details;
    final reason =
        details is Map ? details['reason']?.toString().toLowerCase() ?? '' : '';
    return reason.contains('cancel');
  }

  static bool _isCancelledDeliveryMap(Map<String, dynamic> delivery) {
    final status = delivery['status']?.toString().toLowerCase().trim() ?? '';
    final current =
        delivery['current_status']?.toString().toLowerCase().trim() ?? '';
    final raw = status.isNotEmpty ? status : current;
    return raw == 'cancelled' || raw == 'canceled' || raw.contains('cancel');
  }

  /// Asks the server whether [deliveryId] is still this driver's job.
  ///
  /// The local cache is NOT evidence: it is rewritten on every successful
  /// load, so trusting it meant a job cancelled on the portal (detail → 410 /
  /// 403 / 404, current-status → empty) could never be cleared. Only the
  /// short window right after this device accepted the job is trusted.
  /// Network errors keep the job (a flaky connection must not drop it).
  Future<bool> _confirmActiveDeliveryStillValid(int deliveryId) async {
    try {
      final api = getIt<ApiService>();
      final status = await api.getDriverCurrentStatus();
      if (status.deliveryId == deliveryId) {
        final stub = status.delivery ?? status.packageOrder;
        if (stub != null && _isCancelledDeliveryMap(stub)) return false;
        return true;
      }
      if (_inActivationGrace(deliveryId)) return true;
      final profile = await api.getDriverProfile();
      return ActiveJob.deliveryIdFromProfile(profile) == deliveryId;
    } catch (_) {
      return true;
    }
  }

  Future<void> _syncRestoredDeliveryDetail(int deliveryId) async {
    final ok = await _loadDeliveryDetail(deliveryId, silent: true);
    if (!mounted) return;
    if (ok) {
      setState(() => _isRestoringActiveDelivery = false);
      return;
    }
    // [_loadDeliveryDetail] may already have dropped the job (410 cancelled).
    if (_activeDeliveryId != deliveryId) return;
    // Street-pickup orders are not always on /services/delivery/{id}.
    if (await _tryApplyActiveOrder(deliveryId)) {
      if (mounted) setState(() => _isRestoringActiveDelivery = false);
      return;
    }
    if (!mounted || _activeDeliveryId != deliveryId) return;
    // A food / gift order id that reached the parcel card (an older
    // current-status, or this phone's cache): move it to its own screen
    // instead of reporting it cancelled. It is still the rider's job.
    if (await _handOffFoodOrder(deliveryId)) return;
    if (!mounted || _activeDeliveryId != deliveryId) return;
    if (!await _confirmActiveDeliveryStillValid(deliveryId)) {
      if (mounted && _activeDeliveryId == deliveryId) {
        _clearActiveDelivery(cancelled: true);
      }
    } else if (mounted) {
      setState(() => _isRestoringActiveDelivery = false);
    }
  }

  /// Loads GET /driver/orders/active and applies the order with [preferId],
  /// or a street-pickup order. Never any other order: food / gift orders
  /// live on the same endpoint but have their own screens and lifecycle,
  /// and must not be shown as a parcel delivery.
  Future<bool> _tryApplyActiveOrder([int? preferId]) async {
    try {
      final orders = await getIt<ApiService>().getActiveDriverOrders();
      if (!mounted || orders.isEmpty) return false;
      Map<String, dynamic>? match;
      for (final o in orders) {
        // Street pickups only, even for [preferId]. Matching any order by id
        // put a restaurant order (ORD-HHD-09264648) on the parcel card, whose
        // Arrive at Pickup then called /services/delivery/{order id} and got
        // another rider's parcel: "You are not authorized to view this
        // delivery."
        if (!_isStreetPickupDelivery(o)) continue;
        final id = _asInt(o['id']);
        if (preferId != null && id == preferId) {
          match = o;
          break;
        }
        match ??= o;
      }
      if (match == null) return false;
      final id = _asInt(match['id']);
      if (id == null) return false;
      return _applyDeliveryPayload(id, match);
    } catch (_) {
      return false;
    }
  }

  /// When [id] is one of this rider's food / gift orders, takes it off the
  /// parcel card and opens it on the food order screen, which uses the
  /// /driver/orders lifecycle (start → complete with the delivery code).
  /// Returns false when it is not, or when the check itself failed.
  Future<bool> _handOffFoodOrder(int id) async {
    try {
      final orders = await getIt<ApiService>().getActiveDriverOrders();
      if (!mounted) return false;
      final isFoodOrder = orders.any(
        (o) => _asInt(o['id']) == id && !_isStreetPickupDelivery(o),
      );
      if (!isFoodOrder) return false;
      _clearActiveDelivery();
      await _refreshAssignedFoodOrders();
      if (mounted) await _openAssignedFoodOrders();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Maps API delivery status to UI phases.
  /// Prefers machine `status` over display `current_status` labels.
  /// Returns `completed` when the trip is finished so callers can clear state.
  /// OTP verification is handled on [DeliveryCompletionPage] after the driver
  /// taps Complete Delivery — it does not change the home-screen phase.
  static bool _isStreetPickupDelivery(Map<String, dynamic> delivery) {
    if (delivery['is_street_pickup'] == true) return true;
    final reason = delivery['reason_code']?.toString().toLowerCase().trim();
    if (reason == 'street_pickup') return true;
    final serviceType = delivery['service_type']?.toString().toLowerCase().trim();
    return serviceType == 'street_pickup';
  }

  /// Street-pickup create returns a flat order; detail API may nest pickup/dropoff.
  static Map<String, dynamic> _normalizeDeliveryPayload(
    Map<String, dynamic> raw,
  ) {
    final delivery = Map<String, dynamic>.from(raw);
    if (delivery['pickup'] is! Map) {
      delivery['pickup'] = {
        'address': delivery['pickup_location'] ?? delivery['pickup_address'],
        'latitude': delivery['pickup_latitude'],
        'longitude': delivery['pickup_longitude'],
      };
    }
    if (delivery['dropoff'] is! Map) {
      delivery['dropoff'] = {
        'address': delivery['delivery_location'] ??
            delivery['delivery_address'] ??
            delivery['dropoff_location'],
        'latitude':
            delivery['delivery_latitude'] ?? delivery['dropoff_latitude'],
        'longitude':
            delivery['delivery_longitude'] ?? delivery['dropoff_longitude'],
      };
    }
    delivery['estimated_distance'] ??= delivery['distance_km'];
    delivery['estimated_duration'] ??= delivery['estimated_duration_minutes'];
    if (delivery['estimated_cost'] == null) {
      delivery['estimated_cost'] =
          delivery['total_amount'] ?? delivery['delivery_fee'];
    }
    return delivery;
  }

  String _mapDeliveryStatus(Map<String, dynamic> delivery) {
    if (delivery['completed_at'] != null) {
      return 'completed';
    }

    final status = delivery['status']?.toString().toLowerCase().trim() ?? '';
    final current = delivery['current_status']?.toString().toLowerCase().trim() ?? '';
    // Prefer machine status; only fall back to current_status if status is empty.
    final raw = status.isNotEmpty ? status : current;

    if (raw == 'delivered' || raw == 'completed' || raw == 'complete') {
      return 'completed';
    }
    if (raw == 'cancelled' || raw == 'canceled' || raw.contains('cancel')) {
      return 'cancelled';
    }

    // started_at is authoritative once the trip has begun (API may leave
    // status as at_pickup after start while still setting started_at).
    if (delivery['started_at'] != null) {
      return 'in_transit';
    }

    if (raw == 'in_transit' ||
        raw == 'picked_up' ||
        raw == 'out_for_delivery' ||
        raw == 'started' ||
        raw == 'en_route_dropoff' ||
        raw == 'at_dropoff' ||
        raw.contains('transit')) {
      return 'in_transit';
    }
    if (raw == 'arrived_pickup' ||
        raw == 'at_pickup' ||
        raw == 'pickup_arrived') {
      return 'arrived_pickup';
    }

    // pickup_assigned, en_route_pickup, accepted, assigned, pending, etc.
    return 'accepted';
  }

  static int? _asInt(dynamic value) {
    if (value == null) return null;
    if (value is int) return value;
    if (value is num) return value.round();
    return int.tryParse(value.toString());
  }

  static double? _asDouble(dynamic value) {
    if (value == null) return null;
    if (value is num) return value.toDouble();
    return double.tryParse(value.toString());
  }

  static String? _contactPhone(
    Map<String, dynamic> delivery, {
    required String nestedKey,
    required String flatKey,
  }) {
    final nested = delivery[nestedKey];
    if (nested is Map && nested['contact_phone'] != null) {
      final phone = nested['contact_phone'].toString();
      if (phone.isNotEmpty) return phone;
    }
    final flat = delivery[flatKey]?.toString();
    if (flat != null && flat.isNotEmpty) return flat;
    return null;
  }

  static LatLng? _extractLatLng(
    Map<String, dynamic> source, {
    required String nestedKey,
    required List<String> flatLatKeys,
    required List<String> flatLngKeys,
  }) {
    final nested = source[nestedKey];
    if (nested is Map) {
      final lat = _asDouble(nested['latitude'] ?? nested['lat']);
      final lng = _asDouble(
        nested['longitude'] ?? nested['lng'] ?? nested['lon'],
      );
      if (lat != null && lng != null) return LatLng(lat, lng);
    }

    double? lat;
    double? lng;
    for (final key in flatLatKeys) {
      lat ??= _asDouble(source[key]);
    }
    for (final key in flatLngKeys) {
      lng ??= _asDouble(source[key]);
    }
    if (lat != null && lng != null) return LatLng(lat, lng);
    return null;
  }

  LatLng? get _routeTargetLatLng {
    if (!_hasActiveDelivery) {
      final food = _activeFood;
      if (food == null) return null;
      return food.canStart ? _foodPickupLatLng(food) : _foodDropoffLatLng(food);
    }
    final nav = _serverNavigation;
    if (nav != null && nav.latitude != null && nav.longitude != null) {
      return LatLng(nav.latitude!, nav.longitude!);
    }
    // Until arrive-at-pickup: navigate to pickup. After that: dropoff.
    if (nav?.isToDropoff == true) return _dropoffLatLng;
    if (nav?.isToPickup == true) return _pickupLatLng;
    if (_deliveryStatus == 'accepted') return _pickupLatLng;
    return _dropoffLatLng;
  }

  Future<void> _openServerNavigation() async {
    final uri = _serverNavigation?.externalMapsUri;
    if (uri == null) {
      final target = _routeTargetLatLng;
      if (target == null) return;
      final fallback = Uri.parse(
        'https://www.google.com/maps/dir/?api=1&destination=${target.latitude},${target.longitude}',
      );
      await launchUrl(fallback, mode: LaunchMode.externalApplication);
      return;
    }
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  void _applyNavigationFromPayload(dynamic payload) {
    final nav = DriverNavigation.fromPayload(payload);
    if (nav == null) return;
    _serverNavigation = nav;
    if (nav.latitude != null && nav.longitude != null) {
      if (nav.isToPickup) {
        _pickupLatLng = LatLng(nav.latitude!, nav.longitude!);
        if (nav.address != null && nav.address!.isNotEmpty) {
          _pickupAddress = nav.address;
        }
      } else if (nav.isToDropoff) {
        _dropoffLatLng = LatLng(nav.latitude!, nav.longitude!);
        if (nav.address != null && nav.address!.isNotEmpty) {
          _dropoffAddress = nav.address;
        }
      }
    }
  }

  /// Hand a new position read to the rider's own marker.
  ///
  /// Reduced motion is honoured here rather than inside VehicleMotion,
  /// because MediaQuery belongs to the widget. A rider who has asked their
  /// phone to stop animating still gets a correct position: on a map the
  /// position is the content, and the motion only ever existed to make the
  /// gaps between reads legible.
  void _driveSelfTo(double latitude, double longitude, {double? heading}) {
    final reduced = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    // VehicleMotion belongs to no map package - this app has both
    // google_maps_flutter's LatLng and latlong2's in scope under the same
    // name - so the conversion is explicit and happens here.
    // No interval: reads come from a GPS stream, irregularly, so
    // VehicleMotion measures the cadence from the reads themselves.
    _selfMotion.moveTo(
      MotionPoint(latitude, longitude),
      heading: heading,
      animate: !reduced,
    );
  }

  Set<Marker> get _mapMarkers {
    final markers = <Marker>{};
    if (_userPosition != null) {
      // The ANIMATED position, not the last one read: between reads those
      // differ, and that difference is the whole point.
      final animated = _selfMotion.position;
      final at = animated != null
          ? LatLng(animated.latitude, animated.longitude)
          : LatLng(_userPosition!.latitude, _userPosition!.longitude);
      markers.add(
        Marker(
          markerId: const MarkerId('user'),
          position: at,
          // Faces the way the rider is moving: a top-down arrow, turned about
          // its centre, flat so it stays on the road if the map rotates.
          rotation: _selfMotion.bearing,
          flat: true,
          zIndexInt: 3,
          icon: _selfIcon ??
              BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueOrange),
          anchor: const Offset(0.5, 0.5),
          infoWindow: const InfoWindow(title: 'You'),
        ),
      );
    }
    if (!_hasActiveDelivery) {
      final food = _activeFood;
      if (food == null) return markers;
      // Restaurant until pickup, the customer all along: the whole trip.
      final restaurant = food.canStart ? _foodPickupLatLng(food) : null;
      final customer = _foodDropoffLatLng(food);
      if (restaurant != null) {
        markers.add(
          Marker(
            markerId: const MarkerId('pickup'),
            position: restaurant,
            icon: BitmapDescriptor.defaultMarkerWithHue(
                BitmapDescriptor.hueGreen),
            infoWindow: InfoWindow(
              title: food.vendorName ?? 'Store',
              snippet: food.pickupAddress,
            ),
          ),
        );
      }
      if (customer != null) {
        markers.add(
          Marker(
            markerId: const MarkerId('dropoff'),
            position: customer,
            icon:
                BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueRed),
            infoWindow: InfoWindow(
              title: food.contactName ?? 'Customer',
              snippet: food.deliveryAddress,
            ),
          ),
        );
      }
      return markers;
    }

    if (_deliveryStatus == 'accepted') {
      if (_pickupLatLng != null) {
        markers.add(
          Marker(
            markerId: const MarkerId('pickup'),
            position: _pickupLatLng!,
            icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueGreen),
            infoWindow: InfoWindow(
              title: 'Pickup',
              snippet: _pickupAddress,
            ),
          ),
        );
      }
    } else if (_dropoffLatLng != null) {
      markers.add(
        Marker(
          markerId: const MarkerId('dropoff'),
          position: _dropoffLatLng!,
          icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueRed),
          infoWindow: InfoWindow(
            title: 'Dropoff',
            snippet: _dropoffAddress,
          ),
        ),
      );
    }
    return markers;
  }

  Set<Polyline> get _mapPolylines {
    if (!_onTrip || _userPosition == null) return {};
    final target = _routeTargetLatLng;
    if (target == null) return {};
    final List<LatLng> points;
    if (_routePoints.length >= 2) {
      points = _routePoints;
    } else {
      final driver = LatLng(_userPosition!.latitude, _userPosition!.longitude);
      // Skip the straight connector when the points are implausibly far apart.
      if (!_isPlausibleStraightLine(driver, target)) return {};
      points = <LatLng>[driver, target];
    }
    return {
      Polyline(
        polylineId: const PolylineId('active_route'),
        points: points,
        color: Colors.orange.shade700,
        width: 5,
        geodesic: false,
        startCap: Cap.roundCap,
        endCap: Cap.roundCap,
        jointType: JointType.round,
      ),
    };
  }

  Future<void> _loadActiveDrivingRoute({bool fitCamera = false}) async {
    if (!_onTrip || _userPosition == null) return;
    final target = _routeTargetLatLng;
    if (target == null) return;

    final origin = LatLng(_userPosition!.latitude, _userPosition!.longitude);
    final requestId = ++_routeRequestId;
    try {
      final points = await DirectionsService().getDrivingRoute(
        origin: origin,
        destination: target,
      );
      if (!mounted || requestId != _routeRequestId) return;
      setState(() => _routePoints = points);
      if (fitCamera) _fitRouteCamera();
    } catch (_) {
      if (!mounted || requestId != _routeRequestId) return;
      // Fall back to a straight segment so the map still shows a connector,
      // unless the distance is implausible (likely bogus GPS).
      setState(() {
        _routePoints = _isPlausibleStraightLine(origin, target)
            ? <LatLng>[origin, target]
            : const <LatLng>[];
      });
      if (fitCamera) _fitRouteCamera();
    }
  }

  void _fitRouteCamera({bool force = true}) {
    final controller = _googleMapController;
    if (controller == null) return;
    if (!force && _userMovedCamera) return;
    _userMovedCamera = false;

    if (_routePoints.length >= 2) {
      var minLat = _routePoints.first.latitude;
      var maxLat = _routePoints.first.latitude;
      var minLng = _routePoints.first.longitude;
      var maxLng = _routePoints.first.longitude;
      for (final p in _routePoints) {
        if (p.latitude < minLat) minLat = p.latitude;
        if (p.latitude > maxLat) maxLat = p.latitude;
        if (p.longitude < minLng) minLng = p.longitude;
        if (p.longitude > maxLng) maxLng = p.longitude;
      }
      controller.animateCamera(
        CameraUpdate.newLatLngBounds(
          LatLngBounds(
            southwest: LatLng(minLat, minLng),
            northeast: LatLng(maxLat, maxLng),
          ),
          72,
        ),
      );
      return;
    }

    if (_userPosition == null) return;
    final target = _routeTargetLatLng;
    if (target == null) {
      controller.animateCamera(
        CameraUpdate.newLatLngZoom(
          LatLng(_userPosition!.latitude, _userPosition!.longitude),
          14,
        ),
      );
      return;
    }

    final driver = LatLng(_userPosition!.latitude, _userPosition!.longitude);
    if (!_isPlausibleStraightLine(driver, target)) {
      // Do not zoom out to a continent-sized box; keep focus on the driver.
      controller.animateCamera(CameraUpdate.newLatLngZoom(driver, 14));
      return;
    }
    final bounds = LatLngBounds(
      southwest: LatLng(
        driver.latitude < target.latitude ? driver.latitude : target.latitude,
        driver.longitude < target.longitude ? driver.longitude : target.longitude,
      ),
      northeast: LatLng(
        driver.latitude > target.latitude ? driver.latitude : target.latitude,
        driver.longitude > target.longitude ? driver.longitude : target.longitude,
      ),
    );
    controller.animateCamera(CameraUpdate.newLatLngBounds(bounds, 72));
  }

  /// Applies a delivery/order payload to the active-job home UI.
  bool _applyDeliveryPayload(int deliveryId, Map<String, dynamic> raw) {
    final delivery = _normalizeDeliveryPayload(raw);
    final pickup = delivery['pickup'];
    final dropoff = delivery['dropoff'];
    final customer = delivery['customer'];
    final payment = delivery['payment'];
    String? pickupAddress;
    String? dropoffAddress;
    if (pickup is Map) {
      pickupAddress = pickup['address']?.toString();
    }
    if (dropoff is Map) {
      dropoffAddress = dropoff['address']?.toString();
    }
    pickupAddress ??= delivery['pickup_location']?.toString();
    dropoffAddress ??= delivery['delivery_location']?.toString() ??
        delivery['delivery_address']?.toString() ??
        delivery['dropoff_location']?.toString();
    final pickupLatLng = _extractLatLng(
      delivery,
      nestedKey: 'pickup',
      flatLatKeys: const [
        'pickup_latitude',
        'pickup_lat',
        'pickupLatitude',
      ],
      flatLngKeys: const [
        'pickup_longitude',
        'pickup_lng',
        'pickup_lon',
        'pickupLongitude',
      ],
    );
    final dropoffLatLng = _extractLatLng(
      delivery,
      nestedKey: 'dropoff',
      flatLatKeys: const [
        'dropoff_latitude',
        'dropoff_lat',
        'dropoffLatitude',
        'delivery_latitude',
      ],
      flatLngKeys: const [
        'dropoff_longitude',
        'dropoff_lng',
        'dropoff_lon',
        'dropoffLongitude',
        'delivery_longitude',
      ],
    );
    String? customerName;
    String? customerPhone;
    // The customer's USER id, which is what /calls/initiate wants.
    // PackageDelivery.user_id is a foreign key to users and the `customer`
    // relation is a User, so this is the right id. Anything else produces
    // NO_ACTIVE_JOB and no explanation.
    int? customerUserId;
    if (customer is Map) {
      customerName = customer['name']?.toString();
      customerPhone = customer['phone']?.toString() ??
          customer['contact_phone']?.toString();
      final rawId = customer['id'] ?? customer['user_id'];
      final parsed = rawId is int ? rawId : int.tryParse('${rawId ?? ''}');
      if (parsed != null && parsed > 0) customerUserId = parsed;
    }
    final senderPhone = _contactPhone(
      delivery,
      nestedKey: 'pickup',
      flatKey: 'sender_phone',
    );
    var receiverPhone = _contactPhone(
      delivery,
      nestedKey: 'dropoff',
      flatKey: 'receiver_phone',
    );
    receiverPhone ??= customerPhone;
    String? paymentLabel;
    if (payment is Map) {
      final method = payment['method']?.toString() ?? '';
      final amount = payment['amount']?.toString() ?? '';
      final currency = AppCurrency.resolve(payment['currency']?.toString());
      paymentLabel = [
        if (method.isNotEmpty) method,
        if (amount.isNotEmpty) AppCurrency.format(amount, currency: currency),
      ].where((s) => s.isNotEmpty).join(' · ');
    } else {
      final method = delivery['payment_method']?.toString() ?? '';
      final amount = delivery['total_amount']?.toString() ??
          delivery['delivery_fee']?.toString() ??
          '';
      final currency = AppCurrency.resolve(delivery['currency']?.toString());
      paymentLabel = [
        if (method.isNotEmpty) method.replaceAll('_', ' '),
        if (amount.isNotEmpty) AppCurrency.format(amount, currency: currency),
      ].where((s) => s.isNotEmpty).join(' · ');
    }
    // Street pickup: say what the rider has to do about the money before the
    // trip starts (tester report). Payment is taken at the drop-off, like any
    // parcel, so this reads "Collect … at drop-off" until it is paid.
    if (_isStreetPickupDelivery(delivery)) {
      paymentLabel = streetPickupPaymentLabel(delivery) ?? paymentLabel;
    }
    final orderNumber = DeliveryReference.orderNumber(delivery);
    final packageDescription = DeliveryReference.description(delivery);
    final estimatedFare = DeliveryPricing.serverQuoteAmount(delivery) ??
        _asDouble(delivery['estimated_cost']) ??
        _asDouble(delivery['total_amount']);
    final pricing = DeliveryPricing.fromDelivery(delivery);
    final estimatedDistance = _asDouble(delivery['estimated_distance']) ??
        _asDouble(delivery['distance_km']);
    final estimatedDuration = _asInt(delivery['estimated_duration']) ??
        _asInt(delivery['estimated_duration_minutes']);
    final mappedStatus = _mapDeliveryStatus(delivery);
    if (mappedStatus == 'completed' || mappedStatus == 'cancelled') {
      // Only drop the job on screen when this payload IS that job (an old
      // finished order must not wipe a different live one).
      if (_activeDeliveryId == null || _activeDeliveryId == deliveryId) {
        _clearActiveDelivery(cancelled: mappedStatus == 'cancelled');
      }
      return false;
    }
    final otpState = DeliveryOtp.fromDelivery(delivery);
    final otpRequired = DeliveryOtp.otpRequiredForDelivery(delivery);
    final deliveryChanged = _activeDeliveryId != deliveryId;
    final isStreetPickup = _isStreetPickupDelivery(delivery);
    if (deliveryChanged) {
      _tripPaymentExtras = null;
      _tripPaymentExtrasFor = null;
    }
    final tripPayment = TripPayment.forParcel(
      delivery,
      isStreetPickup: isStreetPickup,
      extras: _tripPaymentExtras,
    );
    setState(() {
      _tripPayment = tripPayment;
      _tripPaymentPayload = delivery;
      _hasActiveDelivery = true;
      _activeDeliveryId = deliveryId;
      _isRestoringActiveDelivery = false;
      _deliveryStatus = mappedStatus;
      _isStreetPickup = _isStreetPickupDelivery(delivery);
      _pickupAddress = pickupAddress;
      _dropoffAddress = dropoffAddress;
      _pickupLatLng = pickupLatLng;
      _dropoffLatLng = dropoffLatLng;
      _customerName = customerName;
      _customerUserId = customerUserId;
      _activeOrderNumber = orderNumber;
      _packageDescription = packageDescription;
      _senderPhone = senderPhone;
      _receiverPhone = receiverPhone;
      _paymentLabel = paymentLabel?.isEmpty == true ? null : paymentLabel;
      _estimatedDistance = estimatedDistance;
      _estimatedDuration = estimatedDuration;
      _estimatedFare = estimatedFare;
      _pricing = pricing;
      _otpRequired = otpRequired;
      _otpDigitLength = otpState?.digitLength ?? DeliveryOtp.defaultDigitLength;
      _otpAttemptsRemaining = otpState?.attemptsRemaining;
      _otpLocked = otpState?.locked ?? false;
      if (deliveryChanged) {
        _branchHandoff = null;
        _handoffResendLimitReached = false;
        _handoffResendSecondsRemaining = 0;
      }
      _applyNavigationFromPayload(delivery);
    });
    getIt<ActiveDeliveryCache>().saveDeliveryId(deliveryId);
    if (tripPayment.isCash &&
        delivery['collection'] == null &&
        !isStreetPickup &&
        _tripPaymentExtrasFor != deliveryId) {
      unawaited(_loadTripPaymentExtras(deliveryId, isStreetPickup));
    }
    _stopAvailableRequestsPoll();
    _notificationDeduper.recordFromApi(deliveryId, mappedStatus);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _activeDeliveryId != deliveryId) return;
      _loadActiveDrivingRoute(fitCamera: true);
      unawaited(_loadBranchHandoff(deliveryId, silent: true));
    });
    unawaited(getIt<DriverLocationHeartbeat>().setHighAccuracy(true));
    return true;
  }

  Future<bool> _loadDeliveryDetail(int deliveryId, {bool silent = false}) async {
    try {
      final raw = await getIt<ApiService>().getDeliveryDetail(deliveryId);
      if (!mounted) return false;
      return _applyDeliveryPayload(deliveryId, raw);
    } on GoneException catch (e) {
      final isActive = _activeDeliveryId == deliveryId && _hasActiveDelivery;
      // 410 reason=cancelled is final (portal / customer cancellation).
      if (_isCancelledGone(e)) {
        if (isActive || _activeDeliveryId == null) {
          _clearActiveDelivery(cancelled: true);
        }
        return false;
      }
      // Other 410s: do not wipe a just-accepted / restored job on a blip.
      if (isActive) {
        if (!await _confirmActiveDeliveryStillValid(deliveryId)) {
          if (mounted && _activeDeliveryId == deliveryId) {
            _clearActiveDelivery(cancelled: true);
          }
          return false;
        }
        if (!silent && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(e.message),
              backgroundColor: Colors.orange.shade800,
            ),
          );
        }
        return false;
      }
      if (_activeDeliveryId == null) {
        _clearActiveDelivery(snackMessage: silent ? null : e.message);
      }
      return false;
    } on ForbiddenException catch (e) {
      // 403 also covers "reassigned to another rider" from the portal.
      if (_activeDeliveryId == deliveryId && _hasActiveDelivery) {
        if (!await _confirmActiveDeliveryStillValid(deliveryId)) {
          if (mounted && _activeDeliveryId == deliveryId) {
            _clearActiveDelivery(
              snackMessage: 'This delivery is no longer assigned to you.',
            );
          }
          return false;
        }
        if (!silent && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(e.message), backgroundColor: Colors.red),
          );
        }
        return false;
      }
      if (_activeDeliveryId == null) {
        _clearActiveDelivery(snackMessage: silent ? null : e.message);
      }
      return false;
    } on NotFoundException catch (e) {
      if (_activeDeliveryId == deliveryId && _hasActiveDelivery) {
        // Street pickups live on /driver/orders/active, not this endpoint.
        if (await _tryApplyActiveOrder(deliveryId)) {
          return _activeDeliveryId == deliveryId;
        }
        if (!mounted || _activeDeliveryId != deliveryId) return false;
        // Backend may lag right after accept: confirm before dropping it.
        if (!await _confirmActiveDeliveryStillValid(deliveryId)) {
          if (mounted && _activeDeliveryId == deliveryId) {
            _clearActiveDelivery(cancelled: true);
          }
        }
        return false;
      }
      if (await _tryApplyActiveOrder(deliveryId)) return true;
      if (_activeDeliveryId == null) {
        _clearActiveDelivery(snackMessage: silent ? null : e.message);
      }
      return false;
    } catch (e) {
      if (!silent && mounted) {
        final message = DriverErrorMessages.message(e);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(message), backgroundColor: Colors.red),
        );
      }
      return false;
    }
  }

  Future<void> _requestAndUseLocation() async {
    final permission = await _locationService.ensureWhenInUseLocation(context);
    if (!mounted) return;
    setState(() => _locationAlwaysGranted = permission.always);
    if (!permission.whenInUse) {
      if (await _locationService.isLocationPermissionPermanentlyDenied()) {
        if (!mounted) return;
        _locationService.showPermissionSettingsDialog(context);
      }
      return;
    }
    final position = await _locationService.getCurrentLocation();
    if (!mounted) return;
    if (position != null) {
      setState(() {
        _userPosition = position;
        _userMovedCamera = false;
      });
      _driveSelfTo(position.latitude, position.longitude);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (_hasActiveDelivery) {
          _loadActiveDrivingRoute(fitCamera: true);
        } else {
          _googleMapController?.animateCamera(
            CameraUpdate.newLatLngZoom(
              LatLng(position.latitude, position.longitude),
              14,
            ),
          );
        }
      });
    }
  }

  Future<void> _setAvailability(bool goOnline) async {
    if (_isUpdatingAvailability) return;
    if (goOnline && !_canWork) return;
    // Going offline stops location updates; the customer (and dispatch)
    // would lose the rider mid-delivery.
    if (!goOnline && (_hasActiveDelivery || _assignedFoodOrders.isNotEmpty)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('errors.finish_before_offline'.tr()),
          backgroundColor: Colors.orange.shade800,
        ),
      );
      return;
    }
    if (goOnline) {
      final enabled = await _locationService.isLocationServiceEnabled();
      if (!mounted) return;
      if (!enabled) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Turn on location services to go online for nearby offers.'),
          ),
        );
        return;
      }
      final whenInUse =
          await _locationService.ensureWhenInUseLocation(context);
      if (!mounted) return;
      if (!whenInUse.whenInUse) {
        _locationService.showPermissionSettingsDialog(context);
        return;
      }
      final permission =
          await _locationService.requestBackgroundLocationIfNeeded(
        context,
        userInitiated: true,
      );
      if (!mounted) return;
      setState(() => _locationAlwaysGranted = permission.always);
      if (!permission.always) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Allow location Always so nearby offers continue when the app is in the background.',
            ),
          ),
        );
      }
    }
    setState(() => _isUpdatingAvailability = true);
    try {
      final api = getIt<ApiService>();
      final res = await api.updateDriverAvailability(
        isAvailable: goOnline,
        reason: goOnline ? 'Going online for deliveries' : 'Going offline',
      );
      if (!mounted) return;
      setState(() {
        _isOnline = goOnline;
        _isUpdatingAvailability = false;
      });
      if (goOnline) {
        _startActiveRideCheck();
        unawaited(getIt<DriverLocationHeartbeat>().start(
          highAccuracy: _hasActiveDelivery,
        ));
        _startAvailableRequestsPoll();
      } else {
        _stopWorkPolling();
      }
      final message = res['message']?.toString() ?? (goOnline ? 'You are now online.' : 'You are now offline.');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message), backgroundColor: Colors.green),
      );
    } catch (e) {
      if (await _handleWorkForbidden(e)) return;
      if (!mounted) return;
      setState(() => _isUpdatingAvailability = false);
      // 409 DRIVER_ACTIVE_JOB_CONFLICT on going offline: a job is still open
      // on the server (e.g. assigned by ops a moment ago).
      final offlineBlocked = !goOnline &&
          DriverErrorMessages.hasCode(
            e,
            DriverErrorMessages.activeJobConflict,
          );
      if (offlineBlocked) unawaited(_refreshAssignedFoodOrders());
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            offlineBlocked
                ? 'errors.finish_before_offline'.tr()
                : DriverErrorMessages.message(e),
          ),
          backgroundColor: offlineBlocked ? Colors.orange.shade800 : Colors.red,
        ),
      );
    }
  }

  void _startActiveRideCheck() {
    _activeRideCheckTimer?.cancel();
    _checkActiveDeliveryAndSync();
    _activeRideCheckTimer = Timer.periodic(_activeRideCheckInterval, (_) {
      _checkActiveDeliveryAndSync();
      // A food order on the map: keep its step in line with the server
      // (restaurant handed over, order cancelled, ops reassigned).
      if (_activeFood != null) unawaited(_refreshAssignedFoodOrders());
    });
  }

  void _stopActiveRideCheck() {
    _activeRideCheckTimer?.cancel();
    _activeRideCheckTimer = null;
  }

  Future<void>? _activeSyncInFlight;

  /// Timer, push, resume and accept can all ask for a sync at once; running
  /// them in parallel lets an older answer overwrite a newer one, so callers
  /// share the sync that is already running.
  Future<void> _checkActiveDeliveryAndSync() {
    return _activeSyncInFlight ??= _runActiveDeliverySync()
        .whenComplete(() => _activeSyncInFlight = null);
  }

  Future<void> _runActiveDeliverySync() async {
    try {
      final api = getIt<ApiService>();
      final cache = getIt<ActiveDeliveryCache>();
      final cachedId = await cache.getDeliveryId();

      try {
        final status = await api.getDriverCurrentStatus();
        if (!mounted) return;

        final stub = status.delivery ?? status.packageOrder;
        if (stub != null && _isCancelledDeliveryMap(stub)) {
          _clearActiveDelivery(cancelled: true);
          return;
        }

        int? deliveryId = status.deliveryId ?? _pendingInitialDeliveryId;
        if (deliveryId == null && stub != null) {
          deliveryId = JsonParse.toInt(stub['id']);
        }

        if (deliveryId != null) {
          // Always show active UI as soon as we know the id from the server.
          setState(() {
            _hasActiveDelivery = true;
            _activeDeliveryId = deliveryId;
            if (status.isStreetPickupOrder) {
              _isStreetPickup = true;
            }
            if (status.navigation != null || stub != null) {
              if (status.navigation != null) {
                _serverNavigation = status.navigation;
                _applyNavigationFromPayload(status.raw);
              }
              if (stub != null) {
                if (_isStreetPickupDelivery(stub)) {
                  _isStreetPickup = true;
                }
                final pickup = stub['pickup'];
                final dropoff = stub['dropoff'];
                if (pickup is Map && pickup['address'] != null) {
                  _pickupAddress ??= pickup['address']?.toString();
                }
                if (dropoff is Map && dropoff['address'] != null) {
                  _dropoffAddress ??= dropoff['address']?.toString();
                }
                _pickupAddress ??= stub['pickup_location']?.toString();
                _dropoffAddress ??= stub['delivery_location']?.toString() ??
                    stub['delivery_address']?.toString();
                final mapped = _mapDeliveryStatus(stub);
                if (mapped != 'completed' && mapped != 'cancelled') {
                  _deliveryStatus = mapped;
                }
              }
            } else {
              _isRestoringActiveDelivery = true;
            }
          });
          _stopAvailableRequestsPoll();
          if (status.packageOrder != null || status.isStreetPickupOrder) {
            final applied = status.packageOrder != null
                ? _applyDeliveryPayload(deliveryId, status.packageOrder!)
                : await _tryApplyActiveOrder(deliveryId);
            if (applied) {
              if (mounted) setState(() => _isRestoringActiveDelivery = false);
              return;
            }
          }
          await _syncRestoredDeliveryDetail(deliveryId);
          return;
        }

        // No delivery pointer — try assigned commerce orders (street pickup).
        if (await _tryApplyActiveOrder()) {
          return;
        }

        final staleId = _activeDeliveryId ?? cachedId;
        if (staleId != null) {
          setState(() {
            _hasActiveDelivery = true;
            _activeDeliveryId = staleId;
            _isRestoringActiveDelivery = true;
          });
          _stopAvailableRequestsPoll();
          await _syncRestoredDeliveryDetail(staleId);
          return;
        }
        // Do NOT clear here when current-status is empty — fall through to
        // profile before deciding there is no active job.
      } on NotFoundException {
        // Fall through to orders/profile/cache recovery.
      } on AppException {
        // Fall through to orders/profile/cache recovery.
      }

      if (await _tryApplyActiveOrder(cachedId)) {
        return;
      }

      final profile = await api.getDriverProfile();
      if (!mounted) return;
      final deliveryId = ActiveJob.deliveryIdFromProfile(profile) ??
          _pendingInitialDeliveryId;
      if (deliveryId != null) {
        if (mounted) {
          setState(() {
            _hasActiveDelivery = true;
            _activeDeliveryId = deliveryId;
            _isRestoringActiveDelivery = true;
          });
          _stopAvailableRequestsPoll();
        }
        await _syncRestoredDeliveryDetail(deliveryId);
      } else if (mounted) {
        final keepId = cachedId ?? await cache.getDeliveryId();
        if (keepId != null) {
          setState(() {
            _hasActiveDelivery = true;
            _activeDeliveryId = keepId;
            _isRestoringActiveDelivery = true;
          });
          _stopAvailableRequestsPoll();
          await _syncRestoredDeliveryDetail(keepId);
        } else {
          _clearActiveDelivery();
        }
      }
    } catch (_) {
      // Keep restored/cached UI if the network failed — do not clear. This
      // recovery is itself network-bound, so it must not throw either.
      try {
        if (!mounted) return;
        if (await _tryApplyActiveOrder()) return;
        final fallbackId = ActiveJob.deliveryIdFromProfile(
              await getIt<ApiService>().getDriverProfile(),
            ) ??
            _pendingInitialDeliveryId ??
            _activeDeliveryId ??
            await getIt<ActiveDeliveryCache>().getDeliveryId();
        if (fallbackId != null && mounted) {
          await _syncRestoredDeliveryDetail(fallbackId);
        }
      } catch (_) {}
    }
  }

  void _startAvailableRequestsPoll() {
    _availableRequestsTimer?.cancel();
    if (_hasActiveDelivery) return;
    _refreshAvailableOrdersCount();
    _availableRequestsTimer = Timer.periodic(
      _availableRequestsInterval,
      (_) => _refreshAvailableOrdersCount(),
    );
  }

  void _stopAvailableRequestsPoll() {
    _availableRequestsTimer?.cancel();
    _availableRequestsTimer = null;
  }

  Future<void> _refreshAvailableOrdersCount() async {
    if (!_isOnline || !_canWork || _hasActiveDelivery) return;
    try {
      final result = await getIt<ApiService>().getAvailableDeliveryRequests();
      if (mounted) {
        final visible = result.deliveries
            .where(DriverDeliveryOffer.shouldShowCard)
            .toList();
        setState(() {
          _availableDeliveries = visible.length;
          _dispatchMessage = result.dispatch?.message;
        });
        _announceNewRequests(visible);
      }
    } catch (e) {
      await _handleWorkForbidden(e);
    }
  }

  /// Announces requests the driver has not been shown yet: always a tray
  /// notification (foreground or background), plus the pop-up when home is
  /// on screen.
  void _announceNewRequests(List<Map<String, dynamic>> requests) {
    final fresh = <Map<String, dynamic>>[];
    for (final request in requests) {
      final id = JsonParse.toInt(request['id']);
      if (id == null || !_announcedRequestIds.add(id)) continue;
      fresh.add(request);
    }
    // Keep memory bounded over a long shift.
    while (_announcedRequestIds.length > 500) {
      _announcedRequestIds.remove(_announcedRequestIds.first);
    }
    if (fresh.isEmpty || !_isOnline || _hasActiveDelivery) return;

    final showDialog = _isPageVisible && !_newRequestDialogOpen;
    // The pop-up plays the alert itself; keep the tray entry silent then.
    unawaited(_notifyNewRequests(fresh, playSound: !showDialog));
    if (showDialog) unawaited(_showNewRequestDialog(fresh));
  }

  /// Tray notification for new requests. Tapping it opens the available
  /// list (`new_order` is a job-offer event in [NotificationRouter]).
  Future<void> _notifyNewRequests(
    List<Map<String, dynamic>> requests, {
    required bool playSound,
  }) async {
    final first = requests.first;
    final count = requests.length;
    final title = count == 1
        ? 'new_request.title_one'.tr()
        : 'new_request.title_many'.tr(namedArgs: {'count': '$count'});
    final pickup = first['pickup_location']?.toString().trim();
    final dropoff = first['dropoff_location']?.toString().trim();
    final body = [
      DeliveryReference.orderNumber(first),
      [pickup, dropoff]
          .where((s) => s != null && s.isNotEmpty)
          .join(' → '),
      if (count > 1)
        'new_request.more'.tr(namedArgs: {'count': '${count - 1}'}),
    ].where((s) => s != null && s.isNotEmpty).join(' · ');
    try {
      await FcmLocalNotification.show(
        RemoteMessage(data: {
          'event': NotificationEvents.newOrder,
          'title': title,
          'body': body.isEmpty ? title : body,
          if (JsonParse.toInt(first['id']) != null)
            'delivery_id': '${JsonParse.toInt(first['id'])}',
        }),
        playSound: playSound,
        // One tray entry per batch's first request; a re-post replaces it.
        id: Object.hash('new_delivery_request', JsonParse.toInt(first['id'])),
      );
    } catch (_) {}
  }

  Future<void> _showNewRequestDialog(
    List<Map<String, dynamic>> requests,
  ) async {
    _newRequestDialogOpen = true;
    final alert = getIt<JobOfferAlertSoundService>();
    // Rings on a loop until the driver opens or dismisses the pop-up.
    unawaited(alert.startLoop());
    bool open;
    try {
      open = await NewDeliveryRequestDialog.show(context, requests);
    } finally {
      _newRequestDialogOpen = false;
    }
    // Seen: stop the looping job-offer sound a push may have started.
    await alert.acknowledge();
    if (!mounted || !open) return;
    await _openAvailableDeliveries();
  }

  Future<void> _openCompletionPage({bool resumeOtp = false}) async {
    if (_activeDeliveryId == null || _otpSheetOpen) return;
    if (!resumeOtp && !_isStreetPickup) {
      final ok = await _loadDeliveryDetail(_activeDeliveryId!);
      if (!ok || !mounted || _activeDeliveryId == null) return;
    }
    _otpSheetOpen = true;
    final reference = _activeOrderNumber ??
        (_activeDeliveryId != null ? '#$_activeDeliveryId' : null);
    // true = finished (completed / could not deliver);
    // DeliveryCompletionPage.cancelledResult = cancelled while open.
    final result = await Navigator.of(context).push<Object?>(
      MaterialPageRoute(
        builder: (context) => DeliveryCompletionPage(
          deliveryId: _activeDeliveryId!,
          estimatedDistance: _estimatedDistance,
          estimatedDuration: _estimatedDuration,
          estimatedCost: _estimatedFare,
          pickupLocation: _pickupAddress,
          dropoffLocation: _dropoffAddress,
          otpRequired: _otpRequired,
          resumeOtp: resumeOtp,
          otpDigitLength: _otpDigitLength,
          initialAttemptsRemaining: _otpAttemptsRemaining,
          initialLocked: _otpLocked,
          receiverPhone: _receiverPhone,
          isStreetPickup: _isStreetPickup,
        ),
      ),
    );
    _otpSheetOpen = false;
    if (!mounted) return;
    final cancelled = result == DeliveryCompletionPage.cancelledResult ||
        _pendingCancelNotice;
    _pendingCancelNotice = false;
    if (cancelled) {
      // Back on home now, so the dialog is seen even if a push already
      // cleared the job while the completion page was on top.
      if (_hasActiveDelivery) {
        _clearActiveDelivery(cancelled: true);
      } else {
        _showCancelledNotice(reference);
      }
      _refreshAvailableOrdersCount();
    } else if (result == true) {
      _clearActiveDelivery();
      _refreshAvailableOrdersCount();
    }
  }

  Future<BranchHandoff?> _loadBranchHandoff(
    int deliveryId, {
    bool silent = true,
  }) async {
    // A parcel endpoint: given a street pickup's order id it can answer for
    // an unrelated parcel with the same number and disable Start.
    if (_isStreetPickup) return null;
    if (_isLoadingBranchHandoff) return _branchHandoff;
    if (mounted && _activeDeliveryId == deliveryId) {
      setState(() => _isLoadingBranchHandoff = true);
    }

    try {
      final handoff = await getIt<ApiService>().getBranchHandoff(deliveryId);
      if (!mounted || _activeDeliveryId != deliveryId) return handoff;
      setState(() {
        _branchHandoff = handoff;
        if (!handoff.isAwaitingTeller) {
          _handoffResendLimitReached = false;
          _handoffResendSecondsRemaining = 0;
          _handoffResendCooldownTimer?.cancel();
          _handoffResendCooldownTimer = null;
        }
      });
      return handoff;
    } catch (error) {
      if (!silent && mounted) {
        final message = error is AppException
            ? error.message
            : 'Branch handoff details are temporarily unavailable.';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(message),
            backgroundColor: Colors.orange.shade800,
          ),
        );
      }
      return _branchHandoff;
    } finally {
      if (mounted && _activeDeliveryId == deliveryId) {
        setState(() => _isLoadingBranchHandoff = false);
      }
    }
  }

  void _startHandoffResendCooldown(int seconds) {
    _handoffResendCooldownTimer?.cancel();
    if (!mounted) return;
    setState(() {
      _handoffResendSecondsRemaining = seconds < 1 ? 1 : seconds;
    });
    _handoffResendCooldownTimer = Timer.periodic(
      const Duration(seconds: 1),
      (timer) {
        if (!mounted) {
          timer.cancel();
          return;
        }
        if (_handoffResendSecondsRemaining <= 1) {
          timer.cancel();
          setState(() => _handoffResendSecondsRemaining = 0);
          return;
        }
        setState(() => _handoffResendSecondsRemaining -= 1);
      },
    );
  }

  Future<void> _resendBranchHandoffSms() async {
    final deliveryId = _activeDeliveryId;
    if (deliveryId == null || _isResendingHandoffSms) return;
    if (_branchHandoff?.isAwaitingTeller != true ||
        _handoffResendLimitReached ||
        _handoffResendSecondsRemaining > 0) {
      return;
    }

    setState(() => _isResendingHandoffSms = true);
    try {
      final result = await getIt<ApiService>().resendBranchHandoffSms(deliveryId);
      if (!mounted || _activeDeliveryId != deliveryId) return;
      _startHandoffResendCooldown(120);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(result.message ?? 'Handoff OTP SMS resend was accepted.'),
          backgroundColor: Colors.green.shade700,
        ),
      );
    } on TooManyRequestsException catch (error) {
      if (!mounted || _activeDeliveryId != deliveryId) return;
      final details = error.details;
      final retryAfter = details is Map
          ? _asInt(details['retry_after_seconds'])
          : null;
      if (error.code == 'HANDOFF_SMS_RESEND_LIMIT') {
        setState(() => _handoffResendLimitReached = true);
      } else {
        _startHandoffResendCooldown(retryAfter ?? 120);
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(error.message),
          backgroundColor: Colors.orange.shade800,
        ),
      );
    } catch (error) {
      if (!mounted || _activeDeliveryId != deliveryId) return;
      final message = error is AppException
          ? error.message
          : 'Handoff OTP SMS could not be resent.';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message), backgroundColor: Colors.red.shade700),
      );
    } finally {
      if (mounted && _activeDeliveryId == deliveryId) {
        setState(() => _isResendingHandoffSms = false);
      }
    }
  }

  Future<void> _arriveAtPickup() async {
    final jobId = _activeDeliveryId;
    if (jobId == null || _isArrivingPickup) return;
    setState(() => _isArrivingPickup = true);
    try {
      final refreshed = await _loadDeliveryDetail(_activeDeliveryId!);
      if (!refreshed || !mounted || _activeDeliveryId == null) return;
      final api = getIt<ApiService>();

      /*
       * DO NOT WAIT FOREVER FOR A GPS FIX.
       *
       * getCurrentLocation() has no time limit. A rider taps Arrive while
       * standing INSIDE a branch, which is the worst place on the route to
       * ask for a medium-accuracy fix, and the button spun until one
       * arrived — sometimes tens of seconds, sometimes never.
       *
       * The coordinates are not worth that wait. The server validates they
       * are numbers in range and never compares them to the pickup; there
       * is no geofence on this transition. So take the fix if it is quick,
       * otherwise fall back to the last position we already had.
       */
      final position = await _locationService
          .getCurrentLocation()
          .timeout(const Duration(seconds: 4), onTimeout: () => null);
      if (position != null && mounted) {
        setState(() => _userPosition = latlong.LatLng(position.latitude, position.longitude));
        _driveSelfTo(position.latitude, position.longitude);
      }
      final lat = position?.latitude ?? _userPosition?.latitude ?? 0.0;
      final lng = position?.longitude ?? _userPosition?.longitude ?? 0.0;
      final res = await api.arriveAtPickup(
        deliveryId: _activeDeliveryId!,
        latitude: lat,
        longitude: lng,
      );
      if (!mounted) return;

      /*
       * ARRIVED. Stop the spinner here.
       *
       * Everything below is refreshing the screen, and the arrival is
       * already recorded on the server. Three more awaited round trips —
       * the detail, the branch handoff and the driving route — used to run
       * with the button still disabled and spinning, so a rider watched a
       * loading state long after the thing they pressed had succeeded.
       */
      setState(() => _isArrivingPickup = false);
      _applyNavigationFromPayload(res);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(res['message']?.toString() ?? 'Arrived at pickup'), backgroundColor: Colors.green),
      );
      await _loadDeliveryDetail(_activeDeliveryId!, silent: true);
      await _loadBranchHandoff(_activeDeliveryId!, silent: true);
      if (mounted) await _loadActiveDrivingRoute(fitCamera: true);
    } catch (e) {
      if (!mounted) return;
      if (await _handleWorkForbidden(e)) return;
      if (!mounted) return;
      if (await _revalidateAfterJobError(jobId, e)) return;
      if (!mounted) return;
      final message = DriverErrorMessages.message(e);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message), backgroundColor: Colors.red),
      );
    } finally {
      if (mounted) setState(() => _isArrivingPickup = false);
    }
  }

  /// The street-pickup item photo. [cameraFailed] when the camera could not
  /// open (no permission, broken camera), as opposed to the rider backing out.
  Future<({File? photo, bool cameraFailed})> _takeStreetPickupPhoto() async {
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
      return (
        photo: picked == null
            ? null
            : await compressProofPhoto(File(picked.path)),
        cameraFailed: false,
      );
    } catch (_) {
      return (photo: null, cameraFailed: true);
    }
  }

  /// The camera would not open. The server starts a street pickup without
  /// the photo, so the app must not be stricter and leave a rider holding a
  /// parcel on a trip that cannot start.
  Future<bool> _confirmStartWithoutPhoto() async {
    final go = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Camera did not open'),
        content: const Text(
          'Check the camera permission and try again, or start the trip '
          'without the item photo.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Back'),
          ),
          TextButton(
            key: const ValueKey('start-without-pickup-photo'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Start without photo'),
          ),
        ],
      ),
    );
    return go == true;
  }

  Future<void> _startDelivery() async {
    final jobId = _activeDeliveryId;
    if (jobId == null || _isStartingDelivery) return;
    setState(() => _isStartingDelivery = true);
    try {
      final id = _activeDeliveryId!;
      if (!_isStreetPickup) {
        final refreshed = await _loadDeliveryDetail(id);
        if (!refreshed || !mounted || _activeDeliveryId == null) return;
        final handoff = await _loadBranchHandoff(id, silent: true);
        if (!mounted || _activeDeliveryId == null) return;
        if (handoff?.isAwaitingTeller == true) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: const Text(
                'Give the handoff code to the teller and wait for confirmation.',
              ),
              backgroundColor: Colors.orange.shade800,
            ),
          );
          return;
        }
      }
      // Every pickup: the rider confirms the item against its description
      // and the prohibited list before the trip starts (tester report).
      final itemConfirmed = await confirmItemCheck(
        context,
        description: _packageDescription,
        // A branch parcel has already been screened at the counter, so the
        // open question is whether the rider has all of it and whether it
        // is already damaged.
        branchHandoff: _branchHandoff != null,
      );
      if (!itemConfirmed || !mounted) return;
      // Street pickup: a photo of the item before the trip (tester report:
      // what was handed over, in what state). Camera only - a gallery
      // picture proves nothing about this handover.
      File? pickupPhoto;
      if (_isStreetPickup) {
        final shot = await _takeStreetPickupPhoto();
        if (!mounted) return;
        pickupPhoto = shot.photo;
        if (shot.cameraFailed) {
          if (!await _confirmStartWithoutPhoto() || !mounted) return;
        } else if (pickupPhoto == null) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Take a photo of the item to start the trip.'),
            ),
          );
          return;
        }
      }
      final api = getIt<ApiService>();
      final res = _isStreetPickup
          ? await api.startDriverOrderById(
              id,
              pickupPhoto: pickupPhoto,
              latitude: _userPosition?.latitude,
              longitude: _userPosition?.longitude,
              itemConfirmed: true,
            )
          : await _startWithPickupCash(api, id);
      if (res == null || !mounted) return;

      /*
       * STARTED. Stop the spinner here, not three round trips later.
       *
       * The trip is running on the server the moment this returns.
       * Everything below refreshes the screen — the active order, the
       * delivery detail and the driving route — and the button used to stay
       * disabled through all of it, so the rider watched a loading state
       * long after the thing they pressed had succeeded. Same shape as
       * Arrive at Pickup.
       */
      setState(() => _isStartingDelivery = false);
      _applyNavigationFromPayload(res);
      // The start never fails over the photo; say so when it did not land.
      final photoLost = _isStreetPickup && res['pickup_photo_saved'] == false;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            photoLost
                ? 'Trip started, but the item photo could not be saved.'
                : res['message']?.toString() ?? 'Delivery started',
          ),
          backgroundColor: photoLost ? Colors.orange.shade800 : Colors.green,
        ),
      );
      if (_isStreetPickup) {
        setState(() => _deliveryStatus = 'in_transit');
        await _tryApplyActiveOrder(id);
      } else {
        await _loadDeliveryDetail(id, silent: true);
      }
      if (mounted) await _loadActiveDrivingRoute(fitCamera: true);
    } catch (e) {
      if (!mounted) return;
      if (await _handleWorkForbidden(e)) return;
      if (!mounted) return;
      if (await _revalidateAfterJobError(jobId, e)) return;
      if (!mounted) return;
      final message = DriverErrorMessages.message(e);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message), backgroundColor: Colors.red),
      );
    } finally {
      if (mounted) setState(() => _isStartingDelivery = false);
    }
  }

  /// Phase 11 "sender pays cash at pickup": the API asks the courier to
  /// confirm the cash (409 PICKUP_CASH_COLLECTION_REQUIRED); confirm and
  /// retry once. Returns null when the courier has not collected it yet.
  Future<Map<String, dynamic>?> _startWithPickupCash(
    ApiService api,
    int deliveryId,
  ) async {
    try {
      return await api.startDeliveryRequest(deliveryId);
    } on ConflictException catch (e) {
      if (e.code != 'PICKUP_CASH_COLLECTION_REQUIRED' || !mounted) rethrow;
      final details = e.details is Map ? e.details as Map : const {};
      final cash = ParcelPickupCash(
        amount: _asDouble(details['amount']) ?? 0,
        currency: details['currency']?.toString(),
      );
      final confirmed = await confirmPickupCash(context, cash);
      if (!confirmed || !mounted) return null;
      return api.startDeliveryRequest(deliveryId, pickupCashCollected: true);
    }
  }

  Future<bool> _confirmCancelOrder() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cancel this delivery?'),
        content: const Text(
          'The delivery will be released and you may be charged a '
          'cancellation fee.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Keep delivery'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Cancel delivery'),
          ),
        ],
      ),
    );
    return confirmed == true;
  }

  /// Fee shown after a driver cancel, read from a cancel response or a
  /// delivery payload (`cancellation_fee` or the partial-fee quote).
  double? _cancellationFeeFrom(Map<String, dynamic>? payload) {
    if (payload == null) return null;
    final nested = _mapFrom(payload['delivery']) ?? _mapFrom(payload['data']);
    final source = nested ?? payload;
    final fee = _asDouble(source['cancellation_fee']) ??
        _asDouble(payload['cancellation_fee']);
    if (fee != null) return fee;
    final metadata = _mapFrom(source['metadata']);
    final quote = _mapFrom(metadata?['partial_cancellation_quote']);
    return _asDouble(quote?['total']);
  }

  Future<void> _cancelOrder() async {
    if (_activeDeliveryId == null || _isCancellingOrder) return;
    // A street pickup is cancelled outright, with a reason the server keeps
    // and the customer is texted about; other jobs keep the plain confirm.
    ({StreetPickupCancelReason reason, String note})? streetCancel;
    if (_isStreetPickup) {
      streetCancel = await showStreetPickupCancelSheet(context);
      if (streetCancel == null || !mounted) return;
    } else if (!await _confirmCancelOrder() || !mounted) {
      return;
    }
    final deliveryId = _activeDeliveryId;
    if (deliveryId == null) return;
    setState(() => _isCancellingOrder = true);
    try {
      final api = getIt<ApiService>();
      if (streetCancel != null) {
        await api.cancelDriverOrderById(
          deliveryId,
          reason: streetCancel.reason.code,
          note: streetCancel.note,
        );
        if (!mounted) return;
        _clearActiveDelivery();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Street pickup cancelled. The customer was told.'),
            backgroundColor: Colors.green,
          ),
        );
        return;
      }
      final res = await api.cancelDeliveryRequest(deliveryId);
      if (!mounted) return;

      // The cancel succeeded: the job is over whatever happens next. The
      // detail lookup is only for the fee, and a cancelled delivery answers
      // 410 there — that must not turn a successful cancel into an error.
      var fee = _cancellationFeeFrom(res);
      if (fee == null) {
        try {
          fee = _cancellationFeeFrom(await api.getDeliveryDetail(deliveryId));
        } catch (_) {}
      }
      if (!mounted) return;
      _clearActiveDelivery();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            fee != null && fee > 0
                ? 'Delivery cancelled. Cancellation fee: ${AppCurrency.format(fee)}'
                : 'Delivery cancelled',
          ),
          backgroundColor: Colors.green,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      // Already cancelled / reassigned from the portal: re-check instead of
      // leaving the driver on a job whose every action now fails.
      if (await _revalidateAfterJobError(deliveryId, e)) return;
      if (!mounted) return;
      final message = DriverErrorMessages.message(e);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message), backgroundColor: Colors.red),
      );
    } finally {
      if (mounted) setState(() => _isCancellingOrder = false);
    }
  }

  /// After an action on the active job fails with 403 / 404 / 409 / 410,
  /// asks the server whether the job still exists. Returns true when the job
  /// was dropped from the screen (the caller then shows no error of its own).
  Future<bool> _revalidateAfterJobError(int deliveryId, Object error) async {
    final jobMayBeGone = error is GoneException ||
        error is ForbiddenException ||
        error is NotFoundException ||
        error is ConflictException;
    if (!jobMayBeGone || !mounted || _activeDeliveryId != deliveryId) {
      return false;
    }
    if (_isCancelledGone(error)) {
      _clearActiveDelivery(cancelled: true);
      return true;
    }
    if (await _confirmActiveDeliveryStillValid(deliveryId)) return false;
    if (!mounted || _activeDeliveryId != deliveryId) return true;
    _clearActiveDelivery(cancelled: true);
    return true;
  }

  Map<String, dynamic>? _mapFrom(dynamic value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return Map<String, dynamic>.from(value);
    return null;
  }

  void _applyWalletFromProfile(dynamic wallet) {
    final walletMap = _mapFrom(wallet);
    if (walletMap == null) return;

    _walletCurrency = AppCurrency.resolve(walletMap['currency']?.toString());
    final balance = walletMap['balance'];
    if (balance == null) {
      _walletBalance = '0';
      return;
    }
    if (balance is num) {
      _walletBalance = AppCurrency.formatDecimal(balance);
      return;
    }
    final parsed = double.tryParse(balance.toString().trim());
    _walletBalance =
        parsed != null ? AppCurrency.formatDecimal(parsed) : balance.toString();
  }

  String get _walletDisplay =>
      AppCurrency.format(_walletBalance, currency: _walletCurrency);

  Future<void> _openFinanceHub() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => const DriverFinanceHubPage(),
      ),
    );
    if (mounted) {
      _loadDriverProfile();
      unawaited(_refreshActiveQuest(force: true));
    }
  }

  Widget _buildWalletChip({
    required Color backgroundColor,
    required Color iconColor,
    required Color textColor,
  }) {
    return Expanded(
      child: Material(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          onTap: _openFinanceHub,
          borderRadius: BorderRadius.circular(10),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(
              children: [
                Icon(
                  Icons.account_balance_wallet_outlined,
                  size: 20,
                  color: iconColor,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    _walletDisplay,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: textColor,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _loadDriverProfile() async {
    try {
      final api = getIt<ApiService>();
      final profile = await api.getDriverProfile();
      if (!mounted) return;
      if (profile != null) {
        setState(() {
          final user = _mapFrom(profile['user']);
          if (user != null) {
            _userName = user['name']?.toString() ?? 'Courier';
          }

          final driverProfile = _mapFrom(profile['driver_profile']);
          if (driverProfile != null) {
            final vehicle = VehicleDisplay.fromDriverProfile(driverProfile);
            _vehicleDisplay = vehicle.summary ?? '—';
            _vehicleIcon = vehicle.icon;
            _profilePictureUrl = driverProfile['profile_picture']?.toString();
          } else {
            _vehicleDisplay = '—';
          }

          _applyWalletFromProfile(profile['wallet']);
        });
        final available = DriverAvailability.fromProfile(profile);
        if (available == true && _canWork) {
          final wasOnline = _isOnline;
          if (!wasOnline) {
            setState(() => _isOnline = true);
            _startActiveRideCheck();
            unawaited(getIt<DriverLocationHeartbeat>().start(
              highAccuracy: _hasActiveDelivery,
            ));
            _startAvailableRequestsPoll();
          }
        }
      } else {
        final name = await _secureStorage.getUserName();
        if (mounted) setState(() => _userName = name ?? 'Courier');
      }
    } catch (_) {
      if (mounted) {
        final name = await _secureStorage.getUserName();
        setState(() => _userName = name ?? 'Courier');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    _scheduleMapPaddingUpdate();
    return Scaffold(
      body: Stack(
        children: [
          Positioned.fill(
            // Only the map rebuilds as the rider's marker moves.
            child: ListenableBuilder(
              listenable: _selfMotion,
              builder: (context, _) => GoogleMap(
                initialCameraPosition: CameraPosition(
                  target: _userPosition != null
                      ? LatLng(_userPosition!.latitude, _userPosition!.longitude)
                      : _defaultMapCenter,
                  zoom: _userPosition != null ? 14 : _defaultMapZoom,
                ),
                onMapCreated: (controller) {
                  _googleMapController = controller;
                  if (_onTrip) {
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (mounted) _loadActiveDrivingRoute(fitCamera: true);
                    });
                  }
                },
                onCameraMoveStarted: () {
                  _userMovedCamera = true;
                },
                padding: _mapUiPadding,
                myLocationEnabled: true,
                myLocationButtonEnabled: false,
                zoomControlsEnabled: true,
                scrollGesturesEnabled: true,
                zoomGesturesEnabled: true,
                tiltGesturesEnabled: true,
                rotateGesturesEnabled: true,
                mapToolbarEnabled: false,
                markers: _mapMarkers,
                polylines: _mapPolylines,
                polygons: _demandOverlayOn && _heatmapAvailable
                    ? _heatmapPolygons
                    : const <Polygon>{},
              ),
            ),
          ),
          Positioned(
            bottom: _mapBottomPadding + 16,
            right: 16,
            child: Material(
              elevation: 4,
              borderRadius: BorderRadius.circular(8),
              child: IconButton(
                icon: const Icon(Icons.my_location),
                onPressed: _requestAndUseLocation,
                tooltip: 'Refresh my location',
                style: IconButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: Colors.orange,
                ),
              ),
            ),
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SafeArea(
              bottom: false,
              child: KeyedSubtree(
                key: _mapChromeTopKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                      child: Material(
                        elevation: 2,
                        borderRadius: BorderRadius.circular(16),
                        color: Colors.white,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          child: Row(
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: Image.asset(
                                  'assets/images/logo.jpg',
                                  height: 36,
                                  fit: BoxFit.contain,
                                  errorBuilder: (_, __, ___) => const Icon(
                                    Icons.inventory_2,
                                    size: 32,
                                    color: Colors.orange,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              _buildWalletChip(
                                backgroundColor:
                                    Colors.orange.withValues(alpha: 0.12),
                                iconColor: Colors.orange.shade700,
                                textColor: Colors.orange.shade800,
                              ),
                              const SizedBox(width: 4),
                              Stack(
                                clipBehavior: Clip.none,
                                children: [
                                  IconButton(
                                    icon: const Icon(Icons.message_outlined),
                                    onPressed: _openChatInbox,
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(
                                      minWidth: 36,
                                      minHeight: 36,
                                    ),
                                    tooltip: 'chat.messages'.tr(),
                                  ),
                                  if (_chatUnreadCount > 0)
                                    Positioned(
                                      right: 4,
                                      top: 4,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 5,
                                          vertical: 1,
                                        ),
                                        decoration: BoxDecoration(
                                          color: Colors.red,
                                          borderRadius:
                                              BorderRadius.circular(10),
                                        ),
                                        constraints: const BoxConstraints(
                                          minWidth: 16,
                                          minHeight: 16,
                                        ),
                                        child: Text(
                                          _chatUnreadCount > 99
                                              ? '99+'
                                              : '$_chatUnreadCount',
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 10,
                                            fontWeight: FontWeight.bold,
                                          ),
                                          textAlign: TextAlign.center,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                              const NotificationsBellButton(),
                            ],
                          ),
                        ),
                      ),
                    ),
                    if (_hasActiveDelivery)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                        child: Material(
                          elevation: 4,
                          borderRadius: BorderRadius.circular(12),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 12,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.orange.shade700,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  _deliveryStatus == 'in_transit'
                                      ? Icons.navigation
                                      : _deliveryStatus == 'arrived_pickup'
                                          ? Icons.inventory_2
                                          : Icons.directions,
                                  color: Colors.white,
                                  size: 22,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    _serverNavigation?.label?.isNotEmpty ==
                                            true
                                        ? 'Navigate: ${_serverNavigation!.label}'
                                        : _deliveryStatus == 'in_transit'
                                            ? 'Delivering to customer'
                                            : _deliveryStatus ==
                                                    'arrived_pickup'
                                                ? 'At pickup — collect the package, then start'
                                                : _isStreetPickup
                                                    ? 'Ready to start — then deliver'
                                                    : 'Head to pickup location',
                                    style: const TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w600,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                                IconButton(
                                  onPressed: _openServerNavigation,
                                  icon: const Icon(
                                    Icons.open_in_new,
                                    color: Colors.white,
                                    size: 20,
                                  ),
                                  tooltip: 'Open in Maps',
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints(
                                    minWidth: 36,
                                    minHeight: 36,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    if (!_hasActiveDelivery && _activeFood != null)
                      FoodNavigateBanner(order: _activeFood!),
                    if (_showPhase3Chips) _buildPhase3Chips(),
                  ],
                ),
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: SafeArea(
              top: false,
              child: KeyedSubtree(
                key: _mapChromeBottomKey,
                child: _hasActiveDelivery
                    ? _buildActiveDeliveryCard()
                    : _activeFood != null
                        ? _buildFoodTripCard(_activeFood!)
                        : _buildDefaultBottomCard(),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _openAvailableDeliveries() async {
    final accepted = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (context) => const AvailableDeliveriesScreen(),
      ),
    );
    _refreshAvailableOrdersCount();
    if (accepted == true) {
      await _activateAcceptedDeliveryFromCache();
    }
  }

  Future<void> _openStreetPickup() async {
    if (_hasActiveDelivery) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Finish or cancel your active delivery first.'),
        ),
      );
      return;
    }
    final created = await Navigator.of(context).push<Map<String, dynamic>>(
      MaterialPageRoute(
        builder: (context) => const StreetPickupFormPage(),
      ),
    );
    if (created != null) {
      await _activateStreetPickupFromCreate(created);
    }
  }

  /// Seed active UI from street-pickup create response (order may not be
  /// readable via GET /driver/services/delivery/:id yet).
  Future<void> _activateStreetPickupFromCreate(
    Map<String, dynamic> order,
  ) async {
    final id = _asInt(order['id']);
    if (id == null) {
      await _activateAcceptedDeliveryFromCache();
      return;
    }
    await getIt<ActiveDeliveryCache>().saveDeliveryId(id);
    if (!mounted) return;
    _markJustActivated(id);
    final applied = _applyDeliveryPayload(id, {
      ...order,
      'is_street_pickup': true,
      'reason_code': order['reason_code'] ?? 'street_pickup',
    });
    if (!applied) {
      await _activateAcceptedDeliveryFromCache();
      return;
    }
    // Soft-refresh from orders/active (not delivery-service detail).
    unawaited(_tryApplyActiveOrder(id));
  }

  /// Immediately switch home UI to the just-accepted delivery, then refresh.
  Future<void> _activateAcceptedDeliveryFromCache() async {
    final id = await getIt<ActiveDeliveryCache>().getDeliveryId();
    if (id == null || !mounted) {
      await _checkActiveDeliveryAndSync();
      return;
    }
    _markJustActivated(id);
    setState(() {
      _hasActiveDelivery = true;
      _activeDeliveryId = id;
      _isRestoringActiveDelivery = true;
      _deliveryStatus = 'accepted';
    });
    _stopAvailableRequestsPoll();
    unawaited(getIt<DriverLocationHeartbeat>().setHighAccuracy(true));
    // Prefer detail by id first — do not wait for current-status lag.
    final ok = await _loadDeliveryDetail(id, silent: false);
    if (!mounted) return;
    if (ok) {
      setState(() => _isRestoringActiveDelivery = false);
    } else {
      // Keep optimistic active card; do not clear via empty current-status.
      setState(() => _isRestoringActiveDelivery = false);
    }
  }

  Widget _buildDefaultBottomCard() {
    return Material(
      elevation: 12,
      shadowColor: Colors.black26,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      child: Container(
        width: double.infinity,
        decoration: BoxDecoration(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: _isOnline
                ? [Colors.orange.shade600, Colors.deepOrange.shade800]
                : [Colors.orange.shade700, Colors.deepOrange.shade700],
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              _buildAvailabilityHeader(),
              const SizedBox(height: 14),
              _buildOnlineToggleRow(),
              if (_assignedFoodOrders.isNotEmpty) ...[
                const SizedBox(height: 12),
                _buildAssignedOrdersBanner(),
              ],
              if (_isOnline) ...[
                if (!_locationAlwaysGranted) ...[
                  const SizedBox(height: 8),
                  GestureDetector(
                    onTap: () async {
                      final permission = await _locationService
                          .requestBackgroundLocationIfNeeded(
                        context,
                        userInitiated: true,
                      );
                      if (!mounted) return;
                      setState(
                        () => _locationAlwaysGranted = permission.always,
                      );
                    },
                    child: Text(
                      'Background location is off — nearby offers may stop when you leave the app.',
                      style: TextStyle(
                        fontSize: 12,
                        color: Colors.white.withValues(alpha: 0.9),
                        decoration: TextDecoration.underline,
                        decorationColor: Colors.white.withValues(alpha: 0.9),
                      ),
                    ),
                  ),
                ],
                if (getIt<DriverLocationHeartbeat>().isLocationStale) ...[
                  const SizedBox(height: 8),
                  GestureDetector(
                    onTap: () => _locationService.showPermissionSettingsDialog(
                      context,
                      message:
                          'Location is not updating. Enable location and Always permission so you stay eligible for nearby offers.',
                    ),
                    child: const Text(
                      'Location not updating — tap to open settings',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                        decoration: TextDecoration.underline,
                      ),
                    ),
                  ),
                ],
                if (_dispatchMessage != null) ...[
                  const SizedBox(height: 10),
                  DispatchMessageBanner(
                    message: _dispatchMessage!,
                    dark: true,
                  ),
                ],
                const SizedBox(height: 10),
                _buildAvailableDeliveriesButton(),
                const SizedBox(height: 10),
                _buildStreetPickupButton(),
                const SizedBox(height: 8),
                _buildAvailableFoodOrdersButton(),
              ] else ...[
                const SizedBox(height: 8),
                Text(
                  'Go online to start receiving delivery requests',
                  style: TextStyle(
                    fontSize: 13,
                    color: Colors.white.withValues(alpha: 0.85),
                    height: 1.4,
                  ),
                ),
              ],
              const SizedBox(height: 18),
              Divider(color: Colors.white.withValues(alpha: 0.25), height: 1),
              const SizedBox(height: 14),
              _buildProfileRow(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAvailabilityHeader() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: _isOnline ? 0.18 : 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.2),
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: _isOnline ? Colors.lightGreenAccent : Colors.white54,
              boxShadow: _isOnline
                  ? [
                      BoxShadow(
                        color: Colors.lightGreenAccent.withValues(alpha: 0.6),
                        blurRadius: 8,
                        spreadRadius: 1,
                      ),
                    ]
                  : null,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              _isOnline
                  ? 'You\'re online — ready for nearby deliveries'
                  : 'You are currently offline',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: Colors.white.withValues(alpha: 0.95),
              ),
            ),
          ),
          if (_isOnline)
            Icon(
              Icons.wifi_tethering,
              size: 18,
              color: Colors.white.withValues(alpha: 0.9),
            ),
        ],
      ),
    );
  }

  Widget _buildOnlineToggleRow() {
    return Row(
      children: [
        Text(
          _isOnline ? 'Go Offline' : 'Go Online',
          style: const TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.bold,
            color: Colors.white,
          ),
        ),
        const Spacer(),
        if (_isUpdatingAvailability)
          const SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: Colors.white,
            ),
          )
        else
          Switch(
            value: _isOnline,
            onChanged: !_canWork ? null : _setAvailability,
            activeThumbColor: Colors.white,
            activeTrackColor: Colors.green.shade300,
            inactiveThumbColor: Colors.white,
            inactiveTrackColor: Colors.white.withValues(alpha: 0.35),
          ),
      ],
    );
  }

  /// Legacy food list (cities without system dispatch; food offers in
  /// dispatch cities arrive as full-screen offers instead).
  Future<void> _openAvailableFoodOrders() async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const AvailableFoodOrdersPage()),
    );
    if (mounted) unawaited(_refreshAssignedFoodOrders());
  }

  Widget _buildAvailableFoodOrdersButton() {
    return Material(
      color: Colors.white,
      elevation: 3,
      shadowColor: Colors.black26,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        key: const ValueKey('available-food-orders-button'),
        onTap: _openAvailableFoodOrders,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              Icon(
                Icons.restaurant_rounded,
                color: Colors.orange.shade800,
                size: 22,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'food_orders.open_button'.tr(),
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: Colors.grey.shade900,
                  ),
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                size: 22,
                color: Colors.orange.shade700,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAvailableDeliveriesButton() {
    return Material(
      color: Colors.white,
      elevation: 3,
      shadowColor: Colors.black26,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: _openAvailableDeliveries,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              Icon(
                Icons.local_shipping_rounded,
                color: Colors.orange.shade800,
                size: 22,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Available deliveries',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: Colors.grey.shade900,
                  ),
                ),
              ),
              Container(
                constraints: const BoxConstraints(minWidth: 28),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.orange.shade700,
                  borderRadius: BorderRadius.circular(12),
                ),
                alignment: Alignment.center,
                child: Text(
                  '$_availableDeliveries',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Icon(
                Icons.chevron_right_rounded,
                size: 22,
                color: Colors.orange.shade700,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStreetPickupButton() {
    return Material(
      color: Colors.white,
      elevation: 3,
      shadowColor: Colors.black26,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: _openStreetPickup,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              Icon(
                Icons.hail_rounded,
                color: Colors.orange.shade800,
                size: 22,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Street pickup',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: Colors.grey.shade900,
                  ),
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                size: 22,
                color: Colors.orange.shade700,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildProfileRow() {
    return InkWell(
      onTap: () {
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (context) => const DeliveryProfilePage(),
          ),
        );
      },
      borderRadius: BorderRadius.circular(12),
      child: Row(
        children: [
          CircleAvatar(
            radius: 26,
            backgroundColor: Colors.white.withValues(alpha: 0.3),
            // foregroundImage: if the photo fails to load (broken URL), the
            // initial underneath shows instead of an empty circle.
            foregroundImage: _profilePictureUrl != null &&
                    _profilePictureUrl!.isNotEmpty
                ? NetworkImage(_profilePictureUrl!)
                : null,
            onForegroundImageError: _profilePictureUrl != null &&
                    _profilePictureUrl!.isNotEmpty
                ? (_, __) {}
                : null,
            child: Text(
              _userName.isNotEmpty ? _userName[0].toUpperCase() : 'C',
              style: const TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.bold,
                color: Colors.white,
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _userName,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 2),
                Row(
                  children: [
                    Icon(
                      _vehicleIcon,
                      size: 15,
                      color: Colors.white.withValues(alpha: 0.9),
                    ),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        _vehicleDisplay,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          color: Colors.white.withValues(alpha: 0.9),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Icon(
            Icons.chevron_right,
            color: Colors.white.withValues(alpha: 0.8),
          ),
        ],
      ),
    );
  }

  Widget _buildBranchHandoffCard() {
    return BranchHandoffCard(
      handoff: _branchHandoff!,
      isResending: _isResendingHandoffSms,
      resendLimitReached: _handoffResendLimitReached,
      resendSecondsRemaining: _handoffResendSecondsRemaining,
      onResend: _resendBranchHandoffSms,
    );
  }

  /// An API without `collection` on the detail cannot tell a parcel the
  /// sender paid at pickup from one still owed at the door (both are `cash`);
  /// the parcel extras can, so ask once per delivery.
  Future<void> _loadTripPaymentExtras(int deliveryId, bool isStreetPickup) async {
    _tripPaymentExtrasFor = deliveryId;
    try {
      final extras = ParcelExtras.fromResponse(
        await getIt<ApiService>().getParcelExtras(deliveryId),
      );
      final payload = _tripPaymentPayload;
      if (!mounted ||
          extras == null ||
          payload == null ||
          _activeDeliveryId != deliveryId) {
        return;
      }
      setState(() {
        _tripPaymentExtras = extras;
        _tripPayment = TripPayment.forParcel(
          payload,
          isStreetPickup: isStreetPickup,
          extras: extras,
        );
      });
    } catch (_) {
      // Not a v2 parcel / offline: the badge stays as the detail said.
    }
  }

  /// "CASH ON DELIVERY - collect ETB 450 from the customer", or "Paid".
  /// The amount is shown only when it is the figure actually collected.
  Widget? _buildTripPaymentBadge() {
    final payment = _tripPayment;
    String? money() => payment.amount == null
        ? null
        : AppCurrency.format(
            payment.amount,
            currency: AppCurrency.resolve(payment.currency),
          );
    switch (payment.kind) {
      case TripPaymentKind.collectAtDropoff:
        final amount = money();
        return TripPaymentBadge.cash(
          title: 'CASH ON DELIVERY',
          detail: amount == null
              ? 'Collect the payment from the customer'
              : 'Collect $amount from the customer',
        );
      case TripPaymentKind.collectAtPickup:
        final amount = money();
        return TripPaymentBadge.cash(
          title: 'CASH AT PICKUP',
          detail: amount == null
              ? 'Collect the payment from the sender before pickup'
              : 'Collect $amount from the sender before pickup',
        );
      case TripPaymentKind.nothingToCollect:
        return const TripPaymentBadge.paid(title: 'Paid — nothing to collect');
      case TripPaymentKind.unknown:
        return null;
    }
  }

  Widget _buildActiveDeliveryCard() {
    if (_isRestoringActiveDelivery &&
        (_pickupAddress == null || _pickupAddress!.isEmpty) &&
        (_dropoffAddress == null || _dropoffAddress!.isEmpty)) {
      return Material(
        elevation: 8,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        child: Container(
          width: double.infinity,
          decoration: BoxDecoration(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Colors.orange.shade700, Colors.deepOrange.shade700],
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Row(
              children: [
                const SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.5,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    'Restoring active delivery…',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: Colors.white.withOpacity(0.95),
                    ),
                  ),
                ),
                if (_activeDeliveryId != null)
                  Text(
                    '#$_activeDeliveryId',
                    style: TextStyle(
                      fontSize: 12,
                      color: Colors.white.withOpacity(0.85),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    }

    String statusLabel;
    switch (_deliveryStatus) {
      case 'arrived_pickup':
        statusLabel = 'At pickup location';
        break;
      case 'in_transit':
        statusLabel = 'In transit to customer';
        break;
      default:
        statusLabel =
            _isStreetPickup ? 'Street pickup — ready to start' : 'Delivery accepted';
    }

    return Material(
      elevation: 8,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      child: Container(
        width: double.infinity,
        decoration: BoxDecoration(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Colors.orange.shade700, Colors.deepOrange.shade700],
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.local_shipping, color: Colors.white, size: 20),
                  const SizedBox(width: 8),
                  Text(
                    'Active delivery',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: Colors.white.withOpacity(0.95)),
                  ),
                  const Spacer(),
                  if (_activeCallPhone != null && _activeCallPhone!.isNotEmpty)
                    IconButton(
                      onPressed: _callActiveContact,
                      icon: const Icon(Icons.call, color: Colors.white, size: 22),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                      tooltip: _callReceiver ? 'Call receiver' : 'Call sender',
                    ),
                  // Parcel chat route: a street pickup has none (its id is
                  // an order id), and the customer is a phone call away.
                  if (!_isStreetPickup)
                  IconButton(
                    onPressed: _openActiveDeliveryChat,
                    icon: const Icon(Icons.message_outlined, color: Colors.white, size: 22),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                    tooltip: 'chat.chat_with_customer'.tr(),
                  ),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: Colors.white.withOpacity(0.2),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        statusLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Colors.white),
                      ),
                    ),
                  ),
                ],
              ),
              if (_customerName != null && _customerName!.isNotEmpty) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        _customerName!,
                        style: TextStyle(fontSize: 13, color: Colors.white.withOpacity(0.95)),
                      ),
                    ),
                    // IN-APP CALLING IS OFFERED ALONGSIDE THE PHONE NETWORK,
                    // not instead of it. The number works today; in-app will
                    // not carry a call on mobile data until a TURN relay is
                    // running, and replacing a channel that works with one
                    // that does not yet is a regression however much nicer
                    // the new one is.
                    if (_customerUserId != null)
                      IconButton(
                        key: const ValueKey('call-customer-in-app'),
                        tooltip: 'Call in the app',
                        icon: const Icon(Icons.wifi_calling_3_rounded, color: Colors.white),
                        onPressed: () => startOutgoingCall(
                          context,
                          calleeId: _customerUserId!,
                          displayName: _customerName,
                        ),
                      ),
                  ],
                ),
              ],
              if (_buildTripPaymentBadge() case final badge?) ...[
                const SizedBox(height: 10),
                badge,
              ],
              if (_activeOrderNumber != null) ...[
                const SizedBox(height: 8),
                Text(
                  'Order $_activeOrderNumber',
                  style: const TextStyle(
                    fontSize: 15,
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
              if (_packageDescription != null) ...[
                const SizedBox(height: 4),
                Text(
                  'Package: $_packageDescription',
                  style: TextStyle(fontSize: 12, color: Colors.white.withOpacity(0.9)),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
              if (_pickupAddress != null && _pickupAddress!.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  'Pickup: $_pickupAddress',
                  style: TextStyle(fontSize: 12, color: Colors.white.withOpacity(0.9)),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
              if (_dropoffAddress != null && _dropoffAddress!.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  'Dropoff: $_dropoffAddress',
                  style: TextStyle(fontSize: 12, color: Colors.white.withOpacity(0.9)),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
              if (_paymentLabel != null && _paymentLabel!.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  'Payment: $_paymentLabel${_otpRequired ? ' · OTP required' : ''}',
                  style: TextStyle(fontSize: 12, color: Colors.white.withOpacity(0.9)),
                ),
              ],
              if (_pricing?.zone != null || _pricing?.routeBasis != null) ...[
                const SizedBox(height: 4),
                Text(
                  [
                    if (_pricing?.zone?.name != null)
                      '${_pricing?.zone?.name}${_pricing?.zone?.version != null ? ' v${_pricing?.zone?.version}' : ''}',
                    if (_pricing?.routeBasis != null) _pricing?.routeBasis,
                  ].where((s) => s != null && s.toString().isNotEmpty).join(' · '),
                  style: TextStyle(fontSize: 12, color: Colors.white.withOpacity(0.85)),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
              if (_branchHandoff?.isAwaitingTeller == true) ...[
                const SizedBox(height: 16),
                _buildBranchHandoffCard(),
              ],

              // accepted → Arrive (normal) or Start (street pickup) + Cancel
              if (_deliveryStatus == 'accepted') ...[
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: _isCancellingOrder ? null : _cancelOrder,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.white,
                          side: const BorderSide(color: Colors.white70),
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                        child: _isCancellingOrder
                            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                            : const Text('Cancel'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      flex: 2,
                      child: ElevatedButton(
                        onPressed: _isStreetPickup
                            ? (_isStartingDelivery ||
                                    _branchHandoff?.isAwaitingTeller == true
                                ? null
                                : _startDelivery)
                            : (_isArrivingPickup ? null : _arriveAtPickup),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.white,
                          foregroundColor: Colors.deepOrange.shade700,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                        child: (_isStreetPickup ? _isStartingDelivery : _isArrivingPickup)
                            ? SizedBox(
                                width: 22,
                                height: 22,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.deepOrange.shade700,
                                ),
                              )
                            : Text(
                                _isStreetPickup
                                    ? 'Photo & start'
                                    : 'Arrive at Pickup',
                              ),
                      ),
                    ),
                  ],
                ),
              ],

              // arrived_pickup → Start Delivery (normal flow only)
              if (_deliveryStatus == 'arrived_pickup') ...[
                // Phase 10: optional private pickup photo (v2 parcels only).
                ParcelPickupPhotoAction(
                  key: ValueKey('parcel_pickup_photo_$_activeDeliveryId'),
                  deliveryId: _activeDeliveryId,
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: _isStartingDelivery ||
                            _branchHandoff?.isAwaitingTeller == true
                        ? null
                        : _startDelivery,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.white,
                      foregroundColor: Colors.deepOrange.shade700,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    child: _isStartingDelivery
                        ? SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.deepOrange.shade700))
                        : const Text('Start Delivery'),
                  ),
                ),
              ],

              // in_transit → Complete Delivery (opens completion + OTP/payment page)
              if (_deliveryStatus == 'in_transit') ...[
                const SizedBox(height: 16),
                SlideToConfirmButton(
                  label: 'Slide to complete delivery',
                  backgroundColor: Colors.white,
                  foregroundColor: Colors.deepOrange.shade800,
                  thumbColor: Colors.deepOrange.shade700,
                  thumbIconColor: Colors.white,
                  onConfirmed: () => _openCompletionPage(),
                ),
                // The walk-up customer can vanish mid-trip; before this there
                // was no way out of an in-transit street pickup.
                if (_isStreetPickup) ...[
                  const SizedBox(height: 8),
                  Center(
                    child: TextButton.icon(
                      onPressed: _isCancellingOrder ? null : _cancelOrder,
                      style: TextButton.styleFrom(foregroundColor: Colors.white),
                      icon: _isCancellingOrder
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                            )
                          : const Icon(Icons.person_off_outlined, size: 18),
                      label: const Text('Customer not available / cancel'),
                    ),
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }
}
