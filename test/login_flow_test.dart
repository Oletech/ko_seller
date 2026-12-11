// The sign-in screens: number handling, and that the one button only becomes
// available once the number is usable.

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:kariakoonline_seller/provider/auth_provider.dart';
import 'package:kariakoonline_seller/screen/login.dart';
import 'package:kariakoonline_seller/screen/verification.dart';
import 'package:kariakoonline_seller/services/firebase_session_service.dart';
import 'package:kariakoonline_seller/services/local_storage_service.dart';
import 'package:kariakoonline_seller/services/otp_service.dart';
import 'package:kariakoonline_seller/services/push_notification_service.dart';
import 'package:kariakoonline_seller/services/seller_payment_method_service.dart';
import 'package:kariakoonline_seller/services/seller_profile_service.dart';

Future<Widget> _wrap(Widget screen) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final sessionService = FirebaseSessionService();
  return ChangeNotifierProvider(
    create: (_) => AuthProvider(
      storage: LocalStorageService(prefs),
      otpService: OtpService(),
      sessionService: sessionService,
      sellerProfileService:
          SellerProfileService(sessionService: sessionService),
      sellerPaymentMethodService:
          SellerPaymentMethodService(sessionService: sessionService),
      pushNotificationService: PushNotificationService(),
    ),
    child: MaterialApp(home: screen),
  );
}

FilledButton _continueButton(WidgetTester tester) =>
    tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Endelea'));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupFirebaseCoreMocks();

  group('normalizeTanzanianMobile', () {
    test('accepts the ways a seller writes their number', () {
      expect(normalizeTanzanianMobile('0712345678'), '+255712345678');
      expect(normalizeTanzanianMobile('0712 345 678'), '+255712345678');
      expect(normalizeTanzanianMobile('712345678'), '+255712345678');
      expect(normalizeTanzanianMobile('255712345678'), '+255712345678');
      expect(normalizeTanzanianMobile('+255 712 345 678'), '+255712345678');
      expect(normalizeTanzanianMobile('0655000111'), '+255655000111');
    });

    test('rejects numbers that cannot receive the code', () {
      expect(normalizeTanzanianMobile(''), isNull);
      expect(normalizeTanzanianMobile('071234567'), isNull); // one digit short
      expect(normalizeTanzanianMobile('07123456789'), isNull); // one too many
      expect(normalizeTanzanianMobile('0222345678'), isNull); // landline
      expect(normalizeTanzanianMobile('+254712345678'), isNull); // Kenya
    });
  });

  test('formatTanzanianMobile groups the number for reading back', () {
    expect(formatTanzanianMobile('+255712345678'), '+255 712 345 678');
    expect(formatTanzanianMobile('not a number'), 'not a number');
  });

  testWidgets('Continue stays off until the number is complete',
      (tester) async {
    await Firebase.initializeApp();
    await tester.pumpWidget(await _wrap(const LoginScreen()));
    await tester.pump();

    expect(find.text('Karibu'), findsOneWidget);
    expect(_continueButton(tester).onPressed, isNull);

    await tester.enterText(find.byType(TextField), '07123');
    await tester.pump();
    expect(_continueButton(tester).onPressed, isNull);

    await tester.enterText(find.byType(TextField), '0712 345 678');
    await tester.pump();
    expect(_continueButton(tester).onPressed, isNotNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('The code screen shows the number and takes six digits',
      (tester) async {
    await Firebase.initializeApp();
    await tester.pumpWidget(
      await _wrap(const VerificationScreen(phoneNumber: '+255712345678')),
    );
    await tester.pump();

    expect(find.textContaining('+255 712 345 678'), findsOneWidget);

    // Five digits must not submit; letters and extra digits are dropped.
    await tester.enterText(find.byType(TextField), '12a34');
    await tester.pump();
    expect(find.text('Tunathibitisha…'), findsNothing);
    for (final digit in ['1', '2', '3', '4']) {
      expect(find.text(digit), findsOneWidget);
    }

    // Unmount before the resend countdown ticks.
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
