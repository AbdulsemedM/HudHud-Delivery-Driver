import 'package:hudhud_delivery_driver/core/config/app_config.dart';

class ApiConfig {
  /// Compile-time `BASE_URL` (`--dart-define`) via [AppConfig.baseUrl].
  static String get baseUrl => AppConfig.baseUrl;

  /// Host without `/api` — for storage/avatar URLs.
  static String get originUrl => AppConfig.originUrl;

  // Auth endpoints (relative to BASE_URL which already includes /api)
  static const String registerEndpoint = '/register';
  static const String driverRegisterEndpoint = '/driver/driver/register';
  static const String handymanRegisterEndpoint = '/handyman/register';
  static const String loginEndpoint = '/login';
  static const String sendEmailVerificationEndpoint =
      '/send-email-verification';
  static const String verifyEmailEndpoint = '/verify-email';
  static const String sendPhoneVerificationEndpoint =
      '/send-phone-verification-code';
  static const String verifyPhoneEndpoint = '/verify-phone';
  static const String profileEndpoint = '/profile';
  /// Passwordless phone sign-in (PUBLIC — no Bearer). These establish a
  /// session, so they must never be called through ApiService's authenticated
  /// request path; PhoneSignInService posts them directly, as login does.
  static const String phoneSignInRequestEndpoint = '/auth/phone/request';
  static const String phoneSignInVerifyEndpoint = '/auth/phone/verify';

  /// The rider application a passwordless sign-in never collects.
  ///
  /// GET returns which screen to show and what is still missing; POST submits
  /// the application for review. Double `driver` prefix is not a typo — the
  /// driver routes file is mounted under its own prefix, the same as
  /// [driverRegisterEndpoint] and [driverApplicationStatusEndpoint].
  static const String driverApplicationEndpoint = '/driver/driver/application';
  static String get phoneSignInRequestUrl => '$baseUrl$phoneSignInRequestEndpoint';
  static String get phoneSignInVerifyUrl => '$baseUrl$phoneSignInVerifyEndpoint';
  static String get driverApplicationUrl =>
      '$baseUrl$driverApplicationEndpoint';

  static const String passwordResetOtpEndpoint = '/password/reset-otp';
  static const String passwordVerifyOtpEndpoint = '/password/verify-otp';
  static const String passwordResendOtpEndpoint = '/password/resend-otp';
  static const String passwordResetWithTokenEndpoint =
      '/password/reset-with-token';

  // Driver profile (authenticated)
  static const String driverProfileEndpoint = '/driver/driver/profile';
  static const String driverApplicationStatusEndpoint =
      '/driver/driver/application-status';

  // Handyman profile (authenticated — returns user + handyman_profile + recent_services)
  static const String handymanAuthProfileEndpoint = '/handyman/profile';

  // Handyman service requests (routes/api_handyman.php: /handyman/requests/...)
  static const String handymanServiceRequestsEndpoint =
      '/handyman/requests/available';

  /// POST /handyman/requests/{id}/{accept|start|complete|cancel}. There is
  /// no decline route: an open request the handyman does not want is only
  /// hidden on the device (cancel is for accepted / in-progress jobs).
  static String handymanRequestActionEndpoint(int requestId, String action) =>
      '/handyman/requests/$requestId/$action';

  // Handyman earnings (total, weekly, balance, transactions)
  static const String handymanEarningsEndpoint = '/handyman/earnings';

  // Handyman service history (completed services)
  static const String handymanServiceHistoryEndpoint =
      '/handyman/history';

  // Driver ride history (paginated)
  static const String driverHistoryEndpoint = '/driver/driver/history';

  // Driver earnings (total, weekly, current_balance, transactions)
  static const String driverEarningsEndpoint = '/driver/driver/earnings';

  // Driver wallet (legacy path — prefer [walletEndpoint])
  static const String driverWalletEndpoint = '/driver/driver/wallet';
  static const String driverWalletTransactionsEndpoint =
      '/driver/driver/wallet/transactions';
  static const String driverWalletWithdrawEndpoint =
      '/driver/driver/wallet/withdraw';

