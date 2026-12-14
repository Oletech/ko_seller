import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kariakoonline_seller/model/sales_record.dart';
import 'package:kariakoonline_seller/screen/home.dart';

SalesRecord _day(String label, double revenue, int orders) => SalesRecord(
      label: label,
      revenue: revenue,
      payoutReleased: 0,
      payoutOnHold: 0,
      orders: orders,
      unitsSold: orders,
      averageOrderValue: orders == 0 ? 0 : revenue / orders,
      trendPoints: const [],
    );

Widget _host(List<SalesRecord> records, {double width = 320, double textScale = 1.3}) {
  return MaterialApp(
    home: MediaQuery(
      data: MediaQueryData(size: Size(width, 800), textScaler: TextScaler.linear(textScale)),
      child: Scaffold(
        body: Center(
          child: SizedBox(width: width - 32, child: SalesChartCard(records: records)),
        ),
      ),
    ),
  );
}

void main() {
  final week = [
    _day('Mon', 0, 0),
    _day('Tue', 45000, 2),
    _day('Wed', 1250000, 9),
    _day('Thu', 300000, 3),
    _day('Fri', 0, 0),
    _day('Sat', 98000, 1),
    _day('Sun', 1250000, 7),
  ];

  testWidgets('fits a narrow phone with large text, tallest bar included', (tester) async {
    await tester.pumpWidget(_host(week));
    expect(tester.takeException(), isNull);
    expect(find.text('Sales, last 7 days'), findsOneWidget);
    expect(find.text('Today'), findsNWidgets(2)); // the day under the last bar and the summary row
  });

  testWidgets('tapping a bar shows that day', (tester) async {
    await tester.pumpWidget(_host(week, width: 400, textScale: 1));
    await tester.tap(find.bySemanticsLabel(RegExp('^Wed:')));
    await tester.pumpAndSettle();
    expect(find.textContaining('9 orders'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('shows a friendly empty state with no sales', (tester) async {
    await tester.pumpWidget(_host([for (final d in ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun']) _day(d, 0, 0)]));
    expect(find.textContaining('No sales in the last 7 days'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
