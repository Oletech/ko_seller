import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../provider/auth_provider.dart';
import '../services/otp_service.dart';
import '../utils/style.dart';
import 'home.dart';
import 'verification.dart';

/// Sign-in and sign-up are the same step: a phone number, then a code. A
/// number we have not seen before becomes a new seller account.
class LoginScreen extends StatefulWidget {
  static const routeName = '/login';
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  bool _sending = false;
  String? _error;

  String? get _phoneNumber => normalizeTanzanianMobile(_controller.text);

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<AuthProvider>().prepareSignIn();
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _onChanged() {
    setState(() => _error = null);
  }

  Future<void> _requestOtp() async {
    final phoneNumber = _phoneNumber;
    if (phoneNumber == null) {
      setState(() {
        _error = 'Andika namba kamili ya simu, mfano 0712 345 678.';
      });
      return;
    }
    final auth = context.read<AuthProvider>();
    _focusNode.unfocus();
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final autoVerified = await auth.requestOtp(phoneNumber);
      if (!mounted) return;
      if (autoVerified) {
        // Android verified this device without sending an SMS; there is no
        // code to type.
        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => const HomeScreen()),
          (route) => false,
        );
        return;
      }
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => VerificationScreen(phoneNumber: phoneNumber),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = '$error');
    } finally {
      if (mounted) {
        setState(() => _sending = false);
      }
    }
  }

  Future<void> _openPrivacyPolicy() async {
    await launchUrl(
      Uri.parse(kPrivacyPolicyUrl),
      mode: LaunchMode.externalApplication,
    );
  }

  @override
  Widget build(BuildContext context) {
    final ready = _phoneNumber != null;
    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(height: 8),
                      const _Wordmark(),
                      const SizedBox(height: 40),
                      const Text(
                        'Karibu',
                        style: TextStyle(
                          fontSize: 30,
                          fontWeight: FontWeight.w800,
                          color: sellerBlack,
                          height: 1.1,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Weka namba yako ya simu ili kuingia au kufungua duka.',
                        style: TextStyle(
                          fontSize: 16,
                          height: 1.4,
                          color: Colors.grey.shade700,
                        ),
                      ),
                      const SizedBox(height: 28),
                      _PhoneField(
                        controller: _controller,
                        focusNode: _focusNode,
                        hasError: _error != null,
                        enabled: !_sending,
                        onSubmitted: _requestOtp,
                      ),
                      const SizedBox(height: 10),
                      if (_error != null)
                        Text(
                          _error!,
                          style: const TextStyle(
                            color: sellerRed,
                            fontSize: 14,
                            height: 1.35,
                          ),
                        )
                      else
                        Text(
                          'Tutakutumia msimbo kwa SMS.',
                          style: TextStyle(
                            color: Colors.grey.shade600,
                            fontSize: 14,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              SizedBox(
                height: 56,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: sellerGreen,
                    foregroundColor: Colors.white,
                    disabledBackgroundColor: Colors.grey.shade300,
                    disabledForegroundColor: Colors.grey.shade600,
                    textStyle: const TextStyle(
                      fontFamily: 'Muli',
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed: (_sending || !ready) ? null : _requestOtp,
                  child: _sending
                      ? const SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.4,
                            valueColor:
                                AlwaysStoppedAnimation<Color>(sellerGreen),
                          ),
                        )
                      : const Text('Endelea'),
                ),
              ),
              const SizedBox(height: 4),
              TextButton(
                onPressed: _openPrivacyPolicy,
                style: TextButton.styleFrom(
                  foregroundColor: Colors.grey.shade600,
                  textStyle: const TextStyle(fontFamily: 'Muli', fontSize: 13),
                ),
                child: const Text('Sera ya Faragha'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Wordmark extends StatelessWidget {
  const _Wordmark();

  @override
  Widget build(BuildContext context) {
    return const Text.rich(
      TextSpan(
        text: 'Kariakoonline',
        style: TextStyle(
          color: sellerGreen,
          fontSize: 18,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.2,
        ),
        children: [
          TextSpan(
            text: ' Seller',
            style: TextStyle(
              fontFamily: 'Fascinate-Regular',
              color: sellerRed,
              fontWeight: FontWeight.w400,
            ),
          ),
        ],
      ),
    );
  }
}

/// One field with a fixed +255 prefix. There is no country picker because SMS
/// codes are only sent to Tanzanian numbers; a picker would offer choices that
/// cannot work.
class _PhoneField extends StatelessWidget {
  const _PhoneField({
    required this.controller,
    required this.focusNode,
    required this.hasError,
    required this.enabled,
    required this.onSubmitted,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final bool hasError;
  final bool enabled;
  final VoidCallback onSubmitted;

  @override
  Widget build(BuildContext context) {
    final borderColor = hasError ? sellerRed : Colors.grey.shade400;
    return Container(
      height: 64,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: borderColor, width: hasError ? 1.6 : 1.2),
      ),
      child: Row(
        children: [
          const SizedBox(width: 16),
          const Text('🇹🇿', style: TextStyle(fontSize: 22)),
          const SizedBox(width: 8),
          const Text(
            '+255',
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              color: sellerBlack,
            ),
          ),
          const SizedBox(width: 12),
          Container(width: 1, height: 28, color: Colors.grey.shade300),
          const SizedBox(width: 12),
          Expanded(
            child: Semantics(
              label: 'Namba ya simu',
              child: TextField(
                controller: controller,
                focusNode: focusNode,
                enabled: enabled,
                autofocus: true,
                keyboardType: TextInputType.phone,
                textInputAction: TextInputAction.done,
                autofillHints: const [AutofillHints.telephoneNumberNational],
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[0-9+ ]')),
                  LengthLimitingTextInputFormatter(16),
                ],
                onSubmitted: (_) => onSubmitted(),
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.6,
                  color: sellerBlack,
                ),
                decoration: InputDecoration(
                  border: InputBorder.none,
                  isCollapsed: true,
                  hintText: '712 345 678',
                  hintStyle: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w500,
                    color: Colors.grey.shade400,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
        ],
      ),
    );
  }
}
