import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:hudhud_delivery_driver/core/di/service_locator.dart';
import 'package:hudhud_delivery_driver/core/models/street_pickup.dart';
import 'package:hudhud_delivery_driver/core/services/active_delivery_cache.dart';
import 'package:hudhud_delivery_driver/core/services/api_service.dart';
import 'package:hudhud_delivery_driver/core/services/driver_location_heartbeat.dart';
import 'package:hudhud_delivery_driver/core/services/location_service.dart';
import 'package:hudhud_delivery_driver/core/utils/app_currency.dart';
import 'package:hudhud_delivery_driver/core/utils/error_handler.dart';
import 'package:hudhud_delivery_driver/core/utils/ethiopian_phone_number.dart';
import 'package:hudhud_delivery_driver/core/utils/json_parse.dart';
import 'package:hudhud_delivery_driver/core/utils/payment_idempotency.dart';

/// Which point the map pin and the search box are editing.
enum StreetPickupPoint { pickup, dropoff }

/// A chosen point: coordinates plus the address the rider sees and the order
/// stores.
class StreetPickupStop {
  const StreetPickupStop({required this.position, required this.label});

  final LatLng position;
  final String label;

  StreetPickupStop copyWith({LatLng? position, String? label}) =>
      StreetPickupStop(
        position: position ?? this.position,
        label: label ?? this.label,
      );
}

/// Create a street pickup on one screen.
///
/// The map is always usable: drag it and the pin sets the point being edited,
/// with its address filled in from the server. Typing in an address field
/// searches as you type (through the API, so no app key can block it); a
/// suggestion moves the map there. Pickup starts at the rider's position and
/// can be changed the same way. The price shown is the one the order gets.
///
/// Pops the created order map (as the old two-screen flow did), which the
/// home page turns into the active job.
class StreetPickupFormPage extends StatefulWidget {
  const StreetPickupFormPage({super.key});

  @override
  State<StreetPickupFormPage> createState() => _StreetPickupFormPageState();
}

class _StreetPickupFormPageState extends State<StreetPickupFormPage> {
  static const LatLng _addisFallback = LatLng(8.9806, 38.7578);
  static const Duration _searchDebounce = Duration(milliseconds: 350);
  static const Duration _quoteDebounce = Duration(milliseconds: 500);
  static const Color _pickupColor = Color(0xFF2E7D32);
  static const Color _dropoffColor = Color(0xFFF55905);

  final _formKey = GlobalKey<FormState>();
  final _phoneController = TextEditingController();
  final _nameController = TextEditingController();
  final _receiverPhoneController = TextEditingController();
  final _receiverNameController = TextEditingController();
  final _notesController = TextEditingController();
  final _itemController = TextEditingController();

  /// Someone other than the customer takes the item at the drop-off. Their
  /// phone gets the delivery code, and the rider calls them on arrival.
  bool _otherReceiver = false;
  final _pickupController = TextEditingController();
  final _dropoffController = TextEditingController();
  final _pickupFocus = FocusNode();
  final _dropoffFocus = FocusNode();

  /// Minted once: a retry after a timeout returns the same order.
  late final String _idempotencyKey = PaymentIdempotency.streetPickupKey();

  GoogleMapController? _map;
  LatLng? _cameraTarget;
  bool _userMovedMap = false;
  bool _programmaticMove = false;

  StreetPickupPoint _active = StreetPickupPoint.dropoff;
  StreetPickupStop? _pickup;
  StreetPickupStop? _dropoff;

  /// True while the pickup is still "where I am now" (not chosen by hand).
  bool _pickupIsMyLocation = true;

  List<PlaceResult> _results = const [];
  bool _searching = false;
  String? _searchError;
  Timer? _searchTimer;
  int _searchSeq = 0;

  bool _resolvingAddress = false;
  int _reverseSeq = 0;

  StreetPickupQuote? _quote;
  bool _quoting = false;
  String? _quoteError;
  Timer? _quoteTimer;
  int _quoteSeq = 0;

  bool _submitting = false;
  bool _loadingStart = true;

  ApiService get _api => getIt<ApiService>();

  @override
  void initState() {
    super.initState();
    _pickupFocus.addListener(() {
      if (_pickupFocus.hasFocus) _activate(StreetPickupPoint.pickup);
    });
    _dropoffFocus.addListener(() {
      if (_dropoffFocus.hasFocus) _activate(StreetPickupPoint.dropoff);
    });
    unawaited(_startAtMyLocation());
  }

