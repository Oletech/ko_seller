import 'package:equatable/equatable.dart';
import 'package:uuid/uuid.dart';

import 'escrow_payment.dart';
import 'hub_handover.dart';
import 'order_item_change.dart';

export 'hub_handover.dart';
export 'order_item_change.dart';

enum OrderStatus {
  awaitingPayment,
  escrowFunded,
  preparingShipment,
  outForDelivery,
  delivered,
  completed,
  disputed,
  cancelled,
}

String orderStatusLabel(OrderStatus status) {
  switch (status) {
    case OrderStatus.awaitingPayment:
      return 'Awaiting Payment';
    case OrderStatus.escrowFunded:
      return 'Paid & In Escrow';
    case OrderStatus.preparingShipment:
      return 'Preparing Shipment';
    case OrderStatus.outForDelivery:
      return 'Out for Delivery';
    case OrderStatus.delivered:
      return 'Delivered - Awaiting Release';
    case OrderStatus.completed:
      return 'Completed';
    case OrderStatus.disputed:
      return 'Dispute in Review';
    case OrderStatus.cancelled:
      return 'Cancelled';
  }
}

class BuyerInfo extends Equatable {
  final String userId;
  final String name;
  final String phone;
  final String avatar;

  const BuyerInfo({
    this.userId = '',
    required this.name,
    required this.phone,
    this.avatar = '',
  });

  Map<String, dynamic> toJson() => {
        'userId': userId,
        'name': name,
        'phone': phone,
        'avatar': avatar,
      };

  factory BuyerInfo.fromJson(Map<String, dynamic> json) {
    return BuyerInfo(
      userId: json['userId'] as String? ?? '',
      name: json['name'] as String? ?? '',
      phone: json['phone'] as String? ?? '',
      avatar: json['avatar'] as String? ?? '',
    );
  }

  @override
  List<Object?> get props => [userId, name, phone, avatar];
}

class ProductSnapshot extends Equatable {
  final String productId;
  final String sellerId;
  final String title;
  final double price;
  final String image;

  const ProductSnapshot({
    required this.productId,
    this.sellerId = '',
    required this.title,
    required this.price,
    required this.image,
  });

  Map<String, dynamic> toJson() => {
        'productId': productId,
        'sellerId': sellerId,
        'title': title,
        'price': price,
        'image': image,
      };

  factory ProductSnapshot.fromJson(Map<String, dynamic> json) {
    return ProductSnapshot(
      productId: json['productId'] as String? ?? '',
      sellerId: json['sellerId'] as String? ?? '',
      title: json['title'] as String? ?? '',
      price: (json['price'] as num?)?.toDouble() ?? 0,
      image: json['image'] as String? ?? '',
    );
  }

  @override
  List<Object?> get props => [productId, sellerId, title, price, image];
}

class OrderTimelineEntry extends Equatable {
  final String title;
  final String description;
  final DateTime timestamp;
  final bool isCompleted;

  const OrderTimelineEntry({
    required this.title,
    required this.description,
    required this.timestamp,
    this.isCompleted = true,
  });

  Map<String, dynamic> toJson() => {
        'title': title,
        'description': description,
        'timestamp': timestamp.toIso8601String(),
        'isCompleted': isCompleted,
      };

  factory OrderTimelineEntry.fromJson(Map<String, dynamic> json) {
    return OrderTimelineEntry(
      title: json['title'] as String? ?? '',
      description: json['description'] as String? ?? '',
      timestamp: DateTime.tryParse(json['timestamp'] as String? ?? '') ??
          DateTime.now(),
      isCompleted: json['isCompleted'] as bool? ?? true,
    );
  }

  @override
  List<Object?> get props => [title, description, timestamp, isCompleted];
}

enum OrderProofStatus { missing, submitted, verified, rejected }

String orderProofStatusLabel(OrderProofStatus status) {
  switch (status) {
    case OrderProofStatus.missing:
      return 'Missing';
    case OrderProofStatus.submitted:
      return 'Submitted';
    case OrderProofStatus.verified:
      return 'Verified';
    case OrderProofStatus.rejected:
      return 'Rejected';
  }
}

