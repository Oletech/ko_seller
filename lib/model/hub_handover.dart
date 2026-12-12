import 'package:equatable/equatable.dart';

// Hub delivery, Phase 1: for a buyer outside Dar es Salaam every store of a
// checkout hands its items to the Kariakoonline hub in Kariakoo, which packs
// and ships one parcel. The buyer still pays each store directly; once the
// store has confirmed that payment (`paid_to_seller`) it takes the items to
// the hub (or asks for a collector, `requestHubPickup`) within
// `handoverHours`. Backend: functions/index.js in kariakoonline_firebase;
// contract: hub delivery, sections 1, 6, 7 and 9.

/// `hubHandover` on a hub order: where the store's items are on their way to
/// the hub.
class HubHandover extends Equatable {
  const HubHandover({
    this.status = waiting,
    this.requestedAt,
    this.receivedAt,
    this.photoUrl = '',
    this.note = '',
  });

  static const String waiting = 'waiting';
  static const String pickupRequested = 'pickup_requested';
  static const String received = 'received';
  static const String missing = 'missing';

  /// `waiting`, `pickup_requested`, `received` or `missing`.
  final String status;

  /// When the store asked for a collector.
  final DateTime? requestedAt;

  /// When the hub checked the items in.
  final DateTime? receivedAt;
  final String photoUrl;

  /// What the hub wrote, mostly when it did not get the items.
  final String note;

  bool get isReceived => status == received;

  /// Reads the raw `hubHandover` map; null when there is none. [parseDate]
  /// turns a Firestore timestamp (or string) into a date.
  static HubHandover? fromMap(
    dynamic raw, {
    required DateTime? Function(dynamic value) parseDate,
  }) {
    if (raw is! Map) return null;
    String text(dynamic value) {
      final s = '${value ?? ''}'.trim();
      return s == 'null' ? '' : s;
    }

    final status = text(raw['status']);
    return HubHandover(
      status: status.isEmpty ? waiting : status,
      requestedAt: parseDate(raw['requestedAt']),
      receivedAt: parseDate(raw['receivedAt']),
      photoUrl: text(raw['photoUrl']),
      note: text(raw['note']),
    );
  }

  Map<String, dynamic> toJson() => {
        'status': status,
        'requestedAt': requestedAt?.toIso8601String(),
        'receivedAt': receivedAt?.toIso8601String(),
        'photoUrl': photoUrl,
        'note': note,
      };

  factory HubHandover.fromJson(Map<String, dynamic> json) {
    return HubHandover(
      status: json['status'] as String? ?? waiting,
      requestedAt: DateTime.tryParse(json['requestedAt'] as String? ?? ''),
      receivedAt: DateTime.tryParse(json['receivedAt'] as String? ?? ''),
      photoUrl: json['photoUrl'] as String? ?? '',
      note: json['note'] as String? ?? '',
    );
  }

  @override
  List<Object?> get props => [status, requestedAt, receivedAt, photoUrl, note];
}

/// The hub's details and the handover window, from
/// `marketplace_config/delivery` (public read). [defaults] is what the
/// backend seeds, used whenever the doc or a field is missing.
class DeliveryHubConfig extends Equatable {
  const DeliveryHubConfig({
    this.enabled = true,
    this.hubName = defaultHubName,
    this.hubAddress = defaultHubAddress,
    this.hubPhone = '',
    this.hubHours = defaultHubHours,
    this.handoverHours = defaultHandoverHours,
  });

  static const String defaultHubName = 'Kariakoonline Hub';
  static const String defaultHubAddress = 'Kariakoo, Dar es Salaam';
  static const String defaultHubHours = 'Mon–Sat 8:00–18:00';
  static const int defaultHandoverHours = 48;
  static const DeliveryHubConfig defaults = DeliveryHubConfig();

  final bool enabled;
  final String hubName;
  final String hubAddress;
  final String hubPhone;
  final String hubHours;

  /// The store hands over within this many hours of confirming payment.
  final int handoverHours;

