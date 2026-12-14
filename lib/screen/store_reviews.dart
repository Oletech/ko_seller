import 'package:flutter/material.dart';

import '../services/seller_review_service.dart';
import '../utils/style.dart';
import '../utils/utils.dart';

final Map<String, Future<StoreReviewSummary>> _summaryCache = {};

/// The store's review summary for [sellerIds], read once per set of ids and
/// shared by the account header's rating and the reviews tile. [refresh]
/// reads again.
Future<StoreReviewSummary> loadStoreReviewSummary(
  List<String> sellerIds, {
  bool refresh = false,
}) {
  if (sellerIds.isEmpty) return Future.value(StoreReviewSummary.empty);
  final key = ([...sellerIds]..sort()).join('|');
  if (refresh) _summaryCache.remove(key);
  return _summaryCache.putIfAbsent(key, () {
    final future = SellerReviewService().fetchSummary(sellerIds);
    // A failed read is not kept, so "Jaribu tena" and the next visit retry.
    future.catchError((Object _) {
      _summaryCache.remove(key);
      return StoreReviewSummary.empty;
    });
    return future;
  });
}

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

  Future<StoreReviewSummary> _fetch({bool refresh = false}) {
    if (widget.sellerIds.isEmpty) {
      return Future.value(StoreReviewSummary.empty);
    }
    final load = widget.load;
    if (load != null) return load(widget.sellerIds);
    return loadStoreReviewSummary(widget.sellerIds, refresh: refresh);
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
                  onPressed: () =>
                      setState(() => _future = _fetch(refresh: true)),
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
        return StoreReviewsTile(summary: snapshot.data!);
      },
    );
  }
}

/// One tile: the average, stars and count, plus the newest comment as a
/// preview. Tapping opens every review on [StoreReviewsScreen].
class StoreReviewsTile extends StatelessWidget {
  const StoreReviewsTile({super.key, required this.summary});

  final StoreReviewSummary summary;

  @override
  Widget build(BuildContext context) {
    final hasReviews = summary.count > 0;
    final preview = summary.latest
        .where((review) => review.comment.isNotEmpty)
        .cast<StoreReview?>()
        .firstWhere((_) => true, orElse: () => null);
    return _Frame(
      padding: EdgeInsets.zero,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: hasReviews
              ? () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => StoreReviewsScreen(summary: summary),
                    ),
                  )
              : null,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
            child: Row(
              children: [
                Container(
                  width: 52,
                  height: 52,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFF4DE),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: hasReviews
                      ? Text(
                          summary.average!.toStringAsFixed(1),
                          style: const TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                            color: sellerBlack,
                          ),
                        )
                      : const Icon(
                          Icons.star_outline_rounded,
                          color: Color(0xffE9A62B),
                          size: 26,
                        ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (hasReviews) ...[
                        Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 6,
                          runSpacing: 2,
                          children: [
                            _Stars(
                              rating: summary.average!.round(),
                              size: 16,
                            ),
                            Text(
                              'tathmini ${summary.count}',
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: sellerBlack,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          preview == null
                              ? 'Bonyeza kuona tathmini zote'
                              : '“${preview.comment}”',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13,
                            color: sellerGray,
                          ),
                        ),
                      ] else
                        const Text(
                          'Bado hakuna tathmini. Mnunuzi anaweza kutathmini '
                          'oda ikishamfikia.',
                          style: TextStyle(
                            fontSize: 13,
                            height: 1.35,
                            color: sellerGray,
                          ),
                        ),
                    ],
                  ),
                ),
                if (hasReviews)
                  const Icon(Icons.chevron_right, color: sellerGray),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Every review of the store, newest first, under the average and a
/// count of each star rating.
class StoreReviewsScreen extends StatelessWidget {
  const StoreReviewsScreen({super.key, required this.summary});

  final StoreReviewSummary summary;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Maoni ya wanunuzi')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(0, 12, 0, 24),
        children: [
          StoreReviewsCard(summary: summary, showTitle: false),
        ],
      ),
    );
  }
}

/// The average, the count, a bar per star rating and the comments.
class StoreReviewsCard extends StatelessWidget {
  const StoreReviewsCard({
    super.key,
    required this.summary,
    this.showTitle = true,
  });

  final StoreReviewSummary summary;
  final bool showTitle;

  @override
  Widget build(BuildContext context) {
    final perStar = List<int>.filled(6, 0);
    for (final review in summary.latest) {
      if (review.rating > 0) perStar[review.rating]++;
    }
    final rated = perStar.fold<int>(0, (a, b) => a + b);
    return _Frame(
      showTitle: showTitle,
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
            if (rated > 0) ...[
              const SizedBox(height: 10),
              for (var star = 5; star >= 1; star--)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 14,
                        child: Text(
                          '$star',
                          style: const TextStyle(
                            fontSize: 12,
                            color: sellerGray,
                          ),
                        ),
                      ),
                      const Icon(
                        Icons.star_rounded,
                        size: 12,
                        color: Color(0xffE9A62B),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: LinearProgressIndicator(
                            value: perStar[star] / rated,
                            minHeight: 6,
                            backgroundColor: Colors.grey.shade300,
                            color: const Color(0xffE9A62B),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        width: 24,
                        child: Text(
                          '${perStar[star]}',
                          textAlign: TextAlign.end,
                          style: const TextStyle(
                            fontSize: 12,
                            color: sellerGray,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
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
  const _Frame({
    required this.child,
    this.showTitle = true,
    this.padding = const EdgeInsets.all(14),
  });

  final Widget child;
  final bool showTitle;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (showTitle) ...[
            Text(
              'Maoni ya wanunuzi',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: Colors.grey.shade700,
              ),
            ),
            const SizedBox(height: 8),
          ],
          Container(
            width: double.infinity,
            padding: padding,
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