class OrderProof extends Equatable {
  final String label;
  final OrderProofStatus status;
  final String reference;
  final String note;
  final String assetUrl;
  final DateTime? submittedAt;
  final DateTime? verifiedAt;

  // What a buyer sends on a direct order (`paymentProof` on the order). Empty
  // for escrow orders, where the payment provider is the proof.

  /// The mobile money or bank SMS the buyer pasted, word for word.
  final String smsText;

  /// Amount the backend read from [smsText]; null when it could not tell.
  final double? amountClaimed;

  /// What the order costs, as the backend saw it when the proof came in.
  final double? amountDue;

  /// `amountClaimed >= amountDue`; null when unknown.
  final bool? amountMatches;

  /// Another order already used the same transaction reference.
  final String duplicateOrderNumber;

  /// How the buyer says they paid (`mpesa`, `bankAccount`…), if they said.
  final String method;

  /// What this seller wrote when they said the money did not arrive.
  final String sellerNote;

  /// How many times the buyer has sent proof for this order.
  final int submissionCount;

  const OrderProof({
    required this.label,
    this.status = OrderProofStatus.missing,
    this.reference = '',
    this.note = '',
    this.assetUrl = '',
    this.submittedAt,
    this.verifiedAt,
    this.smsText = '',
    this.amountClaimed,
    this.amountDue,
    this.amountMatches,
    this.duplicateOrderNumber = '',
    this.method = '',
    this.sellerNote = '',
    this.submissionCount = 0,
  });

  bool get isAvailable =>
      status != OrderProofStatus.missing ||
      reference.isNotEmpty ||
      note.isNotEmpty ||
      assetUrl.isNotEmpty;

  OrderProof copyWith({
    String? label,
    OrderProofStatus? status,
    String? reference,
    String? note,
    String? assetUrl,
    DateTime? submittedAt,
    DateTime? verifiedAt,
    String? smsText,
    double? amountClaimed,
    double? amountDue,
    bool? amountMatches,
    String? duplicateOrderNumber,
    String? method,
    String? sellerNote,
    int? submissionCount,
  }) {
    return OrderProof(
      label: label ?? this.label,
      status: status ?? this.status,
      reference: reference ?? this.reference,
      note: note ?? this.note,
      assetUrl: assetUrl ?? this.assetUrl,
      submittedAt: submittedAt ?? this.submittedAt,
      verifiedAt: verifiedAt ?? this.verifiedAt,
      smsText: smsText ?? this.smsText,
      amountClaimed: amountClaimed ?? this.amountClaimed,
      amountDue: amountDue ?? this.amountDue,
      amountMatches: amountMatches ?? this.amountMatches,
      duplicateOrderNumber: duplicateOrderNumber ?? this.duplicateOrderNumber,
      method: method ?? this.method,
      sellerNote: sellerNote ?? this.sellerNote,
      submissionCount: submissionCount ?? this.submissionCount,
    );
  }

  Map<String, dynamic> toJson() => {
        'label': label,
        'status': status.name,
        'reference': reference,
        'note': note,
        'assetUrl': assetUrl,
        'submittedAt': submittedAt?.toIso8601String(),
        'verifiedAt': verifiedAt?.toIso8601String(),
        'smsText': smsText,
        'amountClaimed': amountClaimed,
        'amountDue': amountDue,
        'amountMatches': amountMatches,
        'duplicateOrderNumber': duplicateOrderNumber,
        'method': method,
        'sellerNote': sellerNote,
        'submissionCount': submissionCount,
      };