  /// Reads the doc's data; anything missing or of the wrong type falls back
  /// to [defaults].
  factory DeliveryHubConfig.fromMap(Map<String, dynamic>? data) {
    if (data == null) return defaults;
    final hub = data['hub'] is Map ? data['hub'] as Map : const {};
    String text(dynamic value, String fallback) {
      final s = value is String ? value.trim() : '';
      return s.isEmpty ? fallback : s;
    }

    final hours = data['handoverHours'];
    return DeliveryHubConfig(
      enabled: data['enabled'] is bool ? data['enabled'] as bool : true,
      hubName: text(hub['name'], defaultHubName),
      hubAddress: text(hub['address'], defaultHubAddress),
      hubPhone: text(hub['phone'], ''),
      hubHours: text(hub['hours'], defaultHubHours),
      handoverHours:
          hours is num && hours > 0 ? hours.round() : defaultHandoverHours,
    );
  }

  @override
  List<Object?> get props =>
      [enabled, hubName, hubAddress, hubPhone, hubHours, handoverHours];
}

/// Where a hub order stands for the store.
enum HubHandoverStage {
  /// The buyer has not paid this store yet (or the store has not confirmed
  /// it): nothing to take to the hub yet.
  awaitingPayment,

  /// Paid: take the items to the hub, or ask for a collector.
  waiting,

  /// The store asked for a collector.
  pickupRequested,

  /// The hub has the items.
  received,

  /// The hub says it did not get them.
  missing,
}

/// [paymentConfirmed]: the store confirmed the buyer's payment
/// (`paid_to_seller`). [status] is `hubHandover.status` (empty when the
/// order carries none yet).
HubHandoverStage hubHandoverStage({
  required bool paymentConfirmed,
  required String status,
}) {
  // The hub's answer stands even if payment data lags behind.
  switch (status) {
    case HubHandover.received:
      return HubHandoverStage.received;
    case HubHandover.missing:
      return HubHandoverStage.missing;
  }
  if (!paymentConfirmed) return HubHandoverStage.awaitingPayment;
  if (status == HubHandover.pickupRequested) {
    return HubHandoverStage.pickupRequested;
  }
  return HubHandoverStage.waiting;
}

/// The card's heading for [stage]. [note] is what the hub wrote when it did
/// not get the items.
String hubHandoverTitle(HubHandoverStage stage, {String note = ''}) {
  switch (stage) {
    case HubHandoverStage.awaitingPayment:
      return 'Oda ya Kituo cha Kariakoonline';
    case HubHandoverStage.waiting:
      return 'Peleka kwenye Kituo cha Kariakoonline';
    case HubHandoverStage.pickupRequested:
      return 'Mkusanyaji ameombwa';
    case HubHandoverStage.received:
      return 'Kituo kimepokea bidhaa';
    case HubHandoverStage.missing:
      final trimmed = note.trim();
      return trimmed.isEmpty
          ? 'Kituo hakijapokea bidhaa'
          : 'Kituo hakijapokea: $trimmed';
  }
}

/// Short label for order lists and chips, or null when the stage adds
/// nothing to the usual status (not paid yet).
String? hubHandoverChip(HubHandoverStage stage) {
  switch (stage) {
    case HubHandoverStage.awaitingPayment:
      return null;
    case HubHandoverStage.waiting:
    case HubHandoverStage.pickupRequested:
      return 'Peleka kituoni';
    case HubHandoverStage.received:
      return 'Iko kituoni';
    case HubHandoverStage.missing:
      return 'Kituo hakijapokea';
  }
}

/// By when the items must be at the hub: [paymentConfirmedAt] plus
/// [handoverHours]. Null when the confirmation time is unknown.
DateTime? hubHandoverDeadline(DateTime? paymentConfirmedAt, int handoverHours) {
  if (paymentConfirmedAt == null) return null;
  final hours = handoverHours > 0
      ? handoverHours
      : DeliveryHubConfig.defaultHandoverHours;
  return paymentConfirmedAt.add(Duration(hours: hours));
}
