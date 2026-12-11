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

// Locks on cancelling a direct order once money is in play, and problem
// reports (`reportOrderProblem`). Backend: `directPaymentLock` in
// kariakoonline_firebase/functions/index.js.

const _submitted = OrderProof(
  label: 'Payment proof',
  status: OrderProofStatus.submitted,
  smsText: 'QL12ABC34 Umepokea Tsh22,000.00',
);
const _confirmed = OrderProof(
  label: 'Payment proof',
  status: OrderProofStatus.verified,
);
const _rejected = OrderProof(
  label: 'Payment proof',
  status: OrderProofStatus.rejected,
  sellerNote: 'Pesa haijaingia',
);

SellerOrder _order({
  OrderProof proof = const OrderProof(label: 'Payment proof'),
  String paymentStatus = 'pay_on_delivery',
  OrderStatus status = OrderStatus.escrowFunded,
  String acceptance = 'accepted',
  bool isPaid = false,
  bool isDirect = true,
  String disputeStatus = '',
  List<OrderProblemReport> reports = const [],
  String resolutionNote = '',
  String cancelledBy = '',
  String commissionStatus = 'charged',
}) {
  final now = DateTime(2026, 12, 12, 10);
  return SellerOrder(
    id: 'doc1:p1',
    orderDocumentId: 'doc1',
    orderNumber: 'KO-1001',
    buyer: const BuyerInfo(name: 'Asha', phone: '0754123456'),
    product: const ProductSnapshot(
      productId: 'p1',
      title: 'Viatu',
      price: 22000,
      image: '',
    ),
    quantity: 1,
    status: status,
    escrow: EscrowPayment.seed(
      buyerName: 'Asha',
      sellerName: 'Duka',
      amount: 22000,
      state: EscrowState.funded,
    ),
    paymentProof: proof,
    shippingAddress: 'Kariakoo',
    timeline: const [],
    createdAt: now,
    updatedAt: now,
    isPaid: isPaid,
    isDirect: isDirect,
    acceptance: acceptance,
    amountToCollect: 22000,
    paymentStatus: paymentStatus,
    disputeStatus: disputeStatus,
    problemReports: reports,
    disputeResolutionNote: resolutionNote,
    cancelledBy: cancelledBy,
    commission: 2000,
    commissionStatus: commissionStatus,
  );
}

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

  group('cancelLock mirrors directPaymentLock', () {
    test('nothing in play: the seller may cancel', () {
      expect(_order().cancelLock, isNull);
      expect(
          _order(acceptance: 'pending', status: OrderStatus.awaitingPayment)
              .cancelLock,
          isNull);
    });

    test('proof waiting for the seller', () {
      expect(_order(proof: _submitted).cancelLock,
          DirectOrderLock.paymentSubmitted);
    });

    test('paid: confirmed proof, paid flag or paid_to_seller', () {
      expect(_order(proof: _confirmed).cancelLock, DirectOrderLock.paid);
      expect(_order(isPaid: true).cancelLock, DirectOrderLock.paid);
      expect(_order(paymentStatus: 'paid_to_seller').cancelLock,
          DirectOrderLock.paid);
    });

    test('an open report wins over everything, a resolved one does not', () {
      expect(_order(proof: _confirmed, disputeStatus: 'open').cancelLock,
          DirectOrderLock.disputeOpen);
      expect(_order(disputeStatus: 'resolved').cancelLock, isNull);
    });

    test('"Sijapokea" lifts the lock', () {
      expect(
          _order(proof: _rejected, paymentStatus: 'payment_rejected')
              .cancelLock,
          isNull);
    });

    test('escrow orders are never locked here', () {
      expect(_order(isDirect: false, isPaid: true).cancelLock, isNull);
    });

    test('reasons match the backend', () {
      expect(DirectOrderLock.paymentSubmitted.reason, 'payment_submitted');
      expect(DirectOrderLock.paid.reason, 'paid');
      expect(DirectOrderLock.disputeOpen.reason, 'dispute_open');
    });

    test('fee back only when the cancelled order was not paid', () {
      final cancelled = _order(status: OrderStatus.cancelled);
      expect(cancelled.canRequestCommissionBack, isTrue);
      expect(
        _order(status: OrderStatus.cancelled, proof: _confirmed)
            .canRequestCommissionBack,
        isFalse,
      );
      expect(
        _order(status: OrderStatus.cancelled, disputeStatus: 'open')
            .canRequestCommissionBack,
        isFalse,
      );
    });

    test('a problem can be reported on accepted orders until cancelled', () {
      expect(_order().canReportProblem, isTrue);
      expect(_order(status: OrderStatus.completed).canReportProblem, isTrue);
      expect(_order(status: OrderStatus.cancelled).canReportProblem, isFalse);
      expect(
        _order(acceptance: 'pending', status: OrderStatus.awaitingPayment)
            .canReportProblem,
        isFalse,
      );
    });
  });

  group('the seller\'s copy of the order', () {
    late MarketplaceOrderService service;
    final seller = SellerProfile.empty('0754000000');

    setUpAll(() async {
      await Firebase.initializeApp();
      service =
          MarketplaceOrderService(sessionService: FirebaseSessionService());
    });

    test('reads the report, who opened it and the staff note', () {
      final order = service.orderFromProjection({
        'orderDocumentId': 'doc1',
        'sellerId': 'seller1',
        'rawItem': {'id': 'p1', 'name': 'Viatu', 'qty': 1, 'price': 22000},
        'rawOrder': {
          'orderNumber': 'KO-1001',
          'checkoutMode': 'direct',
          'sellerAcceptanceStatus': 'accepted',
          'amount': 22000,
          'paid': true,
          'paymentStatus': 'paid_to_seller',
          'paymentProof': {'status': 'confirmed'},
          'disputeStatus': 'open',
          'disputeOpenedBy': 'buyer',
          'disputeReason': 'Mzigo haujafika',
          'problemReports': [
            {
              'by': 'seller',
              'reason': 'Mnunuzi hachukui mzigo',
              'at': Timestamp.fromDate(DateTime(2026, 12, 12, 11)),
            },
            {
              'by': 'buyer',
              'reason': 'Mzigo haujafika',
              'at': Timestamp.fromDate(DateTime(2026, 12, 12, 9)),
            },
          ],
          'disputeResolutionNote': '',
        },
      }, seller: seller)!;
      expect(order.disputeStatus, 'open');
      expect(order.disputeOpenedBy, 'buyer');
      expect(order.disputeReason, 'Mzigo haujafika');
      expect(order.problemReports.map((r) => r.by), ['buyer', 'seller']);
      expect(order.cancelLock, DirectOrderLock.disputeOpen);
    });

    test('staff cancellation and resolution note', () {
      final order = service.orderFromProjection({
        'orderDocumentId': 'doc1',
        'rawItem': {'id': 'p1', 'name': 'Viatu', 'qty': 1, 'price': 22000},
        'rawOrder': {
          'checkoutMode': 'direct',
          'sellerAcceptanceStatus': 'accepted',
          'orderCancel': true,
          'cancelledBy': 'staff',
          'disputeStatus': 'resolved',
          'disputeResolutionNote': 'Mnunuzi hakulipa, oda imefutwa.',
        },
      }, seller: seller)!;
      expect(order.status, OrderStatus.cancelled);
      expect(order.cancelledBy, 'staff');
      expect(order.disputeResolutionNote, 'Mnunuzi hakulipa, oda imefutwa.');
      expect(order.problemReports, isEmpty);
    });
  });

  group('buttons under an accepted order', () {
    Future<void> pump(WidgetTester tester, SellerOrder order,
        {bool offerNoSale = true,
        VoidCallback? onNoSale,
        VoidCallback? onReport,
        double width = 360,
        double textScale = 1}) {
      return tester.pumpWidget(_host(
        OrderSafetyActions(
          order: order,
          busy: false,
          onNoSale: offerNoSale ? (onNoSale ?? () {}) : null,
          onReport: onReport ?? () {},
        ),
        width: width,
        textScale: textScale,
      ));
    }

    testWidgets('nothing in play: cancel and report both offered',
        (tester) async {
      var noSale = 0;
      var report = 0;
      await pump(tester, _order(),
          onNoSale: () => noSale++, onReport: () => report++);
      await tester.tap(find.text('Mauzo hayakufanyika'));
      await tester.tap(find.text('Ripoti tatizo'));
      expect(noSale, 1);
      expect(report, 1);
    });

    testWidgets('paid: no cancel, the reason instead', (tester) async {
      await pump(tester, _order(proof: _confirmed));
      expect(find.text('Mauzo hayakufanyika'), findsNothing);
      expect(
          find.textContaining('Umethibitisha kupokea malipo'), findsOneWidget);
      expect(find.text('Ripoti tatizo'), findsOneWidget);
    });

    testWidgets('proof waiting: answer it first', (tester) async {
      await pump(tester, _order(proof: _submitted));
      expect(find.text('Mauzo hayakufanyika'), findsNothing);
      expect(
          find.textContaining('Jibu malipo ya mnunuzi kwanza'), findsOneWidget);
    });

    testWidgets('report open: no cancel, more details can be added',
        (tester) async {
      await pump(tester, _order(disputeStatus: 'open'));
      expect(find.text('Mauzo hayakufanyika'), findsNothing);
      expect(find.textContaining('Tatizo limeripotiwa'), findsOneWidget);
      expect(find.text('Ongeza maelezo ya tatizo'), findsOneWidget);
    });

    testWidgets('after "Sijapokea" cancelling is offered again',
        (tester) async {
      await pump(tester, _order(proof: _rejected));
      expect(find.text('Mauzo hayakufanyika'), findsOneWidget);
    });

    testWidgets('finished order: only the report button', (tester) async {
      await pump(tester, _order(status: OrderStatus.completed, isPaid: true),
          offerNoSale: false);
      expect(find.text('Mauzo hayakufanyika'), findsNothing);
      expect(find.textContaining('haiwezi kufutwa'), findsNothing);
      expect(find.text('Ripoti tatizo'), findsOneWidget);
    });

    testWidgets('cancelled order: no report button', (tester) async {
      await pump(tester, _order(status: OrderStatus.cancelled),
          offerNoSale: false);
      expect(find.text('Ripoti tatizo'), findsNothing);
    });
  });

  group('problem section', () {
    final reports = [
      OrderProblemReport(
        by: 'buyer',
        reason: 'Mzigo haujafika',
        at: DateTime(2026, 12, 12, 9),
      ),
      const OrderProblemReport(by: 'seller', reason: 'Mnunuzi hachukui mzigo'),
    ];

    test('shows only when there is something to show', () {
      expect(OrderProblemSection.shows(_order()), isFalse);
      expect(OrderProblemSection.shows(_order(disputeStatus: 'none')), isFalse);
      expect(OrderProblemSection.shows(_order(disputeStatus: 'open')), isTrue);
      expect(
          OrderProblemSection.shows(_order(disputeStatus: 'resolved')), isTrue);
    });

    testWidgets('open: Kariakoonline will call, and the reports',
        (tester) async {
      await tester.pumpWidget(_host(OrderProblemSection(
        order: _order(disputeStatus: 'open', reports: reports),
      )));
      expect(
          find.text('Tatizo limeripotiwa – Kariakoonline itawasiliana nawe.'),
          findsOneWidget);
      expect(find.text('Mzigo haujafika'), findsOneWidget);
      expect(find.text('Mnunuzi hachukui mzigo'), findsOneWidget);
      expect(find.textContaining('Mnunuzi ·'), findsOneWidget);
      expect(find.text('Wewe'), findsOneWidget);
    });

    testWidgets('resolved: the staff note', (tester) async {
      await tester.pumpWidget(_host(OrderProblemSection(
        order: _order(
          disputeStatus: 'resolved',
          reports: reports,
          resolutionNote: 'Tumeongea na mnunuzi, atachukua kesho.',
        ),
      )));
      expect(find.text('Kariakoonline: Tumeongea na mnunuzi, atachukua kesho.'),
          findsOneWidget);
      expect(find.text('Limefungwa'), findsOneWidget);
    });
  });

  group('report sheet', () {
    test('a quick choice is enough; "Nyingine" needs 5 characters', () {
      expect(composeProblemReport('Mnunuzi hajalipa', ''), 'Mnunuzi hajalipa');
      expect(composeProblemReport('Mnunuzi hajalipa', ' siku 3 '),
          'Mnunuzi hajalipa: siku 3');
      expect(composeProblemReport('Nyingine', 'abc'), isNull);
      expect(composeProblemReport('Nyingine', 'Ameniibia'), 'Ameniibia');
      expect(composeProblemReport(null, '    '), isNull);
      expect(composeProblemReport(null, 'Hapokei simu'), 'Hapokei simu');
      for (final choice in problemReportChoices.take(3)) {
        expect(choice.length, greaterThanOrEqualTo(5));
      }
    });

    testWidgets('refuses an empty report, sends a valid one', (tester) async {
      final sent = <String>[];
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: ReportProblemSheet(onSubmit: sent.add)),
      ));
      await tester.tap(find.text('Tuma ripoti'));
      await tester.pump();
      expect(sent, isEmpty);
      expect(find.textContaining('angalau herufi 5'), findsOneWidget);

      await tester.tap(find.text('Nyingine'));
      await tester.enterText(find.byType(TextField), 'abc');
      await tester.tap(find.text('Tuma ripoti'));
      await tester.pump();
      expect(sent, isEmpty);
      expect(find.text('Eleza tatizo (angalau herufi 5).'), findsOneWidget);

      await tester.tap(find.text('Mnunuzi anataka kulipa nje ya app'));
      await tester.enterText(find.byType(TextField), '');
      await tester.pump();
      await tester.tap(find.text('Tuma ripoti'));
      await tester.pump();
      expect(sent, ['Mnunuzi anataka kulipa nje ya app']);
    });
  });

  group('errors when cancelling is refused', () {
    String messageFor(String reason) => marketplaceOrderError(
          code: 'failed-precondition',
          message: 'English text from the backend',
          details: {'reason': reason},
          fallback: 'x',
        ).message;

    test('each lock reason has its own Swahili message', () {
      expect(messageFor('payment_submitted'),
          contains('"Nimepokea malipo" au "Sijapokea"'));
      expect(messageFor('paid'), startsWith('Umethibitisha kupokea malipo'));
      expect(messageFor('dispute_open'),
          contains('Kariakoonline itawasiliana nawe'));
      expect(
          messageFor('not_accepted'), startsWith('Oda hii bado haijakubaliwa'));
    });
  });

  group('push routing', () {
    test('a problem report opens the order like a payment does', () {
      expect(
        resolveNotificationTargetTab({
          'action': 'problem_reported',
          'targetTab': '1',
          'status': 'disputed',
          'orderDocumentId': 'doc1',
        }),
        1,
      );
      // Even without a tab from the backend.
      expect(resolveNotificationTargetTab({'action': 'problem_reported'}), 1);
    });
  });

  group('small phones, large text', () {
    for (final width in [288.0, 320.0]) {
      testWidgets('no overflow at ${width.toInt()} dp with 1.3x text',
          (tester) async {
        for (final order in [
          _order(),
          _order(proof: _submitted),
          _order(proof: _confirmed),
          _order(disputeStatus: 'open'),
        ]) {
          await tester.pumpWidget(_host(
            OrderSafetyActions(
              order: order,
              busy: false,
              onNoSale: () {},
              onReport: () {},
            ),
            width: width,
            textScale: 1.3,
          ));
          expect(tester.takeException(), isNull);
        }
        await tester.pumpWidget(_host(
          OrderProblemSection(
            order: _order(
              disputeStatus: 'resolved',
              resolutionNote: 'Tumeongea na mnunuzi na muuzaji, oda imefutwa.',
              reports: [
                OrderProblemReport(
                  by: 'seller',
                  reason: 'Mnunuzi anataka kulipa nje ya app: anasema '
                      'atalipa taslimu akifika dukani',
                  at: DateTime(2026, 12, 12, 9),
                ),
              ],
            ),
          ),
          width: width,
          textScale: 1.3,
        ));
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.3)),
          child: MaterialApp(
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: width,
                  child: ReportProblemSheet(onSubmit: (_) {}),
                ),
              ),
            ),
          ),
        ));
        // Shows the error line too.
        await tester.ensureVisible(find.text('Tuma ripoti'));
        await tester.tap(find.text('Tuma ripoti'));
        await tester.pump();
        expect(find.textContaining('angalau herufi 5'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  });
}
