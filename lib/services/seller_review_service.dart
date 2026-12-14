import 'package:cloud_firestore/cloud_firestore.dart';

/// One buyer's review of this store (`order_reviews/{orderDocId}__{sellerId}`).
/// Only a buyer whose order was delivered can write one, through the backend.
class StoreReview {
  const StoreReview({
    required this.reviewerName,
    required this.rating,
    required this.comment,
    required this.orderNumber,
    this.createdAt,
    this.edited = false,
  });

  final String reviewerName;
  final int rating;
  final String comment;
  final String orderNumber;
  final DateTime? createdAt;
  final bool edited;

  factory StoreReview.fromMap(Map<String, dynamic> data) {
    final rating = data['storeRating'];
    return StoreReview(
      reviewerName: _text(data['reviewerName'], fallback: 'Mnunuzi'),
      rating: rating is num ? rating.round().clamp(0, 5) : 0,
      comment: _text(data['storeComment']),
      orderNumber: _text(data['orderNumber']),
      createdAt: _date(data['updatedAt']) ?? _date(data['createdAt']),
      edited: data['edited'] == true,
    );
  }
}

/// The store's average, how many reviews it has, and the latest few.
class StoreReviewSummary {
  const StoreReviewSummary({
    required this.count,
    required this.average,
    required this.latest,
  });

  static const empty = StoreReviewSummary(count: 0, average: null, latest: []);

  final int count;

  /// One decimal, like the backend's `review_stats`; null with no reviews.
  final double? average;
  final List<StoreReview> latest;

  /// [stats] are `review_stats/seller__{id}` documents (one per id the store
  /// is known by); [reviews] are its `order_reviews`. The stats are the
  /// authority for the count and average; when there are none yet the
  /// reviews themselves are counted.
  factory StoreReviewSummary.fromData({
    required List<Map<String, dynamic>> stats,
    required List<Map<String, dynamic>> reviews,
    int latestCount = 5,
  }) {
    var count = 0;
    var sum = 0.0;
    for (final doc in stats) {
      final docCount = doc['count'];
      final docSum = doc['sum'];
      if (docCount is num && docCount > 0) {
        count += docCount.round();
        final average = doc['average'];
        sum += docSum is num
            ? docSum.toDouble()
            : (average is num ? average.toDouble() * docCount : 0.0);
      }
    }
    final parsed = reviews.map(StoreReview.fromMap).toList()
      ..sort((a, b) {
        final left = a.createdAt ?? DateTime(2000);
        final right = b.createdAt ?? DateTime(2000);
        return right.compareTo(left);
      });
    if (count == 0) {
      final rated = parsed.where((review) => review.rating > 0).toList();
      count = rated.length;
      sum = rated.fold<double>(0, (total, review) => total + review.rating);
    }
    return StoreReviewSummary(
      count: count,
      average: count == 0 ? null : (sum / count * 10).round() / 10,
      latest: parsed.take(latestCount).toList(growable: false),
    );
  }
}

/// Reads the store's reviews. Both collections are public and written only
/// by the backend; the app never writes to them.
class SellerReviewService {
  SellerReviewService({FirebaseFirestore? firestore})
      : _firestore = firestore ?? FirebaseFirestore.instance;

  final FirebaseFirestore _firestore;

  Future<StoreReviewSummary> fetchSummary(List<String> sellerIds) async {
    final ids = sellerIds
        .map((id) => id.trim())
        .where((id) => id.isNotEmpty)
        .toSet()
        .take(30)
        .toList();
    if (ids.isEmpty) return StoreReviewSummary.empty;

    // No orderBy: sorting on another field than the filter needs a composite
    // index the backend does not define. A store's reviews are few; sort here.
    final reviews = _firestore
        .collection('order_reviews')
        .where('sellerId', whereIn: ids)
        .limit(200)
        .get();
    final stats = Future.wait(
      ids.map(
        (id) => _firestore.collection('review_stats').doc('seller__$id').get(),
      ),
    );
    final results = await Future.wait([reviews, stats]);
    final reviewDocs = (results[0] as QuerySnapshot<Map<String, dynamic>>).docs;
    final statDocs =
        results[1] as List<DocumentSnapshot<Map<String, dynamic>>>;
    return StoreReviewSummary.fromData(
      stats: [
        for (final doc in statDocs)
          if (doc.exists) doc.data() ?? const {},
      ],
      reviews: [for (final doc in reviewDocs) doc.data()],
      latestCount: reviewDocs.length,
    );
  }
}

String _text(dynamic value, {String fallback = ''}) {
  final text = value == null ? '' : '$value'.trim();
  return text.isEmpty || text == 'null' ? fallback : text;
}

DateTime? _date(dynamic value) {
  if (value is Timestamp) return value.toDate();
  if (value is DateTime) return value;
  if (value is String) return DateTime.tryParse(value);
  if (value is Map && value['_seconds'] is num) {
    return DateTime.fromMillisecondsSinceEpoch(
      ((value['_seconds'] as num) * 1000).toInt(),
    );
  }
  return null;
}