  // Shared customer payment + wallet APIs (driver token)
  static const String paymentMethodsEndpoint = '/payment-methods';
  /// Authenticated registry (eBirr Coop / QPay): GET with type + currency.
  static const String paymentsMethodsEndpoint = '/payments/methods';
  static const String paymentsInitiateEndpoint = '/payments/initiate';
  static String paymentStatusEndpoint(int id) => '/payments/$id/status';
  static String deliveryRetryPaymentEndpoint(int id) =>
      '/services/delivery/$id/retry-payment';
  /// Courier delivery fare/distance quote (pickup → dropoff).
  static const String deliveryEstimateEndpoint = '/services/delivery/estimate';
  /// Canonical wallet read (handbook §4.1 / §11).
  static const String walletEndpoint = '/wallet';
  static const String walletTopUpEndpoint = '/wallet/topup';
  static const String walletWithdrawEndpoint = '/wallet/withdraw';
  static const String walletTransferLookupEndpoint =
      '/wallet/transfer/lookup';
  static const String walletTransferEndpoint = '/wallet/transfer';

  // Driver earnings (expanded)
  static const String driverEarningsStatsEndpoint = '/driver/earnings/stats';
  static const String driverEarningsWeeklySummaryEndpoint =
      '/driver/earnings/weekly-summary';
  static const String driverEarningsBreakdownEndpoint =
      '/driver/earnings/breakdown';
  static const String driverPerformanceEndpoint = '/driver/performance';

  // Phase 3 — demand heatmap + peak quests (flagged; may be disabled/404).
  static const String driverHeatmapEndpoint = '/driver/heatmap';
  static const String driverQuestsEndpoint = '/driver/quests';

  // Settlement & account standing
  static const String driverAccountStandingEndpoint = '/driver/account-standing';
  static const String driverSettlementSummaryEndpoint =
      '/driver/settlement/summary';
  static const String driverSettlementsEndpoint = '/driver/settlements';
  static String driverSettlementDetailEndpoint(String id) =>
      '/driver/settlements/$id';
  static String driverDeliveryFinancialPreviewEndpoint(int id) =>
      '/driver/services/delivery/$id/financial-preview';

  // Driver available orders (list of orders ready for pickup / unassigned)
  // — the legacy food list, city-scoped by the API. Orders under system
  // dispatch appear only for the rider holding the open offer (row has
  // `dispatch_offer`).
  static const String driverAvailableOrdersEndpoint = '/driver/orders/available';

  /// Legacy food accept. While system dispatch controls the order the API
  /// answers 409 DISPATCH_OFFER_REQUIRED unless this rider holds the offer.
  static String driverOrderAcceptEndpoint(int orderId) =>
      '/driver/orders/$orderId/accept';

  // Food / gift orders assigned to the driver (DriverController lifecycle).
  // Phase 6 gift orders show the recipient as the contact and may need the
  // recipient's 4-digit delivery code on complete (`delivery_otp`).
  static const String driverActiveOrdersEndpoint = '/driver/orders/active';
  /// [stop] is `pickup` or `dropoff`.
  static String driverOrderArrivedEndpoint(int orderId, String stop) =>
      '/driver/orders/$orderId/arrived-$stop';
  static String driverOrderNoShowEndpoint(int orderId) =>
      '/driver/orders/$orderId/no-show';
  static String driverOrderStartEndpoint(int orderId) =>
      '/driver/orders/$orderId/start';
  static String driverOrderCompleteEndpoint(int orderId) =>
      '/driver/orders/$orderId/complete';

  /// Pay the store for the goods, at pickup (POST).
  ///
  /// The money leaves the rider's own wallet and is HELD in the store's until
  /// the delivery completes, so the rider cannot carry goods they could not
  /// cover. A 422 means their balance does not reach — not that anything went
  /// wrong.
  static String driverOrderPickupPaymentEndpoint(int orderId) =>
      '/driver/orders/$orderId/pickup-payment';