  factory OrderProof.fromJson(Map<String, dynamic> json) {
    return OrderProof(
      label: json['label'] as String? ?? 'Proof',
      status: OrderProofStatus.values.firstWhere(
        (element) => element.name == json['status'],
        orElse: () => OrderProofStatus.missing,
      ),
      reference: json['reference'] as String? ?? '',
      note: json['note'] as String? ?? '',
      assetUrl: json['assetUrl'] as String? ?? '',
      submittedAt: json['submittedAt'] == null
          ? null
          : DateTime.tryParse(json['submittedAt'] as String),
      verifiedAt: json['verifiedAt'] == null
          ? null
          : DateTime.tryParse(json['verifiedAt'] as String),
      smsText: json['smsText'] as String? ?? '',
      amountClaimed: (json['amountClaimed'] as num?)?.toDouble(),
      amountDue: (json['amountDue'] as num?)?.toDouble(),
      amountMatches: json['amountMatches'] as bool?,
      duplicateOrderNumber: json['duplicateOrderNumber'] as String? ?? '',
      method: json['method'] as String? ?? '',
      sellerNote: json['sellerNote'] as String? ?? '',
      submissionCount: json['submissionCount'] as int? ?? 0,
    );
  }

  @override
  List<Object?> get props => [
        label,
        status,
        reference,
        note,
        assetUrl,
        submittedAt,
        verifiedAt,
        smsText,
        amountClaimed,
        amountDue,
        amountMatches,
        duplicateOrderNumber,
        method,
        sellerNote,
        submissionCount,
      ];
}

/// Why a direct order can no longer be cancelled by the seller (or the
/// buyer). Mirrors `directPaymentLock` in the backend; [reason] is the
/// `details.reason` a refused `declineSellerOrder` carries.
enum DirectOrderLock {
  /// The buyer sent proof of payment and it waits for the seller's answer.
  paymentSubmitted('payment_submitted'),

  /// The seller confirmed the money arrived (or marked the order paid).
  paid('paid'),

  /// A problem report is open; only Kariakoonline can settle or cancel it.
  disputeOpen('dispute_open');

  const DirectOrderLock(this.reason);

  final String reason;
}

/// One entry of `problemReports` on a direct order: who reported (`buyer`
/// or `seller`), what they wrote, and when.
class OrderProblemReport extends Equatable {
  const OrderProblemReport({required this.by, required this.reason, this.at});

  final String by;
  final String reason;
  final DateTime? at;

  Map<String, dynamic> toJson() => {
        'by': by,
        'reason': reason,
        'at': at?.toIso8601String(),
      };

  factory OrderProblemReport.fromJson(Map<String, dynamic> json) {
    return OrderProblemReport(
      by: json['by'] as String? ?? '',
      reason: json['reason'] as String? ?? '',
      at: DateTime.tryParse(json['at'] as String? ?? ''),
    );
  }

  @override
  List<Object?> get props => [by, reason, at];
}

class SellerOrder extends Equatable {
  static const Duration buyerPaymentWindow = Duration(minutes: 15);

  final String id;
  final String orderDocumentId;
  final String orderNumber;
  final String invoiceNumber;
  final String trackNumber;
  final String deliveryMethod;
  final BuyerInfo buyer;
  final ProductSnapshot product;
  final int quantity;
  final OrderStatus status;
  final EscrowPayment escrow;
  final OrderProof paymentProof;
  final OrderProof deliveryProof;
  final String shippingAddress;
  final List<OrderTimelineEntry> timeline;
  final DateTime createdAt;
  final DateTime updatedAt;

  /// Server-set payment deadline (`paymentExpiresAt` on the order document).
  final DateTime? paymentExpiresAt;
  final bool hasUnreadUpdates;
  final bool isPaid;

  /// True for an order placed in direct mode: the buyer pays this seller in
  /// person and the marketplace takes [commission] from the seller's prepaid
  /// credit when the order is accepted. Nothing about escrow applies to it.
  final bool isDirect;

  /// `pending`, `accepted`, `declined`, `expired` or `cancelled`. Empty for
  /// escrow orders.
  final String acceptance;

  /// What accepting this order costs, in TZS.
  final double commission;

  /// `pending`, `charged`, `waived`, `not_charged`, `reversal_requested` or
  /// `reversed`.
  final String commissionStatus;

  /// When an unanswered order is cancelled for the buyer.
  final DateTime? acceptBy;

  /// `buyer`, `seller` or `system` on a cancelled direct order.
  final String cancelledBy;

  /// What the buyer pays this seller on handover (goods plus delivery).
  final double amountToCollect;

