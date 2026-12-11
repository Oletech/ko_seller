import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../provider/auth_provider.dart';
import '../utils/style.dart';
import 'home.dart';
import 'login.dart';

class SplashScreen extends StatefulWidget {
  static const routeName = '/splash';
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  // Long enough for the brand to register, short enough not to feel like a
  // wait. The session check below can extend it, never shorten it.
  static const Duration _minimumShown = Duration(milliseconds: 700);
  // Restoring a session is normally instant. If it stalls, the seller still
  // has to land somewhere.
  static const Duration _maximumShown = Duration(seconds: 6);

  Timer? _minimumTimer;
  Timer? _maximumTimer;
  AuthProvider? _auth;
  bool _minimumElapsed = false;
  bool _navigated = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _auth = context.read<AuthProvider>()..addListener(_onAuthChanged);
      _minimumTimer = Timer(_minimumShown, () {
        _minimumElapsed = true;
        _maybeNavigate();
      });
      _maximumTimer = Timer(_maximumShown, () => _maybeNavigate(force: true));
    });
  }

  void _onAuthChanged() => _maybeNavigate();

  // A fixed delay used to decide this, and a signed-in seller whose session
  // was still being read off disk was sent to the sign-in screen. Wait for
  // the answer instead.
  void _maybeNavigate({bool force = false}) {
    final auth = _auth;
    if (!mounted || _navigated || auth == null) return;
    if (!_minimumElapsed && !force) return;
    if (auth.status == AuthStatus.uninitialized && !force) return;
    _navigated = true;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) =>
            auth.isAuthenticated ? const HomeScreen() : const LoginScreen(),
      ),
    );
  }

  @override
  void dispose() {
    _auth?.removeListener(_onAuthChanged);
    _minimumTimer?.cancel();
    _maximumTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: Stack(
          children: [
            const Center(
              child: Text(
                'Seller',
                style: TextStyle(
                  fontFamily: 'Fascinate-Regular',
                  fontSize: 56,
                  color: sellerGreen,
                ),
              ),
            ),
            Positioned(
              left: 32,
              right: 32,
              bottom: 28,
              child: Image.asset(
                'assets/images/kariakoonline.png',
                height: 18,
                fit: BoxFit.contain,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
