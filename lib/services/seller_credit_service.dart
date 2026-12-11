import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'firebase_session_service.dart';

/// Raised when the backend refuses a credit action. The message is safe to
/// show to the seller.
class SellerCreditException implements Exception {
  const SellerCreditException(this.message, {this.pending = false});

  final String message;

  /// Google Play has not finished taking the payment yet (slow carrier
  /// billing, cash). The credit arrives when it clears; this is not a failure.
  final bool pending;

  @override
  String toString() => message;
}

/// A credit pack sold through Google Play: buying [productId] adds [credit]
/// shillings to the wallet. The price is whatever Play Console says.
class CreditPack {
  const CreditPack({required this.productId, required this.credit});

  final String productId;
  final int credit;
}

/// What the backend says about this seller's credit and how it is used.
class CreditOffer {
  const CreditOffer({
    required this.directMode,
    required this.commissionPercent,
    required this.balance,
    required this.packs,
    this.oweLimit = 0,
    this.paymentInstructions = '',
  });

  /// False while the marketplace is still on escrow checkout. Credit is not
  /// used then and the app keeps its credit screens out of the way.
  final bool directMode;

  /// The fee Kariakoonline adds on top of the seller's price.
  final double commissionPercent;

  /// Below zero when the store owes fees.
  final int balance;
  final List<CreditPack> packs;

  /// How much the store may owe before it stops getting orders. 0 means fees
  /// are prepaid: they can only come out of credit the store already has.
  final int oweLimit;

  /// Where to send the money, in Kariakoonline's words. May be empty.
  final String paymentInstructions;
}

/// One movement on the wallet.
class CreditEntry {
  const CreditEntry({
    required this.id,
    required this.type,
    required this.amount,
    required this.balanceAfter,
    required this.note,
    required this.orderNumber,
    required this.createdAt,
  });

  final String id;

  /// `starter`, `purchase`, `commission`, `reversal`, `payment` or
  /// `admin_adjust`.
  final String type;

  /// Signed: negative when credit left the wallet.
  final int amount;
  final int balanceAfter;
  final String note;
  final String orderNumber;
  final DateTime? createdAt;
}

/// The seller's prepaid credit. The wallet and its history are read straight
/// from Firestore (rules allow a seller their own, by `sellerOwnerUid`); every
/// change goes through a Cloud Functions callable, because the app is never
/// allowed to write money.
class SellerCreditService {
  SellerCreditService({
    FirebaseFirestore? firestore,
    FirebaseFunctions? functions,
    required FirebaseSessionService sessionService,
  })  : _injectedFirestore = firestore,
        _injectedFunctions = functions,
        _sessionService = sessionService;

  final FirebaseFirestore? _injectedFirestore;
  final FirebaseFunctions? _injectedFunctions;
  final FirebaseSessionService _sessionService;

  FirebaseFirestore get _firestore =>
      _injectedFirestore ?? FirebaseFirestore.instance;
  FirebaseFunctions get _functions =>
      _injectedFunctions ?? FirebaseFunctions.instance;

  String? get currentUid => _sessionService.currentUser?.uid;

  /// Opens the wallet, creating it (with any starter credit) the first time.
  Future<CreditOffer> open() async {
    final data = await _call('openSellerCredit', const {});
    final packs = <CreditPack>[];
    final rawPacks = data['packs'];
    if (rawPacks is List) {
      for (final raw in rawPacks) {
        if (raw is! Map) continue;
        final productId = '${raw['productId'] ?? ''}'.trim();
        final credit = _asInt(raw['credit']);
        if (productId.isNotEmpty && credit > 0) {
          packs.add(CreditPack(productId: productId, credit: credit));
        }
      }
    }
    final offer = CreditOffer(
      directMode: '${data['checkoutMode'] ?? ''}' == 'direct',
      commissionPercent: _asDouble(data['commissionPercent']),
      balance: _asInt(data['balance']),
      packs: packs,
      oweLimit: _asInt(data['oweLimit']),
      paymentInstructions: '${data['paymentInstructions'] ?? ''}'.trim(),
    );
    await _remember(offer);
    return offer;
  }

  static const _offerKeyPrefix = 'seller_credit_offer_';