  /// The order's `paymentStatus` as the backend wrote it. On a direct order:
  /// `pay_on_delivery`, `payment_submitted`, `payment_rejected` or
  /// `paid_to_seller`.
  final String paymentStatus;

  /// `open` while a problem report waits for Kariakoonline, `resolved` once
  /// staff closed it, empty (or `none`) when nobody reported one.
  final String disputeStatus;

  /// `buyer` or `seller`: who reported the problem first.
  final String disputeOpenedBy;

  /// The first report's text.
  final String disputeReason;

  /// Every report on the order, oldest first.
  final List<OrderProblemReport> problemReports;

  /// What staff wrote when they closed the report.
  final String disputeResolutionNote;

  /// Every line of the order document (`products`), in order. Empty when the
  /// projection did not carry them.
  final List<OrderLine> lines;

  /// The store's "some items are not available" proposal, if it made one.
  final OrderItemChange? itemChange;

  /// Lines taken off the order once the buyer agreed to the change.
  final List<OrderLine> removedProducts;

  /// `hub` when Kariakoonline ships this order from its hub (the store hands
  /// its items to the hub); `seller` or empty when the store delivers.
  final String fulfillment;

  /// The hub parcel this order is part of (the checkout group).
  final String shipmentId;

  /// Where the store's items are on the way to the hub; null when the order
  /// carries none (not a hub order, or not set yet).
  final HubHandover? hubHandover;

  const SellerOrder({
    required this.id,
    this.orderDocumentId = '',
    required this.orderNumber,
    this.invoiceNumber = '',
    this.trackNumber = '',
    this.deliveryMethod = '',
    required this.buyer,
    required this.product,
    required this.quantity,
    required this.status,
    required this.escrow,
    this.paymentProof = const OrderProof(label: 'Payment proof'),
    this.deliveryProof = const OrderProof(label: 'Delivery proof'),
    required this.shippingAddress,
    required this.timeline,
    required this.createdAt,
    required this.updatedAt,
    this.paymentExpiresAt,
    this.hasUnreadUpdates = false,
    this.isPaid = false,
    this.isDirect = false,
    this.acceptance = '',
    this.commission = 0,
    this.commissionStatus = '',
    this.acceptBy,
    this.cancelledBy = '',
    this.amountToCollect = 0,
    this.paymentStatus = '',
    this.disputeStatus = '',
    this.disputeOpenedBy = '',
    this.disputeReason = '',
    this.problemReports = const [],
    this.disputeResolutionNote = '',
    this.lines = const [],
    this.itemChange,
    this.removedProducts = const [],
    this.fulfillment = '',
    this.shipmentId = '',
    this.hubHandover,
  });

  double get total => product.price * quantity;

  /// A direct order the seller has not answered yet. Until it is accepted the
  /// buyer's contact details are not in this app at all.
  bool get needsAcceptance =>
      isDirect && acceptance == 'pending' && status != OrderStatus.cancelled;

  bool get isAccepted => isDirect && acceptance == 'accepted';

  /// The seller paid commission on an order that was then cancelled, and has
  /// not asked for it back yet.
  bool get canRequestCommissionBack =>
      isDirect &&
      status == OrderStatus.cancelled &&
      commissionStatus == 'charged' &&
      cancelLock == null;

  /// Set when the seller can no longer cancel this direct order ("Mauzo
  /// hayakufanyika", "Kataa oda") nor ask for the fee back: money is in play
  /// or a problem report is open. Same order of checks as the backend's
  /// `directPaymentLock`. Answering "Sijapokea" (proof rejected) lifts the
  /// `paymentSubmitted` lock.
  DirectOrderLock? get cancelLock {
    if (!isDirect) return null;
    if (disputeStatus == 'open') return DirectOrderLock.disputeOpen;
    if (isPaid ||
        paymentProof.status == OrderProofStatus.verified ||
        paymentStatus == 'paid_to_seller') {
      return DirectOrderLock.paid;
    }
    if (paymentProof.status == OrderProofStatus.submitted) {
      return DirectOrderLock.paymentSubmitted;
    }
    return null;
  }

