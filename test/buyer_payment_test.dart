import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kariakoonline_seller/model/escrow_payment.dart';
import 'package:kariakoonline_seller/model/order_item.dart';
import 'package:kariakoonline_seller/model/payment_channel.dart';
import 'package:kariakoonline_seller/model/seller_profile.dart';
import 'package:kariakoonline_seller/screen/direct_dashboard_card.dart';
import 'package:kariakoonline_seller/screen/direct_order_sheet.dart';
import 'package:kariakoonline_seller/screen/store_reviews.dart';
import 'package:kariakoonline_seller/services/firebase_session_service.dart';
import 'package:kariakoonline_seller/services/marketplace_order_service.dart';
import 'package:kariakoonline_seller/services/push_notification_service.dart';
import 'package:kariakoonline_seller/services/seller_review_service.dart';

const _sms = 'QL12ABC34 Imethibitishwa. Umepokea Tsh22,000.00 kutoka ASHA '
    'MUSA 0754123456 tarehe 12/12/26 saa 10:15 AM. Salio jipya ni Tsh50,000.';

Map<String, dynamic> _projection(Map<String, dynamic> order) => {
      'orderDocumentId': 'doc1',
      'sellerId': 'seller1',
      'rawItem': {'id': 'p1', 'name': 'Viatu', 'qty': 1, 'price': 22000},
      'rawOrder': {
        'orderNumber': 'KO-1001',
        'checkoutMode': 'direct',
        'sellerAcceptanceStatus': 'accepted',
        'fulfillmentStatus': 'seller_confirmed',
        'amount': 22000,
        ...order,
      },
    };

