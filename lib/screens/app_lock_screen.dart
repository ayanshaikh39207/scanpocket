import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../core/theme/app_colors.dart';
import '../providers/app_state_provider.dart';

class AppLockScreen extends StatefulWidget {
  const AppLockScreen({super.key});

  @override
  State<AppLockScreen> createState() => _AppLockScreenState();
}

class _AppLockScreenState extends State<AppLockScreen> {
  String _pin = '';
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final state = context.read<AppStateProvider>();
      if (state.settings.biometricEnabled) {
        _tryBiometric();
      }
    });
  }

  Future<void> _tryBiometric() async {
    if (_busy) return;
    setState(() => _busy = true);
    final state = context.read<AppStateProvider>();
    final ok = await state.security.authenticateWithBiometrics();
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) {
      state.hapticMedium();
      state.unlockApp();
    }
  }

  Future<void> _onDigit(String digit) async {
    if (_pin.length >= 4 || _busy) return;
    final state = context.read<AppStateProvider>();
    state.haptic();
    setState(() {
      _pin += digit;
      _error = null;
    });
    if (_pin.length == 4) {
      setState(() => _busy = true);
      final valid = await state.security.verifyPin(_pin);
      if (!mounted) return;
      if (valid) {
        state.hapticMedium();
        state.unlockApp();
      } else {
        setState(() {
          _pin = '';
          _error = 'Incorrect PIN. Please try again.';
          _busy = false;
        });
      }
    }
  }

  void _onBackspace() {
    if (_pin.isEmpty) return;
    setState(() {
      _pin = _pin.substring(0, _pin.length - 1);
      _error = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppStateProvider>();
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      backgroundColor: isDark ? AppColors.darkBackground : AppColors.lightBackground,
      body: SafeArea(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [AppColors.primary, AppColors.secondary],
                ),
                borderRadius: BorderRadius.circular(22),
              ),
              child: const Icon(Icons.lock_rounded, color: Colors.white, size: 34),
            ),
            const SizedBox(height: 18),
            Text(
              'ScanPocket Locked',
              style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
            ),
            const SizedBox(height: 6),
            Text(
              'Enter your 4-digit PIN to access local documents',
              style: TextStyle(
                color: isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary,
              ),
            ),
            const SizedBox(height: 28),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: List.generate(4, (i) {
                final filled = i < _pin.length;
                return AnimatedContainer(
                  duration: const Duration(milliseconds: 140),
                  margin: const EdgeInsets.symmetric(horizontal: 10),
                  width: 18,
                  height: 18,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: filled ? AppColors.primary : Colors.transparent,
                    border: Border.all(
                      color: filled
                          ? AppColors.primary
                          : (isDark ? AppColors.darkBorder : AppColors.lightBorder),
                      width: 2,
                    ),
                  ),
                );
              }),
            ),
            const SizedBox(height: 14),
            SizedBox(
              height: 22,
              child: Text(
                _error ?? '',
                style: const TextStyle(color: AppColors.error, fontWeight: FontWeight.w500),
              ),
            ),
            const SizedBox(height: 18),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 300),
              child: Column(
                children: [
                  _buildRow(['1', '2', '3']),
                  _buildRow(['4', '5', '6']),
                  _buildRow(['7', '8', '9']),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      SizedBox(
                        width: 72,
                        height: 72,
                        child: state.settings.biometricEnabled
                            ? IconButton(
                                icon: const Icon(Icons.fingerprint_rounded, size: 32),
                                color: AppColors.primary,
                                onPressed: _tryBiometric,
                              )
                            : const SizedBox.shrink(),
                      ),
                      _digitButton('0'),
                      SizedBox(
                        width: 72,
                        height: 72,
                        child: IconButton(
                          icon: const Icon(Icons.backspace_outlined, size: 26),
                          onPressed: _onBackspace,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRow(List<String> digits) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: digits.map(_digitButton).toList(),
      ),
    );
  }

  Widget _digitButton(String digit) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return SizedBox(
      width: 72,
      height: 72,
      child: Material(
        color: isDark ? AppColors.darkSurface : AppColors.white,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: () => _onDigit(digit),
          child: Center(
            child: Text(
              digit,
              style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w600),
            ),
          ),
        ),
      ),
    );
  }
}
