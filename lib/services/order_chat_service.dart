import 'dart:convert';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../model/chat_message.dart';
import '../model/order_chat_summary.dart';
import '../model/order_item.dart';
import '../model/seller_conversation.dart';
import '../model/seller_profile.dart';

/// Order chat shared with the buyer app. Conversation ids are derived the same
/// way on both sides (`order__seller__buyer`). Firestore rules grant access by
/// auth uid, so the seller's uid is always part of `participantIds`; the
/// `enrichConversationParticipants` Cloud Function adds it to threads the
/// buyer opened first.
class OrderChatService {
  OrderChatService({
    FirebaseFirestore? firestore,
    FirebaseAuth? auth,
    FirebaseFunctions? functions,
  })  : _firestore = firestore ?? FirebaseFirestore.instance,
        _auth = auth ?? FirebaseAuth.instance,
        _functionsOverride = functions;

  final FirebaseFirestore _firestore;
  final FirebaseAuth _auth;
  final FirebaseFunctions? _functionsOverride;
  FirebaseFunctions get _functions =>
      _functionsOverride ?? FirebaseFunctions.instance;

  /// The backend refuses photos over 2 MB (functions saveUploadedImage).
  static const int maxImageBytes = 2 * 1024 * 1024;

  String _safeSegment(String value, String fallback) {
    final normalized = value.trim();
    if (normalized.isEmpty) {
      return fallback;
    }
    return normalized.replaceAll(RegExp(r'[^\w.-]+'), '_');
  }

  String buildConversationId({
    required String orderDocumentId,
    required String sellerId,
    required String buyerId,
  }) {
    return [
      _safeSegment(orderDocumentId, 'order'),
      _safeSegment(sellerId, 'seller'),
      _safeSegment(buyerId, 'buyer'),
    ].join('__');
  }

  DocumentReference<Map<String, dynamic>> conversationRef(
    String conversationId,
  ) =>
      _firestore.collection('conversations').doc(conversationId);

  Stream<List<ChatMessage>> watchMessages(String conversationId) {
    return conversationRef(conversationId)
        .collection('messages')
        .orderBy('createdAt')
        .snapshots()
        .map(
          (snapshot) => snapshot.docs
              .map(ChatMessage.fromFirestore)
              .where((message) => message.hasContent)
              .toList(growable: false),
        );
  }

  /// The order card the backend keeps on the conversation. Emits null until
  /// the conversation exists and the backend has filled it in.
  Stream<OrderChatSummary?> watchOrderSummary(String conversationId) {
    return conversationRef(conversationId).snapshots().map(
          (snapshot) => OrderChatSummary.fromConversation(snapshot.data()),
        );
  }

  /// Clears the store's unread counter. Only touches that field, and only
  /// when the conversation already exists (creating it needs the full
  /// participant list, which ensureConversation writes).
  /// Every buyer chat this seller is part of, newest first. The rules let
  /// a participant list the chats whose `participantIds` hold their uid.
  Stream<List<SellerConversation>> watchSellerConversations() {
    final uid = _auth.currentUser?.uid ?? '';
    if (uid.isEmpty) return Stream.value(const []);
    // No orderBy: it would need a composite index; a store's chats are few,
    // so they are sorted here.
    return _firestore
        .collection('conversations')
        .where('participantIds', arrayContains: uid)
        .limit(300)
        .snapshots()
        .map((snapshot) {
      final list = snapshot.docs
          .map((doc) => SellerConversation.fromMap(doc.id, doc.data()))
          .toList()
        ..sort(SellerConversation.byRecent);
      return list;
    });
  }

  Future<void> markReadBySeller(String conversationId) async {
    try {
      await conversationRef(conversationId).update({'sellerUnreadCount': 0});
    } catch (_) {
      // No conversation yet, or offline: nothing to clear.
    }
  }

  /// Sends a photo (JPEG/PNG/WebP bytes) with an optional caption. The
  /// backend stores the file and posts the message.
  Future<void> sendSellerImage({
    required SellerOrder order,
    required SellerProfile seller,
    required Uint8List bytes,
    String caption = '',
    String conversationId = '',
  }) async {
    if (bytes.isEmpty) return;
    if (bytes.length > maxImageBytes) {
      throw StateError('The photo is too large. Choose a smaller photo.');
    }
    final threadId = await ensureConversation(
      order: order,
      seller: seller,
      conversationId: conversationId,
    );
    await _functions.httpsCallable('sendChatImage').call<dynamic>({
      'conversationId': threadId,
      'image': base64Encode(bytes),
      'caption': caption.trim(),
    });
  }

