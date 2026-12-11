import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kariakoonline_seller/model/seller_profile.dart';
import 'package:kariakoonline_seller/provider/credit_provider.dart';
import 'package:kariakoonline_seller/services/seller_credit_service.dart';

const _direct = CreditOffer(
  directMode: true,
  commissionPercent: 10,
  balance: 5000,
  packs: [],
);

/// Stands in for the backend: fails the first [failures] calls, then answers.
class FakeCreditService implements SellerCreditService {
  FakeCreditService({
    this.failures = 0,
    this.remembered,
    this.thrown,
    this.answer = _direct,
  });

  int failures;
  final CreditOffer? remembered;
  final Object? thrown;
  final CreditOffer answer;
  int calls = 0;

  @override
  String? get currentUid => 'seller-1';

  @override
  Future<CreditOffer?> rememberedOffer(String uid) async => remembered;

  @override
  Future<CreditOffer> open() async {
    calls += 1;
    if (failures > 0) {
      failures -= 1;
      throw thrown ?? const SellerCreditException('Hakuna mtandao.');
    }
    return answer;
  }

  @override
  Stream<Never> watchWallet(String uid) => const Stream.empty();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final seller = SellerProfile.empty('+255700000000');

  setUp(() {
    // Google Play is not part of these tests.
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
  });
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test('a request lost at start-up is retried until the backend answers', () {
    fakeAsync((async) {
      final service = FakeCreditService(failures: 2);
      final provider = CreditProvider(service: service);

      provider.bindSeller(seller);
      async.flushMicrotasks();
      expect(service.calls, 1);
      expect(provider.enabled, isFalse);

      async.elapse(const Duration(seconds: 3));
      expect(service.calls, 2);
      expect(provider.enabled, isFalse);

      async.elapse(const Duration(seconds: 6));
      expect(service.calls, 3);
      expect(provider.enabled, isTrue);
      expect(provider.commissionPercent, 10);

      // Once answered, it stops asking.
      async.elapse(const Duration(minutes: 10));
      expect(service.calls, 3);
      provider.dispose();
    });
  });

  test('an unexpected failure is retried too, not swallowed', () {
    fakeAsync((async) {
      final service =
          FakeCreditService(failures: 1, thrown: StateError('boom'));
      final provider = CreditProvider(service: service);

      provider.bindSeller(seller);
      async.flushMicrotasks();
      expect(provider.enabled, isFalse);
      expect(provider.loading, isFalse);

      async.elapse(const Duration(seconds: 3));
      expect(provider.enabled, isTrue);
      provider.dispose();
    });
  });

  test('direct mode shows at once from what the phone remembered', () {
    fakeAsync((async) {
      final service = FakeCreditService(failures: 100, remembered: _direct);
      final provider = CreditProvider(service: service);

      provider.bindSeller(seller);
      async.flushMicrotasks();

      // The backend has not answered and will not for a while.
      expect(provider.enabled, isTrue);
      expect(provider.balance, 5000);
      provider.dispose();
    });
  });

  test('coming back to the app asks again', () {
    fakeAsync((async) {
      final service = FakeCreditService();
      final provider = CreditProvider(service: service);

      provider.bindSeller(seller);
      async.flushMicrotasks();
      expect(service.calls, 1);

      provider.onAppResumed();
      async.flushMicrotasks();
      expect(service.calls, 2);
      provider.dispose();
    });
  });

  test('signing out stops the retries', () {
    fakeAsync((async) {
      final service = FakeCreditService(failures: 100);
      final provider = CreditProvider(service: service);

      provider.bindSeller(seller);
      async.flushMicrotasks();
      expect(service.calls, 1);

      provider.bindSeller(null);
      async.elapse(const Duration(minutes: 5));
      expect(service.calls, 1);
      expect(provider.enabled, isFalse);
      provider.dispose();
    });
  });

  CreditProvider opened(CreditOffer offer) {
    late CreditProvider provider;
    fakeAsync((async) {
      provider = CreditProvider(service: FakeCreditService(answer: offer));
      provider.bindSeller(seller);
      async.flushMicrotasks();
    });
    return provider;
  }

  CreditOffer offer(int balance, {int oweLimit = 50000}) => CreditOffer(
        directMode: true,
        commissionPercent: 10,
        balance: balance,
        packs: const [],
        oweLimit: oweLimit,
        paymentInstructions: 'Lipa Namba 000000',
      );

  test('with an owe limit, a balance below zero is fees owed', () {
    final provider = opened(offer(-2000));
    expect(provider.usesOweLimit, isTrue);
    expect(provider.owed, 2000);
    expect(provider.creditLeft, 0);
    expect(provider.blocked, isFalse);
    expect(provider.paymentInstructions, 'Lipa Namba 000000');
  });

  test('a store that owes the limit is blocked; one just under is not', () {
    expect(opened(offer(-50000)).blocked, isTrue);
    expect(opened(offer(-52000)).blocked, isTrue);
    expect(opened(offer(-49999)).blocked, isFalse);
    expect(opened(offer(0)).blocked, isFalse);
  });

  test('credit in the store\'s favour is not a debt', () {
    final provider = opened(offer(3000));
    expect(provider.owed, 0);
    expect(provider.creditLeft, 3000);
    expect(provider.blocked, isFalse);
  });

  test('without an owe limit (prepaid) no credit means blocked', () {
    expect(opened(offer(0, oweLimit: 0)).blocked, isTrue);
    expect(opened(offer(0, oweLimit: 0)).usesOweLimit, isFalse);
    expect(opened(offer(1000, oweLimit: 0)).blocked, isFalse);
  });
}
