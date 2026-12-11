import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kariakoonline_seller/model/escrow_payment.dart';
import 'package:kariakoonline_seller/model/order_item.dart';
import 'package:kariakoonline_seller/model/seller_profile.dart';
import 'package:kariakoonline_seller/screen/direct_order_sheet.dart';
import 'package:kariakoonline_seller/services/firebase_session_service.dart';
import 'package:kariakoonline_seller/services/marketplace_order_service.dart';
import 'package:kariakoonline_seller/services/push_notification_service.dart';

// "Baadhi ya bidhaa hazipo": the store proposes removing lines from a direct
// order that waits for it (`proposeOrderItemChange`); the buyer agrees or
// cancels. Contract: multi-store checkout, section B.

const _lines = [
  OrderLine(
      index: 0, name: 'Viatu', qty: 2, unitPrice: 10000, commission: 1000),
  OrderLine(index: 1, name: 'Kofia', qty: 1, unitPrice: 5000, commission: 500),
  OrderLine(index: 2, name: 'Mkanda', qty: 3, unitPrice: 2000, commission: 300),
];

SellerOrder _order({
  String acceptance = 'pending',
  OrderStatus status = OrderStatus.awaitingPayment,
  List<OrderLine> lines = _lines,
  OrderItemChange? change,
  String cancelledBy = '',
  List<OrderLine> removed = const [],
}) {
  final now = DateTime(2026, 12, 12, 10);
  return SellerOrder(
    id: 'doc1:p1',
    orderDocumentId: 'doc1',
    orderNumber: 'KO-1001',
    buyer: const BuyerInfo(name: 'Asha', phone: ''),
    product: const ProductSnapshot(
      productId: 'p1',
      title: 'Viatu',
      price: 10000,
      image: '',
    ),
    quantity: 2,
    status: status,
    escrow: EscrowPayment.seed(
      buyerName: 'Asha',
      sellerName: 'Duka',
      amount: 31000,
      state: EscrowState.awaitingFunding,
    ),
    shippingAddress: '',
    timeline: const [],
    createdAt: now,
    updatedAt: now,
    isDirect: true,
    acceptance: acceptance,
    amountToCollect: 31000,
    commission: 1800,
    cancelledBy: cancelledBy,
    lines: lines,
    itemChange: change,
    removedProducts: removed,
  );
}

const _proposed = OrderItemChange(
  status: OrderItemChange.proposed,
  removeLines: [1],
  removedProducts: [
    OrderLine(index: 1, name: 'Kofia', qty: 1, unitPrice: 5000),
  ],
  oldSubtotal: 31000,
  oldAmount: 31000,
  oldCommission: 1800,
  newSubtotal: 26000,
  newAmount: 26000,
  newCommission: 1300,
  note: 'Kofia zimeisha',
);

