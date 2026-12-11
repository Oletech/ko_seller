import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../model/product_item.dart';
import '../provider/order_provider.dart';
import '../provider/product_provider.dart';
import '../utils/style.dart';
import '../utils/utils.dart';
import 'new_product.dart';

String listingStatusLabel(ProductStatus status) {
  switch (status) {
    case ProductStatus.pending:
      return 'Under review';
    case ProductStatus.published:
      return 'Live';
    case ProductStatus.archived:
      return 'Paused';
    case ProductStatus.draft:
      return 'Draft';
  }
}

Color listingStatusColor(ProductStatus status) {
  switch (status) {
    case ProductStatus.pending:
      return const Color(0xFFE08600);
    case ProductStatus.published:
      return sellerGreen;
    case ProductStatus.archived:
      return Colors.grey.shade600;
    case ProductStatus.draft:
      return Colors.blueGrey;
  }
}

String listingPriceLabel(ProductItem product) {
  final low = product.lowestPrice;
  final high = product.highestPrice;
  if (product.availableForRetail &&
      product.availableForWholesale &&
      low > 0 &&
      high > 0 &&
      low != high) {
    return '${formatShillings(low)} – ${formatShillings(high).replaceFirst('TZS ', '')}';
  }
  return formatShillings(product.displayPrice);
}

String listingModeLabel(ProductItem product) {
  if (product.availableForRetail && product.availableForWholesale) {
    return 'Retail + wholesale from ${product.wholesaleMinQty} units';
  }
  if (product.availableForWholesale) {
    return 'Wholesale only, from ${product.wholesaleMinQty} units';
  }
  return 'Retail only';
}

void showProductPreview(BuildContext context, ProductItem product) {
  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (_) => ProductPreviewSheet(product: product),
  );
}

/// A product photo from a URL or a file on the phone. Shows a plain
/// placeholder, never a stock image, when there is nothing to show.
class ListingImage extends StatelessWidget {
  const ListingImage({
    super.key,
    required this.source,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
  });

  final String? source;
  final double? width;
  final double? height;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    final value = source ?? '';
    if (value.isEmpty) return _placeholder();
    if (value.startsWith('http')) {
      return CachedNetworkImage(
        imageUrl: value,
        width: width,
        height: height,
        fit: fit,
        placeholder: (_, __) => _placeholder(loading: true),
        errorWidget: (_, __, ___) => _placeholder(),
      );
    }
    return Image.file(
      File(value),
      width: width,
      height: height,
      fit: fit,
      errorBuilder: (_, __, ___) => _placeholder(),
    );
  }

  Widget _placeholder({bool loading = false}) {
    return Container(
      width: width,
      height: height,
      color: const Color(0xFFF1F3F3),
      alignment: Alignment.center,
      child: Icon(
        loading ? Icons.image_outlined : Icons.image_not_supported_outlined,
        color: Colors.grey.shade400,
        size: 28,
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.status, this.onImage = false});

  final ProductStatus status;
  final bool onImage;

  @override
  Widget build(BuildContext context) {
    final color = listingStatusColor(status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: onImage ? Colors.white : color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Text(
            listingStatusLabel(status),
            style: TextStyle(
              color: color,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

/// The seller's listings on the account tab, shown the way a social profile
/// shows posts: a photo grid by default, with a second view that spells out
/// price and stock, and a filter by where each listing stands.
class ListingManager extends StatefulWidget {
  const ListingManager({super.key, required this.products});

  final List<ProductItem> products;

  @override
  State<ListingManager> createState() => _ListingManagerState();
}

class _ListingManagerState extends State<ListingManager> {
  ProductStatus? _filter;
  bool _photoGrid = true;

  @override
  Widget build(BuildContext context) {
    final products = widget.products;
    final counts = <ProductStatus, int>{};
    for (final product in products) {
      counts[product.status] = (counts[product.status] ?? 0) + 1;
    }
    // A filter with nothing left in it falls back to everything.
    final filter =
        (_filter != null && (counts[_filter] ?? 0) == 0) ? null : _filter;
    final shown = filter == null
        ? products
        : products.where((p) => p.status == filter).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: _ViewTab(
                icon: Icons.grid_on_rounded,
                label: 'Photo grid',
                selected: _photoGrid,
                onTap: () => setState(() => _photoGrid = true),
              ),
            ),
            Expanded(
              child: _ViewTab(
                icon: Icons.view_agenda_outlined,
                label: 'Price and stock',
                selected: !_photoGrid,
                onTap: () => setState(() => _photoGrid = false),
              ),
            ),
          ],
        ),
        // The filter only earns its space when listings differ in status.
        if (counts.length > 1)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
            child: Row(
              children: [
                _chip('All', products.length, null, filter),
                for (final status in const [
                  ProductStatus.published,
                  ProductStatus.pending,
                  ProductStatus.draft,
                  ProductStatus.archived,
                ])
                  if ((counts[status] ?? 0) > 0)
                    _chip(
                      listingStatusLabel(status),
                      counts[status]!,
                      status,
                      filter,
                    ),
              ],
            ),
          )
        else
          const SizedBox(height: 2),
        if (products.isEmpty)
          _EmptyListings(onAdd: _openNewProduct)
        else if (_photoGrid)
          GridView.builder(
            shrinkWrap: true,
            padding: EdgeInsets.zero,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              crossAxisSpacing: 2,
              mainAxisSpacing: 2,
            ),
            itemCount: shown.length,
            itemBuilder: (_, index) => _ListingTile(product: shown[index]),
          )
        else
          GridView.builder(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              crossAxisSpacing: 12,
              mainAxisSpacing: 12,
              // A fixed height that follows the text size, so a larger font
              // setting never pushes text out of the card.
              mainAxisExtent: 140 + MediaQuery.textScalerOf(context).scale(96),
            ),
            itemCount: shown.length,
            itemBuilder: (_, index) => _ListingCard(product: shown[index]),
          ),
      ],
    );
  }

  Widget _chip(
    String label,
    int count,
    ProductStatus? value,
    ProductStatus? selected,
  ) {
    final isSelected = value == selected;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        label: Text('$label $count'),
        selected: isSelected,
        onSelected: (_) => setState(() => _filter = value),
        showCheckmark: false,
        selectedColor: sellerBlack,
        backgroundColor: const Color(0xFFEFEFEF),
        side: BorderSide.none,
        visualDensity: VisualDensity.compact,
        labelStyle: TextStyle(
          color: isSelected ? Colors.white : sellerBlack,
          fontWeight: FontWeight.w600,
          fontSize: 13,
        ),
      ),
    );
  }

  void _openNewProduct() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const NewProductScreen()),
    );
  }
}