SellerOrder _order({
  OrderProof proof = const OrderProof(label: 'Payment proof'),
  String paymentStatus = 'pay_on_delivery',
  OrderStatus status = OrderStatus.escrowFunded,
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
    isDirect: true,
    acceptance: 'accepted',
    amountToCollect: 22000,
    paymentStatus: paymentStatus,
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

  group('proof of payment from the seller\'s copy of the order', () {
    late MarketplaceOrderService service;
    final seller = SellerProfile.empty('0754000000');

    setUpAll(() async {
      await Firebase.initializeApp();
      service = MarketplaceOrderService(sessionService: FirebaseSessionService());
    });

    test('a submitted proof carries the SMS, amounts and duplicate flag', () {
      final order = service.orderFromProjection(
        _projection({
          'paymentStatus': 'payment_submitted',
          'paymentProof': {
            'status': 'submitted',
            'smsText': _sms,
            'reference': 'QL12ABC34',
            'amountClaimed': 20000,
            'amountDue': 22000,
            'amountMatches': false,
            'duplicateOrderNumber': 'KO-0999',
            'imageUrl': 'https://example.com/r.jpg',
            'note': 'Nimelipa',
            'method': 'mpesa',
            'submissionCount': 2,
            'submittedAt': '2026-12-12T10:15:00Z',
          },
        }),
        seller: seller,
      )!;
      final proof = order.paymentProof;
      expect(order.paymentStatus, 'payment_submitted');
      expect(order.awaitsPaymentConfirmation, isTrue);
      expect(proof.status, OrderProofStatus.submitted);
      expect(proof.smsText, _sms);
      expect(proof.reference, 'QL12ABC34');
      expect(proof.amountClaimed, 20000);
      expect(proof.amountDue, 22000);
      expect(proof.amountMatches, isFalse);
      expect(proof.duplicateOrderNumber, 'KO-0999');
      expect(proof.assetUrl, 'https://example.com/r.jpg');
      expect(proof.note, 'Nimelipa');
      expect(proof.method, 'mpesa');
      expect(proof.submissionCount, 2);
      expect(proof.submittedAt, DateTime.utc(2026, 12, 12, 10, 15));
    });

    test('confirmed maps to verified, rejected keeps the seller\'s note', () {
      final confirmed = service.orderFromProjection(
        _projection({
          'paymentStatus': 'paid_to_seller',
          'paid': true,
          'paymentProof': {'status': 'confirmed', 'amountMatches': true},
        }),
        seller: seller,
      )!;
      expect(confirmed.paymentProof.status, OrderProofStatus.verified);
      expect(confirmed.paymentProof.amountMatches, isTrue);
      expect(confirmed.awaitsPaymentConfirmation, isFalse);

      final rejected = service.orderFromProjection(
        _projection({
          'paymentStatus': 'payment_rejected',
          'paymentProof': {
            'status': 'rejected',
            'sellerNote': 'Pesa haijaingia',
          },
        }),
        seller: seller,
      )!;
      expect(rejected.paymentProof.status, OrderProofStatus.rejected);
      expect(rejected.paymentProof.sellerNote, 'Pesa haijaingia');
      expect(rejected.awaitsPaymentConfirmation, isFalse);
    });

    test('no proof yet is missing; unknown amounts stay null', () {
      final order = service.orderFromProjection(
        _projection({'paymentStatus': 'pay_on_delivery', 'paid': false}),
        seller: seller,
      )!;
      expect(order.paymentProof.status, OrderProofStatus.missing);
      expect(order.paymentProof.amountClaimed, isNull);
      expect(order.paymentProof.amountMatches, isNull);
      expect(order.paymentProof.note, isEmpty);
    });

    test('a proof survives the JSON round trip', () {
      final order = service.orderFromProjection(
        _projection({
          'paymentProof': {
            'status': 'submitted',
            'smsText': _sms,
            'amountClaimed': 22000,
            'amountMatches': true,
          },
        }),
        seller: seller,
      )!;
      expect(SellerOrder.fromJson(order.toJson()).paymentProof,
          order.paymentProof);
    });
  });

  group('payment section', () {
    Future<void> pump(WidgetTester tester, SellerOrder order,
        {double width = 360, double textScale = 1}) {
      return tester.pumpWidget(_host(
        BuyerPaymentSection(
          order: order,
          busy: false,
          onReceived: () {},
          onNotReceived: () {},
        ),
        width: width,
        textScale: textScale,
      ));
    }

    testWidgets('nothing sent yet: says so, no buttons', (tester) async {
      await pump(tester, _order());
      expect(find.textContaining('Mnunuzi bado hajatuma uthibitisho wa malipo'),
          findsOneWidget);
      expect(find.text('Nimepokea malipo'), findsNothing);
      expect(find.text('Sijapokea'), findsNothing);
    });

    testWidgets('submitted: amounts, SMS, warnings and both buttons',
        (tester) async {
      var received = 0;
      var notReceived = 0;
      await tester.pumpWidget(_host(BuyerPaymentSection(
        order: _order(
          paymentStatus: 'payment_submitted',
          proof: const OrderProof(
            label: 'Payment proof',
            status: OrderProofStatus.submitted,
            smsText: _sms,
            reference: 'QL12ABC34',
            amountClaimed: 20000,
            amountDue: 22000,
            amountMatches: false,
            duplicateOrderNumber: 'KO-0999',
          ),
        ),
        busy: false,
        onReceived: () => received++,
        onNotReceived: () => notReceived++,
      )));
      expect(find.text('TZS 22,000'), findsOneWidget);
      expect(find.text('TZS 20,000'), findsOneWidget);
      expect(find.text('QL12ABC34'), findsOneWidget);
      expect(find.text(_sms), findsOneWidget);
      expect(find.text('Kiasi kwenye SMS ni pungufu ya bei ya oda.'),
          findsOneWidget);
      expect(
          find.text('Namba hii ya muamala imeshatumika kwenye oda #KO-0999.'),
          findsOneWidget);
      expect(find.textContaining('zinaweza kughushiwa'), findsOneWidget);

      await tester.ensureVisible(find.text('Nimepokea malipo'));
      await tester.tap(find.text('Nimepokea malipo'));
      await tester.ensureVisible(find.text('Sijapokea'));
      await tester.tap(find.text('Sijapokea'));
      expect(received, 1);
      expect(notReceived, 1);
    });

    testWidgets('matching amount and fresh reference: no red warnings',
        (tester) async {
      await pump(
        tester,
        _order(
          proof: const OrderProof(
            label: 'Payment proof',
            status: OrderProofStatus.submitted,
            smsText: _sms,
            amountClaimed: 22000,
            amountDue: 22000,
            amountMatches: true,
          ),
        ),
      );
      expect(find.textContaining('pungufu'), findsNothing);
      expect(find.textContaining('imeshatumika'), findsNothing);
      expect(find.text('Nimepokea malipo'), findsOneWidget);
    });

    testWidgets('receipt photo opens full screen', (tester) async {
      await pump(
        tester,
        _order(
          proof: const OrderProof(
            label: 'Payment proof',
            status: OrderProofStatus.submitted,
            assetUrl: 'https://example.com/r.jpg',
          ),
        ),
      );
      expect(find.text('Picha ya risiti'), findsOneWidget);
      await tester.tap(find.byType(Image).first);
      await tester.pumpAndSettle();
      expect(find.byType(ReceiptPhotoScreen), findsOneWidget);
      expect(find.byType(InteractiveViewer), findsOneWidget);
    });

    testWidgets('confirmed: says so, no buttons', (tester) async {
      await pump(
        tester,
        _order(
          paymentStatus: 'paid_to_seller',
          proof: const OrderProof(
            label: 'Payment proof',
            status: OrderProofStatus.verified,
          ),
        ),
      );
      expect(find.text('Malipo yamethibitishwa.'), findsOneWidget);
      expect(find.text('Nimepokea malipo'), findsNothing);
    });

    testWidgets('rejected: shows the note and waits for the buyer',
        (tester) async {
      await pump(
        tester,
        _order(
          paymentStatus: 'payment_rejected',
          proof: const OrderProof(
            label: 'Payment proof',
            status: OrderProofStatus.rejected,
            sellerNote: 'Pesa haijaingia',
          ),
        ),
      );
      expect(find.textContaining('Pesa haijaingia'), findsOneWidget);
      expect(find.text('Tunasubiri mnunuzi atume tena.'), findsOneWidget);
      expect(find.text('Sijapokea'), findsNothing);
    });

    testWidgets('fits 320 dp with 1.3x text', (tester) async {
      await pump(
        tester,
        _order(
          proof: const OrderProof(
            label: 'Payment proof',
            status: OrderProofStatus.submitted,
            smsText: _sms,
            reference: 'QL12ABC34XYZ',
            amountClaimed: 1250000,
            amountDue: 1250000,
            amountMatches: false,
            duplicateOrderNumber: 'KO-0999',
          ),
        ),
        width: 288, // 320 dp less the sheet's padding
        textScale: 1.3,
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('errors from confirmOrderPayment', () {
    test('no proof waiting', () {
      final error = marketplaceOrderError(
        code: 'failed-precondition',
        message: 'There is no payment waiting for your answer on this order.',
        details: {'reason': 'no_proof_waiting'},
        fallback: 'x',
      );
      expect(error.message, startsWith('Hakuna malipo yanayosubiri'));
    });

    test('not this store\'s order', () {
      final error = marketplaceOrderError(
        code: 'permission-denied',
        message: 'This order does not belong to your store.',
        fallback: 'x',
      );
      expect(error.message, startsWith('Oda hii si ya duka lako'));
    });

    test('owe limit keeps its message', () {
      final error = marketplaceOrderError(
        code: 'failed-precondition',
        details: {'reason': 'owe_limit_reached', 'owed': 50000},
        fallback: 'x',
      );
      expect(error.message, contains('kikomo'));
    });

    test('anything else falls back to the backend message, then fallback',
        () {
      expect(
        marketplaceOrderError(
          code: 'internal',
          message: 'Boom',
          fallback: 'Imeshindikana',
        ).message,
        'Boom',
      );
      expect(
        marketplaceOrderError(code: 'internal', fallback: 'Imeshindikana')
            .message,
        'Imeshindikana (internal)',
      );
    });
  });

  group('payment methods', () {
    test('mobile money takes a Tanzanian mobile number', () {
      for (final type in [
        PaymentChannelType.mpesa,
        PaymentChannelType.tigopesa,
        PaymentChannelType.airtelMoney,
      ]) {
        expect(validatePaymentAccountNumber(type, '0754 123 456'), isNull);
        expect(validatePaymentAccountNumber(type, '+255 654 123 456'), isNull);
        expect(validatePaymentAccountNumber(type, '12345'), isNotNull);
        expect(validatePaymentAccountNumber(type, ''), isNotNull);
      }
    });

    test('Lipa Namba is digits only', () {
      expect(validatePaymentAccountNumber(
              PaymentChannelType.lipaNamba, '5123456'),
          isNull);
      expect(validatePaymentAccountNumber(
              PaymentChannelType.lipaNamba, 'ABC123'),
          isNotNull);
    });

    test('bank takes an account number and asks for the bank', () {
      expect(validatePaymentAccountNumber(
              PaymentChannelType.bankAccount, '0150-1234-5678-00'),
          isNull);
      expect(validatePaymentAccountNumber(PaymentChannelType.bankAccount, '12'),
          isNotNull);
      final spec = paymentChannelFormSpec(PaymentChannelType.bankAccount);
      expect(spec.nameLabel, 'Jina la akaunti');
      expect(spec.instructionsRequired, isTrue);
    });

    test('cash needs no number', () {
      expect(
          validatePaymentAccountNumber(PaymentChannelType.cashPickup, ''),
          isNull);
    });

    test('Tigo Pesa is shown by its new name', () {
      expect(PaymentChannelType.tigopesa.label, 'Mixx by Yas (Tigo Pesa)');
      expect(paymentChannelFormSpec(PaymentChannelType.tigopesa).numberLabel,
          'Namba ya Mixx by Yas');
    });
  });

  group('push routing', () {
    test('a payment to confirm opens Orders, a review opens Account', () {
      expect(
        resolveNotificationTargetTab({
          'action': 'payment_submitted',
          'targetTab': '1',
          'orderDocumentId': 'doc1',
        }),
        1,
      );
      expect(
        resolveNotificationTargetTab({
          'action': 'order_reviewed',
          'targetTab': '2',
          'status': 'reviewed',
        }),
        3,
      );
      expect(
        resolveNotificationTargetTab({'action': 'order_created', 'targetTab': '1'}),
        1,
      );
    });
  });

  group('dashboard', () {
    testWidgets('payments to confirm and a missing payment method stand out',
        (tester) async {
      SellerOrder? opened;
      var addTapped = false;
      final paid = _order(paymentStatus: 'payment_submitted');
      await tester.pumpWidget(_host(
        DirectDashboardCard(
          balance: 0,
          balanceKnown: true,
          oweLimit: 50000,
          waiting: const [],
          paymentsToConfirm: [paid],
          needsPaymentMethod: true,
          onAddPaymentMethod: () => addTapped = true,
          onTopUp: () {},
          onOpenOrder: (order) => opened = order,
        ),
        width: 288,
        textScale: 1.3,
      ));
      expect(tester.takeException(), isNull);
      expect(find.text('Mnunuzi amelipa oda #KO-1001'), findsOneWidget);
      expect(find.text('Ongeza njia ya malipo'), findsOneWidget);
      await tester.tap(find.text('Mnunuzi amelipa oda #KO-1001'));
      expect(opened, paid);
      await tester.ensureVisible(find.text('Ongeza njia ya malipo'));
      await tester.tap(find.text('Ongeza njia ya malipo'));
      expect(addTapped, isTrue);
    });
  });

  group('reviews', () {
    test('stats give the count and average; latest come newest first', () {
      final summary = StoreReviewSummary.fromData(
        stats: [
          {'count': 3, 'sum': 13, 'average': 4.3},
          {'count': 1, 'sum': 5, 'average': 5},
        ],
        reviews: [
          for (var i = 1; i <= 7; i++)
            {
              'reviewerName': 'Mnunuzi $i',
              'storeRating': 4,
              'storeComment': 'Maoni $i',
              'createdAt': '2026-12-0${i}T10:00:00Z',
            },
        ],
      );
      expect(summary.count, 4);
      expect(summary.average, 4.5);
      expect(summary.latest, hasLength(5));
      expect(summary.latest.first.reviewerName, 'Mnunuzi 7');
    });

    test('without stats the reviews are counted', () {
      final summary = StoreReviewSummary.fromData(
        stats: const [],
        reviews: const [
          {'storeRating': 5},
          {'storeRating': 4},
        ],
      );
      expect(summary.count, 2);
      expect(summary.average, 4.5);
    });

    testWidgets('card shows the average, count and comments', (tester) async {
      await tester.pumpWidget(_host(
        StoreReviewsSection(
          sellerIds: const ['seller1'],
          load: (_) async => StoreReviewSummary.fromData(
            stats: const [
              {'count': 2, 'sum': 9},
            ],
            reviews: const [
              {
                'reviewerName': 'Asha M.',
                'storeRating': 5,
                'storeComment': 'Mzigo mzuri, umefika haraka',
              },
            ],
          ),
        ),
        width: 288,
        textScale: 1.3,
      ));
      await tester.pump();
      expect(tester.takeException(), isNull);
      // One tile on the account tab: average, count, newest comment.
      expect(find.text('4.5'), findsOneWidget);
      expect(find.text('tathmini 2'), findsOneWidget);
      expect(find.text('“Mzigo mzuri, umefika haraka”'), findsOneWidget);
      expect(find.text('Asha M.'), findsNothing);

      // Tapping opens every review.
      await tester.tap(find.text('tathmini 2'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(StoreReviewsScreen), findsOneWidget);
      expect(find.text('Asha M.'), findsOneWidget);
      expect(find.text('Mzigo mzuri, umefika haraka'), findsOneWidget);
    });

    testWidgets('tile with no reviews is a short note', (tester) async {
      await tester.pumpWidget(_host(
        const StoreReviewsTile(summary: StoreReviewSummary.empty),
      ));
      expect(find.textContaining('Bado hakuna tathmini'), findsOneWidget);
      expect(find.byIcon(Icons.chevron_right), findsNothing);
    });

    testWidgets('no reviews yet', (tester) async {
      await tester.pumpWidget(_host(
        const StoreReviewsCard(summary: StoreReviewSummary.empty),
      ));
      expect(find.textContaining('Bado hakuna tathmini'), findsOneWidget);
    });
  });
}
