/// What a buyer pays for something the seller prices at [sellerPrice], when
/// Kariakoonline adds [feePercent] on top: the seller's price plus the fee,
/// rounded up to a whole TZS 100 so it can be paid in cash.
///
/// 20,000 at 10% is 22,000; the 2,000 is the fee the seller owes once the
/// sale is theirs. The backend does the same sum (`marketPriceFor` in
/// functions/index.js) and its answer is the one that counts: this copy only
/// lets the app show the number before the listing is saved.
int marketPriceFor(num sellerPrice, double feePercent) {
  final base = sellerPrice.round();
  if (base <= 0) return 0;
  if (feePercent <= 0) return base;
  return ((base * (100 + feePercent) / 10000) - 1e-9).ceil() * 100;
}

/// The fee inside [marketPriceFor]: what the seller owes for one unit.
int feeFor(num sellerPrice, double feePercent) {
  final base = sellerPrice.round();
  if (base <= 0) return 0;
  return marketPriceFor(base, feePercent) - base;
}

/// `10` for 10.0, `7.5` for 7.5.
String formatPercent(double percent) {
  return percent == percent.roundToDouble()
      ? percent.toStringAsFixed(0)
      : percent.toStringAsFixed(1);
}
