import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

class OtpException implements Exception {
  const OtpException(this.message, {this.code});

  /// Plain-language message that is safe to show to a seller.
  final String message;

  /// The raw Firebase error code, kept so support can tell what went wrong.
  final String? code;

  @override
  String toString() => message;
}

class OtpTicket {
  final String phoneNumber;
  final String verificationId;
  final DateTime expiresAt;

  /// True when Android verified the device without ever sending an SMS. The
  /// caller is already signed in and must not be sent to the code screen.
  final bool autoVerified;

  OtpTicket({
    required this.phoneNumber,
    required this.verificationId,
    required this.expiresAt,
    this.autoVerified = false,
  });

  bool get isExpired => DateTime.now().isAfter(expiresAt);
}

/// Turns whatever a Tanzanian seller types into the +255 form Firebase needs.
///
/// Accepts `0712 345 678`, `712345678`, `255712345678` and `+255712345678`.
/// Returns null when it is not a Tanzanian mobile number. SMS is only enabled
/// for Tanzania on the Firebase project, so no other country can sign in yet.
String? normalizeTanzanianMobile(String input) {
  var digits = input.replaceAll(RegExp(r'[^0-9]'), '');
  if (digits.startsWith('255')) {
    digits = digits.substring(3);
  } else if (digits.startsWith('0')) {
    digits = digits.substring(1);
  }
  if (!RegExp(r'^[67][0-9]{8}$').hasMatch(digits)) return null;
  return '+255$digits';
}

/// `+255712345678` -> `+255 712 345 678`, for showing back to the seller.
String formatTanzanianMobile(String e164) {
  final match = RegExp(r'^\+255([0-9]{3})([0-9]{3})([0-9]{3})$').firstMatch(e164);
  if (match == null) return e164;
  return '+255 ${match[1]} ${match[2]} ${match[3]}';
}

class OtpService {
  OtpService({FirebaseAuth? auth}) : _injectedAuth = auth;

  // Resolved lazily so that constructing the service never touches the native
  // plugin (the widget test builds one without a native side).
  final FirebaseAuth? _injectedAuth;
  FirebaseAuth get _auth => _injectedAuth ?? FirebaseAuth.instance;

  OtpTicket? _latestTicket;
  int? _resendToken;
  PhoneAuthCredential? _autoVerifiedCredential;
  bool _autoSignedIn = false;
  Future<void>? _recaptchaWarmUp;

  /// Fired when Android auto-verified the device and signed the seller in
  /// after the code screen was already showing. Without it the seller sits
  /// waiting for an SMS that was never sent.
  void Function()? onAutoVerified;

  /// The Firebase project enforces reCAPTCHA on phone sign-in. Loading its
  /// configuration ahead of time means the first "send code" tap does not pay
  /// for that round trip. It is only a warm-up: a failure here is ignored and
  /// the sign-in request reports the real error, if there is one.
  Future<void> warmUp() {
    return _recaptchaWarmUp ??= () async {
      try {
        await _auth.initializeRecaptchaConfig();
      } catch (error) {
        debugPrint('OtpService: reCAPTCHA warm-up skipped ($error)');
        _recaptchaWarmUp = null;
      }
    }();
  }

