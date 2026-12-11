import 'package:equatable/equatable.dart';

// "Baadhi ya bidhaa hazipo": while a direct order waits for the store, the
// store can propose removing lines it cannot supply
// (`proposeOrderItemChange`); the buyer agrees (which also accepts the order
// for the store) or cancels. Backend: functions/index.js in
// kariakoonline_firebase; contract: multi-store checkout, section B.

/// One entry of `products` on an order, with its position in that list
/// ([index] is what `removeLines` refers to).
class OrderLine extends Equatable {
  const OrderLine({
    required this.index,
    this.productId = '',
    required this.name,
    this.image = '',
    required this.qty,
    required this.unitPrice,
    this.commission,
  });

  final int index;
  final String productId;
  final String name;
  final String image;
  final int qty;

  /// What the buyer pays per unit (`unitPrice`, else `price`).
  final double unitPrice;

  /// The marketplace fee on the whole line; null when the line does not say
  /// (orders placed before fees were stored per line).
  final double? commission;

  double get lineTotal => unitPrice * qty;

  /// Reads a raw `products[index]` map as the backend stores it.
  factory OrderLine.fromMap(int index, Map<dynamic, dynamic> raw) {
    String text(dynamic value) {
      final s = '${value ?? ''}'.trim();
      return s == 'null' ? '' : s;
    }

    double? number(dynamic value) {
      if (value == null) return null;
      if (value is num) return value.toDouble();
      return double.tryParse('$value');
    }

    final qty = number(raw['qty']) ?? number(raw['quantity']) ?? 1;
    final name = [raw['name'], raw['productName'], raw['description']]
        .map(text)
        .firstWhere((value) => value.isNotEmpty, orElse: () => 'Bidhaa');
    final image = [raw['images'], raw['image']]
        .map(text)
        .firstWhere((value) => value.isNotEmpty, orElse: () => '');
    final productId = [raw['id'], raw['productId'], raw['sku']]
        .map(text)
        .firstWhere((value) => value.isNotEmpty, orElse: () => '');
    return OrderLine(
      index: index,
      productId: productId,
      name: name,
      image: image,
      qty: qty < 1 ? 1 : qty.round(),
      unitPrice: number(raw['unitPrice']) ?? number(raw['price']) ?? 0,
      commission: number(raw['commission']),
    );
  }

  /// Every map in a raw `products` list, keeping each one's position.
  static List<OrderLine> listFrom(dynamic raw) {
    if (raw is! List) return const [];
    final lines = <OrderLine>[];
    for (var i = 0; i < raw.length; i++) {
      final entry = raw[i];
      if (entry is Map) lines.add(OrderLine.fromMap(i, entry));
    }
    return lines;
  }

  Map<String, dynamic> toJson() => {
        'index': index,
        'productId': productId,
        'name': name,
        'image': image,
        'qty': qty,
        'unitPrice': unitPrice,
        'commission': commission,
      };

  factory OrderLine.fromJson(Map<String, dynamic> json) {
    return OrderLine(
      index: json['index'] as int? ?? 0,
      productId: json['productId'] as String? ?? '',
      name: json['name'] as String? ?? '',
      image: json['image'] as String? ?? '',
      qty: json['qty'] as int? ?? 1,
      unitPrice: (json['unitPrice'] as num?)?.toDouble() ?? 0,
      commission: (json['commission'] as num?)?.toDouble(),
    );
  }

  @override
  List<Object?> get props =>
      [index, productId, name, image, qty, unitPrice, commission];
}

/// `itemChange` on an order: what the store proposed and how it ended.
class OrderItemChange extends Equatable {
  const OrderItemChange({
    required this.status,
    this.removeLines = const [],
    this.removedProducts = const [],
    this.oldSubtotal = 0,
    this.oldAmount = 0,
    this.oldCommission = 0,
    this.newSubtotal = 0,
    this.newAmount = 0,
    this.newCommission = 0,
    this.note = '',
    this.proposedAt,
    this.respondedAt,
  });

  static const String proposed = 'proposed';
  static const String accepted = 'accepted';
  static const String declined = 'declined';
  static const String withdrawn = 'withdrawn';

  /// `proposed`, `accepted`, `declined` or `withdrawn`.
  final String status;
  final List<int> removeLines;
  final List<OrderLine> removedProducts;
  final double oldSubtotal;
  final double oldAmount;
  final double oldCommission;
  final double newSubtotal;
  final double newAmount;
  final double newCommission;
  final String note;
  final DateTime? proposedAt;
  final DateTime? respondedAt;

  bool get isProposed => status == proposed;

