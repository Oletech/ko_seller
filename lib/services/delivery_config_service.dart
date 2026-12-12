import 'package:cloud_firestore/cloud_firestore.dart';

import '../model/hub_handover.dart';

/// Reads the hub's details and handover window from
/// `marketplace_config/delivery` (public read, edited in the admin console).
/// Never fails: a missing doc, no network or a refused read gives the
/// contract defaults, so the hub card always has something to show.
class DeliveryConfigService {
  DeliveryConfigService({FirebaseFirestore? firestore})
      : _firestore = firestore;

  final FirebaseFirestore? _firestore;

  static DeliveryHubConfig? _cached;
  static DateTime? _cachedAt;
  static const Duration _maxAge = Duration(minutes: 30);

  /// The last config read in this session, if any.
  static DeliveryHubConfig? get cached => _cached;

  Future<DeliveryHubConfig> load({bool force = false}) async {
    final at = _cachedAt;
    if (!force &&
        _cached != null &&
        at != null &&
        DateTime.now().difference(at) < _maxAge) {
      return _cached!;
    }
    try {
      final snapshot = await (_firestore ?? FirebaseFirestore.instance)
          .collection('marketplace_config')
          .doc('delivery')
          .get();
      final config = DeliveryHubConfig.fromMap(snapshot.data());
      _cached = config;
      _cachedAt = DateTime.now();
      return config;
    } catch (_) {
      return _cached ?? DeliveryHubConfig.defaults;
    }
  }
}