  @override
  void dispose() {
    _searchTimer?.cancel();
    _quoteTimer?.cancel();
    for (final c in [
      _phoneController,
      _nameController,
      _receiverPhoneController,
      _receiverNameController,
      _notesController,
      _itemController,
      _pickupController,
      _dropoffController,
    ]) {
      c.dispose();
    }
    _pickupFocus.dispose();
    _dropoffFocus.dispose();
    _map?.dispose();
    super.dispose();
  }

  // ── where am I ──────────────────────────────────────────────────────

  Future<LatLng?> _myPosition() async {
    final heartbeat = getIt<DriverLocationHeartbeat>().lastLatLng;
    if (heartbeat != null) {
      return LatLng(heartbeat.latitude, heartbeat.longitude);
    }
    try {
      final pos = await LocationService().getCurrentLocation();
      if (pos != null) return LatLng(pos.latitude, pos.longitude);
    } catch (_) {}
    return null;
  }

  Future<void> _startAtMyLocation() async {
    final me = await _myPosition();
    if (!mounted) return;
    setState(() {
      _cameraTarget = me ?? _addisFallback;
      _loadingStart = false;
      if (me != null) {
        _pickup = StreetPickupStop(position: me, label: 'My location');
        _pickupController.text = 'My location';
      }
    });
    if (me != null) unawaited(_fillAddress(StreetPickupPoint.pickup, me));
  }

  Future<void> _useMyLocationForPickup() async {
    final me = await _myPosition();
    if (!mounted) return;
    if (me == null) {
      _snack('Could not read your GPS. Turn on location, or move the map.');
      return;
    }
    setState(() {
      _pickupIsMyLocation = true;
      _pickup = StreetPickupStop(position: me, label: 'My location');
      _pickupController.text = 'My location';
      _results = const [];
    });
    _activate(StreetPickupPoint.pickup, moveMap: true);
    unawaited(_fillAddress(StreetPickupPoint.pickup, me));
    _scheduleQuote();
  }

  // ── the point being edited ──────────────────────────────────────────

  TextEditingController _controllerFor(StreetPickupPoint p) =>
      p == StreetPickupPoint.pickup ? _pickupController : _dropoffController;

  StreetPickupStop? _stopFor(StreetPickupPoint p) =>
      p == StreetPickupPoint.pickup ? _pickup : _dropoff;

  void _setStop(StreetPickupPoint p, StreetPickupStop? stop) {
    if (p == StreetPickupPoint.pickup) {
      _pickup = stop;
    } else {
      _dropoff = stop;
    }
  }

  void _activate(StreetPickupPoint p, {bool moveMap = false}) {
    if (_active != p) {
      setState(() {
        _active = p;
        _results = const [];
        _searchError = null;
      });
    }
    final stop = _stopFor(p);
    if ((moveMap || _active == p) && stop != null) {
      unawaited(_moveMap(stop.position));
    }
  }

  Future<void> _moveMap(LatLng to) async {
    final map = _map;
    if (map == null) return;
    _programmaticMove = true;
    try {
      await map.animateCamera(CameraUpdate.newLatLngZoom(to, 16));
    } catch (_) {
    } finally {
      // Let onCameraIdle fire for the animation before listening again.
      await Future<void>.delayed(const Duration(milliseconds: 400));
      _programmaticMove = false;
    }
  }

  void _onCameraIdle() {
    final target = _cameraTarget;
    if (_programmaticMove || !_userMovedMap || target == null) return;
    _userMovedMap = false;
    final p = _active;
    setState(() {
      _setStop(p, StreetPickupStop(position: target, label: 'Pinned location'));
      if (p == StreetPickupPoint.pickup) _pickupIsMyLocation = false;
      _results = const [];
    });
    unawaited(_fillAddress(p, target));
    _scheduleQuote();
  }