  /// Reads the raw `itemChange` map; null when there is none. [parseDate]
  /// turns a Firestore timestamp (or string) into a date.
  static OrderItemChange? fromMap(
    dynamic raw, {
    required DateTime? Function(dynamic value) parseDate,
  }) {
    if (raw is! Map) return null;
    final status = '${raw['status'] ?? ''}'.trim();
    if (status.isEmpty || status == 'null') return null;
    double money(dynamic value) {
      if (value is num) return value.toDouble();
      return double.tryParse('${value ?? ''}') ?? 0;
    }

    final removeLines = raw['removeLines'] is List
        ? (raw['removeLines'] as List)
            .map((value) =>
                value is num ? value.toInt() : int.tryParse('$value'))
            .whereType<int>()
            .toList()
        : const <int>[];
    final rawRemoved = raw['removedProducts'];
    final removed = <OrderLine>[];
    if (rawRemoved is List) {
      for (var i = 0; i < rawRemoved.length; i++) {
        final entry = rawRemoved[i];
        if (entry is! Map) continue;
        // The removed line keeps the index it had in `products`.
        final index = i < removeLines.length ? removeLines[i] : i;
        removed.add(OrderLine.fromMap(index, entry));
      }
    }
    final note = '${raw['note'] ?? ''}'.trim();
    return OrderItemChange(
      status: status,
      removeLines: removeLines,
      removedProducts: removed,
      oldSubtotal: money(raw['oldSubtotal']),
      oldAmount: money(raw['oldAmount']),
      oldCommission: money(raw['oldCommission']),
      newSubtotal: money(raw['newSubtotal']),
      newAmount: money(raw['newAmount']),
      newCommission: money(raw['newCommission']),
      note: note == 'null' ? '' : note,
      proposedAt: parseDate(raw['proposedAt']),
      respondedAt: parseDate(raw['respondedAt']),
    );
  }

  Map<String, dynamic> toJson() => {
        'status': status,
        'removeLines': removeLines,
        'removedProducts': removedProducts.map((e) => e.toJson()).toList(),
        'oldSubtotal': oldSubtotal,
        'oldAmount': oldAmount,
        'oldCommission': oldCommission,
        'newSubtotal': newSubtotal,
        'newAmount': newAmount,
        'newCommission': newCommission,
        'note': note,
        'proposedAt': proposedAt?.toIso8601String(),
        'respondedAt': respondedAt?.toIso8601String(),
      };

  factory OrderItemChange.fromJson(Map<String, dynamic> json) {
    double money(dynamic value) => (value as num?)?.toDouble() ?? 0;
    return OrderItemChange(
      status: json['status'] as String? ?? '',
      removeLines: (json['removeLines'] as List<dynamic>? ?? [])
          .whereType<int>()
          .toList(),
      removedProducts: (json['removedProducts'] as List<dynamic>? ?? [])
          .map((e) => OrderLine.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      oldSubtotal: money(json['oldSubtotal']),
      oldAmount: money(json['oldAmount']),
      oldCommission: money(json['oldCommission']),
      newSubtotal: money(json['newSubtotal']),
      newAmount: money(json['newAmount']),
      newCommission: money(json['newCommission']),
      note: json['note'] as String? ?? '',
      proposedAt: DateTime.tryParse(json['proposedAt'] as String? ?? ''),
      respondedAt: DateTime.tryParse(json['respondedAt'] as String? ?? ''),
    );
  }

  @override
  List<Object?> get props => [
        status,
        removeLines,
        removedProducts,
        oldSubtotal,
        oldAmount,
        oldCommission,
        newSubtotal,
        newAmount,
        newCommission,
        note,
        proposedAt,
        respondedAt,
      ];
}

/// What the order would come to without the removed lines.
class ItemChangeTotals extends Equatable {
  const ItemChangeTotals({
    required this.subtotal,
    required this.amount,
    required this.commission,
  });

  /// Remaining lines' `unitPrice * qty`.
  final double subtotal;

  /// [subtotal] plus delivery (0 in direct mode).
  final double amount;

  /// The fee on the remaining lines.
  final double commission;

  @override
  List<Object?> get props => [subtotal, amount, commission];
}

/// The new total and fee if [removed] lines (indexes into `products`) are
/// dropped from [lines]. Same math as the backend: subtotal is the remaining
/// lines' `unitPrice * qty`, amount adds [deliveryFee], the fee is the sum of
/// the remaining lines' `commission`. A line with no stored commission gets
/// its share of [orderCommission] by value, so the estimate still adds up.
ItemChangeTotals itemChangeTotals(
  List<OrderLine> lines,
  Set<int> removed, {
  double deliveryFee = 0,
  double orderCommission = 0,
}) {
  final allTotal = lines.fold<double>(0, (sum, line) => sum + line.lineTotal);
  var subtotal = 0.0;
  var commission = 0.0;
  for (final line in lines) {
    if (removed.contains(line.index)) continue;
    subtotal += line.lineTotal;
    commission += line.commission ??
        (allTotal > 0 ? orderCommission * line.lineTotal / allTotal : 0);
  }
  final fee = deliveryFee > 0 ? deliveryFee : 0.0;
  return ItemChangeTotals(
    subtotal: subtotal,
    amount: subtotal + fee,
    commission: commission.roundToDouble(),
  );
}

/// Why [removed] cannot be sent yet, or null when it can: at least one line
/// must go and at least one must stay (all gone = decline the order).
String? itemChangeSelectionError(List<OrderLine> lines, Set<int> removed) {
  final valid = removed.where((i) => lines.any((l) => l.index == i)).toSet();
  if (valid.isEmpty) return 'Chagua bidhaa ambazo hazipo.';
  if (valid.length >= lines.length) return 'Ukikosa bidhaa zote, kataa oda.';
  return null;
}
