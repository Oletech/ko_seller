import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kariakoonline_seller/model/product_item.dart';
import 'package:kariakoonline_seller/screen/home.dart';

ProductItem _product({
  required bool retail,
  required bool wholesale,
  String title = 'Spika ya Bluetooth yenye jina refu sana kabisa',
}) {
  return ProductItem.empty().copyWith(
    title: title,
    availableForRetail: retail,
    availableForWholesale: wholesale,
    retailPrice: 1250000,
    wholesalePrice: 1100000,
    wholesaleMinQty: 120,
    price: 1250000,
    status: ProductStatus.published,
  );
}

void main() {
  for (final scale in [1.0, 1.3]) {
    testWidgets('snapshot cards fit at text scale $scale', (tester) async {
      await tester.pumpWidget(MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(scale)),
        child: MaterialApp(
          home: Scaffold(
            body: ProductHighlightGrid(products: [
              _product(retail: true, wholesale: true),
              _product(retail: false, wholesale: true),
              _product(retail: true, wholesale: false),
            ]),
          ),
        ),
      ));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('Wholesale'), findsNWidgets(2));
      expect(find.text('Retail'), findsNWidgets(2));
    });
  }
}