  Future<OtpTicket> requestCode(String phoneNumber) async {
    final completer = Completer<OtpTicket>();
    _autoVerifiedCredential = null;
    _autoSignedIn = false;

    await warmUp();

    try {
      await _auth.verifyPhoneNumber(
        phoneNumber: phoneNumber,
        timeout: const Duration(seconds: 60),
        forceResendingToken: _resendToken,
        // Play Integrity can verify the device outright, in which case no SMS
        // is ever sent and codeSent never fires. Signing in here is the only
        // way the seller gets past this screen.
        verificationCompleted: (credential) async {
          _autoVerifiedCredential = credential;
          try {
            await _auth.signInWithCredential(credential);
            _autoSignedIn = true;
            _latestTicket = null;
            _resendToken = null;
            if (!completer.isCompleted) {
              completer.complete(
                OtpTicket(
                  phoneNumber: phoneNumber,
                  verificationId: '',
                  expiresAt: DateTime.now().add(const Duration(minutes: 5)),
                  autoVerified: true,
                ),
              );
            } else {
              // The code screen is already up; tell it to move on.
              onAutoVerified?.call();
            }
          } catch (_) {
            // Fall back to the typed code; codeSent may still arrive.
          }
        },
        verificationFailed: (error) {
          if (!completer.isCompleted) {
            completer.completeError(_exceptionFor(error));
          }
        },
        codeSent: (verificationId, resendToken) {
          _resendToken = resendToken;
          final ticket = OtpTicket(
            phoneNumber: phoneNumber,
            verificationId: verificationId,
            expiresAt: DateTime.now().add(const Duration(minutes: 5)),
          );
          _latestTicket = ticket;
          if (!completer.isCompleted) {
            completer.complete(ticket);
          }
        },
        codeAutoRetrievalTimeout: (verificationId) {
          _latestTicket ??= OtpTicket(
            phoneNumber: phoneNumber,
            verificationId: verificationId,
            expiresAt: DateTime.now().add(const Duration(minutes: 5)),
          );
        },
      );
    } on FirebaseAuthException catch (error) {
      throw _exceptionFor(error);
    }

    return completer.future.timeout(
      const Duration(seconds: 60),
      onTimeout: () => throw const OtpException(
        'Msimbo haujatumwa kwa wakati. Hakikisha namba ni sahihi kisha jaribu tena.',
        code: 'timeout',
      ),
    );
  }

  Future<bool> verifyCode({
    required String phoneNumber,
    required String code,
  }) async {
    // Auto-verification may have signed the seller in while the code screen
    // was open. Whatever they typed is then irrelevant.
    if (_autoSignedIn && _auth.currentUser != null) {
      _autoSignedIn = false;
      _autoVerifiedCredential = null;
      return true;
    }
    if (_latestTicket == null) return false;
    if (_latestTicket!.phoneNumber != phoneNumber) return false;
    if (_latestTicket!.isExpired) return false;

    final credential = _autoVerifiedCredential ??
        PhoneAuthProvider.credential(
          verificationId: _latestTicket!.verificationId,
          smsCode: code.trim(),
        );

    try {
      await _auth.signInWithCredential(credential);
      _latestTicket = null;
      _resendToken = null;
      _autoVerifiedCredential = null;
      return true;
    } on FirebaseAuthException catch (error) {
      if (error.code == 'invalid-verification-code' ||
          error.code == 'invalid-verification-id' ||
          error.code == 'session-expired') {
        return false;
      }
      throw _exceptionFor(error);
    }
  }

  Duration? timeLeft() {
    if (_latestTicket == null) return null;
    final difference = _latestTicket!.expiresAt.difference(DateTime.now());
    if (difference.isNegative) return Duration.zero;
    return difference;
  }

  OtpException _exceptionFor(FirebaseAuthException error) {
    // The raw error never reaches the seller, so it has to reach the log or a
    // sign-in that "does not work" cannot be diagnosed from a device.
    debugPrint('OtpService: ${error.code} | ${error.message}');
    return OtpException(_messageForAuthError(error), code: error.code);
  }

  String _messageForAuthError(FirebaseAuthException error) {
    final detail = (error.message ?? '').toLowerCase();
    switch (error.code) {
      case 'invalid-phone-number':
        return 'Namba ya simu si sahihi. Andika kama 0712 345 678.';
      case 'too-many-requests':
        return 'Umeomba msimbo mara nyingi. Subiri dakika chache kisha jaribu tena.';
      case 'network-request-failed':
        return 'Hakuna mtandao. Angalia intaneti yako kisha jaribu tena.';
      case 'quota-exceeded':
        return 'Huduma ya SMS imejaa kwa sasa. Jaribu tena baadaye. (quota-exceeded)';
      case 'operation-not-allowed':
        // Firebase uses this code both when phone sign-in is switched off and
        // when the number's country is not on the SMS allow-list.
        if (detail.contains('region')) {
          return 'Kwa sasa tunatuma msimbo kwa namba za Tanzania pekee.';
        }
        return 'Kuingia kwa namba ya simu hakujawezeshwa. Wasiliana na Kariakoonline. (operation-not-allowed)';
      default:
        // Everything else is the app failing a Firebase check (reCAPTCHA, Play
        // Integrity, the signing certificate) or a server fault. The seller
        // cannot fix any of those, so say so and show the code for support.
        return 'Imeshindikana kutuma msimbo kwa sasa. Jaribu tena baadaye au wasiliana na Kariakoonline. (${error.code})';
    }
  }
}