  bool get hasOpenProblem => isDirect && disputeStatus == 'open';

  /// A "some items are not available" proposal waits for the buyer. Accepting
  /// is refused until they answer (`change_open`); declining stays allowed.
  bool get hasOpenItemChange =>
      needsAcceptance && (itemChange?.isProposed ?? false);

  /// The store may propose removing lines: the order waits for it, no
  /// proposal is open, and it has more than one line (removing every line
  /// is a decline).
  bool get canProposeItemChange =>
      needsAcceptance && !hasOpenItemChange && lines.length > 1;

  /// An accepted direct order that was not cancelled: either side can report
  /// a problem (`reportOrderProblem`).
  bool get canReportProblem => isAccepted && status != OrderStatus.cancelled;

  /// The buyer of a direct order says they paid and sent proof; the seller
  /// has to check their own statement and answer.
  bool get awaitsPaymentConfirmation =>
      isDirect &&
      status != OrderStatus.cancelled &&
      (paymentProof.status == OrderProofStatus.submitted ||
          paymentStatus == 'payment_submitted');

  /// Kariakoonline ships this order from its hub; the store's own delivery
  /// steps (packed, on the way, delivered) do not apply.
  bool get isHub => fulfillment == 'hub';

  /// The store confirmed the buyer paid it (`paid_to_seller`).
  bool get isPaymentConfirmed =>
      isPaid ||
      paymentStatus == 'paid_to_seller' ||
      paymentProof.status == OrderProofStatus.verified;

  /// When the store confirmed the buyer's payment, if known.
  DateTime? get paymentConfirmedAt => paymentProof.verifiedAt;

  /// Where a hub order stands for the store; null for any other order.
  HubHandoverStage? get hubStage {
    if (!isHub) return null;
    return hubHandoverStage(
      paymentConfirmed: isPaymentConfirmed,
      status: hubHandover?.status ?? '',
    );
  }

  /// A live hub order whose items the store still has to get to the hub
  /// ("Peleka kituoni").
  bool get needsHubHandover {
    if (!isHub || status == OrderStatus.cancelled) return false;
    if (status == OrderStatus.delivered || status == OrderStatus.completed) {
      return false;
    }
    final stage = hubStage;
    return stage == HubHandoverStage.waiting ||
        stage == HubHandoverStage.pickupRequested ||
        stage == HubHandoverStage.missing;
  }

  bool get isAwaitingBuyerPayment =>
      !isDirect && status == OrderStatus.awaitingPayment && !isPaid;

  bool get isEscrowFunded =>
      status == OrderStatus.escrowFunded ||
      status == OrderStatus.preparingShipment ||
      status == OrderStatus.outForDelivery ||
      status == OrderStatus.delivered ||
      status == OrderStatus.completed;

  bool get isPayoutReleased => status == OrderStatus.completed;

  bool get isStockReserved =>
      status == OrderStatus.awaitingPayment ||
      status == OrderStatus.escrowFunded ||
      status == OrderStatus.preparingShipment ||
      status == OrderStatus.outForDelivery ||
      status == OrderStatus.delivered ||
      status == OrderStatus.disputed;

  bool get isOpenLifecycle =>
      status == OrderStatus.awaitingPayment ||
      status == OrderStatus.escrowFunded ||
      status == OrderStatus.preparingShipment ||
      status == OrderStatus.outForDelivery ||
      status == OrderStatus.delivered ||
      status == OrderStatus.disputed;

  DateTime get paymentDeadline =>
      paymentExpiresAt ?? createdAt.add(buyerPaymentWindow);

  Duration paymentTimeRemaining(DateTime now) =>
      paymentDeadline.difference(now);

  bool isPaymentWindowExpired(DateTime now) {
    return isAwaitingBuyerPayment && !paymentDeadline.isAfter(now);
  }

  bool get requiresAction =>
      status == OrderStatus.escrowFunded ||
      status == OrderStatus.preparingShipment ||
      status == OrderStatus.outForDelivery ||
      status == OrderStatus.delivered ||
      status == OrderStatus.disputed;

