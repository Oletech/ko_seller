import 'dart:async';

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../model/parcel_info.dart';
import '../model/product_item.dart';
import '../model/seller_profile.dart';
import '../services/local_storage_service.dart';
import '../services/marketplace_product_service.dart';

class ProductProvider extends ChangeNotifier {
  ProductProvider({
    required LocalStorageService storage,
    required MarketplaceProductService remoteService,
  })  : _storage = storage,
        _remoteService = remoteService {
    _loadLocalProducts();
  }

  final LocalStorageService _storage;
  final MarketplaceProductService _remoteService;
  final List<ProductItem> _products = [];
  SellerProfile? _seller;
  StreamSubscription<List<ProductItem>>? _subscription;
  bool _isLoading = false;
  bool _isSaving = false;
  String? _lastError;

  List<ProductItem> get products =>
      _products.toList()..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
  bool get isLoading => _isLoading;
  bool get isSaving => _isSaving;
  String? get lastError => _lastError;

  double get totalInventoryValue =>
      _products.fold(0, (sum, item) => sum + item.inventoryValue);

  int get totalUnits =>
      _products.fold(0, (sum, item) => sum + (item.stock < 0 ? 0 : item.stock));

  int get lowStockCount =>
      _products.where((element) => element.isLowStock).length;

  /// Average buyer rating across the seller's reviewed listings, weighted by
  /// how many reviews each has. Null until there is at least one review.
  double? get averageRating {
    var reviews = 0;
    var total = 0.0;
    for (final product in _products) {
      final count = product.metrics.reviews;
      if (count <= 0 || product.metrics.rating <= 0) continue;
      reviews += count;
      total += product.metrics.rating * count;
    }
    return reviews == 0 ? null : total / reviews;
  }

  ProductItem? findById(String id) {
    return _products.cast<ProductItem?>().firstWhere(
          (element) => element?.id == id,
          orElse: () => null,
        );
  }

  Future<void> bindSeller(SellerProfile? seller) async {
    if (_seller?.id == seller?.id &&
        _seller?.firestoreDocId == seller?.firestoreDocId) {
      return;
    }
    _seller = seller;
    await _subscription?.cancel();
    _subscription = null;

    if (seller == null) {
      _lastError = null;
      _loadLocalProducts();
      return;
    }

    await refreshProducts();
    _listen(seller);
  }

  // Keeps the list in step with Firestore: an approval or a note from the
  // marketplace appears as it happens, not on the next launch.
  void _listen(SellerProfile seller) {
    _subscription = _remoteService.watchSellerProducts(seller).listen(
      (remoteProducts) {
        if (_seller?.firestoreDocId != seller.firestoreDocId) return;
        _products
          ..clear()
          ..addAll(remoteProducts);
        _lastError = null;
        unawaited(_persist());
        notifyListeners();
      },
      onError: (Object error) {
        debugPrint('ProductProvider: live listing updates stopped: $error');
      },
    );
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }

