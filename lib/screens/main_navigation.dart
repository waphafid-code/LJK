import 'package:flutter/material.dart';

import '../providers/app_state_provider.dart';
import 'recap_screen.dart';
import 'scanner_screen.dart';
import 'settings_screen.dart';
import 'tutorial_sheet.dart';

/// Root 3-tab shell: Scan LJK (default), Rekap (X/216), and Kunci & Kalibrasi.
class MainNavigation extends StatefulWidget {
  const MainNavigation({
    super.key,
    required this.provider,
    this.showTutorialOnFirstLaunch = true,
  });

  final AppStateProvider provider;
  final bool showTutorialOnFirstLaunch;

  @override
  State<MainNavigation> createState() => _MainNavigationState();
}

class _MainNavigationState extends State<MainNavigation> {
  int _currentIndex = 0;
  bool _tutorialPromptQueued = false;

  @override
  void initState() {
    super.initState();
    widget.provider.addListener(_maybeQueueFirstRunTutorial);
    _maybeQueueFirstRunTutorial();
  }

  @override
  void dispose() {
    widget.provider.removeListener(_maybeQueueFirstRunTutorial);
    super.dispose();
  }

  void _maybeQueueFirstRunTutorial() {
    if (_tutorialPromptQueued ||
        !widget.showTutorialOnFirstLaunch ||
        !widget.provider.isInitialized ||
        widget.provider.hasSeenTutorial) {
      return;
    }
    _tutorialPromptQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _openTutorial();
    });
  }

  Future<void> _openTutorial() async {
    await widget.provider.markTutorialSeen();
    if (!mounted) return;
    await TutorialSheet.show(context);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.provider,
      builder: (context, _) {
        if (widget.provider.isLoading && !widget.provider.isInitialized) {
          return const Scaffold(
            backgroundColor: Color(0xFFF8FAFC),
            body: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(),
                  SizedBox(height: 14),
                  Text(
                    'Memuat 216 data siswa & kunci jawaban...',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            ),
          );
        }

        final total = widget.provider.totalStudents > 0
            ? widget.provider.totalStudents
            : 216;
        final scanned = widget.provider.scannedCount;

        final showUnsavedBanner =
            widget.provider.hasUnsavedSettingsChanges && _currentIndex != 2;

        return Scaffold(
          body: Column(
            children: [
              if (showUnsavedBanner)
                Material(
                  color: const Color(0xFFFEF3C7),
                  child: SafeArea(
                    bottom: false,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.warning_amber_rounded,
                            color: Color(0xFFB45309),
                            size: 18,
                          ),
                          const SizedBox(width: 8),
                          const Expanded(
                            child: Text(
                              'Perubahan kunci jawaban belum disimpan',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF92400E),
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: () => setState(() => _currentIndex = 2),
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              foregroundColor: const Color(0xFF92400E),
                            ),
                            child: const Text(
                              'Buka',
                              style: TextStyle(fontWeight: FontWeight.w800),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              Expanded(
                child: IndexedStack(
                  index: _currentIndex,
                  children: [
                    ScannerScreen(
                      provider: widget.provider,
                      isActiveTab: _currentIndex == 0,
                      onShowTutorial: _openTutorial,
                    ),
                    RecapScreen(provider: widget.provider),
                    SettingsScreen(provider: widget.provider),
                  ],
                ),
              ),
            ],
          ),
          bottomNavigationBar: NavigationBar(
            selectedIndex: _currentIndex,
            onDestinationSelected: (idx) => setState(() => _currentIndex = idx),
            destinations: [
              const NavigationDestination(
                icon: Icon(Icons.document_scanner_outlined),
                selectedIcon: Icon(Icons.document_scanner_rounded),
                label: 'Scan LJK',
              ),
              NavigationDestination(
                icon: Badge(
                  label: Text('$scanned/$total'),
                  child: const Icon(Icons.fact_check_outlined),
                ),
                selectedIcon: Badge(
                  label: Text('$scanned/$total'),
                  child: const Icon(Icons.fact_check_rounded),
                ),
                label: 'Rekap ($scanned/$total)',
              ),
              const NavigationDestination(
                icon: Icon(Icons.tune_outlined),
                selectedIcon: Icon(Icons.tune_rounded),
                label: 'Kunci & Kalibrasi',
              ),
            ],
          ),
        );
      },
    );
  }
}