  /// Puts a readable address for [point] in that point's field.
  Future<void> _fillAddress(StreetPickupPoint p, LatLng point) async {
    final seq = ++_reverseSeq;
    setState(() => _resolvingAddress = true);
    String? address;
    try {
      address = await _api.reversePlace(point.latitude, point.longitude);
    } catch (_) {}
    // A newer lookup is in flight: it owns the spinner and the field.
    if (!mounted || seq != _reverseSeq) return;
    final stop = _stopFor(p);
    // Only if that point has not moved on since.
    if (stop == null || stop.position != point) {
      setState(() => _resolvingAddress = false);
      return;
    }
    final label = (address == null || address.isEmpty)
        ? '${point.latitude.toStringAsFixed(5)}, ${point.longitude.toStringAsFixed(5)}'
        : address;
    setState(() {
      _resolvingAddress = false;
      _setStop(p, stop.copyWith(label: label));
      if (!(p == StreetPickupPoint.pickup && _pickupIsMyLocation)) {
        _controllerFor(p).text = label;
      }
    });
  }

  // ── search ──────────────────────────────────────────────────────────

  void _onQueryChanged(StreetPickupPoint p, String text) {
    if (p == StreetPickupPoint.pickup) _pickupIsMyLocation = false;
    _searchTimer?.cancel();
    final query = text.trim();
    if (query.length < 2) {
      setState(() {
        _results = const [];
        _searching = false;
        _searchError = null;
      });
      return;
    }
    _searchTimer = Timer(_searchDebounce, () => unawaited(_search(query)));
  }

  Future<void> _search(String query) async {
    final seq = ++_searchSeq;
    final bias = _stopFor(_active)?.position ??
        _pickup?.position ??
        _cameraTarget ??
        _addisFallback;
    setState(() {
      _searching = true;
      _searchError = null;
    });
    try {
      final results = await _api.searchPlaces(
        query,
        biasLatitude: bias.latitude,
        biasLongitude: bias.longitude,
      );
      if (!mounted || seq != _searchSeq) return;
      setState(() {
        _results = results;
        _searching = false;
        _searchError = results.isEmpty
            ? 'No match. Try another name, or move the map to the place.'
            : null;
      });
    } catch (_) {
      if (!mounted || seq != _searchSeq) return;
      setState(() {
        _results = const [];
        _searching = false;
        _searchError = 'Search is unavailable. Move the map to the place.';
      });
    }
  }

  void _choose(PlaceResult place) {
    FocusScope.of(context).unfocus();
    _searchSeq++;
    final p = _active;
    final point = LatLng(place.latitude, place.longitude);
    setState(() {
      _setStop(p, StreetPickupStop(position: point, label: place.label));
      if (p == StreetPickupPoint.pickup) _pickupIsMyLocation = false;
      _controllerFor(p).text = place.label;
      _results = const [];
      _searchError = null;
    });
    unawaited(_moveMap(point));
    _scheduleQuote();
    // After the pickup, the drop-off is the natural next thing to set.
    if (p == StreetPickupPoint.pickup && _dropoff == null) {
      _dropoffFocus.requestFocus();
    }
  }

  // ── price ───────────────────────────────────────────────────────────

  void _scheduleQuote() {
    _quoteTimer?.cancel();
    if (_dropoff == null) return;
    _quoteTimer = Timer(_quoteDebounce, () => unawaited(_loadQuote()));
  }

  Future<void> _loadQuote() async {
    final dropoff = _dropoff;
    if (dropoff == null) return;
    final pickup = _pickup;
    final seq = ++_quoteSeq;
    setState(() {
      _quoting = true;
      _quoteError = null;
    });
    try {
      final quote = await _api.quoteStreetPickup(
        deliveryLatitude: dropoff.position.latitude,
        deliveryLongitude: dropoff.position.longitude,
        pickupLatitude: pickup?.position.latitude,
        pickupLongitude: pickup?.position.longitude,
        pickupLocation: pickup?.label,
      );
      if (!mounted || seq != _quoteSeq) return;
      setState(() {
        _quote = quote;
        _quoting = false;
      });
    } on AppException catch (e) {
      if (!mounted || seq != _quoteSeq) return;
      setState(() {
        _quote = null;
        _quoting = false;
        _quoteError = _messageFor(e);
      });
    } catch (_) {
      if (!mounted || seq != _quoteSeq) return;
      setState(() {
        _quote = null;
        _quoting = false;
        _quoteError = 'Could not price this trip. It is priced again when you create it.';
      });
    }
  }

  // ── create ──────────────────────────────────────────────────────────

  bool get _walletBlocks => _quote?.wallet?.canCreate == false;

