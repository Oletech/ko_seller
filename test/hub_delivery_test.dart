import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kariakoonline_seller/model/escrow_payment.dart';
import 'package:kariakoonline_seller/model/order_item.dart';
import 'package:kariakoonline_seller/model/parcel_info.dart';
import 'package:kariakoonline_seller/model/product_item.dart';
import 'package:kariakoonline_seller/model/seller_profile.dart';
import 'package:kariakoonline_seller/screen/direct_dashboard_card.dart';
import 'package:kariakoonline_seller/screen/direct_order_sheet.dart';
import 'package:kariakoonline_seller/screen/hub_handover_card.dart';
import 'package:kariakoonline_seller/screen/parcel_info_fields.dart';
import 'package:kariakoonline_seller/services/firebase_session_service.dart';
import 'package:kariakoonline_seller/services/marketplace_order_service.dart';
import 'package:kariakoonline_seller/services/marketplace_product_service.dart';
import 'package:kariakoonline_seller/services/push_notification_service.dart';

// Hub delivery, Phase 1: product parcel info (section 2) and the store's
// handover to the Kariakoonline hub (sections 6, 7, 8 and 9).

final _paidAt = DateTime(2026, 12, 12, 10);

SellerOrder _order({
  String fulfillment = 'hub',
  String paymentStatus = 'paid_to_seller',
  HubHandover? handover = const HubHandover(),
  OrderStatus status = OrderStatus.escrowFunded,
  String acceptance = 'accepted',
}) {
  final paid = paymentStatus == 'paid_to_seller';
  return SellerOrder(
    id: 'doc1:p1',
    orderDocumentId: 'doc1',
    orderNumber: 'KO-1001',
    buyer: const BuyerInfo(name: 'Asha', phone: '0754000000'),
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
      amount: 20000,
      state: EscrowState.awaitingFunding,
    ),
    paymentProof: OrderProof(
      label: 'Payment proof',
      status: paid ? OrderProofStatus.verified : OrderProofStatus.missing,
      verifiedAt: paid ? _paidAt : null,
    ),
    shippingAddress: 'Mwanza',
    timeline: const [],
    createdAt: _paidAt,
    updatedAt: _paidAt,
    isDirect: true,
    isPaid: paid,
    acceptance: acceptance,
    paymentStatus: paymentStatus,
    amountToCollect: 20000,
    fulfillment: fulfillment,
    shipmentId: fulfillment == 'hub' ? 'group1' : '',
    hubHandover: fulfillment == 'hub' ? handover : null,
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
            child: SingleChildScrollView(child: Form(child: child)),
          ),
        ),
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupFirebaseCoreMocks();

  group('parcel info', () {
    test('sizes and their Swahili labels', () {
      expect(parcelSizes, ['small', 'medium', 'large', 'heavy']);
      expect(parcelSizes.map(parcelSizeLabel),
          ['Ndogo', 'Kati', 'Kubwa', 'Nzito']);
    });

    test('missing or unknown size reads as medium', () {
      expect(normalizeParcelSize(null), 'medium');
      expect(normalizeParcelSize(''), 'medium');
      expect(normalizeParcelSize('huge'), 'medium');
      expect(normalizeParcelSize(' Large '), 'large');
    });

    test('a new listing must pick a size', () {
      expect(parcelSizeError(null), 'Chagua ukubwa wa mzigo.');
      expect(parcelSizeError('x'), isNotNull);
      expect(parcelSizeError('heavy'), isNull);
    });

    test('weight is optional, a number above 0', () {
      expect(parcelWeightError(null), isNull);
      expect(parcelWeightError('  '), isNull);
      expect(parcelWeightError('2.5'), isNull);
      expect(parcelWeightError('2,5'), isNull);
      expect(parcelWeightError('0'), 'Uzito lazima uwe zaidi ya 0.');
      expect(parcelWeightError('-1'), 'Uzito lazima uwe zaidi ya 0.');
      expect(parcelWeightError('abc'), 'Andika uzito kwa namba.');
      expect(parcelWeightError('5000'), isNotNull);
      expect(parseParcelWeight('2,5'), 2.5);
      expect(parseParcelWeight(''), isNull);
      expect(parseParcelWeight('0'), isNull);
    });

    test('ProductItem keeps parcel info through JSON, defaults when absent',
        () {
      final product = ProductItem.empty().copyWith(
        parcelSize: 'large',
        fragile: true,
        weightKg: 3.5,
      );
      final back = ProductItem.fromJson(product.toJson());
      expect(back.parcelSize, 'large');
      expect(back.fragile, isTrue);
      expect(back.weightKg, 3.5);
      expect(product.copyWith(clearWeightKg: true).weightKg, isNull);

      final old = product.toJson()
        ..remove('parcelSize')
        ..remove('fragile')
        ..remove('weightKg');
      final read = ProductItem.fromJson(old);
      expect(read.parcelSize, 'medium');
      expect(read.fragile, isFalse);
      expect(read.weightKg, isNull);
    });

    testWidgets('form fields: size required, weight checked', (tester) async {
      String? size;
      var fragile = false;
      final weight = TextEditingController();
      final formKey = GlobalKey<FormState>();
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: StatefulBuilder(
              builder: (context, setState) => Form(
                key: formKey,
                child: ParcelInfoFields(
                  parcelSize: size,
                  fragile: fragile,
                  weightController: weight,
                  onSizeChanged: (value) => setState(() => size = value),
                  onFragileChanged: (value) => setState(() => fragile = value),
                ),
              ),
            ),
          ),
        ),
      ));
      expect(find.text('Ukubwa wa mzigo'), findsOneWidget);
      expect(formKey.currentState!.validate(), isFalse);
      await tester.pump();
      expect(find.text('Chagua ukubwa wa mzigo.'), findsOneWidget);

      await tester.tap(find.text('Kubwa'));
      await tester.pump();
      expect(size, 'large');
      expect(formKey.currentState!.validate(), isTrue);

      await tester.tap(find.text('Inavunjika kwa urahisi'));
      await tester.pump();
      expect(fragile, isTrue);

      await tester.enterText(find.byType(TextFormField), '0');
      expect(formKey.currentState!.validate(), isFalse);
      await tester.pump();
      expect(find.text('Uzito lazima uwe zaidi ya 0.'), findsOneWidget);
      await tester.enterText(find.byType(TextFormField), '1.2');
      expect(formKey.currentState!.validate(), isTrue);
    });
  });

  group('live listing inventory save', () {
    late MarketplaceProductService service;

    setUpAll(() async {
      await Firebase.initializeApp();
      service =
          MarketplaceProductService(sessionService: FirebaseSessionService());
    });

    test('writes parcel info with stock and negotiation', () {
      final fields = service.inventoryFields(
        stock: 4,
        allowNegotiation: true,
        parcelSize: 'heavy',
        fragile: true,
        weightKg: 12.5,
      );
      expect(fields.keys.toSet(), {
        'color',
        'stock',
        'allowNegotiation',
        'parcelSize',
        'fragile',
        'weightKg',
        'updatedAt',
      });
      expect(fields['parcelSize'], 'heavy');
      expect(fields['fragile'], isTrue);
      expect(fields['weightKg'], 12.5);
    });

    test('an emptied weight is deleted, an unknown size is medium', () {
      final fields = service.inventoryFields(
        stock: 1,
        allowNegotiation: false,
        parcelSize: 'x',
      );
      expect(fields['parcelSize'], 'medium');
      expect(fields['fragile'], isFalse);
      expect(fields['weightKg'], FieldValue.delete());
    });
  });

  group('handover state', () {
    test('stage from payment and hubHandover.status', () {
      HubHandoverStage stage(bool paid, String status) =>
          hubHandoverStage(paymentConfirmed: paid, status: status);
      expect(stage(false, ''), HubHandoverStage.awaitingPayment);
      expect(stage(false, 'waiting'), HubHandoverStage.awaitingPayment);
      expect(stage(true, ''), HubHandoverStage.waiting);
      expect(stage(true, 'waiting'), HubHandoverStage.waiting);
      expect(stage(true, 'pickup_requested'), HubHandoverStage.pickupRequested);
      expect(stage(true, 'received'), HubHandoverStage.received);
      expect(stage(false, 'received'), HubHandoverStage.received);
      expect(stage(true, 'missing'), HubHandoverStage.missing);
    });

    test('titles', () {
      expect(hubHandoverTitle(HubHandoverStage.waiting),
          'Peleka kwenye Kituo cha Kariakoonline');
      expect(hubHandoverTitle(HubHandoverStage.pickupRequested),
          'Mkusanyaji ameombwa');
      expect(hubHandoverTitle(HubHandoverStage.received),
          'Kituo kimepokea bidhaa');
      expect(
        hubHandoverTitle(HubHandoverStage.missing, note: ' Viatu 1 tu '),
        'Kituo hakijapokea: Viatu 1 tu',
      );
      expect(hubHandoverTitle(HubHandoverStage.missing),
          'Kituo hakijapokea bidhaa');
    });

    test('deadline: payment confirmed + handoverHours', () {
      expect(hubHandoverDeadline(_paidAt, 48), DateTime(2026, 12, 14, 10));
      expect(hubHandoverDeadline(_paidAt, 24), DateTime(2026, 12, 13, 10));
      expect(hubHandoverDeadline(_paidAt, 0), DateTime(2026, 12, 14, 10));
      expect(hubHandoverDeadline(null, 48), isNull);
    });

    test('config falls back to the contract defaults', () {
      expect(DeliveryHubConfig.fromMap(null), DeliveryHubConfig.defaults);
      final defaults = DeliveryHubConfig.fromMap(const {});
      expect(defaults.hubName, 'Kariakoonline Hub');
      expect(defaults.hubAddress, 'Kariakoo, Dar es Salaam');
      expect(defaults.handoverHours, 48);
      final custom = DeliveryHubConfig.fromMap(const {
        'hub': {
          'name': 'Kituo Kariakoo',
          'address': 'Mtaa wa Congo',
          'phone': '0700000000',
          'hours': '',
        },
        'handoverHours': 24,
      });
      expect(custom.hubName, 'Kituo Kariakoo');
      expect(custom.hubPhone, '0700000000');
      expect(custom.hubHours, 'Mon–Sat 8:00–18:00');
      expect(custom.handoverHours, 24);
      expect(
        DeliveryHubConfig.fromMap(const {'handoverHours': -3}).handoverHours,
        48,
      );
    });

    test('order getters and list labels', () {
      final waiting = _order();
      expect(waiting.isHub, isTrue);
      expect(waiting.needsHubHandover, isTrue);
      expect(directOrderLabel(waiting), 'Peleka kituoni');
      expect(
        directOrderLabel(
            _order(handover: const HubHandover(status: 'pickup_requested'))),
        'Peleka kituoni',
      );
      final received = _order(handover: const HubHandover(status: 'received'));
      expect(received.needsHubHandover, isFalse);
      expect(directOrderLabel(received), 'Iko kituoni');
      final missing = _order(
          handover: const HubHandover(status: 'missing', note: 'Hakuna'));
      expect(missing.needsHubHandover, isTrue);
      expect(directOrderLabel(missing), 'Kituo hakijapokea');

      final unpaid = _order(paymentStatus: 'pay_on_delivery');
      expect(unpaid.hubStage, HubHandoverStage.awaitingPayment);
      expect(unpaid.needsHubHandover, isFalse);
      expect(directOrderLabel(unpaid), 'Imekubaliwa');

      final seller = _order(fulfillment: 'seller');
      expect(seller.isHub, isFalse);
      expect(seller.hubStage, isNull);
      expect(seller.needsHubHandover, isFalse);
      expect(directOrderLabel(seller), 'Imekubaliwa');

      expect(
        _order(status: OrderStatus.cancelled).needsHubHandover,
        isFalse,
      );
    });

    test('survives a JSON round trip', () {
      final order = _order(
        handover: HubHandover(
          status: 'received',
          receivedAt: DateTime(2026, 12, 13, 9),
          photoUrl: 'https://x/p.jpg',
          note: 'Sawa',
        ),
      );
      expect(SellerOrder.fromJson(order.toJson()), order);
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

    test('reads fulfillment, shipmentId and hubHandover from rawOrder', () {
      final order = service.orderFromProjection({
        'orderDocumentId': 'doc1',
        'rawItem': {'id': 'p1', 'name': 'Viatu', 'qty': 2, 'price': 10000},
        'rawOrder': {
          'checkoutMode': 'direct',
          'sellerAcceptanceStatus': 'accepted',
          'paymentStatus': 'paid_to_seller',
          'paid': true,
          'paidAt': Timestamp.fromDate(_paidAt),
          'fulfillment': 'hub',
          'shipmentId': 'group1',
          'hubHandover': {
            'status': 'pickup_requested',
            'requestedAt': Timestamp.fromDate(DateTime(2026, 12, 12, 11)),
            'receivedAt': null,
            'photoUrl': null,
            'note': '',
          },
        },
      }, seller: seller)!;
      expect(order.isHub, isTrue);
      expect(order.shipmentId, 'group1');
      expect(order.hubHandover!.status, 'pickup_requested');
      expect(order.hubHandover!.requestedAt, DateTime(2026, 12, 12, 11));
      expect(order.hubHandover!.photoUrl, '');
      expect(order.hubStage, HubHandoverStage.pickupRequested);
      expect(order.paymentConfirmedAt, _paidAt);
    });

    test('falls back to the projection top level', () {
      final order = service.orderFromProjection({
        'orderDocumentId': 'doc1',
        'rawItem': {'id': 'p1', 'name': 'Viatu', 'qty': 1, 'price': 10000},
        'rawOrder': {'checkoutMode': 'direct'},
        'fulfillment': 'hub',
        'shipmentId': 'group2',
        'hubHandover': {'status': 'missing', 'note': 'Haikuletwa'},
      }, seller: seller)!;
      expect(order.isHub, isTrue);
      expect(order.shipmentId, 'group2');
      expect(order.hubHandover!.note, 'Haikuletwa');
      expect(order.hubStage, HubHandoverStage.missing);
    });

    test('an ordinary order has none of it', () {
      final order = service.orderFromProjection({
        'orderDocumentId': 'doc1',
        'rawItem': {'id': 'p1', 'name': 'Viatu', 'qty': 1, 'price': 10000},
        'rawOrder': {'checkoutMode': 'direct'},
      }, seller: seller)!;
      expect(order.isHub, isFalse);
      expect(order.fulfillment, '');
      expect(order.hubHandover, isNull);
    });
  });

  group('errors and pushes', () {
    String messageFor(String reason) => marketplaceOrderError(
          code: 'failed-precondition',
          message: 'English text from the backend',
          details: {'reason': reason},
          fallback: 'x',
        ).message;

    test('requestHubPickup refusals have Swahili messages', () {
      expect(messageFor('not_hub'), contains('Kituo cha Kariakoonline'));
      expect(messageFor('not_paid'), contains('Thibitisha kwanza'));
      expect(messageFor('already_received'), contains('tayari kimepokea'));
    });

    test('hub_received and hub_missing open the order', () {
      for (final action in ['hub_received', 'hub_missing']) {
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

  group('hub card', () {
    testWidgets('waiting: hub details, deadline and pickup button',
        (tester) async {
      var asked = 0;
      await tester.pumpWidget(_host(HubHandoverCard(
        order: _order(),
        config: const DeliveryHubConfig(
          hubPhone: '0700000000',
          handoverHours: 48,
        ),
        now: DateTime(2026, 12, 12, 12),
        onRequestPickup: () => asked++,
      )));
      expect(
          find.text('Peleka kwenye Kituo cha Kariakoonline'), findsOneWidget);
      expect(find.text('Kariakoonline Hub'), findsOneWidget);
      expect(find.text('Kariakoo, Dar es Salaam'), findsOneWidget);
      expect(find.text('Mon–Sat 8:00–18:00'), findsOneWidget);
      expect(find.text('0700000000'), findsOneWidget);
      expect(find.textContaining('Peleka kabla ya 14 Dec'), findsOneWidget);
      await tester.tap(find.text('Omba mkusanyaji'));
      expect(asked, 1);
    });

    testWidgets('late: says the time has passed', (tester) async {
      await tester.pumpWidget(_host(HubHandoverCard(
        order: _order(),
        now: DateTime(2026, 12, 15),
        onRequestPickup: () {},
      )));
      expect(find.textContaining('Muda umepita'), findsOneWidget);
    });

    testWidgets('states after the request', (tester) async {
      await tester.pumpWidget(_host(HubHandoverCard(
        order: _order(
          handover: HubHandover(
            status: 'pickup_requested',
            requestedAt: DateTime(2026, 12, 12, 11),
          ),
        ),
        onRequestPickup: () {},
      )));
      expect(find.text('Mkusanyaji ameombwa'), findsOneWidget);
      expect(find.text('Omba mkusanyaji'), findsNothing);

      await tester.pumpWidget(_host(HubHandoverCard(
        order: _order(
          handover: HubHandover(
            status: 'received',
            receivedAt: DateTime(2026, 12, 13, 9, 30),
          ),
        ),
        onRequestPickup: () {},
      )));
      expect(find.text('Kituo kimepokea bidhaa'), findsOneWidget);
      expect(find.text('Kimepokea: 13 Dec, 09:30 AM'), findsOneWidget);
      expect(find.text('Omba mkusanyaji'), findsNothing);
      expect(find.text('Kariakoonline Hub'), findsNothing);

      await tester.pumpWidget(_host(HubHandoverCard(
        order: _order(
          handover: const HubHandover(status: 'missing', note: 'Hazikuletwa'),
        ),
        onRequestPickup: () {},
      )));
      expect(find.text('Kituo hakijapokea: Hazikuletwa'), findsOneWidget);
      expect(find.text('Omba mkusanyaji'), findsOneWidget);
    });

    testWidgets('before payment: no button, says when to hand over',
        (tester) async {
      await tester.pumpWidget(_host(HubHandoverCard(
        order: _order(paymentStatus: 'pay_on_delivery'),
        onRequestPickup: () {},
      )));
      expect(find.text('Omba mkusanyaji'), findsNothing);
      expect(find.textContaining('ndani ya saa 48'), findsOneWidget);
    });

    testWidgets('dashboard banner: Peleka kituoni', (tester) async {
      SellerOrder? opened;
      await tester.pumpWidget(_host(DirectDashboardCard(
        balance: 1000,
        balanceKnown: true,
        waiting: const [],
        hubHandovers: [_order()],
        onTopUp: () {},
        onOpenOrder: (order) => opened = order,
      )));
      expect(find.text('Peleka kituoni: oda #KO-1001'), findsOneWidget);
      await tester.tap(find.text('Peleka kituoni: oda #KO-1001'));
      expect(opened?.orderDocumentId, 'doc1');
    });
  });

  group('small phones, large text', () {
    for (final width in [288.0, 320.0]) {
      testWidgets('no overflow at ${width.toInt()} dp with 1.3x text',
          (tester) async {
        final orders = [
          _order(paymentStatus: 'pay_on_delivery'),
          _order(),
          _order(
              handover: HubHandover(
            status: 'pickup_requested',
            requestedAt: DateTime(2026, 12, 12, 11),
          )),
          _order(
              handover: HubHandover(
            status: 'received',
            receivedAt: DateTime(2026, 12, 13, 9),
          )),
          _order(
            handover: const HubHandover(
              status: 'missing',
              note: 'Kituo hakikupokea viatu viwili vya ukubwa 42',
            ),
          ),
        ];
        for (final order in orders) {
          await tester.pumpWidget(_host(
            HubHandoverCard(
              order: order,
              config: const DeliveryHubConfig(hubPhone: '0700000000'),
              now: DateTime(2026, 12, 15),
              onRequestPickup: () {},
              onCallHub: () {},
            ),
            width: width,
            textScale: 1.3,
          ));
          expect(tester.takeException(), isNull);
        }
        await tester.pumpWidget(_host(
          ParcelInfoFields(
            parcelSize: 'medium',
            fragile: true,
            weightController: TextEditingController(text: '2.5'),
            onSizeChanged: (_) {},
            onFragileChanged: (_) {},
          ),
          width: width,
          textScale: 1.3,
        ));
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(_host(
          DirectDashboardCard(
            balance: 1000,
            balanceKnown: true,
            waiting: const [],
            hubHandovers: [_order(), _order()],
            onTopUp: () {},
            onOpenOrder: (_) {},
          ),
          width: width,
          textScale: 1.3,
        ));
        expect(tester.takeException(), isNull);
      });
    }
  });
}