  String _sellerIdFor(SellerOrder order, SellerProfile seller) {
    return order.product.sellerId.trim().isNotEmpty
        ? order.product.sellerId.trim()
        : seller.productSellerId.trim();
  }

  String _sellerDisplayName(SellerProfile seller) {
    if (seller.storeName.trim().isNotEmpty) return seller.storeName.trim();
    if (seller.displayName.trim().isNotEmpty) return seller.displayName.trim();
    return 'Seller';
  }

  /// [conversationId]: the chat the buyer already opened, when known. The
  /// buyer app builds the id from the order's seller id, which can differ
  /// from the id on the seller's product; using the real chat keeps both
  /// sides in one thread.
  Future<String> ensureConversation({
    required SellerOrder order,
    required SellerProfile seller,
    String conversationId = '',
  }) async {
    final uid = _auth.currentUser?.uid ?? '';
    if (uid.isEmpty) {
      throw StateError('Sign in again before messaging the buyer.');
    }

    final known = conversationId.trim();
    if (known.isNotEmpty) {
      await conversationRef(known).set({
        'sellerName': _sellerDisplayName(seller),
        'sellerImage': seller.avatarUrl.trim(),
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      return known;
    }

    final sellerId = _sellerIdFor(order, seller);
    final buyerId = order.buyer.userId.trim();
    final builtId = buildConversationId(
      orderDocumentId: order.orderDocumentId.trim(),
      sellerId: sellerId,
      buyerId: buyerId,
    );

    final docRef = conversationRef(builtId);
    final existing = await docRef.get();

    if (existing.exists) {
      // participantIds, buyerId and sellerId are immutable once created
      // (rules); only refresh the seller's display metadata.
      await docRef.set({
        'sellerName': _sellerDisplayName(seller),
        'sellerImage': seller.avatarUrl.trim(),
        'sellerFirestoreDocId': seller.firestoreDocId.trim(),
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      return builtId;
    }

    final sellerParticipantIds = <String>{
      sellerId,
      seller.id.trim(),
      seller.firestoreDocId.trim(),
    }.where((value) => value.isNotEmpty).toList(growable: false);

    await docRef.set({
      'id': builtId,
      'orderDocumentId': order.orderDocumentId.trim(),
      'orderNumber': order.orderNumber.trim(),
      'productId': order.product.productId.trim(),
      'productName': order.product.title.trim(),
      'buyerId': buyerId,
      'buyerName': order.buyer.name.trim(),
      'buyerImage': '',
      'sellerId': sellerId,
      'sellerFirestoreDocId': seller.firestoreDocId.trim(),
      'sellerParticipantIds': sellerParticipantIds,
      'sellerOwnerUid': uid,
      'sellerOwnerUids': [uid],
      'sellerName': _sellerDisplayName(seller),
      'sellerImage': seller.avatarUrl.trim(),
      'participantIds': <String>{buyerId, uid, ...sellerParticipantIds}
          .where((value) => value.isNotEmpty)
          .toList(growable: false),
      'buyerUnreadCount': 0,
      'sellerUnreadCount': 0,
      'updatedAt': FieldValue.serverTimestamp(),
      'createdAt': FieldValue.serverTimestamp(),
    });

    return builtId;
  }

  Future<void> sendSellerMessage({
    required SellerOrder order,
    required SellerProfile seller,
    required String text,
    String conversationId = '',
  }) async {
    final normalizedText = text.trim();
    if (normalizedText.isEmpty) {
      return;
    }

    final uid = _auth.currentUser?.uid ?? '';
    if (uid.isEmpty) {
      throw StateError('Sign in again before messaging the buyer.');
    }

    final threadId = await ensureConversation(
      order: order,
      seller: seller,
      conversationId: conversationId,
    );
    await conversationRef(threadId).collection('messages').add({
      'senderId': uid,
      'senderSellerId': _sellerIdFor(order, seller),
      'senderRole': 'seller',
      'senderDisplayName': _sellerDisplayName(seller),
      'text': normalizedText,
      'createdAt': FieldValue.serverTimestamp(),
      'orderDocumentId': order.orderDocumentId.trim(),
      'orderNumber': order.orderNumber.trim(),
    });
  }
}
