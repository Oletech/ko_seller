import 'dart:async';

import 'package:flutter/foundation.dart';

import '../model/seller_conversation.dart';
import '../model/seller_profile.dart';
import '../services/order_chat_service.dart';

/// The seller's buyer chats, live. Shared by the Messages screen, the chat
/// icon's badge on Home and the "Message buyer" button on each order.
class ChatInboxProvider extends ChangeNotifier {
  ChatInboxProvider({Stream<List<SellerConversation>> Function()? watch})
      : _watch = watch;

  final Stream<List<SellerConversation>> Function()? _watch;
  StreamSubscription<List<SellerConversation>>? _subscription;
  String _boundSellerId = '';
  List<SellerConversation> _conversations = const [];
  bool _loading = false;
  bool _failed = false;

  List<SellerConversation> get conversations => _conversations;
  bool get isLoading => _loading;
  bool get failed => _failed;

  /// Chats with at least one message, newest first.
  List<SellerConversation> get active =>
      _conversations.where((c) => c.hasMessages).toList(growable: false);

  int get unreadTotal =>
      _conversations.fold<int>(0, (total, c) => total + c.unread);

  /// The chat about [orderDocumentId] (with [buyerId], when given), or
  /// null when none exists yet.
  SellerConversation? conversationForOrder(
    String orderDocumentId, {
    String buyerId = '',
  }) {
    final id = orderDocumentId.trim();
    if (id.isEmpty) return null;
    SellerConversation? best;
    for (final c in _conversations) {
      if (c.orderDocumentId != id) continue;
      if (buyerId.isNotEmpty && c.buyerId.isNotEmpty && c.buyerId != buyerId) {
        continue;
      }
      // Prefer the thread that has messages.
      if (best == null || (!best.hasMessages && c.hasMessages)) best = c;
    }
    return best;
  }

  /// Unread messages in the chat about [orderDocumentId].
  int unreadForOrder(String orderDocumentId) {
    final id = orderDocumentId.trim();
    if (id.isEmpty) return 0;
    return _conversations
        .where((c) => c.orderDocumentId == id)
        .fold<int>(0, (total, c) => total + c.unread);
  }

  void bindSeller(SellerProfile? profile) {
    final id = profile?.id.trim() ?? '';
    if (id == _boundSellerId) return;
    _boundSellerId = id;
    _subscription?.cancel();
    _subscription = null;
    _conversations = const [];
    _failed = false;
    if (id.isEmpty) {
      _loading = false;
      notifyListeners();
      return;
    }
    _listen();
  }

  void retry() {
    if (_boundSellerId.isEmpty) return;
    _subscription?.cancel();
    _listen();
  }

  void _listen() {
    _loading = true;
    _failed = false;
    notifyListeners();
    final stream = (_watch ?? OrderChatService().watchSellerConversations)();
    _subscription = stream.listen(
      (list) {
        _conversations = list;
        _loading = false;
        _failed = false;
        notifyListeners();
      },
      onError: (Object error) {
        debugPrint('Seller chats failed to load: $error');
        _loading = false;
        _failed = true;
        notifyListeners();
      },
    );
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }
}