Widget _host(Widget child, {double width = 360, double textScale = 1}) {
  return MediaQuery(
    data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
    child: MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: width,
            child: SingleChildScrollView(child: child),
          ),
        ),
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupFirebaseCoreMocks();

  group('new total and fee', () {
    test('nothing removed: the whole order', () {
      final totals = itemChangeTotals(_lines, {});
      expect(totals.subtotal, 31000);
      expect(totals.amount, 31000);
      expect(totals.commission, 1800);
    });

    test('remaining lines: unitPrice * qty and their own commission', () {
      final totals = itemChangeTotals(_lines, {1});
      expect(totals.subtotal, 26000);
      expect(totals.amount, 26000);
      expect(totals.commission, 1300);
    });

    test('delivery is added to the amount, never taken off', () {
      expect(itemChangeTotals(_lines, {2}, deliveryFee: 3000).amount, 28000);
      expect(itemChangeTotals(_lines, {2}, deliveryFee: -500).amount, 25000);
    });

    test('a line without commission gets its share of the order fee', () {
      const lines = [
        OrderLine(index: 0, name: 'A', qty: 1, unitPrice: 30000),
        OrderLine(index: 1, name: 'B', qty: 1, unitPrice: 10000),
      ];
      final totals = itemChangeTotals(lines, {1}, orderCommission: 2000);
      expect(totals.subtotal, 30000);
      expect(totals.commission, 1500);
      // Mixed: stored commission where there is one.
      const mixed = [
        OrderLine(
            index: 0, name: 'A', qty: 1, unitPrice: 30000, commission: 900),
        OrderLine(index: 1, name: 'B', qty: 1, unitPrice: 10000),
      ];
      expect(
        itemChangeTotals(mixed, {}, orderCommission: 2000).commission,
        900 + 500,
      );
    });
  });

  group('selection', () {
    test('at least one goes, at least one stays', () {
      expect(
          itemChangeSelectionError(_lines, {}), 'Chagua bidhaa ambazo hazipo.');
      expect(itemChangeSelectionError(_lines, {0}), isNull);
      expect(itemChangeSelectionError(_lines, {0, 2}), isNull);
      expect(itemChangeSelectionError(_lines, {0, 1, 2}),
          'Ukikosa bidhaa zote, kataa oda.');
      // An index that is not a line does not count.
      expect(itemChangeSelectionError(_lines, {7}),
          'Chagua bidhaa ambazo hazipo.');
    });

    test('offered only on a waiting order with 2+ lines and nothing open', () {
      expect(_order().canProposeItemChange, isTrue);
      expect(
          _order(lines: _lines.take(1).toList()).canProposeItemChange, isFalse);
      expect(_order(change: _proposed).canProposeItemChange, isFalse);
      expect(
        _order(acceptance: 'accepted', status: OrderStatus.escrowFunded)
            .canProposeItemChange,
        isFalse,
      );
    });
  });

  group('state labels', () {
    test('each answer has its words', () {
      expect(itemChangeStateLabel(_order()), isNull);
      final waiting = _order(change: _proposed);
      expect(waiting.hasOpenItemChange, isTrue);
      expect(itemChangeStateLabel(waiting), 'Unasubiri jibu la mnunuzi');
      expect(directOrderLabel(waiting), 'Inasubiri mnunuzi');
      expect(
        itemChangeStateLabel(_order(
          acceptance: 'accepted',
          status: OrderStatus.escrowFunded,
          change: const OrderItemChange(status: 'accepted'),
        )),
        'Mnunuzi amekubali – oda imekubaliwa',
      );
      expect(
        itemChangeStateLabel(_order(
          status: OrderStatus.cancelled,
          cancelledBy: 'buyer',
          change: const OrderItemChange(status: 'declined'),
        )),
        'Mnunuzi ameghairi oda',
      );
      expect(
        itemChangeStateLabel(_order(
          acceptance: 'declined',
          status: OrderStatus.cancelled,
          cancelledBy: 'seller',
          change: const OrderItemChange(status: 'withdrawn'),
        )),
        'Uliondoa ombi na kukataa oda',
      );
      final expired = _order(
        acceptance: 'expired',
        status: OrderStatus.cancelled,
        cancelledBy: 'system',
        change: _proposed,
      );
      expect(expired.hasOpenItemChange, isFalse);
      expect(itemChangeStateLabel(expired),
          'Mnunuzi hakujibu kwa wakati – oda imefutwa');
    });

    test('removed lines: stored, else by index, else after agreement', () {
      expect(itemChangeRemovedLines(_order(change: _proposed)).single.name,
          'Kofia');
      expect(
        itemChangeRemovedLines(_order(
          change: const OrderItemChange(status: 'proposed', removeLines: [2]),
        )).single.name,
        'Mkanda',
      );
      expect(
        itemChangeRemovedLines(_order(
          lines: _lines.take(2).toList(),
          change: const OrderItemChange(status: 'accepted'),
          removed: const [
            OrderLine(index: 0, name: 'Mkanda', qty: 3, unitPrice: 2000),
          ],
        )).single.name,
        'Mkanda',
      );
    });
  });

  group('projection', () {
    late MarketplaceOrderService service;
    final seller = SellerProfile.empty('0754000000');

    setUpAll(() async {
      await Firebase.initializeApp();
      service =
          MarketplaceOrderService(sessionService: FirebaseSessionService());
    });

    test('reads products, itemChange and removedProducts', () {
      final order = service.orderFromProjection({
        'orderDocumentId': 'doc1',
        'sellerId': 'seller1',
        'rawItem': {'id': 'p1', 'name': 'Viatu', 'qty': 2, 'price': 10000},
        'rawOrder': {
          'orderNumber': 'KO-1001',
          'checkoutMode': 'direct',
          'sellerAcceptanceStatus': 'pending',
          'amount': 31000,
          'commissionAmount': 1800,
          'products': [
            {
              'id': 'p1',
              'name': 'Viatu',
              'images': 'https://x/viatu.jpg',
              'qty': 2,
              'price': 10000,
              'unitPrice': 10000,
              'commission': 1000,
            },
            'not a line',
            {'id': 'p3', 'name': 'Mkanda', 'qty': 3, 'price': 2000},
          ],
          'itemChange': {
            'status': 'proposed',
            'removeLines': [2],
            'removedProducts': [
              {'id': 'p3', 'name': 'Mkanda', 'qty': 3, 'unitPrice': 2000},
            ],
            'oldSubtotal': 26000,
            'oldAmount': 26000,
            'oldCommission': 1300,
            'newSubtotal': 20000,
            'newAmount': 20000,
            'newCommission': 1000,
            'note': '  Mikanda imeisha ',
            'proposedAt': Timestamp.fromDate(DateTime(2026, 12, 12, 9)),
            'respondedAt': null,
          },
        },
      }, seller: seller)!;
      expect(order.lines.map((l) => l.index), [0, 2]);
      expect(order.lines.first.image, 'https://x/viatu.jpg');
      expect(order.lines.first.commission, 1000);
      expect(order.lines.last.unitPrice, 2000);
      expect(order.lines.last.commission, isNull);
      final change = order.itemChange!;
      expect(change.isProposed, isTrue);
      expect(change.removeLines, [2]);
      expect(change.removedProducts.single.name, 'Mkanda');
      expect(change.removedProducts.single.index, 2);
      expect(change.newAmount, 20000);
      expect(change.newCommission, 1000);
      expect(change.note, 'Mikanda imeisha');
      expect(change.proposedAt, DateTime(2026, 12, 12, 9));
      expect(change.respondedAt, isNull);
      expect(order.hasOpenItemChange, isTrue);
      expect(order.removedProducts, isEmpty);
    });

    test('after agreement: removedProducts kept for history', () {
      final order = service.orderFromProjection({
        'orderDocumentId': 'doc1',
        'rawItem': {'id': 'p1', 'name': 'Viatu', 'qty': 2, 'price': 10000},
        'rawOrder': {
          'checkoutMode': 'direct',
          'sellerAcceptanceStatus': 'accepted',
          'products': [
            {'id': 'p1', 'name': 'Viatu', 'qty': 2, 'price': 10000},
          ],
          'removedProducts': [
            {'id': 'p3', 'name': 'Mkanda', 'qty': 3, 'price': 2000},
          ],
          'itemChange': {'status': 'accepted', 'newAmount': 20000},
        },
      }, seller: seller)!;
      expect(order.itemChange!.status, 'accepted');
      expect(order.removedProducts.single.name, 'Mkanda');
      expect(order.hasOpenItemChange, isFalse);
      expect(order.isAccepted, isTrue);
    });

    test('no itemChange: none', () {
      final order = service.orderFromProjection({
        'orderDocumentId': 'doc1',
        'rawItem': {'id': 'p1', 'name': 'Viatu', 'qty': 1, 'price': 10000},
        'rawOrder': {'checkoutMode': 'direct'},
      }, seller: seller)!;
      expect(order.itemChange, isNull);
      expect(order.lines, isEmpty);
    });

    test('survives a JSON round trip', () {
      final order = _order(change: _proposed);
      expect(SellerOrder.fromJson(order.toJson()), order);
    });
  });

  group('errors', () {
    String messageFor(String reason) => marketplaceOrderError(
          code: 'failed-precondition',
          message: 'English text from the backend',
          details: {'reason': reason},
          fallback: 'x',
        ).message;

    test('each refusal has its own Swahili message', () {
      expect(messageFor('not_pending'), startsWith('Oda hii haisubiri'));
      expect(messageFor('change_open'), contains('Unasubiri jibu la mnunuzi'));
      expect(messageFor('remove_all'), 'Ukikosa bidhaa zote, kataa oda.');
      expect(messageFor('bad_lines'), contains('hazilingani'));
    });
  });

  group('push routing', () {
    test('the buyer\'s answer opens the order', () {
      for (final action in ['item_change_accepted', 'item_change_declined']) {
        expect(
          resolveNotificationTargetTab({
            'action': action,
            'status': 'escrowfunded',
            'orderDocumentId': 'doc1',
          }),
          1,
        );
        expect(resolveNotificationTargetTab({'type': action}), 1);
      }
    });
  });

  group('sheet', () {
    testWidgets('picks lines, shows the new total, refuses all',
        (tester) async {
      final sent = <ItemChangeProposal>[];
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: ItemChangeSheet(order: _order(), onSubmit: sent.add),
        ),
      ));
      expect(find.text('TZS 31,000'), findsOneWidget);

      // Nothing picked yet.
      await tester.tap(find.text('Tuma kwa mnunuzi'));
      await tester.pump();
      expect(sent, isEmpty);
      expect(find.text('Chagua bidhaa ambazo hazipo.'), findsOneWidget);

      await tester.tap(find.text('Kofia'));
      await tester.pump();
      expect(find.text('TZS 26,000'), findsOneWidget);
      expect(find.text('TZS 1,300'), findsOneWidget);

      await tester.tap(find.text('Viatu'));
      await tester.tap(find.text('Mkanda'));
      await tester.pump();
      expect(find.text('Ukikosa bidhaa zote, kataa oda.'), findsOneWidget);
      await tester.ensureVisible(find.text('Tuma kwa mnunuzi'));
      await tester.tap(find.text('Tuma kwa mnunuzi'));
      await tester.pump();
      expect(sent, isEmpty);

      await tester.tap(find.text('Viatu'));
      await tester.enterText(find.byType(TextField), '  Kofia zimeisha ');
      await tester.pump();
      await tester.ensureVisible(find.text('Tuma kwa mnunuzi'));
      await tester.tap(find.text('Tuma kwa mnunuzi'));
      await tester.pump();
      expect(sent.single.removeLines, [1, 2]);
      expect(sent.single.note, 'Kofia zimeisha');
    });

    testWidgets('waiting banner lists the removed items and new total',
        (tester) async {
      await tester.pumpWidget(
          _host(ItemChangeSection(order: _order(change: _proposed))));
      expect(find.text('Unasubiri jibu la mnunuzi'), findsOneWidget);
      expect(find.text('1 × Kofia'), findsOneWidget);
      expect(find.text('TZS 26,000'), findsOneWidget);
      expect(find.text('Ujumbe wako: Kofia zimeisha'), findsOneWidget);
    });
  });

  group('small phones, large text', () {
    for (final width in [288.0, 320.0]) {
      testWidgets('no overflow at ${width.toInt()} dp with 1.3x text',
          (tester) async {
        for (final order in [
          _order(change: _proposed),
          _order(
            acceptance: 'accepted',
            status: OrderStatus.escrowFunded,
            change: _proposed.copyWithStatus('accepted'),
          ),
        ]) {
          await tester.pumpWidget(_host(
            ItemChangeSection(order: order),
            width: width,
            textScale: 1.3,
          ));
          expect(tester.takeException(), isNull);
        }
        await tester.pumpWidget(MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.3)),
          child: MaterialApp(
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: width,
                  child: ItemChangeSheet(order: _order(), onSubmit: (_) {}),
                ),
              ),
            ),
          ),
        ));
        expect(tester.takeException(), isNull);
      });
    }
  });
}

extension on OrderItemChange {
  OrderItemChange copyWithStatus(String status) => OrderItemChange(
        status: status,
        removeLines: removeLines,
        removedProducts: removedProducts,
        oldSubtotal: oldSubtotal,
        oldAmount: oldAmount,
        oldCommission: oldCommission,
        newSubtotal: newSubtotal,
        newAmount: newAmount,
        newCommission: newCommission,
        note: note,
      );
}
