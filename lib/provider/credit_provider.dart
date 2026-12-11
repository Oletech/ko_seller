import 'dart:async';
import 'dart:io' show Platform;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:in_app_purchase/in_app_purchase.dart';

import '../model/seller_profile.dart';
import '../services/seller_credit_service.dart';

/// A credit pack together with what Google Play will charge for it. [store]
/// is null when Play does not offer the product on this device.
class CreditPackOption {
  const CreditPackOption({required this.pack, this.store});

  final CreditPack pack;
  final ProductDetails? store;

  bool get canBuy => store != null;
}

/// The seller's prepaid credit: balance, history, and buying more through
/// Google Play.
///
/// Money only ever moves on the backend. Buying a pack is: Play takes the
/// payment, this hands the purchase token to `verifyCreditPurchase`, the
/// backend confirms it with Google and adds the credit, and the new balance
/// arrives here through the wallet listener.
class CreditProvider extends ChangeNotifier {
  CreditProvider({
    required SellerCreditService service,
    InAppPurchase? store,
  })  : _service = service,
        _injectedStore = store;

  final SellerCreditService _service;
  final InAppPurchase? _injectedStore;
  InAppPurchase get _store => _injectedStore ?? InAppPurchase.instance;

  String? _boundUid;
  CreditOffer? _offer;
  int? _balance;
  List<CreditEntry> _entries = const [];
  List<CreditPackOption> _packs = const [];
  bool _loading = false;
  bool _storeChecked = false;
  bool _storeAvailable = false;
  String? _error;
  String? _notice;
  String? _buyingProductId;

  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>?>? _walletSub;
  StreamSubscription<List<CreditEntry>>? _entriesSub;
  StreamSubscription<List<PurchaseDetails>>? _purchaseSub;
  String? _entriesWalletPath;

  /// True once the backend has answered in this session. Until then [_offer]
  /// is either empty or what the phone remembered from last time.
  bool _confirmed = false;
  Timer? _retryTimer;
  int _failedAttempts = 0;

  /// True once the backend has said the marketplace runs on prepaid credit.
  /// While false (escrow checkout) the app does not show credit at all.
  bool get enabled => _offer?.directMode ?? false;

  bool get loading => _loading;
  int get balance => _balance ?? _offer?.balance ?? 0;
  bool get hasBalance => _balance != null || _offer != null;
  double get commissionPercent => _offer?.commissionPercent ?? 0;

  /// How much the store may owe in fees before it stops getting orders. 0
  /// means the prepaid model: a fee can only come out of credit it has.
  int get oweLimit => _offer?.oweLimit ?? 0;
  bool get usesOweLimit => oweLimit > 0;

  /// Fees the store owes Kariakoonline right now.
  int get owed => balance < 0 ? -balance : 0;

  /// Credit in the store's favour: fees come out of this before it owes.
  int get creditLeft => balance > 0 ? balance : 0;

  /// True when the store cannot accept an order until it pays: it owes the
  /// limit, or (prepaid) it has no credit.
  bool get blocked =>
      hasBalance && (usesOweLimit ? balance <= -oweLimit : balance <= 0);

  /// Where to send the money, as Kariakoonline wrote it. May be empty.
  String get paymentInstructions => _offer?.paymentInstructions ?? '';
  List<CreditEntry> get entries => _entries;
  List<CreditPackOption> get packs => _packs;

  /// Google Play billing is present and at least one pack can be bought.
  bool get canBuyInApp => _storeAvailable && _packs.any((pack) => pack.canBuy);
  bool get storeChecked => _storeChecked;

  String? get error => _error;
  String? get notice => _notice;
  String? get buyingProductId => _buyingProductId;
  bool get isBuying => _buyingProductId != null;

  /// Called whenever the signed-in seller changes.
  void bindSeller(SellerProfile? profile) {
    final uid = profile == null ? null : _service.currentUid;
    if (uid == _boundUid) return;
    _boundUid = uid;
    _reset();
    if (uid != null) {
      unawaited(_start(uid));
    }
  }