class _ViewTab extends StatelessWidget {
  const _ViewTab({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: InkWell(
        onTap: onTap,
        child: Container(
          height: 46,
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: selected ? sellerBlack : Colors.grey.shade200,
                width: selected ? 1.5 : 1,
              ),
            ),
          ),
          child: Icon(
            icon,
            size: 24,
            color: selected ? sellerBlack : Colors.grey.shade500,
          ),
        ),
      ),
    );
  }
}

class _EmptyListings extends StatelessWidget {
  const _EmptyListings({required this.onAdd});

  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 40, 32, 24),
      child: Column(
        children: [
          Container(
            width: 76,
            height: 76,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: sellerBlack, width: 2),
            ),
            child: const Icon(Icons.photo_camera_outlined, size: 36),
          ),
          const SizedBox(height: 14),
          const Text(
            'No products yet',
            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 20),
          ),
          const SizedBox(height: 6),
          Text(
            'Add your first product and send it for review. It shows here '
            'as soon as you save it.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.grey.shade600, fontSize: 14),
          ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: onAdd,
            style: TextButton.styleFrom(foregroundColor: sellerGreen),
            child: const Text(
              'Add your first product',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
            ),
          ),
        ],
      ),
    );
  }
}

/// One square in the photo grid: the cover photo, with only what a seller
/// needs at a glance laid over it.
/// "Buyers see TZS 22,000" when the marketplace has priced the listing above
/// the seller's own price; empty otherwise.
String listingBuyerPriceLabel(ProductItem product) {
  final market = product.marketDisplayPrice;
  if (market <= 0 || market.round() == product.displayPrice.round()) return '';
  return 'Buyers see ${formatShillings(market)} (your price + Kariakoonline fee)';
}

class _ListingTile extends StatelessWidget {
  const _ListingTile({required this.product});

  final ProductItem product;

  static const _shadow = [Shadow(color: Colors.black54, blurRadius: 4)];

