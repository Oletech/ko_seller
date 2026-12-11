import 'package:flutter/material.dart';

import '../services/seller_review_service.dart';
import '../utils/style.dart';
import '../utils/utils.dart';

/// "Maoni ya wanunuzi" on the account tab: loads the store's reviews once
/// for [sellerIds], and again when they change.
class StoreReviewsSection extends StatefulWidget {
  const StoreReviewsSection({
    super.key,
    required this.sellerIds,
    this.load,
  });

  final List<String> sellerIds;

  /// Replaces the Firestore read; for tests.
  final Future<StoreReviewSummary> Function(List<String> sellerIds)? load;

  @override
  State<StoreReviewsSection> createState() => _StoreReviewsSectionState();
}

class _StoreReviewsSectionState extends State<StoreReviewsSection> {
  Future<StoreReviewSummary>? _future;
  SellerReviewService? _service;

  @override
  void initState() {
    super.initState();
    _future = _fetch();
  }

  @override
  void didUpdateWidget(StoreReviewsSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sellerIds.join('|') != widget.sellerIds.join('|')) {
      _future = _fetch();
    }
  }

  Future<StoreReviewSummary> _fetch() {
    if (widget.sellerIds.isEmpty) {
      return Future.value(StoreReviewSummary.empty);
    }
    final load = widget.load ??
        (ids) => (_service ??= SellerReviewService()).fetchSummary(ids);
    return load(widget.sellerIds);
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<StoreReviewSummary>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return _Frame(
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    'Maoni ya wanunuzi hayakupatikana.',
                    style: TextStyle(fontSize: 14, color: sellerGray),
                  ),
                ),
                TextButton(
                  onPressed: () => setState(() => _future = _fetch()),
                  child: const Text('Jaribu tena'),
                ),
              ],
            ),
          );
        }
        if (!snapshot.hasData) {
          return const _Frame(
            child: SizedBox(
              height: 40,
              child: Center(
                child: SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            ),
          );
        }
        return StoreReviewsCard(summary: snapshot.data!);
      },
    );
  }
}

/// The average, the count and the latest comments.
class StoreReviewsCard extends StatelessWidget {
  const StoreReviewsCard({super.key, required this.summary});

  final StoreReviewSummary summary;

  @override
  Widget build(BuildContext context) {
    return _Frame(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (summary.count == 0)
            const Text(
              'Bado hakuna tathmini. Mnunuzi anaweza kutathmini oda '
              'ikishamfikia.',
              style: TextStyle(fontSize: 14, height: 1.35, color: sellerGray),
            )
          else ...[
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 4,
              children: [
                Text(
                  summary.average!.toStringAsFixed(1),
                  style: const TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w800,
                    color: sellerBlack,
                  ),
                ),
                _Stars(rating: summary.average!.round(), size: 20),
                Text(
                  summary.count == 1
                      ? 'tathmini 1'
                      : 'tathmini ${summary.count}',
                  style: const TextStyle(fontSize: 14, color: sellerGray),
                ),
              ],
            ),
            for (final review in summary.latest) ...[
              Divider(height: 20, color: Colors.grey.shade200),
              _ReviewTile(review: review),
            ],
          ],
        ],
      ),
    );
  }
}

class _ReviewTile extends StatelessWidget {
  const _ReviewTile({required this.review});

  final StoreReview review;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 2,
          children: [
            Text(
              review.reviewerName,
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: sellerBlack,
              ),
            ),
            _Stars(rating: review.rating, size: 14),
            if (review.createdAt != null)
              Text(
                formatDateTime(review.createdAt!),
                style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
              ),
          ],
        ),
        if (review.comment.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            review.comment,
            style: const TextStyle(
              fontSize: 14,
              height: 1.35,
              color: sellerBlack,
            ),
          ),
        ],
      ],
    );
  }
}

class _Stars extends StatelessWidget {
  const _Stars({required this.rating, required this.size});

  final int rating;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Nyota $rating kati ya 5',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 1; i <= 5; i++)
            Icon(
              i <= rating ? Icons.star_rounded : Icons.star_outline_rounded,
              size: size,
              color: const Color(0xffE9A62B),
            ),
        ],
      ),
    );
  }
}

class _Frame extends StatelessWidget {
  const _Frame({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Maoni ya wanunuzi',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: Colors.grey.shade700,
            ),
          ),
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFFF6F7F7),
              borderRadius: BorderRadius.circular(16),
            ),
            child: child,
          ),
        ],
      ),
    );
  }
}