  /// Shows what the phone remembered straight away, then asks the backend.
  /// Without this, one request lost at start-up (a weak signal is enough)
  /// left the whole app in escrow mode until it was restarted.
  Future<void> _start(String uid) async {
    final remembered = await _service.rememberedOffer(uid);
    if (uid != _boundUid) return;
    if (remembered != null && _offer == null) {
      _offer = remembered;
      _packs = [
        for (final pack in remembered.packs) CreditPackOption(pack: pack)
      ];
      _listenToWallet(uid);
      notifyListeners();
    }
    await refresh();
  }

  /// Called when the app comes back to the front: picks up a balance or a
  /// checkout mode that changed while it was away.
  void onAppResumed() {
    if (_boundUid == null) return;
    _retryTimer?.cancel();
    unawaited(refresh());
  }

  void _reset() {
    _walletSub?.cancel();
    _entriesSub?.cancel();
    _walletSub = null;
    _entriesSub = null;
    _entriesWalletPath = null;
    _offer = null;
    _balance = null;
    _entries = const [];
    _packs = const [];
    _error = null;
    _notice = null;
    _buyingProductId = null;
    _storeChecked = false;
    _storeAvailable = false;
    _confirmed = false;
    _failedAttempts = 0;
    _retryTimer?.cancel();
    _retryTimer = null;
  }

