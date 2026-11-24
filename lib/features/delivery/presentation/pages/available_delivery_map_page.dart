import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:hudhud_delivery_driver/core/auth/application_status_gate.dart';
import 'package:hudhud_delivery_driver/core/constants/application_status.dart';
import 'package:hudhud_delivery_driver/core/constants/job_status.dart';
import 'package:hudhud_delivery_driver/core/di/service_locator.dart';
import 'package:hudhud_delivery_driver/core/services/active_delivery_cache.dart';
import 'package:hudhud_delivery_driver/core/services/api_service.dart';
import 'package:hudhud_delivery_driver/core/services/directions_service.dart';
import 'package:hudhud_delivery_driver/core/models/available_driver_requests.dart';
import 'package:hudhud_delivery_driver/core/models/cod_preview.dart';
import 'package:hudhud_delivery_driver/core/models/delivery_pricing.dart';
import 'package:hudhud_delivery_driver/core/models/delivery_reference.dart';
import 'package:hudhud_delivery_driver/core/models/driver_financial_preview.dart';
import 'package:hudhud_delivery_driver/core/utils/app_currency.dart';
import 'package:hudhud_delivery_driver/core/utils/error_handler.dart';
import 'package:hudhud_delivery_driver/core/utils/stale_nearby_offer.dart';
import 'package:hudhud_delivery_driver/core/models/active_job.dart';
import 'package:hudhud_delivery_driver/features/delivery/presentation/active_job_conflict.dart';
import 'package:hudhud_delivery_driver/features/delivery/presentation/delivery_otp_accept_feedback.dart';
import 'package:hudhud_delivery_driver/features/finance/presentation/widgets/financial_transparency_card.dart';
import 'package:hudhud_delivery_driver/core/utils/driver_error_messages.dart';
import 'package:hudhud_delivery_driver/core/models/package_photo.dart';
import 'package:hudhud_delivery_driver/features/delivery/presentation/widgets/package_photos.dart';

/// Map preview for an available delivery: pickup/dropoff markers + details sheet.
class AvailableDeliveryMapPage extends StatefulWidget {
  const AvailableDeliveryMapPage({
    Key? key,
    required this.delivery,
    this.blockedBy,
  }) : super(key: key);

  final Map<String, dynamic> delivery;
  final ActiveJob? blockedBy;

  @override
  State<AvailableDeliveryMapPage> createState() =>
      _AvailableDeliveryMapPageState();
}

class _AvailableDeliveryMapPageState extends State<AvailableDeliveryMapPage> {
  late Map<String, dynamic> _delivery;
  DeliveryPricing? _pricing;
  GoogleMapController? _mapController;
  LatLng? _pickup;
  LatLng? _dropoff;
  List<LatLng> _routePoints = const [];
  bool _loadingDetail = false;
  bool _loadingRoute = false;
  bool _accepting = false;
  bool _declining = false;
  bool _coordsWarned = false;
  bool _loadingPreview = false;
  DriverFinancialPreview? _financialPreview;
  ActiveJob? _blockedBy;
  double _sheetExtent = 0.42;

