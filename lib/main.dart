import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import 'providers/app_state_provider.dart';
import 'screens/main_navigation.dart';
import 'screens/splash_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;
  runApp(const LjkScannerApp());
}

/// Root Material 3 application for SMAN 4 Padang LJK UAS offline scanner.
class LjkScannerApp extends StatefulWidget {
  const LjkScannerApp({
    super.key,
    this.provider,
    this.showSplash,
    this.showTutorialOnFirstLaunch,
  });

  final AppStateProvider? provider;
  final bool? showSplash;
  final bool? showTutorialOnFirstLaunch;

  @override
  State<LjkScannerApp> createState() => _LjkScannerAppState();
}

class _LjkScannerAppState extends State<LjkScannerApp> {
  late final AppStateProvider _provider;
  late final bool _ownsProvider;
  late bool _showingSplash;

  @override
  void initState() {
    super.initState();
    _ownsProvider = widget.provider == null;
    _provider = widget.provider ?? AppStateProvider();
    _showingSplash = widget.showSplash ?? (widget.provider == null);
    if (!_provider.isInitialized && !_provider.isLoading) {
      _provider.initialize();
    }
  }

  @override
  void dispose() {
    if (_ownsProvider) {
      _provider.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const primaryNavy = Color(0xFF0F172A);
    const secondarySlate = Color(0xFF334155);
    const softGrayBg = Color(0xFFF8FAFC);

    final interBody = GoogleFonts.inter();
    final jakartaHeading = GoogleFonts.plusJakartaSans();

    final colorScheme = ColorScheme.fromSeed(
      seedColor: primaryNavy,
      primary: primaryNavy,
      secondary: secondarySlate,
      surface: softGrayBg,
      error: const Color(0xFFDC2626),
      brightness: Brightness.light,
    );

    return MaterialApp(
      title: 'LJK Scanner UAS - SMAN 4 Padang',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: colorScheme,
        scaffoldBackgroundColor: softGrayBg,
        dividerTheme: const DividerThemeData(
          color: Color(0xFFE2E8F0),
          thickness: 1,
        ),
        cardTheme: CardThemeData(
          color: Colors.white,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: const BorderSide(color: Color(0xFFE2E8F0)),
          ),
        ),
        textTheme: TextTheme(
          headlineLarge: jakartaHeading.copyWith(fontWeight: FontWeight.w800),
          headlineMedium: jakartaHeading.copyWith(fontWeight: FontWeight.w800),
          titleLarge: jakartaHeading.copyWith(fontWeight: FontWeight.w700),
          titleMedium: jakartaHeading.copyWith(fontWeight: FontWeight.w700),
          titleSmall: jakartaHeading.copyWith(fontWeight: FontWeight.w700),
          bodyLarge: interBody,
          bodyMedium: interBody,
          bodySmall: interBody,
          labelLarge: interBody,
          labelMedium: interBody,
          labelSmall: interBody,
        ),
        appBarTheme: AppBarTheme(
          backgroundColor: Colors.white,
          foregroundColor: primaryNavy,
          elevation: 0,
          scrolledUnderElevation: 0,
          surfaceTintColor: Colors.transparent,
          shape: const Border(
            bottom: BorderSide(color: Color(0xFFE2E8F0)),
          ),
          titleTextStyle: jakartaHeading.copyWith(
            color: primaryNavy,
            fontSize: 18,
            fontWeight: FontWeight.w800,
          ),
        ),
        navigationBarTheme: NavigationBarThemeData(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.transparent,
          indicatorColor: const Color(0xFFDBEAFE),
          labelTextStyle: WidgetStateProperty.resolveWith((states) {
            final selected = states.contains(WidgetState.selected);
            return TextStyle(
              fontSize: 12,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected ? primaryNavy : const Color(0xFF64748B),
            );
          }),
        ),
      ),
      home: _showingSplash
          ? SplashScreen(
              provider: _provider,
              onFinished: () {
                if (mounted) {
                  setState(() => _showingSplash = false);
                }
              },
            )
          : MainNavigation(
              provider: _provider,
              showTutorialOnFirstLaunch:
                  widget.showTutorialOnFirstLaunch ?? (widget.provider == null),
            ),
    );
  }
}
