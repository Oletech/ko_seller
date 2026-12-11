import 'package:intl/intl.dart';

final NumberFormat _currencyFormat =
    NumberFormat.currency(locale: 'sw_TZ', symbol: 'TZS ');

String formatCurrency(num value) {
  return _currencyFormat.format(value);
}

/// Whole shillings, the way prices are said aloud: `TZS 4,000`. Nobody deals
/// in cents of a shilling, so the credit screens leave the decimals out.
String formatShillings(num value) {
  return 'TZS ${NumberFormat('#,##0', 'en').format(value.round())}';
}

String formatCompact(num value) {
  return NumberFormat.compact(locale: 'en').format(value);
}

String formatDateTime(DateTime dateTime) {
  return DateFormat('dd MMM, hh:mm a').format(dateTime);
}