  /// Opens the wallet and starts listening to it. Cheap to call again.
  Future<void> refresh() async {
    final uid = _boundUid;
    if (uid == null || _loading) return;
    _loading = true;
    _error = null;
    notifyListeners();
    try {
      final offer = await _service.open();
      if (uid != _boundUid) return;
      _offer = offer;
      _confirmed = true;
      _failedAttempts = 0;
      _retryTimer?.cancel();
      _packs = [for (final pack in offer.packs) CreditPackOption(pack: pack)];
      _listenToWallet(uid);
      if (offer.directMode) {
        unawaited(_loadStore());
      }
    } on SellerCreditException catch (error) {
      if (uid == _boundUid) {
        _error = error.message;
        _scheduleRetry(uid);
      }
    } catch (error) {
      debugPrint('CreditProvider: could not open the wallet ($error)');
      if (uid == _boundUid) _scheduleRetry(uid);
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  /// Keeps asking until the backend has answered once: after 3 seconds, then
  /// 6, 12, 24, and every minute from there.
  void _scheduleRetry(String uid) {
    if (_confirmed) return;
    _failedAttempts += 1;
    final seconds =
        _failedAttempts >= 5 ? 60 : 3 * (1 << (_failedAttempts - 1));
    _retryTimer?.cancel();
    _retryTimer = Timer(Duration(seconds: seconds), () {
      if (uid == _boundUid && !_confirmed) unawaited(refresh());
    });
  }

  void _listenToWallet(String uid) {
    _walletSub ??= _service.watchWallet(uid).listen(
      (wallet) {
        if (wallet == null) return;
        _balance = _service.balanceOf(wallet);
        if (_entriesWalletPath != wallet.reference.path) {
          _entriesWalletPath = wallet.reference.path;
          _entriesSub?.cancel();
          _entriesSub =
              _service.watchEntries(wallet.reference, uid).listen((entries) {
            _entries = entries;
            notifyListeners();
          }, onError: (Object error) {
            debugPrint('CreditProvider: history unavailable ($error)');
          });
        }
        notifyListeners();
      },
      onError: (Object error) {
        debugPrint('CreditProvider: wallet unavailable ($error)');
      },
    );
  }

  // ------------------------------------------------------------ Google Play

  Future<void> _loadStore() async {
    final offer = _offer;
    if (offer == null || kIsWeb || !Platform.isAndroid) {
      // Credit packs are Google Play products. On other platforms credit is
      // added by Kariakoonline staff.
      _storeChecked = true;
      _storeAvailable = false;
      notifyListeners();
      return;
    }
    try {
      _storeAvailable = await _store.isAvailable();
      if (_storeAvailable) {
        _purchaseSub ??= _store.purchaseStream.listen(
          _onPurchases,
          onError: (Object error) {
            debugPrint('CreditProvider: purchase stream error ($error)');
          },
        );
        final response = await _store.queryProductDetails(
          offer.packs.map((pack) => pack.productId).toSet(),
        );
        final byId = {
          for (final product in response.productDetails) product.id: product,
        };
        _packs = [
          for (final pack in offer.packs)
            CreditPackOption(pack: pack, store: byId[pack.productId]),
        ];
        // A purchase that was paid for but never reached the backend (the app
        // was closed, the network dropped) is offered again here.
        unawaited(_store.restorePurchases().catchError((Object error) {
          debugPrint('CreditProvider: restore failed ($error)');
        }));
      }
    } catch (error) {
      debugPrint('CreditProvider: Google Play unavailable ($error)');
      _storeAvailable = false;
    } finally {
      _storeChecked = true;
      notifyListeners();
    }
  }

  /// Starts the Google Play payment sheet for [option].
  Future<void> buy(CreditPackOption option) async {
    final product = option.store;
    final uid = _boundUid;
    if (product == null || uid == null || isBuying) return;
    _error = null;
    _notice = null;
    _buyingProductId = product.id;
    notifyListeners();
    try {
      // The uid travels with the purchase, so the backend can refuse a token
      // presented by a different account. autoConsume is off because the
      // backend consumes the purchase itself, after the credit is safely in
      // the wallet; consuming first could lose a paid purchase.
      final started = await _store.buyConsumable(
        purchaseParam: PurchaseParam(
          productDetails: product,
          applicationUserName: uid,
        ),
        autoConsume: false,
      );
      if (!started) {
        _buyingProductId = null;
        _error = 'Google Play haikuweza kuanza malipo. Jaribu tena.';
        notifyListeners();
      }
    } catch (error) {
      debugPrint('CreditProvider: buy failed ($error)');
      _buyingProductId = null;
      _error = 'Google Play haikuweza kuanza malipo. Jaribu tena.';
      notifyListeners();
    }
  }

  Future<void> _onPurchases(List<PurchaseDetails> purchases) async {
    for (final purchase in purchases) {
      switch (purchase.status) {
        case PurchaseStatus.pending:
          _notice = 'Google Play inasubiri malipo yako…';
          notifyListeners();
          break;
        case PurchaseStatus.canceled:
          _buyingProductId = null;
          _notice = null;
          notifyListeners();
          await _finish(purchase);
          break;
        case PurchaseStatus.error:
          _buyingProductId = null;
          _notice = null;
          _error = 'Malipo hayakukamilika. Hujakatwa pesa.';
          debugPrint('CreditProvider: purchase error (${purchase.error})');
          notifyListeners();
          await _finish(purchase);
          break;
        case PurchaseStatus.purchased:
        case PurchaseStatus.restored:
          await _deliver(purchase);
          break;
      }
    }
  }

  Future<void> _deliver(PurchaseDetails purchase) async {
    final token = purchase.verificationData.serverVerificationData;
    try {
      final balance = await _service.verifyPurchase(
        productId: purchase.productID,
        purchaseToken: token,
      );
      _balance = balance;
      _error = null;
      _notice = 'Salio limeongezwa.';
      await _finish(purchase);
    } on SellerCreditException catch (error) {
      // The purchase is left unfinished on purpose: Google Play hands it back
      // the next time this screen opens, and the backend pays it out once.
      if (error.pending) {
        _notice = error.message;
      } else {
        _error = error.message;
        _notice = null;
      }
    } finally {
      _buyingProductId = null;
      notifyListeners();
    }
  }

  Future<void> _finish(PurchaseDetails purchase) async {
    if (!purchase.pendingCompletePurchase) return;
    try {
      await _store.completePurchase(purchase);
    } catch (error) {
      // The backend has usually consumed it already; nothing is owed.
      debugPrint('CreditProvider: completePurchase skipped ($error)');
    }
  }

  void clearMessages() {
    if (_error == null && _notice == null) return;
    _error = null;
    _notice = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _retryTimer?.cancel();
    _walletSub?.cancel();
    _entriesSub?.cancel();
    _purchaseSub?.cancel();
    super.dispose();
  }
}
