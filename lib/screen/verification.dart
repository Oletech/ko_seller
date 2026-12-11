import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../provider/auth_provider.dart';
import '../services/otp_service.dart';
import '../utils/style.dart';
import 'home.dart';

class VerificationScreen extends StatefulWidget {
  static const routeName = '/verify';
  const VerificationScreen({super.key, required this.phoneNumber});

  final String phoneNumber;

  @override
  State<VerificationScreen> createState() => _VerificationScreenState();
}

class _VerificationScreenState extends State<VerificationScreen> {
  static const int _codeLength = 6;
  static const int _resendSeconds = 60;

  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();

  bool _verifying = false;
  bool _resending = false;
  bool _navigated = false;
  String? _error;
  String? _notice;
  Timer? _timer;
  int _countdown = _resendSeconds;

  AuthProvider? _auth;

  @override
  void initState() {
    super.initState();
    _startTimer();
    _controller.addListener(_onCodeChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _auth = context.read<AuthProvider>()..addListener(_onAuthChanged);
      _onAuthChanged();
    });
  }

  // Android can auto-verify the device after this screen is already showing,
  // in which case no SMS ever arrives and there is nothing to type.
  void _onAuthChanged() {
    if (!mounted || _navigated) return;
    if (_auth?.status == AuthStatus.authenticated) {
      _goHome();
    }
  }

  void _goHome() {
    if (_navigated) return;
    _navigated = true;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const HomeScreen()),
      (route) => false,
    );
  }

  @override
  void dispose() {
    _auth?.removeListener(_onAuthChanged);
    _timer?.cancel();
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _startTimer() {
    _countdown = _resendSeconds;
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) return;
      if (_countdown == 0) {
        timer.cancel();
      } else {
        setState(() => _countdown--);
      }
    });
  }

  void _onCodeChanged() {
    final code = _controller.text;
    setState(() {
      if (code.length < _codeLength) _error = null;
    });
    // The last digit is the confirmation; no second tap needed.
    if (code.length == _codeLength && !_verifying) {
      _verify();
    }
  }

  Future<void> _verify() async {
    final code = _controller.text;
    if (code.length < _codeLength || _verifying) return;
    final auth = context.read<AuthProvider>();
    setState(() {
      _verifying = true;
      _error = null;
      _notice = null;
    });
    try {
      final success = await auth.verifyOtp(code);
      if (!mounted) return;
      if (success) {
        _goHome();
        return;
      }
      _rejectCode('Msimbo si sahihi au umeisha muda. Jaribu tena.');
    } catch (error) {
      if (!mounted) return;
      _rejectCode('$error');
    } finally {
      if (mounted) {
        setState(() => _verifying = false);
      }
    }
  }

  void _rejectCode(String message) {
    // Set the flag before clearing so the listener does not wipe the message.
    _controller.removeListener(_onCodeChanged);
    _controller.clear();
    _controller.addListener(_onCodeChanged);
    setState(() => _error = message);
    _focusNode.requestFocus();
  }

  Future<void> _resend() async {
    if (_resending) return;
    final auth = context.read<AuthProvider>();
    setState(() {
      _resending = true;
      _error = null;
      _notice = null;
    });
    try {
      final autoVerified = await auth.requestOtp(widget.phoneNumber);
      if (!mounted || autoVerified) return;
      _startTimer();
      setState(() => _notice = 'Tumetuma msimbo mpya.');
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = '$error');
    } finally {
      if (mounted) {
        setState(() => _resending = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final code = _controller.text;
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        elevation: 0,
        leading: IconButton(
          tooltip: 'Rudi',
          icon: const Icon(Icons.arrow_back, color: sellerBlack),
          onPressed: _verifying ? null : () => Navigator.of(context).maybePop(),
        ),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Weka msimbo',
                style: TextStyle(
                  fontSize: 30,
                  fontWeight: FontWeight.w800,
                  color: sellerBlack,
                  height: 1.1,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Tumetuma msimbo wa tarakimu 6 kwa\n'
                '${formatTanzanianMobile(widget.phoneNumber)}',
                style: TextStyle(
                  fontSize: 16,
                  height: 1.4,
                  color: Colors.grey.shade700,
                ),
              ),
              const SizedBox(height: 28),
              _CodeBoxes(
                controller: _controller,
                focusNode: _focusNode,
                length: _codeLength,
                code: code,
                hasError: _error != null,
                enabled: !_verifying,
              ),
              const SizedBox(height: 16),
              SizedBox(
                height: 44,
                child: _StatusLine(
                  verifying: _verifying,
                  error: _error,
                  notice: _notice,
                ),
              ),
              const SizedBox(height: 8),
              // A Wrap, not a Row: on a narrow phone the countdown label drops
              // to its own line instead of overflowing.
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    'Hujapata msimbo?',
                    style: TextStyle(color: Colors.grey.shade700, fontSize: 15),
                  ),
                  TextButton(
                    onPressed: (_countdown > 0 || _resending || _verifying)
                        ? null
                        : _resend,
                    style: TextButton.styleFrom(
                      foregroundColor: sellerGreen,
                      textStyle: const TextStyle(
                        fontFamily: 'Muli',
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    child: Text(
                      _countdown > 0 ? 'Tuma tena ($_countdown)' : 'Tuma tena',
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatusLine extends StatelessWidget {
  const _StatusLine({
    required this.verifying,
    required this.error,
    required this.notice,
  });

  final bool verifying;
  final String? error;
  final String? notice;

  @override
  Widget build(BuildContext context) {
    if (verifying) {
      return Row(
        children: [
          const SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(
              strokeWidth: 2.2,
              valueColor: AlwaysStoppedAnimation<Color>(sellerGreen),
            ),
          ),
          const SizedBox(width: 10),
          Text(
            'Tunathibitisha…',
            style: TextStyle(color: Colors.grey.shade700, fontSize: 15),
          ),
        ],
      );
    }
    if (error != null) {
      return Align(
        alignment: Alignment.centerLeft,
        child: Text(
          error!,
          style: const TextStyle(color: sellerRed, fontSize: 14, height: 1.3),
        ),
      );
    }
    if (notice != null) {
      return Align(
        alignment: Alignment.centerLeft,
        child: Text(
          notice!,
          style: const TextStyle(color: sellerGreen, fontSize: 14),
        ),
      );
    }
    return const SizedBox.shrink();
  }
}

/// Six boxes drawn over a single text field. One real field means the SMS
/// code offered by the keyboard, and a pasted code, both fill in one go, which
/// six separate fields do not allow.
class _CodeBoxes extends StatelessWidget {
  const _CodeBoxes({
    required this.controller,
    required this.focusNode,
    required this.length,
    required this.code,
    required this.hasError,
    required this.enabled,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final int length;
  final String code;
  final bool hasError;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Row(
          children: [
            for (var i = 0; i < length; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              Expanded(child: _box(i)),
            ],
          ],
        ),
        // The real field sits on top, invisible, so a tap anywhere on the
        // boxes opens the keyboard.
        Positioned.fill(
          child: Semantics(
            label: 'Msimbo wa tarakimu 6',
            child: TextField(
              controller: controller,
              focusNode: focusNode,
              enabled: enabled,
              autofocus: true,
              keyboardType: TextInputType.number,
              textInputAction: TextInputAction.done,
              autofillHints: const [AutofillHints.oneTimeCode],
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(length),
              ],
              showCursor: false,
              enableInteractiveSelection: false,
              style: const TextStyle(color: Colors.transparent, fontSize: 1),
              decoration: const InputDecoration(
                border: InputBorder.none,
                counterText: '',
                contentPadding: EdgeInsets.zero,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _box(int index) {
    final filled = index < code.length;
    final active = index == code.length && enabled;
    final Color borderColor;
    if (hasError) {
      borderColor = sellerRed;
    } else if (active || filled) {
      borderColor = sellerGreen;
    } else {
      borderColor = Colors.grey.shade400;
    }
    return Container(
      height: 60,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: filled ? sellerGreen.withValues(alpha: 0.06) : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor, width: active ? 2 : 1.2),
      ),
      child: Text(
        filled ? code[index] : '',
        style: const TextStyle(
          fontSize: 24,
          fontWeight: FontWeight.w700,
          color: sellerBlack,
        ),
      ),
    );
  }
}