  SellerOrder copyWith({
    String? id,
    String? orderDocumentId,
    String? orderNumber,
    String? invoiceNumber,
    String? trackNumber,
    String? deliveryMethod,
    BuyerInfo? buyer,
    ProductSnapshot? product,
    int? quantity,
    OrderStatus? status,
    EscrowPayment? escrow,
    OrderProof? paymentProof,
    OrderProof? deliveryProof,
    String? shippingAddress,
    List<OrderTimelineEntry>? timeline,
    DateTime? createdAt,
    DateTime? updatedAt,
    DateTime? paymentExpiresAt,
    bool? hasUnreadUpdates,
    bool? isPaid,
    bool? isDirect,
    String? acceptance,
    double? commission,
    String? commissionStatus,
    DateTime? acceptBy,
    String? cancelledBy,
    double? amountToCollect,
    String? paymentStatus,
    String? disputeStatus,
    String? disputeOpenedBy,
    String? disputeReason,
    List<OrderProblemReport>? problemReports,
    String? disputeResolutionNote,
    List<OrderLine>? lines,
    OrderItemChange? itemChange,
    List<OrderLine>? removedProducts,
    String? fulfillment,
    String? shipmentId,
    HubHandover? hubHandover,
  }) {
    return SellerOrder(
      id: id ?? this.id,
      orderDocumentId: orderDocumentId ?? this.orderDocumentId,
      orderNumber: orderNumber ?? this.orderNumber,
      invoiceNumber: invoiceNumber ?? this.invoiceNumber,
      trackNumber: trackNumber ?? this.trackNumber,
      deliveryMethod: deliveryMethod ?? this.deliveryMethod,
      buyer: buyer ?? this.buyer,
      product: product ?? this.product,
      quantity: quantity ?? this.quantity,
      status: status ?? this.status,
      escrow: escrow ?? this.escrow,
      paymentProof: paymentProof ?? this.paymentProof,
      deliveryProof: deliveryProof ?? this.deliveryProof,
      shippingAddress: shippingAddress ?? this.shippingAddress,
      timeline: timeline ?? this.timeline,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      paymentExpiresAt: paymentExpiresAt ?? this.paymentExpiresAt,
      hasUnreadUpdates: hasUnreadUpdates ?? this.hasUnreadUpdates,
      isPaid: isPaid ?? this.isPaid,
      isDirect: isDirect ?? this.isDirect,
      acceptance: acceptance ?? this.acceptance,
      commission: commission ?? this.commission,
      commissionStatus: commissionStatus ?? this.commissionStatus,
      acceptBy: acceptBy ?? this.acceptBy,
      cancelledBy: cancelledBy ?? this.cancelledBy,
      amountToCollect: amountToCollect ?? this.amountToCollect,
      paymentStatus: paymentStatus ?? this.paymentStatus,
      disputeStatus: disputeStatus ?? this.disputeStatus,
      disputeOpenedBy: disputeOpenedBy ?? this.disputeOpenedBy,
      disputeReason: disputeReason ?? this.disputeReason,
      problemReports: problemReports ?? this.problemReports,
      disputeResolutionNote:
          disputeResolutionNote ?? this.disputeResolutionNote,
      lines: lines ?? this.lines,
      itemChange: itemChange ?? this.itemChange,
      removedProducts: removedProducts ?? this.removedProducts,
      fulfillment: fulfillment ?? this.fulfillment,
      shipmentId: shipmentId ?? this.shipmentId,
      hubHandover: hubHandover ?? this.hubHandover,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'orderDocumentId': orderDocumentId,
      'orderNumber': orderNumber,
      'invoiceNumber': invoiceNumber,
      'trackNumber': trackNumber,
      'deliveryMethod': deliveryMethod,
      'buyer': buyer.toJson(),
      'product': product.toJson(),
      'quantity': quantity,
      'status': status.name,
      'escrow': escrow.toJson(),
      'paymentProof': paymentProof.toJson(),
      'deliveryProof': deliveryProof.toJson(),
      'shippingAddress': shippingAddress,
      'timeline': timeline.map((e) => e.toJson()).toList(),
      'createdAt': createdAt.toIso8601String(),
      'updatedAt': updatedAt.toIso8601String(),
      'paymentExpiresAt': paymentExpiresAt?.toIso8601String(),
      'hasUnreadUpdates': hasUnreadUpdates,
      'isPaid': isPaid,
      'isDirect': isDirect,
      'acceptance': acceptance,
      'commission': commission,
      'commissionStatus': commissionStatus,
      'acceptBy': acceptBy?.toIso8601String(),
      'cancelledBy': cancelledBy,
      'amountToCollect': amountToCollect,
      'paymentStatus': paymentStatus,
      'disputeStatus': disputeStatus,
      'disputeOpenedBy': disputeOpenedBy,
      'disputeReason': disputeReason,
      'problemReports': problemReports.map((e) => e.toJson()).toList(),
      'disputeResolutionNote': disputeResolutionNote,
      'lines': lines.map((e) => e.toJson()).toList(),
      'itemChange': itemChange?.toJson(),
      'removedProducts': removedProducts.map((e) => e.toJson()).toList(),
      'fulfillment': fulfillment,
      'shipmentId': shipmentId,
      'hubHandover': hubHandover?.toJson(),
    };
  }

