/// The order card at the top of an order chat. Written only by the backend
/// (`orderSummary` on the conversation, see kariakoonline_firebase
/// functions/order_messages.js), so both sides see the same prices.
class OrderChatSummaryItem {
  const OrderChatSummaryItem({
    required this.productId,
    required this.name,
    required this.image,
    required this.qty,
    required this.unitPrice,
    required this.lineTotal,
    this.size = '',
    this.color = '',
  });

  final String productId;
  final String name;
  final String image;
  final int qty;
  final num unitPrice;
  final num lineTotal;
  final String size;
  final String color;

  /// "Size L · Red", or empty.
  String get variant => [
        if (_real(size)) 'Size $size',
        if (_real(color)) color,
      ].join(' · ');

  static bool _real(String value) {
    final v = value.trim().toLowerCase();
    return v.isNotEmpty && v != 'default' && v != 'null' && v != 'none';
  }

  factory OrderChatSummaryItem.fromMap(Map<String, dynamic> data) {
    return OrderChatSummaryItem(
      productId: '${data['productId'] ?? ''}',
      name: '${data['name'] ?? 'Product'}',
      image: '${data['image'] ?? ''}'.trim(),
      qty: _int(data['qty'], 1),
      unitPrice: _num(data['unitPrice']),
      lineTotal: _num(data['lineTotal']),
      size: '${data['size'] ?? ''}',
      color: '${data['color'] ?? ''}',
    );
  }
}

enum OrderChatTone { waiting, active, done, problem }

class OrderChatSummary {
  const OrderChatSummary({
    required this.orderNumber,
    required this.currency,
    required this.items,
    required this.itemCount,
    required this.itemsTotal,
    required this.deliveryFee,
    required this.amount,
    required this.paymentStatus,
    required this.fulfillmentStatus,
    required this.sellerAcceptanceStatus,
    required this.orderCancel,
  });

  final String orderNumber;
  final String currency;
  final List<OrderChatSummaryItem> items;
  final int itemCount;
  final num itemsTotal;
  final num deliveryFee;
  final num amount;
  final String paymentStatus;
  final String fulfillmentStatus;
  final String sellerAcceptanceStatus;
  final bool orderCancel;

  static OrderChatSummary? fromConversation(Map<String, dynamic>? data) {
    final raw = data?['orderSummary'];
    if (raw is! Map) return null;
    final map = Map<String, dynamic>.from(raw);
    final rawItems = map['items'];
    final items = rawItems is List
        ? rawItems
            .whereType<Map>()
            .map((e) => OrderChatSummaryItem.fromMap(Map<String, dynamic>.from(e)))
            .toList(growable: false)
        : const <OrderChatSummaryItem>[];
    return OrderChatSummary(
      orderNumber: '${map['orderNumber'] ?? ''}',
      currency: '${map['currency'] ?? 'TZS'}',
      items: items,
      itemCount: _int(map['itemCount'], items.fold<int>(0, (s, i) => s + i.qty)),
      itemsTotal: _num(map['itemsTotal']),
      deliveryFee: _num(map['deliveryFee']),
      amount: _num(map['amount']),
      paymentStatus: '${map['paymentStatus'] ?? ''}',
      fulfillmentStatus: '${map['fulfillmentStatus'] ?? ''}',
      sellerAcceptanceStatus: '${map['sellerAcceptanceStatus'] ?? ''}',
      orderCancel: map['orderCancel'] == true,
    );
  }

  /// Where the order stands, from the store's side.
  (String, OrderChatTone) get status {
    if (orderCancel || sellerAcceptanceStatus == 'declined') {
      return ('Cancelled', OrderChatTone.problem);
    }
    if (sellerAcceptanceStatus == 'expired') {
      return ('Expired', OrderChatTone.problem);
    }
    switch (fulfillmentStatus) {
      case 'delivered':
        return ('Delivered', OrderChatTone.done);
      case 'in_transit':
      case 'shipped':
        return ('On the way', OrderChatTone.active);
      case 'packed':
      case 'ready_for_pickup':
        return ('Packed', OrderChatTone.active);
    }
    if (sellerAcceptanceStatus == 'pending') {
      return ('Waiting for you to accept', OrderChatTone.waiting);
    }
    switch (paymentStatus) {
      case 'paid_to_seller':
      case 'released_to_seller':
      case 'escrow_held':
        return ('Paid', OrderChatTone.active);
      case 'payment_submitted':
        return ('Payment proof sent', OrderChatTone.waiting);
      case 'payment_rejected':
        return ('Payment not received', OrderChatTone.problem);
    }
    if (sellerAcceptanceStatus == 'accepted') {
      return ('Accepted', OrderChatTone.active);
    }
    return ('Order placed', OrderChatTone.waiting);
  }
}

int _int(dynamic value, int fallback) {
  if (value is num) return value.round();
  return int.tryParse('$value') ?? fallback;
}

num _num(dynamic value) {
  if (value is num) return value;
  return num.tryParse('$value') ?? 0;
}