  Future<void> refreshProducts() async {
    if (_seller == null) {
      _loadLocalProducts();
      return;
    }

    _isLoading = true;
    _lastError = null;
    notifyListeners();

    try {
      final remoteProducts = await _remoteService.fetchSellerProducts(_seller!);
      _products
        ..clear()
        ..addAll(remoteProducts);
      await _persist();
    } catch (_) {
      _lastError = 'Could not sync products from Firestore.';
      _loadLocalProducts(notify: false);
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  void _loadLocalProducts({bool notify = true}) {
    final stored = _storage.readProducts();
    _products
      ..clear()
      ..addAll(stored);
    if (notify) notifyListeners();
  }

  Future<void> addProduct(ProductItem product) async {
    if (_seller == null) {
      throw StateError('Please sign in again before posting products.');
    }

    final draft = product.copyWith(
      id: product.id.isEmpty ? const Uuid().v4() : product.id,
      sku: product.sku.isEmpty
          ? 'sku${DateTime.now().microsecondsSinceEpoch}'
          : product.sku,
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
    );

    _isSaving = true;
    _lastError = null;
    notifyListeners();

    try {
      final saved = await _remoteService.createProduct(
        product: draft,
        seller: _seller!,
      );
      // The live listener may already have delivered the new document.
      if (!_products.any((element) => element.id == saved.id)) {
        _products.add(saved);
      }
      await _persist();
    } catch (_) {
      _lastError = 'Could not submit product for review. Please try again.';
      rethrow;
    } finally {
      _isSaving = false;
      notifyListeners();
    }
  }

  Future<void> updateProduct(ProductItem product) async {
    final index = _products.indexWhere((element) => element.id == product.id);
    if (index == -1) return;

    var updated = product.copyWith(updatedAt: DateTime.now());
    if (_seller != null && updated.id.isNotEmpty) {
      updated = await _remoteService.updateProduct(
        product: updated,
        seller: _seller!,
      );
    }
    // The live listener can replace the list while the save is in flight.
    final at = _products.indexWhere((element) => element.id == product.id);
    if (at != -1) _products[at] = updated;
    await _persist();
    notifyListeners();
  }

  /// Stock and negotiation on a listing, saved in place. Unlike
  /// [updateProduct] this keeps a live listing live.
  Future<void> updateInventory(
    String productId, {
    required int stock,
    required bool allowNegotiation,
    String parcelSize = defaultParcelSize,
    bool fragile = false,
    double? weightKg,
  }) async {
    final index = _products.indexWhere((element) => element.id == productId);
    if (index == -1) return;
    await _remoteService.updateInventory(
      productId,
      stock: stock,
      allowNegotiation: allowNegotiation,
      parcelSize: parcelSize,
      fragile: fragile,
      weightKg: weightKg,
    );
    final at = _products.indexWhere((element) => element.id == productId);
    if (at != -1) {
      _products[at] = _products[at].copyWith(
        stock: stock,
        allowNegotiation: allowNegotiation,
        parcelSize: normalizeParcelSize(parcelSize),
        fragile: fragile,
        weightKg: weightKg,
        clearWeightKg: (weightKg ?? 0) <= 0,
        updatedAt: DateTime.now(),
      );
    }
    await _persist();
    notifyListeners();
  }

  Future<void> setStatus(String productId, ProductStatus status) async {
    final index = _products.indexWhere((element) => element.id == productId);
    if (index == -1) return;
    final normalizedStatus =
        status == ProductStatus.published ? ProductStatus.pending : status;
    _products[index] = _products[index].copyWith(
      status: normalizedStatus,
      updatedAt: DateTime.now(),
    );
    if (_products[index].id.isNotEmpty) {
      await _remoteService.setProductStatus(
        _products[index].id,
        normalizedStatus,
      );
    }
    await _persist();
    notifyListeners();
  }

  /// Live listings are archived (rules forbid deleting approved products so
  /// order history keeps resolving); drafts and pending listings are deleted.
  Future<void> removeProduct(String productId) async {
    final removed = findById(productId);
    if (removed == null) return;

    if (removed.status == ProductStatus.published) {
      await setStatus(productId, ProductStatus.archived);
      return;
    }

    if (removed.id.isNotEmpty) {
      await _remoteService.removeProduct(removed.id);
    }
    _products.removeWhere((element) => element.id == productId);
    await _persist();
    notifyListeners();
  }

  Future<void> updateStock(String productId, int newStock) async {
    final index = _products.indexWhere((element) => element.id == productId);
    if (index == -1) return;
    _products[index] = _products[index].copyWith(
      stock: newStock,
      updatedAt: DateTime.now(),
    );
    if (_products[index].id.isNotEmpty) {
      await _remoteService.updateStock(_products[index].id, newStock);
    }
    await _persist();
    notifyListeners();
  }

  Future<void> _persist() async {
    await _storage.saveProducts(_products);
  }
}