  /// Ask for the return code when bringing goods back (POST).
  ///
  /// Unlike the delivery handover code, this response DOES contain the digits:
  /// the rider reads them to the store, and the STORE types them in. The
  /// direction is the security of it — the reversal takes money out of the
  /// store's wallet, so the store has to be the one who acts, and a rider
  /// cannot complete a return alone.
  static String driverOrderReturnCodeEndpoint(int orderId) =>
      '/driver/orders/$orderId/return-code';

  /// Ask the server for the customer's 4-digit handover code.
  ///
  /// The response deliberately does NOT contain the code: the customer reads
  /// it off their own app screen and says it out loud. If this app ever
  /// received the digits, the rider could complete a delivery without meeting
  /// anyone and the code would prove nothing.
  static String driverOrderDeliveryCodeEndpoint(int orderId) =>
      '/driver/orders/$orderId/delivery-code';

  // Phase 10 system dispatch: food-order offers (one rider at a time).
  static const String driverCurrentDispatchOfferEndpoint =
      '/driver/dispatch/offers/current';
  static String driverDispatchOfferAcceptEndpoint(int offerId) =>
      '/driver/dispatch/offers/$offerId/accept';
  static String driverDispatchOfferDeclineEndpoint(int offerId) =>
      '/driver/dispatch/offers/$offerId/decline';

  /// Create a street-pickup delivery already assigned to the authenticated driver.
  static const String driverStreetPickupEndpoint =
      '/driver/orders/street-pickup';

  /// Server price, distance, ETA and wallet check for a street pickup.
  static const String driverStreetPickupQuoteEndpoint =
      '/driver/orders/street-pickup/quote';

  /// Address search through the API (Google server-side, OSM fallback).
  static const String driverPlacesSearchEndpoint = '/driver/places/search';

  /// Address for a map pin.
  static const String driverPlacesReverseEndpoint = '/driver/places/reverse';

  /// Assigned active commerce orders (includes street pickup).
  static const String driverOrdersActiveEndpoint = '/driver/orders/active';

  static String driverOrderCancelEndpoint(int orderId) =>
      '/driver/orders/$orderId/cancel';

  // Driver services available requests (rides + deliveries)
  static const String driverServicesAvailableRequestsEndpoint =
      '/driver/services/available-requests';

  /// Active job recovery (handbook §7.3).
  static const String driverServicesCurrentStatusEndpoint =
      '/driver/services/current-status';

  /// Authoritative delivery detail for the driver.
  static String driverDeliveryDetailEndpoint(int deliveryId) =>
      '/driver/services/delivery/$deliveryId';

  static String driverDeliveryCollectPaymentEndpoint(int deliveryId) =>
      '/driver/services/delivery/$deliveryId/collect-payment';

  static String driverDeliveryCollectionPaymentStatusEndpoint(int deliveryId) =>
      '/driver/services/delivery/$deliveryId/collection-payment-status';

  static String driverDeliveryDispatchDiagnosticEndpoint(int deliveryId) =>
      '/driver/services/delivery/$deliveryId/dispatch-diagnostic';

  static String driverDeliveryArrivePickupEndpoint(int deliveryId) =>
      '/driver/services/delivery/$deliveryId/arrive-pickup';

  static String driverDeliveryBranchHandoffEndpoint(int deliveryId) =>
      '/driver/services/delivery/$deliveryId/branch-handoff';

  static String driverDeliveryBranchHandoffResendSmsEndpoint(int deliveryId) =>
      '/driver/services/delivery/$deliveryId/branch-handoff/resend-sms';

  /// POST {delivery_id, cancellation_reason, cancelled_by}. There is no
  /// `/delivery/{id}/cancel` route on the API.
  static const String driverDeliveryCancelEndpoint =
      '/driver/services/delivery/cancel';

  static String driverDeliveryDeclineEndpoint(int deliveryId) =>
      '/driver/services/delivery/$deliveryId/decline';

  static String driverRideAcceptEndpoint(int rideId) =>
      '/driver/services/ride/$rideId/accept';

  /// POST {ride_id, cancellation_reason, cancelled_by}.
  static const String driverRideCancelEndpoint = '/driver/services/ride/cancel';

  static String driverRideDeclineEndpoint(int rideId) =>
      '/driver/services/ride/$rideId/decline';