  factory SellerOrder.fromJson(Map<String, dynamic> json) {
    return SellerOrder(
      id: json['id'] as String,
      orderDocumentId: json['orderDocumentId'] as String? ?? '',
      orderNumber: json['orderNumber'] as String? ?? '',
      invoiceNumber: json['invoiceNumber'] as String? ?? '',
      trackNumber: json['trackNumber'] as String? ?? '',
      deliveryMethod: json['deliveryMethod'] as String? ?? '',
      buyer: BuyerInfo.fromJson(Map<String, dynamic>.from(json['buyer'] ?? {})),
      product: ProductSnapshot.fromJson(
          Map<String, dynamic>.from(json['product'] ?? {})),
      quantity: json['quantity'] as int? ?? 1,
      status: OrderStatus.values.firstWhere(
        (element) => element.name == json['status'],
        orElse: () => OrderStatus.awaitingPayment,
      ),
      escrow: EscrowPayment.fromJson(
          Map<String, dynamic>.from(json['escrow'] ?? {})),
      paymentProof: OrderProof.fromJson(
        Map<String, dynamic>.from(
          json['paymentProof'] ?? const {'label': 'Payment proof'},
        ),
      ),
      deliveryProof: OrderProof.fromJson(
        Map<String, dynamic>.from(
          json['deliveryProof'] ?? const {'label': 'Delivery proof'},
        ),
      ),
      shippingAddress: json['shippingAddress'] as String? ?? '',
      timeline: (json['timeline'] as List<dynamic>? ?? [])
          .map((e) => OrderTimelineEntry.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      createdAt: DateTime.tryParse(json['createdAt'] as String? ?? '') ??
          DateTime.now(),
      updatedAt: DateTime.tryParse(json['updatedAt'] as String? ?? '') ??
          DateTime.now(),
      paymentExpiresAt:
          DateTime.tryParse(json['paymentExpiresAt'] as String? ?? ''),
      hasUnreadUpdates: json['hasUnreadUpdates'] as bool? ?? false,
      isPaid: json['isPaid'] as bool? ?? false,
      isDirect: json['isDirect'] as bool? ?? false,
      acceptance: json['acceptance'] as String? ?? '',
      commission: (json['commission'] as num?)?.toDouble() ?? 0,
      commissionStatus: json['commissionStatus'] as String? ?? '',
      acceptBy: DateTime.tryParse(json['acceptBy'] as String? ?? ''),
      cancelledBy: json['cancelledBy'] as String? ?? '',
      amountToCollect: (json['amountToCollect'] as num?)?.toDouble() ?? 0,
      paymentStatus: json['paymentStatus'] as String? ?? '',
      disputeStatus: json['disputeStatus'] as String? ?? '',
      disputeOpenedBy: json['disputeOpenedBy'] as String? ?? '',
      disputeReason: json['disputeReason'] as String? ?? '',
      problemReports: (json['problemReports'] as List<dynamic>? ?? [])
          .map((e) => OrderProblemReport.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      disputeResolutionNote: json['disputeResolutionNote'] as String? ?? '',
      lines: (json['lines'] as List<dynamic>? ?? [])
          .map((e) => OrderLine.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      itemChange: json['itemChange'] == null
          ? null
          : OrderItemChange.fromJson(
              Map<String, dynamic>.from(json['itemChange'])),
      removedProducts: (json['removedProducts'] as List<dynamic>? ?? [])
          .map((e) => OrderLine.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      fulfillment: json['fulfillment'] as String? ?? '',
      shipmentId: json['shipmentId'] as String? ?? '',
      hubHandover: json['hubHandover'] == null
          ? null
          : HubHandover.fromJson(
              Map<String, dynamic>.from(json['hubHandover'])),
    );
  }

  static SellerOrder seed({
    OrderStatus status = OrderStatus.awaitingPayment,
    double price = 60000,
    int quantity = 1,
    required String productTitle,
    required String image,
    required String buyerName,
  }) {
    final now = DateTime.now();
    final orderNumber =
        '#KO-${now.millisecondsSinceEpoch.toString().substring(8)}';
    return SellerOrder(
      id: const Uuid().v4(),
      orderDocumentId: '',
      orderNumber: orderNumber,
      invoiceNumber: '',
      trackNumber: '',
      deliveryMethod: 'Pick up in store',
      buyer: BuyerInfo(name: buyerName, phone: '+255712000000'),
      product: ProductSnapshot(
        productId: const Uuid().v4(),
        sellerId: '',
        title: productTitle,
        price: price,
        image: image,
      ),
      quantity: quantity,
      status: status,
      escrow: EscrowPayment.seed(
        buyerName: buyerName,
        sellerName: 'Bob Seller',
        amount: price * quantity,
        state: status == OrderStatus.awaitingPayment
            ? EscrowState.awaitingFunding
            : EscrowState.funded,
      ),
      paymentProof: OrderProof(
        label: 'Payment proof',
        status: status == OrderStatus.awaitingPayment
            ? OrderProofStatus.missing
            : OrderProofStatus.verified,
      ),
      deliveryProof: OrderProof(
        label: 'Delivery proof',
        status: status.index >= OrderStatus.outForDelivery.index
            ? OrderProofStatus.submitted
            : OrderProofStatus.missing,
      ),
      shippingAddress: 'Kariakoo, Ilala - Dar es Salaam',
      timeline: [
        OrderTimelineEntry(
          title: 'Order Created',
          description: 'Buyer placed an order via Kariakoo Online',
          timestamp: now.subtract(const Duration(minutes: 30)),
        ),
        OrderTimelineEntry(
          title: 'Waiting for Payment',
          description:
              'Buyer has 15 minutes to pay before the seller starts fulfilment.',
          timestamp: now.subtract(const Duration(minutes: 10)),
          isCompleted: status != OrderStatus.awaitingPayment,
        ),
      ],
      createdAt: now.subtract(const Duration(hours: 1)),
      updatedAt: now,
      hasUnreadUpdates: true,
      isPaid: status != OrderStatus.awaitingPayment,
    );
  }

  @override
  List<Object?> get props => [
        id,
        orderDocumentId,
        orderNumber,
        invoiceNumber,
        trackNumber,
        deliveryMethod,
        buyer,
        product,
        quantity,
        status,
        escrow,
        paymentProof,
        deliveryProof,
        shippingAddress,
        timeline,
        createdAt,
        updatedAt,
        paymentExpiresAt,
        hasUnreadUpdates,
        isPaid,
        isDirect,
        acceptance,
        commission,
        commissionStatus,
        acceptBy,
        cancelledBy,
        amountToCollect,
        paymentStatus,
        disputeStatus,
        disputeOpenedBy,
        disputeReason,
        problemReports,
        disputeResolutionNote,
        lines,
        itemChange,
        removedProducts,
        fulfillment,
        shipmentId,
        hubHandover,
      ];
}