  /// A missing drop-off does not disable the button: tapping it shows what
  /// is missing, which a greyed-out button never explains.
  bool get _canSubmit => !_submitting && !_walletBlocks && !_quoting;

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    final dropoff = _dropoff;
    if (dropoff == null) {
      _snack('Set the drop-off: search for it, or move the map to it.');
      _dropoffFocus.requestFocus();
      return;
    }
    final phone = EthiopianPhoneNumber.tryNormalize(_phoneController.text);
    if (phone == null) return;
    String? receiverPhone;
    if (_otherReceiver) {
      receiverPhone =
          EthiopianPhoneNumber.tryNormalize(_receiverPhoneController.text);
      if (receiverPhone == null) return;
    }

    final dropoffText = _dropoffController.text.trim();
    final pickup = _pickup;
    final pickupText = _pickupIsMyLocation
        ? (pickup?.label ?? 'Driver current location')
        : _pickupController.text.trim();

    setState(() => _submitting = true);
    try {
      final data = await _api.createStreetPickupOrder(
        customerPhone: phone,
        customerName: _nameController.text,
        recipientPhone: receiverPhone,
        recipientName: _otherReceiver ? _receiverNameController.text : null,
        deliveryLocation: dropoffText.isNotEmpty ? dropoffText : dropoff.label,
        deliveryLatitude: dropoff.position.latitude,
        deliveryLongitude: dropoff.position.longitude,
        pickupLocation: pickupText,
        pickupLatitude: pickup?.position.latitude,
        pickupLongitude: pickup?.position.longitude,
        deliveryNotes: _notesController.text,
        itemDescription: _itemController.text,
        // Only used by the server if its pricing is switched off.
        totalAmount: _quote?.price,
        idempotencyKey: _idempotencyKey,
        clientReference: _idempotencyKey,
      );

      final order = JsonParse.toMap(data['order']);
      final orderId = JsonParse.toInt(order?['id'] ?? data['id']);
      if (orderId == null) {
        _snack('Order created. Pull to refresh the home screen.');
        return;
      }
      await getIt<ActiveDeliveryCache>().saveDeliveryId(orderId);
      if (!mounted) return;
      if (JsonParse.toBool(data['delivery_code_sent'])) {
        // Worded from who the server sent it to, not from the switch: a
        // receiver phone equal to the customer's is the customer.
        final toReceiver =
            data['delivery_code_sent_to']?.toString() == 'receiver';
        _snack(
          toReceiver
              ? 'The receiver was sent a 4-digit code. Ask for it at the drop-off.'
              : 'The customer was sent a 4-digit code. Ask for it at the drop-off.',
        );
      }
      Navigator.of(context).pop(order ?? <String, dynamic>{'id': orderId});
    } on AppException catch (e) {
      if (!mounted) return;
      _snack(_messageFor(e));
      // A wallet refusal also refreshes the quote so the banner shows it.
      if (_codeOf(e) == 'DRIVER_WALLET_INSUFFICIENT_FOR_COD') {
        unawaited(_loadQuote());
      }
    } catch (e) {
      if (!mounted) return;
      // Same key on retry: the server returns the order it already made.
      _snack(
        e is TimeoutException
            ? 'Request timed out. Tap Create again to retry safely.'
            : 'Something went wrong. You can retry safely.',
      );
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  String? _codeOf(AppException e) {
    final details = JsonParse.toMap(e.details);
    final code = details?['code']?.toString();
    return (code != null && code.isNotEmpty) ? code : e.code;
  }

  String _messageFor(AppException e) {
    final details = JsonParse.toMap(e.details);
    final errors = JsonParse.toMap(details?['errors']);
    if (errors != null && errors.isNotEmpty) {
      final first = errors.values.first;
      if (first is List && first.isNotEmpty) return first.first.toString();
      return first.toString();
    }
    switch (_codeOf(e)) {
      case 'DRIVER_ACTIVE_JOB_CONFLICT':
        return 'Finish or cancel your active job first.';
      case 'PICKUP_SERVICE_AREA_UNAVAILABLE':
        return 'The pickup is outside the area we serve.';
    }
    final message = details?['message']?.toString();
    return (message != null && message.isNotEmpty) ? message : e.message;
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  // ── UI ──────────────────────────────────────────────────────────────

  Set<Marker> get _markers {
    final markers = <Marker>{};
    // The point being edited is the centre pin; the other one is a marker.
    final other = _active == StreetPickupPoint.pickup ? _dropoff : _pickup;
    if (other != null) {
      markers.add(Marker(
        markerId: MarkerId(_active == StreetPickupPoint.pickup ? 'dropoff' : 'pickup'),
        position: other.position,
        icon: BitmapDescriptor.defaultMarkerWithHue(
          _active == StreetPickupPoint.pickup
              ? BitmapDescriptor.hueOrange
              : BitmapDescriptor.hueGreen,
        ),
      ));
    }
    return markers;
  }

  Set<Polyline> get _line {
    final a = _pickup;
    final b = _dropoff;
    if (a == null || b == null) return const {};
    return {
      Polyline(
        polylineId: const PolylineId('trip'),
        points: [a.position, b.position],
        width: 3,
        color: Colors.grey.shade600,
        patterns: [PatternItem.dash(18), PatternItem.gap(10)],
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final activeColor =
        _active == StreetPickupPoint.pickup ? _pickupColor : _dropoffColor;
    return Scaffold(
      appBar: AppBar(
        title: const Text('New street pickup'),
        backgroundColor: Colors.orange.shade700,
        foregroundColor: Colors.white,
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.only(bottom: 32),
          children: [
            _buildMap(activeColor),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildPointField(StreetPickupPoint.pickup),
                  const SizedBox(height: 10),
                  _buildPointField(StreetPickupPoint.dropoff),
                  _buildSearchResults(),
                  const SizedBox(height: 18),
                  _sectionTitle('Customer'),
                  const SizedBox(height: 8),
                  TextFormField(
                    controller: _phoneController,
                    keyboardType: TextInputType.phone,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(
                      labelText: 'Customer phone',
                      hintText: '09… or +2519…',
                      border: OutlineInputBorder(),
                      prefixIcon: Icon(Icons.phone_outlined),
                    ),
                    validator: EthiopianPhoneNumber.formValidator,
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _nameController,
                    textCapitalization: TextCapitalization.words,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(
                      labelText: 'Customer name (optional)',
                      border: OutlineInputBorder(),
                      prefixIcon: Icon(Icons.person_outline),
                    ),
                  ),
                  SwitchListTile(
                    key: const ValueKey('street-pickup-other-receiver'),
                    contentPadding: EdgeInsets.zero,
                    value: _otherReceiver,
                    onChanged: (v) => setState(() => _otherReceiver = v),
                    title: const Text('Someone else receives it'),
                    subtitle: const Text(
                      'If the order needs a delivery code, it goes to them.',
                    ),
                  ),
                  if (_otherReceiver) ...[
                    TextFormField(
                      key: const ValueKey('street-pickup-receiver-phone'),
                      controller: _receiverPhoneController,
                      keyboardType: TextInputType.phone,
                      textInputAction: TextInputAction.next,
                      decoration: const InputDecoration(
                        labelText: 'Receiver phone',
                        hintText: '09… or +2519…',
                        border: OutlineInputBorder(),
                        prefixIcon: Icon(Icons.phone_forwarded_outlined),
                      ),
                      validator: EthiopianPhoneNumber.formValidator,
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      controller: _receiverNameController,
                      textCapitalization: TextCapitalization.words,
                      textInputAction: TextInputAction.next,
                      decoration: const InputDecoration(
                        labelText: 'Receiver name (optional)',
                        border: OutlineInputBorder(),
                        prefixIcon: Icon(Icons.person_pin_outlined),
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  _sectionTitle("What's in the package?"),
                  const SizedBox(height: 8),
                  TextFormField(
                    key: const ValueKey('street-pickup-item'),
                    controller: _itemController,
                    maxLength: 300,
                    textCapitalization: TextCapitalization.sentences,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(
                      labelText: "What's in the package?",
                      hintText: 'e.g. 2 pairs of shoes in a box, documents…',
                      helperText: 'Not allowed: weapons, drugs, cash, '
                          'flammables, live animals.',
                      helperMaxLines: 2,
                      border: OutlineInputBorder(),
                      prefixIcon: Icon(Icons.inventory_2_outlined),
                    ),
                    validator: (v) => (v ?? '').trim().length < 3
                        ? "Say what's in the package"
                        : null,
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _notesController,
                    maxLines: 2,
                    maxLength: 500,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: const InputDecoration(
                      labelText: 'Notes for the drop-off (optional)',
                      hintText: 'Gate colour, floor, who receives it…',
                      border: OutlineInputBorder(),
                      prefixIcon: Icon(Icons.sticky_note_2_outlined),
                    ),
                  ),
                  const SizedBox(height: 8),
                  _buildQuote(),
                  const SizedBox(height: 16),
                  SizedBox(
                    height: 52,
                    child: ElevatedButton(
                      onPressed: _canSubmit ? _submit : null,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.orange.shade700,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: _submitting
                          ? const SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.5,
                                color: Colors.white,
                              ),
                            )
                          : Text(
                              _quote != null
                                  ? 'Create order · ${AppCurrency.format(_quote!.price, currency: _quote!.currency)}'
                                  : 'Create order',
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMap(Color activeColor) {
    final target = _cameraTarget;
    return SizedBox(
      height: 300,
      child: _loadingStart || target == null
          ? const Center(child: CircularProgressIndicator())
          : Stack(
              alignment: Alignment.center,
              children: [
                GoogleMap(
                  initialCameraPosition: CameraPosition(target: target, zoom: 16),
                  onMapCreated: (c) => _map = c,
                  onCameraMoveStarted: () {
                    if (!_programmaticMove) _userMovedMap = true;
                  },
                  onCameraMove: (pos) => _cameraTarget = pos.target,
                  onCameraIdle: _onCameraIdle,
                  markers: _markers,
                  polylines: _line,
                  myLocationEnabled: true,
                  myLocationButtonEnabled: false,
                  zoomControlsEnabled: false,
                  mapToolbarEnabled: false,
                  // Win the gesture arena over the scrolling page.
                  gestureRecognizers: <Factory<OneSequenceGestureRecognizer>>{
                    Factory<OneSequenceGestureRecognizer>(
                      () => EagerGestureRecognizer(),
                    ),
                  },
                ),
                IgnorePointer(
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 40),
                    child: Icon(
                      _active == StreetPickupPoint.pickup
                          ? Icons.trip_origin
                          : Icons.location_on,
                      size: _active == StreetPickupPoint.pickup ? 30 : 46,
                      color: activeColor,
                      shadows: const [
                        Shadow(blurRadius: 4, color: Colors.black38, offset: Offset(0, 2)),
                      ],
                    ),
                  ),
                ),
                Positioned(
                  top: 10,
                  left: 10,
                  right: 10,
                  child: Center(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.92),
                        borderRadius: BorderRadius.circular(20),
                        boxShadow: const [BoxShadow(blurRadius: 4, color: Colors.black12)],
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        child: Text(
                          _active == StreetPickupPoint.pickup
                              ? 'Move the map to set the PICKUP'
                              : 'Move the map to set the DROP-OFF',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: activeColor,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  right: 10,
                  bottom: 10,
                  child: FloatingActionButton.small(
                    heroTag: 'street-pickup-me',
                    backgroundColor: Colors.white,
                    foregroundColor: Colors.black87,
                    tooltip: 'Use my location for the pickup',
                    onPressed: _useMyLocationForPickup,
                    child: const Icon(Icons.my_location),
                  ),
                ),
                if (_resolvingAddress)
                  const Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: LinearProgressIndicator(minHeight: 2),
                  ),
              ],
            ),
    );
  }

  Widget _buildPointField(StreetPickupPoint p) {
    final isPickup = p == StreetPickupPoint.pickup;
    final active = _active == p;
    final color = isPickup ? _pickupColor : _dropoffColor;
    final stop = _stopFor(p);
    return TextFormField(
      controller: _controllerFor(p),
      focusNode: isPickup ? _pickupFocus : _dropoffFocus,
      textInputAction: TextInputAction.search,
      onChanged: (text) => _onQueryChanged(p, text),
      onTap: () => _activate(p, moveMap: true),
      validator: (value) {
        if (!isPickup && stop == null) {
          return 'Search for the drop-off, or move the map to it';
        }
        return null;
      },
      decoration: InputDecoration(
        labelText: isPickup ? 'Pickup' : 'Drop-off',
        hintText: isPickup ? 'Where the item is collected' : 'Search an address or place',
        border: const OutlineInputBorder(),
        enabledBorder: OutlineInputBorder(
          borderSide: BorderSide(
            color: active ? color : Colors.grey.shade400,
            width: active ? 2 : 1,
          ),
        ),
        focusedBorder: OutlineInputBorder(
          borderSide: BorderSide(color: color, width: 2),
        ),
        prefixIcon: Icon(
          isPickup ? Icons.trip_origin : Icons.location_on,
          color: color,
        ),
        suffixIcon: active && _searching
            ? const Padding(
                padding: EdgeInsets.all(12),
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              )
            : (isPickup && !_pickupIsMyLocation
                ? IconButton(
                    tooltip: 'Use my location',
                    icon: const Icon(Icons.my_location),
                    onPressed: _useMyLocationForPickup,
                  )
                : (stop != null
                    ? Icon(Icons.check_circle, color: color)
                    : null)),
        helperText: isPickup && _pickupIsMyLocation && stop != null && stop.label != 'My location'
            ? stop.label
            : null,
        helperMaxLines: 2,
      ),
    );
  }

  Widget _buildSearchResults() {
    if (_results.isEmpty && _searchError == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Material(
        elevation: 2,
        borderRadius: BorderRadius.circular(10),
        clipBehavior: Clip.antiAlias,
        child: _results.isEmpty
            ? ListTile(
                dense: true,
                leading: Icon(Icons.info_outline, color: Colors.grey.shade600),
                title: Text(_searchError!, style: const TextStyle(fontSize: 13)),
              )
            : Column(
                children: [
                  for (final place in _results.take(6)) ...[
                    ListTile(
                      dense: true,
                      leading: Icon(
                        Icons.place_outlined,
                        color: _active == StreetPickupPoint.pickup
                            ? _pickupColor
                            : _dropoffColor,
                      ),
                      title: Text(
                        place.name.isNotEmpty ? place.name : place.address,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: place.address.isNotEmpty && place.address != place.name
                          ? Text(
                              place.address,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            )
                          : null,
                      onTap: () => _choose(place),
                    ),
                    if (place != _results.take(6).last) const Divider(height: 1),
                  ],
                ],
              ),
      ),
    );
  }

  Widget _sectionTitle(String text) => Text(
        text,
        style: Theme.of(context)
            .textTheme
            .titleSmall
            ?.copyWith(fontWeight: FontWeight.w700),
      );

  Widget _buildQuote() {
    if (_dropoff == null) {
      return _infoBox(
        icon: Icons.touch_app_outlined,
        color: Colors.grey.shade700,
        text: 'Set the drop-off to see the price.',
      );
    }
    if (_quoting) {
      return _infoBox(
        icon: Icons.hourglass_top,
        color: Colors.grey.shade700,
        text: 'Pricing the trip…',
      );
    }
    if (_quoteError != null) {
      return _infoBox(
        icon: Icons.error_outline,
        color: Colors.orange.shade900,
        text: _quoteError!,
        action: TextButton(onPressed: _loadQuote, child: const Text('Retry')),
      );
    }
    final quote = _quote;
    if (quote == null) return const SizedBox.shrink();
    final wallet = quote.wallet;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.orange.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.orange.withValues(alpha: 0.25)),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      AppCurrency.format(quote.price, currency: quote.currency),
                      style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Cash on delivery · collected from the customer',
                      style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
                    ),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    '${quote.isApproximateRoute ? '≈ ' : ''}${quote.distanceKm.toStringAsFixed(1)} km',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  Text(
                    '~${quote.durationMinutes} min',
                    style: TextStyle(color: Colors.grey.shade700),
                  ),
                ],
              ),
            ],
          ),
        ),
        if (wallet != null && !wallet.canCreate) ...[
          const SizedBox(height: 8),
          _infoBox(
            icon: Icons.account_balance_wallet_outlined,
            color: Colors.red.shade700,
            text:
                'Top up ${AppCurrency.format(wallet.deficit)} to take this cash order. '
                'The platform fee is ${AppCurrency.format(wallet.requiredAmount)} and '
                'your balance is ${AppCurrency.format(wallet.currentBalance)}.',
          ),
        ],
      ],
    );
  }

  Widget _infoBox({
    required IconData icon,
    required Color color,
    required String text,
    Widget? action,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Icon(icon, size: 20, color: color),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: TextStyle(color: color, fontSize: 13))),
          if (action != null) action,
        ],
      ),
    );
  }
}
