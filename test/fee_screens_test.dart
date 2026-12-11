import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kariakoonline_seller/model/product_item.dart';
import 'package:kariakoonline_seller/screen/credit.dart';
import 'package:kariakoonline_seller/screen/direct_dashboard_card.dart';
import 'package:kariakoonline_seller/screen/listings.dart';
import 'package:kariakoonline_seller/screen/new_product.dart';

Widget _host(Widget child, {double width = 360}) {
  return MaterialApp(
    home: Scaffold(
      body: Center(
        child: SizedBox(
          width: width,
          child: SingleChildScrollView(child: child),
        ),
      ),
    ),
  );
}

void main() {
  group('what the store owes', () {
    testWidgets('owes 2,000 of a 50,000 limit', (tester) async {
      await tester.pumpWidget(_host(
        const OwedCard(balance: -2000, oweLimit: 50000, known: true),
      ));
      expect(find.text('Unadaiwa'), findsOneWidget);
      expect(find.text('TZS 2,000'), findsNWidgets(2));
      expect(find.text('Kikomo TZS 50,000'), findsOneWidget);
      expect(find.textContaining('Unaweza kudaiwa hadi TZS 50,000'),
          findsOneWidget);
      final bar = tester.widget<LinearProgressIndicator>(
        find.byType(LinearProgressIndicator),
      );
      expect(bar.value, closeTo(0.04, 0.0001));
    });

    testWidgets('at the limit it says orders have stopped', (tester) async {
      await tester.pumpWidget(_host(
        const OwedCard(balance: -52000, oweLimit: 50000, known: true),
      ));
      expect(
          find.textContaining('Hupokei oda mpya hadi ulipe'), findsOneWidget);
      expect(find.textContaining('Umefika kikomo'), findsOneWidget);
      final bar = tester.widget<LinearProgressIndicator>(
        find.byType(LinearProgressIndicator),
      );
      expect(bar.value, 1.0);
    });

    testWidgets('owes nothing', (tester) async {
      await tester.pumpWidget(_host(
        const OwedCard(balance: 0, oweLimit: 50000, known: true),
      ));
      expect(find.textContaining('Hudaiwi chochote'), findsOneWidget);
    });

    testWidgets('credit in the store\'s favour is shown as credit',
        (tester) async {
      await tester.pumpWidget(_host(
        const OwedCard(balance: 3000, oweLimit: 50000, known: true),
      ));
      expect(find.text('Una salio'), findsOneWidget);
      expect(find.text('TZS 3,000'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
    });

    testWidgets('fits a small phone with large text', (tester) async {
      await tester.pumpWidget(MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(1.3)),
        child: _host(
          const OwedCard(balance: -48500, oweLimit: 50000, known: true),
          width: 288,
        ),
      ));
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('the fee is explained with real numbers', (tester) async {
    await tester.pumpWidget(_host(
      const FeeExample(percent: 10, oweLimit: 50000),
    ));
    expect(find.textContaining('Mfano: TZS 20,000'), findsOneWidget);
    expect(find.textContaining('inaongeza 10% juu yake'), findsOneWidget);
    expect(find.textContaining('Wanunuzi wanaona TZS 22,000'), findsOneWidget);
    expect(
      find.textContaining('TZS 20,000 ni zako, TZS 2,000 ni ada'),
      findsOneWidget,
    );
    expect(find.textContaining('Ukidaiwa TZS 50,000'), findsOneWidget);
  });

  group('price field note', () {
    testWidgets('shows what buyers will see as the seller types',
        (tester) async {
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(_host(
        BuyerPriceNote(controller: controller, feePercent: 10),
      ));
      expect(find.textContaining('Buyers will see'), findsNothing);

      controller.text = '20000';
      await tester.pump();
      expect(find.text('Buyers will see TZS 22,000'), findsOneWidget);
      expect(
        find.textContaining('you keep TZS 20,000 and owe Kariakoonline '
            'TZS 2,000 per unit sold'),
        findsOneWidget,
      );

      controller.text = '2550';
      await tester.pump();
      expect(find.text('Buyers will see TZS 2,900'), findsOneWidget);
    });

    testWidgets('hidden when there is no fee', (tester) async {
      final controller = TextEditingController(text: '20000');
      addTearDown(controller.dispose);
      await tester.pumpWidget(_host(
        BuyerPriceNote(controller: controller, feePercent: 0),
      ));
      expect(find.textContaining('Buyers will see'), findsNothing);
    });
  });

  group('dashboard card', () {
    Widget card(int balance, {int oweLimit = 50000}) => _host(
          DirectDashboardCard(
            balance: balance,
            balanceKnown: true,
            oweLimit: oweLimit,
            waiting: const [],
            onTopUp: () {},
            onOpenOrder: (_) {},
          ),
        );

    testWidgets('shows what is owed and the limit', (tester) async {
      await tester.pumpWidget(card(-2000));
      expect(find.text('Ada unazodaiwa na Kariakoonline'), findsOneWidget);
      expect(find.text('TZS 2,000'), findsOneWidget);
      expect(find.text('Kikomo ni TZS 50,000.'), findsOneWidget);
      expect(find.text('Lipa'), findsOneWidget);
    });

    testWidgets('at the limit it says to pay', (tester) async {
      await tester.pumpWidget(card(-50000));
      expect(find.textContaining('Umefika kikomo'), findsOneWidget);
    });

    testWidgets('prepaid model keeps the old wording', (tester) async {
      await tester.pumpWidget(card(0, oweLimit: 0));
      expect(find.text('Salio la duka'), findsOneWidget);
      expect(find.text('Ongeza salio ili ukubali oda.'), findsOneWidget);
      expect(find.text('Ongeza'), findsOneWidget);
    });
  });

  group('listing prices', () {
    ProductItem product({double market = 0}) => ProductItem.empty().copyWith(
          retailPrice: 20000,
          price: 20000,
          unitPrice: 20000,
          marketRetailPrice: market,
        );

    test('the seller sees their own price as the headline', () {
      expect(listingPriceLabel(product(market: 22000)), 'TZS 20,000');
    });

    test('and what buyers see, once the marketplace has priced it', () {
      expect(
        listingBuyerPriceLabel(product(market: 22000)),
        'Buyers see TZS 22,000 (your price + Kariakoonline fee)',
      );
      expect(listingBuyerPriceLabel(product()), '');
      expect(listingBuyerPriceLabel(product(market: 20000)), '');
    });

    test('market prices survive a round trip through json', () {
      final copy = ProductItem.fromJson(product(market: 22000).toJson());
      expect(copy.marketRetailPrice, 22000);
      expect(copy.retailPrice, 20000);
      expect(copy.marketDisplayPrice, 22000);
    });
  });
}