  static const String driverRideStartEndpoint = '/driver/services/ride/start';
  static const String driverRideCompleteEndpoint =
      '/driver/services/ride/complete';

  // Driver profile documents (multipart upload)
  static const String driverProfileDocumentsEndpoint =
      '/driver/profile/documents';

  // Driver availability (go online/offline)
  static const String driverAvailabilityEndpoint = '/driver/availability';

  // FCM device token registration
  static const String deviceTokenEndpoint = '/fcm/token';

  /// Driver location update (preferred: POST with recorded_at + source).
  static const String driverUpdateLocationEndpoint = '/driver/update-location';

  // Driver location update (full: active ride)
  static const String driverLocationEndpoint = '/driver/location';

  // Driver location (simple: no active ride) — latitude, longitude, order_id
  static const String driverDriverLocationEndpoint = '/driver/driver/location';

  // Chat — package delivery (courier)
  static const String chatPackageDeliveryConversations =
      '/chat/package-delivery/conversations';
  static const String chatPackageDeliveryUnreadCount =
      '/chat/package-delivery/unread-count';
  static String chatPackageDeliveryConversation(int deliveryId) =>
      '/chat/package-delivery/$deliveryId/conversation';
  static String chatPackageDeliveryMessages(int deliveryId) =>
      '/chat/package-delivery/$deliveryId/messages';
  static String chatPackageDeliveryMarkRead(int deliveryId) =>
      '/chat/package-delivery/$deliveryId/mark-read';

  // Chat — general
  static const String chatSupport = '/chat/support';
  static String chatConversation(int id) => '/chat/conversations/$id';
  static String chatConversationMessages(int id) =>
      '/chat/conversations/$id/messages';
  static String chatConversationRead(int id) =>
      '/chat/conversations/$id/read';

  // Client error / crash reports (our backend, not Crashlytics).
  // Body: one report or {"reports": [...]} with at most 20 items.
  static const String clientErrorsEndpoint = '/client-errors';

  // In-app notifications inbox
  static const String notificationsEndpoint = '/notifications';
  // Canonical backend routes (routes/api_shared.php): POST mark-read
  // with {notification_id}, POST mark-all-read with no body fields.
  static const String notificationsReadEndpoint = '/notifications/mark-read';
  static const String notificationsReadAllEndpoint =
      '/notifications/mark-all-read';
  static String notificationByIdEndpoint(String id) => '/notifications/$id';

  // Full URLs
  static String get registerUrl => '$baseUrl$registerEndpoint';
  static String get driverRegisterUrl => '$baseUrl$driverRegisterEndpoint';
  static String get handymanRegisterUrl => '$baseUrl$handymanRegisterEndpoint';
  static String get loginUrl => '$baseUrl$loginEndpoint';
  static String get sendEmailVerificationUrl =>
      '$baseUrl$sendEmailVerificationEndpoint';
  static String get verifyEmailUrl => '$baseUrl$verifyEmailEndpoint';
  static String get sendPhoneVerificationUrl =>
      '$baseUrl$sendPhoneVerificationEndpoint';
  static String get verifyPhoneUrl => '$baseUrl$verifyPhoneEndpoint';
  static String get passwordResetOtpUrl => '$baseUrl$passwordResetOtpEndpoint';
  static String get passwordVerifyOtpUrl =>
      '$baseUrl$passwordVerifyOtpEndpoint';
  static String get passwordResendOtpUrl =>
      '$baseUrl$passwordResendOtpEndpoint';
  static String get passwordResetWithTokenUrl =>
      '$baseUrl$passwordResetWithTokenEndpoint';

  // Admin endpoints (list users by type, get/update user, handyman profile)
  static const String adminUsersEndpoint = '/admin/users';
  static const String userByIdEndpoint = '/users';
  /// Admin view of one handyman by user id (GET /admin/handyman/{id}).
  /// A handyman edits their own profile via [handymanAuthProfileEndpoint].
  static String adminHandymanEndpoint(int userId) => '/admin/handyman/$userId';

  // Headers
  static Map<String, String> get defaultHeaders => {
        'Content-Type': 'application/json',
        'Accept': 'application/json',
      };
}
