import 'package:cloud_firestore/cloud_firestore.dart';

/// One buyer chat about one order, as the seller's Messages list shows it.
/// Read from `conversations/{id}`; the backend keeps `lastMessage*` and
/// `sellerUnreadCount` up to date on every message.
class SellerConversation {
  const SellerConversation({
    required this.id,
    required this.orderDocumentId,
    required this.orderNumber,
    required this.buyerName,
    required this.buyerImage,
    required this.productName,
    required this.lastMessage,
    required this.lastMessageFromBuyer,
    required this.unread,
    this.lastMessageAt,
    this.buyerId = '',
    this.sellerId = '',
  });

  final String buyerId;
  final String sellerId;

  final String id;
  final String orderDocumentId;
  final String orderNumber;
  final String buyerName;
  final String buyerImage;
  final String productName;
  final String lastMessage;
  final bool lastMessageFromBuyer;
  final int unread;
  final DateTime? lastMessageAt;

  bool get hasMessages => lastMessage.isNotEmpty;

  factory SellerConversation.fromMap(String id, Map<String, dynamic> data) {
    final summary = data['orderSummary'];
    final items = summary is Map ? summary['items'] : null;
    final firstItem =
        items is List && items.isNotEmpty && items.first is Map ? items.first as Map : null;
    final itemCount = items is List ? items.length : 0;
    var product = _text(firstItem?['name']);
    if (product.isEmpty) product = _text(data['productName']);
    if (product == 'Marketplace order') product = '';
    if (itemCount > 1 && product.isNotEmpty) {
      product = '$product +${itemCount - 1} more';
    }
    final unread = data['sellerUnreadCount'];
    return SellerConversation(
      id: id,
      orderDocumentId: _text(data['orderDocumentId']),
      orderNumber: _text(data['orderNumber']),
      buyerName: _text(data['buyerName']).isNotEmpty
          ? _text(data['buyerName'])
          : 'Buyer',
      buyerImage: _text(data['buyerImage']),
      productName: product,
      lastMessage: _text(data['lastMessage']),
      lastMessageFromBuyer:
          _text(data['lastMessageSenderRole']).toLowerCase() == 'buyer',
      unread: unread is num && unread > 0 ? unread.toInt() : 0,
      buyerId: _text(data['buyerId']),
      sellerId: _text(data['sellerId']),
      lastMessageAt: _date(data['lastMessageAt']) ??
          _date(data['updatedAt']) ??
          _date(data['createdAt']),
    );
  }

  /// Newest activity first; chats with messages before empty ones.
  static int byRecent(SellerConversation a, SellerConversation b) {
    if (a.hasMessages != b.hasMessages) return a.hasMessages ? -1 : 1;
    final left = a.lastMessageAt ?? DateTime(2000);
    final right = b.lastMessageAt ?? DateTime(2000);
    return right.compareTo(left);
  }
}

String _text(dynamic value) {
  final text = value == null ? '' : '$value'.trim();
  return text == 'null' ? '' : text;
}

DateTime? _date(dynamic value) {
  if (value is Timestamp) return value.toDate();
  if (value is DateTime) return value;
  if (value is String) return DateTime.tryParse(value);
  return null;
}