  @override
  Widget build(BuildContext context) {
    final soldOut = product.stock <= 0;
    final title = product.title.isEmpty ? 'Untitled product' : product.title;
    return Semantics(
      button: true,
      label: '$title, ${listingStatusLabel(product.status)}, '
          '${formatShillings(product.displayPrice)}',
      child: GestureDetector(
        onTap: () => showProductPreview(context, product),
        child: Stack(
          fit: StackFit.expand,
          children: [
            ListingImage(
              source: product.media.isEmpty ? null : product.media.first,
            ),
            const Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: 44,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.transparent, Colors.black54],
                  ),
                ),
              ),
            ),
            Positioned(
              left: 6,
              right: 6,
              bottom: 5,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  soldOut
                      ? 'Out of stock'
                      : formatShillings(product.displayPrice),
                  maxLines: 1,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    shadows: _shadow,
                  ),
                ),
              ),
            ),
            if (product.media.length > 1)
              const Positioned(
                right: 6,
                top: 6,
                child: Icon(
                  Icons.collections_rounded,
                  size: 16,
                  color: Colors.white,
                  shadows: _shadow,
                ),
              ),
            if (product.status != ProductStatus.published)
              Positioned(
                left: 5,
                top: 5,
                right: 26,
                child: Align(
                  alignment: Alignment.topLeft,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        listingStatusLabel(product.status),
                        maxLines: 1,
                        style: TextStyle(
                          color: listingStatusColor(product.status),
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ListingCard extends StatelessWidget {
  const _ListingCard({required this.product});

  final ProductItem product;

  @override
  Widget build(BuildContext context) {
    final reserved =
        context.watch<OrderProvider>().reservedUnitsForProduct(product);
    final stockLine = reserved > 0
        ? '${product.stock - reserved} of ${product.stock} available'
        : '${product.stock} in stock';
    return Material(
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: Colors.grey.shade200),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => showProductPreview(context, product),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              height: 140,
              width: double.infinity,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ListingImage(
                    source: product.media.isEmpty ? null : product.media.first,
                  ),
                  Positioned(
                    left: 8,
                    top: 8,
                    child: _StatusPill(status: product.status, onImage: true),
                  ),
                  if (product.media.length > 1)
                    Positioned(
                      right: 8,
                      bottom: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 7, vertical: 3),
                        decoration: BoxDecoration(
                          color: Colors.black54,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.photo_library_outlined,
                                size: 12, color: Colors.white),
                            const SizedBox(width: 4),
                            Text(
                              '${product.media.length}',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      product.title.isEmpty
                          ? 'Untitled product'
                          : product.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 14,
                      ),
                    ),
                    Text(
                      listingPriceLabel(product),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                        color: sellerGreen,
                      ),
                    ),
                    Text(
                      stockLine,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: product.stock <= 0
                            ? sellerRed
                            : Colors.grey.shade600,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One listing in full: every photo, its real numbers, where it stands with
/// the marketplace, and what the seller can do next.
class ProductPreviewSheet extends StatefulWidget {
  const ProductPreviewSheet({super.key, required this.product});

  final ProductItem product;

  @override
  State<ProductPreviewSheet> createState() => _ProductPreviewSheetState();
}

class _ProductPreviewSheetState extends State<ProductPreviewSheet> {
  final PageController _pages = PageController();
  int _page = 0;
  bool _busy = false;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  Future<void> _run(
    Future<void> Function() action, {
    required String failure,
    bool closeAfter = true,
  }) async {
    if (_busy) return;
    setState(() => _busy = true);
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await action();
      if (closeAfter && mounted) navigator.pop();
    } catch (_) {
      messenger.showSnackBar(SnackBar(content: Text(failure)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _edit(ProductItem product) async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => NewProductScreen(product: product)),
    );
  }

  Future<void> _confirmRemove(
    ProductItem product,
    ProductProvider provider,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Remove this listing?'),
        content: const Text(
          'It is deleted for good and cannot be brought back.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Keep it'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: sellerRed),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _run(
      () => provider.removeProduct(product.id),
      failure: 'Could not remove this listing. Try again.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<ProductProvider>();
    // Follow the live copy so an approval shows while the sheet is open.
    final product = provider.findById(widget.product.id) ?? widget.product;
    final orders = context.watch<OrderProvider>();
    final reserved = orders.reservedUnitsForProduct(product);
    final available = orders.availableUnitsForProduct(product);
    final photos = product.media;

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.9,
      maxChildSize: 0.96,
      builder: (_, controller) {
        return Container(
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
          ),
          child: ListView(
            controller: controller,
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 16),
                  decoration: BoxDecoration(
                    color: Colors.grey.shade300,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
              _gallery(photos),
              const SizedBox(height: 16),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      product.title.isEmpty
                          ? 'Untitled product'
                          : product.title,
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 20,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  _StatusPill(status: product.status),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                listingPriceLabel(product),
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: sellerGreen,
                ),
              ),
              if (listingBuyerPriceLabel(product).isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  listingBuyerPriceLabel(product),
                  style: TextStyle(color: Colors.grey.shade800, fontSize: 13),
                ),
              ],
              const SizedBox(height: 2),
              Text(
                '${listingModeLabel(product)} · ${product.category}',
                style: TextStyle(color: Colors.grey.shade600, fontSize: 13),
              ),
              const SizedBox(height: 14),
              _statusNotice(product),
              const SizedBox(height: 14),
              Text(
                product.description.trim().isEmpty
                    ? 'No description added yet.'
                    : product.description.trim(),
                style: const TextStyle(height: 1.45),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  _Stat(label: 'In stock', value: '${product.stock}'),
                  _Stat(label: 'Reserved', value: '$reserved'),
                  _Stat(label: 'Available', value: '$available'),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  _Stat(
                    label: 'Views',
                    value: formatCompact(product.metrics.views),
                  ),
                  _Stat(
                    label: 'Ordered',
                    value: formatCompact(product.metrics.orders),
                  ),
                  if (product.metrics.reviews > 0 && product.metrics.rating > 0)
                    _Stat(
                      label: product.metrics.reviews == 1
                          ? '1 review'
                          : '${product.metrics.reviews} reviews',
                      value: '${product.metrics.rating.toStringAsFixed(1)} / 5',
                    )
                  else
                    const _Stat(label: 'Reviews', value: '0'),
                ],
              ),
              const SizedBox(height: 22),
              SizedBox(
                height: 50,
                child: FilledButton.icon(
                  onPressed: _busy ? null : () => _edit(product),
                  icon: const Icon(Icons.edit_outlined, size: 18),
                  label: const Text('Edit listing'),
                  style: FilledButton.styleFrom(
                    backgroundColor: sellerGreen,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              ..._statusActions(product, provider),
              TextButton(
                onPressed: _busy
                    ? null
                    : () => product.status == ProductStatus.published
                        ? _run(
                            () => provider.removeProduct(product.id),
                            failure: 'Could not pause this listing. Try again.',
                          )
                        : _confirmRemove(product, provider),
                style: TextButton.styleFrom(foregroundColor: sellerRed),
                child: Text(
                  product.status == ProductStatus.published
                      ? 'Take off the market'
                      : 'Remove listing',
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _gallery(List<String> photos) {
    if (photos.isEmpty) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(22),
        child: const ListingImage(source: null, height: 220),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(22),
      child: AspectRatio(
        aspectRatio: 1,
        child: Stack(
          fit: StackFit.expand,
          children: [
            PageView.builder(
              controller: _pages,
              itemCount: photos.length,
              onPageChanged: (index) => setState(() => _page = index),
              itemBuilder: (_, index) => ListingImage(source: photos[index]),
            ),
            if (photos.length > 1) ...[
              Positioned(
                right: 12,
                top: 12,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.black54,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    '${_page + 1} / ${photos.length}',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 12,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (var i = 0; i < photos.length; i++)
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        margin: const EdgeInsets.symmetric(horizontal: 3),
                        width: i == _page ? 18 : 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: i == _page ? Colors.white : Colors.white60,
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _statusNotice(ProductItem product) {
    late final String text;
    late final Color tint;
    late final IconData icon;
    if (product.reviewNote.isNotEmpty) {
      text = 'The marketplace sent this listing back: ${product.reviewNote}\n'
          'Edit it and send it for review again.';
      tint = sellerRed;
      icon = Icons.error_outline;
    } else {
      switch (product.status) {
        case ProductStatus.published:
          text = 'Live. Buyers can see and order this product.';
          tint = sellerGreen;
          icon = Icons.check_circle_outline;
        case ProductStatus.pending:
          text =
              'Waiting for the marketplace to check it. Buyers cannot see it yet.';
          tint = const Color(0xFFE08600);
          icon = Icons.hourglass_empty_rounded;
        case ProductStatus.archived:
          text = 'Paused. Buyers cannot see it until you send it for review.';
          tint = Colors.grey.shade700;
          icon = Icons.pause_circle_outline;
        case ProductStatus.draft:
          text = 'Draft. Only you can see it.';
          tint = Colors.blueGrey;
          icon = Icons.edit_note_outlined;
      }
    }
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: tint.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: tint, size: 20),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: const TextStyle(height: 1.4))),
        ],
      ),
    );
  }

  List<Widget> _statusActions(ProductItem product, ProductProvider provider) {
    Widget button(String label, ProductStatus target) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: SizedBox(
          height: 48,
          width: double.infinity,
          child: OutlinedButton(
            onPressed: _busy
                ? null
                : () => _run(
                      () => provider.setStatus(product.id, target),
                      failure: 'Could not update this listing. Try again.',
                    ),
            style: OutlinedButton.styleFrom(
              foregroundColor: sellerGreen,
              side: const BorderSide(color: sellerGreen),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            child: Text(label),
          ),
        ),
      );
    }

    switch (product.status) {
      case ProductStatus.draft:
        return [button('Send for review', ProductStatus.pending)];
      case ProductStatus.pending:
        return [button('Take back to draft', ProductStatus.draft)];
      case ProductStatus.archived:
        return [button('Send for review again', ProductStatus.pending)];
      case ProductStatus.published:
        return const [];
    }
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 4),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        decoration: BoxDecoration(
          color: const Color(0xFFF5F7F7),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                value,
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 16,
                ),
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: Colors.grey.shade600, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }
}
