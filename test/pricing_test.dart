import 'package:flutter_test/flutter_test.dart';
import 'package:kariakoonline_seller/utils/pricing.dart';

/// The same cases the backend's `marketPriceFor` is checked against, so the
/// number the app shows before saving is the number the backend stores.
void main() {
  test('20,000 at 10% is listed at 22,000, fee 2,000', () {
    expect(marketPriceFor(20000, 10), 22000);
    expect(feeFor(20000, 10), 2000);
  });

  test('rounds up to a whole 100 shillings', () {
    expect(marketPriceFor(2550, 10), 2900);
    expect(feeFor(2550, 10), 350);
    expect(marketPriceFor(500, 10), 600);
    expect(marketPriceFor(1000, 10), 1100);
  });

  test('every whole-thousand price gets exactly 10%', () {
    for (var price = 1000; price <= 3000000; price += 1000) {
      expect(marketPriceFor(price, 10), price + price ~/ 10, reason: '$price');
    }
  });

  test('a fractional percent', () {
    expect(marketPriceFor(20000, 7.5), 21500);
  });

  test('no fee, or no price', () {
    expect(marketPriceFor(20000, 0), 20000);
    expect(feeFor(20000, 0), 0);
    expect(marketPriceFor(0, 10), 0);
    expect(feeFor(0, 10), 0);
  });

  test('percent is written the way people say it', () {
    expect(formatPercent(10), '10');
    expect(formatPercent(7.5), '7.5');
  });
}