  /// Keeps the last answer on the phone, so the next start does not depend
  /// on this one request getting through before the screens are drawn.
  Future<void> _remember(CreditOffer offer) async {
    final uid = currentUid;
    if (uid == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        '$_offerKeyPrefix$uid',
        jsonEncode({
          'directMode': offer.directMode,
          'commissionPercent': offer.commissionPercent,
          'balance': offer.balance,
          'oweLimit': offer.oweLimit,
          'paymentInstructions': offer.paymentInstructions,
          'packs': [
            for (final pack in offer.packs)
              {'productId': pack.productId, 'credit': pack.credit},
          ],
        }),
      );
    } catch (_) {
      // Remembering is a convenience; failing to must not fail the call.
    }
  }

  /// What the backend last said for [uid], or null if it never has on this
  /// phone. The balance in it may be stale; the wallet listener corrects it.
  Future<CreditOffer?> rememberedOffer(String uid) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('$_offerKeyPrefix$uid');
      if (raw == null) return null;
      final data = jsonDecode(raw);
      if (data is! Map) return null;
      final packs = <CreditPack>[];
      final rawPacks = data['packs'];
      if (rawPacks is List) {
        for (final item in rawPacks) {
          if (item is! Map) continue;
          final productId = '${item['productId'] ?? ''}'.trim();
          final credit = _asInt(item['credit']);
          if (productId.isNotEmpty && credit > 0) {
            packs.add(CreditPack(productId: productId, credit: credit));
          }
        }
      }
      return CreditOffer(
        directMode: data['directMode'] == true,
        commissionPercent: _asDouble(data['commissionPercent']),
        balance: _asInt(data['balance']),
        packs: packs,
        oweLimit: _asInt(data['oweLimit']),
        paymentInstructions: '${data['paymentInstructions'] ?? ''}'.trim(),
      );
    } catch (_) {
      return null;
    }
  }

  /// The wallet document, live. Emits null until the wallet exists.
  Stream<DocumentSnapshot<Map<String, dynamic>>?> watchWallet(String uid) {
    return _firestore
        .collection('seller_credit')
        .where('sellerOwnerUid', isEqualTo: uid)
        .limit(1)
        .snapshots()
        .map((snapshot) => snapshot.docs.isEmpty ? null : snapshot.docs.first);
  }

  int balanceOf(DocumentSnapshot<Map<String, dynamic>> wallet) =>
      _asInt(wallet.data()?['balance']);

  Stream<List<CreditEntry>> watchEntries(
    DocumentReference<Map<String, dynamic>> wallet,
    String uid,
  ) {
    return wallet
        .collection('entries')
        .where('sellerOwnerUid', isEqualTo: uid)
        .orderBy('createdAt', descending: true)
        .limit(50)
        .snapshots()
        .map(
          (snapshot) => snapshot.docs.map((doc) {
            final data = doc.data();
            final createdAt = data['createdAt'];
            return CreditEntry(
              id: doc.id,
              type: '${data['type'] ?? ''}',
              amount: _asInt(data['amount']),
              balanceAfter: _asInt(data['balanceAfter']),
              note: '${data['note'] ?? ''}'.trim(),
              orderNumber: '${data['orderNumber'] ?? ''}'.trim(),
              createdAt: createdAt is Timestamp ? createdAt.toDate() : null,
            );
          }).toList(growable: false),
        );
  }

  /// Hands a Google Play purchase to the backend, which checks it with Google
  /// and adds the credit. Safe to call again with the same purchase: it is
  /// only ever paid out once. Returns the new balance.
  Future<int> verifyPurchase({
    required String productId,
    required String purchaseToken,
  }) async {
    final data = await _call('verifyCreditPurchase', {
      'productId': productId,
      'purchaseToken': purchaseToken,
    });
    return _asInt(data['balance']);
  }

  Future<Map<String, dynamic>> _call(
    String name,
    Map<String, dynamic> payload,
  ) async {
    try {
      await _sessionService.ensureSignedIn();
      final result =
          await _functions.httpsCallable(name).call<dynamic>(payload);
      final data = result.data;
      if (data is Map) {
        return data.map((key, value) => MapEntry('$key', value));
      }
      return const {};
    } on FirebaseFunctionsException catch (error) {
      final details = error.details;
      final pending = details is Map && details['reason'] == 'purchase_pending';
      final message = error.message?.trim();
      throw SellerCreditException(
        message == null || message.isEmpty || message == 'INTERNAL'
            ? 'Imeshindikana kwa sasa. Jaribu tena baadaye. (${error.code})'
            : message,
        pending: pending,
      );
    } on FirebaseSessionException catch (error) {
      throw SellerCreditException(error.message);
    } on SellerCreditException {
      rethrow;
    } catch (_) {
      throw const SellerCreditException(
        'Hakuna mtandao. Angalia intaneti yako kisha jaribu tena.',
      );
    }
  }

  int _asInt(dynamic value) {
    if (value is num) return value.round();
    return (double.tryParse('$value') ?? 0).round();
  }

  double _asDouble(dynamic value) {
    if (value is num) return value.toDouble();
    return double.tryParse('$value') ?? 0;
  }
}
