import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'core/theme/app_theme.dart';
import 'models/scan_models.dart';
import 'providers/app_state_provider.dart';
import 'screens/app_lock_screen.dart';
import 'screens/main_shell.dart';

class ScanPocketApp extends StatefulWidget {
  const ScanPocketApp({super.key, this.provider});

  final AppStateProvider? provider;

  @override
  State<ScanPocketApp> createState() => _ScanPocketAppState();
}

class _ScanPocketAppState extends State<ScanPocketApp> with WidgetsBindingObserver {
  late final AppStateProvider _state;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _state = widget.provider ?? AppStateProvider();
    _state.init();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _state.lockApp();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider<AppStateProvider>.value(
      value: _state,
      child: Consumer<AppStateProvider>(
        builder: (context, appState, _) {
          final mode = switch (appState.settings.themeMode) {
            AppThemeMode.light => ThemeMode.light,
            AppThemeMode.dark => ThemeMode.dark,
            AppThemeMode.system => ThemeMode.system,
          };

          Widget home;
          if (!appState.initialized) {
            home = const Scaffold(
              body: Center(child: CircularProgressIndicator()),
            );
          } else if (appState.isLocked) {
            home = const AppLockScreen();
          } else {
            home = const MainShell();
          }

          return MaterialApp(
            title: 'ScanPocket',
            debugShowCheckedModeBanner: false,
            theme: AppTheme.light(),
            darkTheme: AppTheme.dark(),
            themeMode: mode,
            home: home,
          );
        },
      ),
    );
  }
}