  @override
  void initState() {
    super.initState();
    _delivery = Map<String, dynamic>.from(widget.delivery);
    _pricing = DeliveryPricing.fromDelivery(_delivery);
    _blockedBy = widget.blockedBy;
    _applyCoordsFrom(_delivery);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _ensureCoordsAndFit();
      _loadFinancialPreview();
    });
  }

  int? get _deliveryId {
    final id = _delivery['id'];
    if (id == null) return null;
    if (id is int) return id;
    return int.tryParse(id.toString());
  }

  void _applyCoordsFrom(Map<String, dynamic> source) {
    _pickup = _extractLatLng(
      source,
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
    _dropoff = _extractLatLng(
      source,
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
  }

  static double? _asDouble(dynamic value) {
    if (value == null) return null;
    if (value is num) return value.toDouble();
    return double.tryParse(value.toString());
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

  Future<void> _ensureCoordsAndFit() async {
    if (_pickup != null && _dropoff != null) {
      _fitCamera();
      await _loadDrivingRoute();
      return;
    }

    final id = _deliveryId;
    if (id == null) {
      _warnMissingCoords();
      return;
    }

    setState(() => _loadingDetail = true);
    try {
      final detail = await getIt<ApiService>().getDeliveryDetail(id);
      if (!mounted) return;
      setState(() {
        _delivery = {
          ..._delivery,
          ...detail,
          if (detail['pickup'] != null) 'pickup': detail['pickup'],
          if (detail['dropoff'] != null) 'dropoff': detail['dropoff'],
        };
        _pricing = DeliveryPricing.fromDelivery(_delivery);
        _applyCoordsFrom(_delivery);
        _loadingDetail = false;
      });
      await _loadFinancialPreview();
      if (_pickup != null || _dropoff != null) {
        _fitCamera();
        if (_pickup != null && _dropoff != null) {
          await _loadDrivingRoute();
        }
      } else {
        _warnMissingCoords();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _loadingDetail = false);
      // Taken by another rider / cancelled since the list loaded: say so and
      // go back, instead of "map coordinates unavailable" + a live Accept.
      if (e is GoneException || e is NotFoundException) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              e is AppException && e.message.isNotEmpty
                  ? e.message
                  : 'This delivery is no longer available.',
            ),
            backgroundColor: Colors.orange.shade800,
          ),
        );
        Navigator.of(context).pop(false);
        return;
      }
      final coverage = e is BadRequestException
          ? pickupOutsideZoneMessage(e.details)
          : null;
      if (coverage != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(coverage), backgroundColor: Colors.orange),
        );
      }
      _warnMissingCoords();
    }
  }

  Future<void> _loadFinancialPreview() async {
    final id = _deliveryId;
    if (id == null) return;
    setState(() => _loadingPreview = true);
    try {
      final preview =
          await getIt<ApiService>().getDeliveryFinancialPreview(id);
      if (!mounted) return;
      setState(() {
        _financialPreview = preview;
        _loadingPreview = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingPreview = false);
    }
  }

  Future<void> _loadDrivingRoute() async {
    if (_pickup == null || _dropoff == null) return;
    setState(() => _loadingRoute = true);
    try {
      final points = await DirectionsService().getDrivingRoute(
        origin: _pickup!,
        destination: _dropoff!,
      );
      if (!mounted) return;
      setState(() {
        _routePoints = points;
        _loadingRoute = false;
      });
      _fitCameraToRoute();
    } catch (_) {
      if (!mounted) return;
      // Fall back to a straight segment so the map still shows a connector.
      setState(() {
        _routePoints = [_pickup!, _dropoff!];
        _loadingRoute = false;
      });
    }
  }

  void _warnMissingCoords() {
    if (_coordsWarned || !mounted) return;
    _coordsWarned = true;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Map coordinates unavailable for this delivery.'),
        backgroundColor: Colors.orange,
      ),
    );
  }

  void _fitCamera() {
    final controller = _mapController;
    if (controller == null) return;

    if (_routePoints.length >= 2) {
      _fitCameraToRoute();
      return;
    }

    if (_pickup != null && _dropoff != null) {
      final bounds = LatLngBounds(
        southwest: LatLng(
          _pickup!.latitude < _dropoff!.latitude
              ? _pickup!.latitude
              : _dropoff!.latitude,
          _pickup!.longitude < _dropoff!.longitude
              ? _pickup!.longitude
              : _dropoff!.longitude,
        ),
        northeast: LatLng(
          _pickup!.latitude > _dropoff!.latitude
              ? _pickup!.latitude
              : _dropoff!.latitude,
          _pickup!.longitude > _dropoff!.longitude
              ? _pickup!.longitude
              : _dropoff!.longitude,
        ),
      );
      controller.animateCamera(CameraUpdate.newLatLngBounds(bounds, 72));
      return;
    }

    final single = _pickup ?? _dropoff;
    if (single != null) {
      controller.animateCamera(CameraUpdate.newLatLngZoom(single, 14));
    }
  }

  void _fitCameraToRoute() {
    final controller = _mapController;
    if (controller == null || _routePoints.isEmpty) return;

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
  }

  Set<Marker> get _markers {
    final markers = <Marker>{};
    if (_pickup != null) {
      markers.add(
        Marker(
          markerId: const MarkerId('pickup'),
          position: _pickup!,
          icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueGreen),
          infoWindow: InfoWindow(
            title: 'Pickup',
            snippet: _pickupAddress,
          ),
        ),
      );
    }
    if (_dropoff != null) {
      markers.add(
        Marker(
          markerId: const MarkerId('dropoff'),
          position: _dropoff!,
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

  Set<Polyline> get _polylines {
    final points = _routePoints.length >= 2
        ? _routePoints
        : (_pickup != null && _dropoff != null
            ? <LatLng>[_pickup!, _dropoff!]
            : const <LatLng>[]);
    if (points.length < 2) return {};
    return {
      Polyline(
        polylineId: const PolylineId('pickup_to_dropoff'),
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

  String get _pickupAddress {
    final nested = _delivery['pickup'];
    if (nested is Map && nested['address'] != null) {
      return nested['address'].toString();
    }
    return _delivery['pickup_location']?.toString() ?? '—';
  }

  String get _dropoffAddress {
    final nested = _delivery['dropoff'];
    if (nested is Map && nested['address'] != null) {
      return nested['address'].toString();
    }
    return _delivery['dropoff_location']?.toString() ?? '—';
  }

  String? get _senderName {
    final nested = _delivery['pickup'];
    if (nested is Map && nested['contact_name'] != null) {
      return nested['contact_name'].toString();
    }
    return _delivery['sender_name']?.toString();
  }

  String? get _receiverName {
    final nested = _delivery['dropoff'];
    if (nested is Map && nested['contact_name'] != null) {
      return nested['contact_name'].toString();
    }
    return _delivery['receiver_name']?.toString();
  }

  CodAcceptance? get _codAcceptance => CodAcceptance.fromDelivery(_delivery);

  CodPreview? get _codPreview =>
      _financialPreview?.cod ?? _codAcceptance?.preview;

  /// The COD line, only when there is cash to collect.
  ///
  /// `hasCodDetails` is false for a prepaid job, and CodPreviewCompact draws
  /// nothing in that case - but checking here keeps the SizedBox above it from
  /// adding a gap before an empty widget.
  CodPreview? get _codPreviewForDisplay {
    final cod = _codPreview;
    return cod != null && cod.hasCodDetails ? cod : null;
  }

  /// What the rider takes home, as the headline, with what the customer pays
  /// underneath it in small type.
  ///
  /// The order used to be the other way round. A rider reads one number when
  /// deciding whether to cross town, and it was the customer's price - the
  /// bigger of the two, and not theirs.
  ///
  /// `expectedNetEarning` is the server's figure, after commission. Until the
  /// preview loads there is nothing honest to show, so the customer price
  /// carries the headline and is LABELLED as the customer's, rather than
  /// quietly standing in for an earning.
  Widget _earningHeadline(double? estimatedCost) {
    final currency = _financialPreview?.currency ??
        _delivery['currency']?.toString();
    final earning = _financialPreview?.driverEarning.expectedNetEarning;
    final hasEarning = earning != null && earning > 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text(
          hasEarning ? 'You earn' : 'Customer delivery',
          style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
        ),
        Text(
          AppCurrency.format(
            hasEarning ? earning : estimatedCost,
            currency: currency,
          ),
          style: TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.bold,
            color: Colors.orange.shade800,
          ),
        ),
        if (hasEarning && estimatedCost != null)
          Text(
            'Customer pays ${AppCurrency.format(estimatedCost, currency: currency)}',
            style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
          ),
        if (_loadingPreview && !hasEarning)
          Text(
            'working out your earning…',
            style: TextStyle(fontSize: 10, color: Colors.grey.shade500),
          ),
      ],
    );
  }

  bool get _canAccept {
    if (_blockedBy != null) return false;
    if (DriverDeliveryOffer.map(_delivery) != null) {
      return DriverDeliveryOffer.canAccept(_delivery);
    }
    if (_financialPreview != null) return _financialPreview!.canAccept;
    return _codAcceptance?.canAccept ?? true;
  }

  Future<void> _accept() async {
    final id = _deliveryId;
    if (id == null || _accepting) return;
    if (_blockedBy != null) {
      await ActiveJobConflict.show(context, _blockedBy);
      return;
    }
    if (!_canAccept) return;

    if (_financialPreview?.isExpired == true) {
      await _loadFinancialPreview();
      if (!mounted || !_canAccept) return;
    }

    setState(() => _accepting = true);
    try {
      final res = await getIt<ApiService>().acceptDeliveryRequest(id);
      if (!mounted) return;
      await getIt<ActiveDeliveryCache>().saveDeliveryId(id);
      DeliveryOtpAcceptFeedback.showIfNeeded(context, res);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res['message']?.toString() ?? 'Delivery accepted'),
          backgroundColor: Colors.green,
        ),
      );
      Navigator.pop(context, true);
    } on ConflictException catch (e) {
      if (!mounted) return;
      if (e.isActiveJobConflict) {
        setState(() => _blockedBy = e.activeJob ?? _blockedBy);
        await ActiveJobConflict.show(context, e.activeJob ?? _blockedBy);
        return;
      }
      StaleNearbyOffer.showDeliveryAcceptFailure(context, e);
      Navigator.pop(context, false);
    } on GoneException catch (e) {
      if (!mounted) return;
      StaleNearbyOffer.showDeliveryAcceptFailure(context, e);
      Navigator.pop(context, false);
    } on ForbiddenException catch (e) {
      if (!mounted) return;
      if (await ApplicationStatusGate.handleForbidden(context, e)) return;
      if (!mounted) return;
      await _loadFinancialPreview();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.message),
          backgroundColor: Colors.red,
        ),
      );
    } catch (e) {
      if (await ApplicationStatusGate.handleForbidden(context, e)) return;
      if (!mounted) return;
      final message = DriverErrorMessages.message(e);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message), backgroundColor: Colors.red),
      );
    } finally {
      if (mounted) setState(() => _accepting = false);
    }
  }

  Future<void> _decline() async {
    final id = _deliveryId;
    if (id == null || _declining) return;
    setState(() => _declining = true);
    try {
      final res = await getIt<ApiService>().declineDeliveryRequest(id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res['message']?.toString() ?? 'Delivery declined'),
          backgroundColor: Colors.green,
        ),
      );
      Navigator.pop(context, false);
    } catch (e) {
      if (!mounted) return;
      final message = DriverErrorMessages.message(e);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message), backgroundColor: Colors.red),
      );
    } finally {
      if (mounted) setState(() => _declining = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final packageType =
        _capitalize(_delivery['package_type']?.toString() ?? 'Package');
    final packageDesc = DeliveryReference.description(_delivery);
    final orderNumber = DeliveryReference.orderNumber(_delivery);
    final status = _delivery['status']?.toString() ??
        _delivery['current_status']?.toString() ??
        'pending';
    final estimatedCost = DeliveryPricing.serverQuoteAmount(_delivery);
    final estimatedDistance = AppCurrency.formatDecimal(
      double.tryParse(_delivery['estimated_distance']?.toString() ?? ''),
    );
    final hasEstimatedDistance =
        _delivery['estimated_distance'] != null &&
            estimatedDistance != '—';
    final estimatedDuration = _delivery['estimated_duration'];
    final specialInstructions = _delivery['special_instructions']?.toString() ??
        _delivery['notes']?.toString();
    final initialTarget = _pickup ??
        _dropoff ??
        const LatLng(9.03, 38.74);
    final screenHeight = MediaQuery.sizeOf(context).height;
    final sheetBottomPad = screenHeight * _sheetExtent;

    return Scaffold(
      body: NotificationListener<DraggableScrollableNotification>(
        onNotification: (notification) {
          if ((notification.extent - _sheetExtent).abs() > 0.01) {
            setState(() => _sheetExtent = notification.extent);
          }
          return false;
        },
        child: Stack(
          children: [
            GoogleMap(
              initialCameraPosition: CameraPosition(
                target: initialTarget,
                zoom: 13,
              ),
              onMapCreated: (controller) {
                _mapController = controller;
                _fitCamera();
              },
              markers: _markers,
              polylines: _polylines,
              myLocationEnabled: true,
              myLocationButtonEnabled: false,
              zoomControlsEnabled: true,
              scrollGesturesEnabled: true,
              zoomGesturesEnabled: true,
              tiltGesturesEnabled: true,
              rotateGesturesEnabled: true,
              mapToolbarEnabled: false,
              padding: EdgeInsets.only(
                top: MediaQuery.paddingOf(context).top + 64,
                bottom: sheetBottomPad,
              ),
            ),
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Material(
                  color: Colors.white,
                  elevation: 2,
                  shape: const CircleBorder(),
                  child: IconButton(
                    icon: const Icon(Icons.arrow_back),
                    onPressed: () => Navigator.pop(context),
                  ),
                ),
              ),
            ),
            if (_loadingDetail || _loadingRoute)
              const Positioned(
                top: 72,
                left: 0,
                right: 0,
                child: Center(
                  child: Card(
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                          SizedBox(width: 10),
                          Text('Loading route…'),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            DraggableScrollableSheet(
              initialChildSize: 0.42,
              minChildSize: 0.28,
              maxChildSize: 0.82,
              builder: (context, scrollController) {
                return Material(
                  elevation: 12,
                  borderRadius:
                      const BorderRadius.vertical(top: Radius.circular(20)),
                  color: Colors.white,
                  child: ListView(
                    controller: scrollController,
                    padding: const EdgeInsets.fromLTRB(20, 10, 20, 24),
                    children: [
                      Center(
                        child: Container(
                          width: 40,
                          height: 4,
                          decoration: BoxDecoration(
                            color: Colors.grey.shade300,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Icon(Icons.inventory_2_outlined,
                              color: Colors.orange.shade700),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              packageType,
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                              color: Colors.orange.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                            JobStatus.label(status),
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: Colors.orange.shade800,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (orderNumber != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        'Order $orderNumber',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: Colors.orange.shade900,
                        ),
                      ),
                    ],
                    if (packageDesc != null && packageDesc.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        packageDesc,
                        style: TextStyle(
                            fontSize: 13, color: Colors.grey.shade700),
                      ),
                    ],
                    // Before "Accept Delivery": the rider sees what they are
                    // committing to carry.
                    if (PackagePhoto.fromDelivery(_delivery).isNotEmpty) ...[
                      const SizedBox(height: 12),
                      PackagePhotoStrip.fromDelivery(
                        _delivery,
                        size: 96,
                        showTitle: true,
                      ),
                    ],
                    const SizedBox(height: 16),
                    _buildPointTile(
                      icon: Icons.radio_button_checked,
                      color: Colors.green.shade600,
                      label: 'PICKUP',
                      address: _pickupAddress,
                      person: _senderName,
                      coords: _pickup,
                    ),
                    const SizedBox(height: 12),
                    _buildPointTile(
                      icon: Icons.location_on,
                      color: Colors.red.shade600,
                      label: 'DROPOFF',
                      address: _dropoffAddress,
                      person: _receiverName,
                      coords: _dropoff,
                    ),
                    if (specialInstructions != null &&
                        specialInstructions.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(Icons.info_outline,
                              size: 16, color: Colors.amber.shade700),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              specialInstructions,
                              style: TextStyle(
                                fontSize: 12,
                                color: Colors.amber.shade900,
                                fontStyle: FontStyle.italic,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        if (hasEstimatedDistance)
                          _estimateChip(
                              Icons.straighten, '$estimatedDistance km'),
                        if (estimatedDuration != null) ...[
                          const SizedBox(width: 8),
                          _estimateChip(
                              Icons.schedule, '$estimatedDuration min'),
                        ],
                        const Spacer(),
                        // THE BIG NUMBER IS WHAT THE RIDER EARNS.
                        //
                        // It used to be `estimatedCost` - what the CUSTOMER
                        // pays - with the rider's actual earning buried in a
                        // breakdown table below. A rider deciding whether to
                        // take a job in traffic reads one number, and it was
                        // the wrong one: ETB 546.90 on screen when the job
                        // paid 437.52.
                        _earningHeadline(estimatedCost),
                      ],
                    ),
                    if (_pricing?.hasFeeBreakdown == true) ...[
                      const SizedBox(height: 6),
                      Text(
                        [
                          if (_pricing?.baseFee != null)
                            'Base ${AppCurrency.format(_pricing!.baseFee)}',
                          if (_pricing?.distanceFee != null)
                            'Distance ${AppCurrency.format(_pricing!.distanceFee)}',
                          if (_pricing?.timeFee != null)
                            'Time ${AppCurrency.format(_pricing!.timeFee)}',
                        ].join(' · '),
                        style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                      ),
                    ],
                    if (_pricing?.zone != null || _pricing?.routeBasis != null) ...[
                      const SizedBox(height: 10),
                      Text(
                        [
                          if (_pricing?.zone?.name != null)
                            '${_pricing?.zone?.name}${_pricing?.zone?.version != null ? ' v${_pricing?.zone?.version}' : ''}',
                          if (_pricing?.routeBasis != null) _pricing?.routeBasis,
                        ].where((s) => s != null && s.toString().isNotEmpty).join(' · '),
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.grey.shade700,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                    // The financial-preview table is gone: commission,
                    // collateral, wallet balance, held collateral, available
                    // limit and after-accepting were eight rows of accounting
                    // on the screen where a rider decides in a few seconds.
                    // What they need from it - can I take this job, and what
                    // will it cost me in collateral - is now the one COD line
                    // below, and only when there is cash to collect.
                    if (_codPreviewForDisplay != null) ...[
                      const SizedBox(height: 12),
                      CodPreviewCompact(cod: _codPreviewForDisplay!),
                    ],
                    const SizedBox(height: 18),
                    if (_blockedBy != null) ...[
                      ActiveJobConflict.banner(
                        job: _blockedBy,
                        onView: () => ActiveJobConflict.openCurrentJob(
                          context,
                          _blockedBy!,
                        ),
                      ),
                    ],
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: _declining ? null : _decline,
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.red.shade700,
                              side: BorderSide(color: Colors.red.shade300),
                              padding:
                                  const EdgeInsets.symmetric(vertical: 14),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            child: _declining
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2),
                                  )
                                : const Text('Decline'),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          flex: 2,
                          child: ElevatedButton(
                            onPressed: _accepting || !_canAccept
                                ? null
                                : _accept,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.orange.shade700,
                              foregroundColor: Colors.white,
                              padding:
                                  const EdgeInsets.symmetric(vertical: 14),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                              elevation: 0,
                            ),
                            child: _accepting
                                ? const SizedBox(
                                    width: 22,
                                    height: 22,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Text('Accept Delivery'),
                          ),
                        ),
                      ],
                    ),
                    if (!_canAccept && _financialPreview == null && _codAcceptance != null) ...[
                      const SizedBox(height: 10),
                      Text(
                        _codAcceptance!.blockedMessage,
                        style: TextStyle(
                          fontSize: 13,
                          color: Colors.red.shade700,
                          fontWeight: FontWeight.w500,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ],
                ),
              );
            },
          ),
        ],
        ),
      ),
    );
  }

  Widget _buildPointTile({
    required IconData icon,
    required Color color,
    required String label,
    required String address,
    String? person,
    LatLng? coords,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: color, size: 22),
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
              const SizedBox(height: 2),
              Text(
                address,
                style: const TextStyle(
                    fontSize: 13, fontWeight: FontWeight.w500),
              ),
              if (person != null && person.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  person,
                  style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                ),
              ],
              if (coords != null) ...[
                const SizedBox(height: 2),
                Text(
                  '${coords.latitude.toStringAsFixed(5)}, ${coords.longitude.toStringAsFixed(5)}',
                  style: TextStyle(fontSize: 11, color: Colors.grey.shade500),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _estimateChip(IconData icon, String value) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.grey.shade100,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: Colors.grey.shade700),
          const SizedBox(width: 4),
          Text(
            value,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: Colors.grey.shade800,
            ),
          ),
        ],
      ),
    );
  }

  static String _capitalize(String value) {
    if (value.isEmpty) return value;
    return value[0].toUpperCase() + value.substring(1);
  }
}
