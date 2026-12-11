import 'package:flutter/material.dart';

/// Concise 4-step offline usage tutorial modal for LJK Scanner UAS.
class TutorialSheet extends StatefulWidget {
  const TutorialSheet({super.key});

  static Future<void> show(BuildContext context) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => const TutorialSheet(),
    );
  }

  @override
  State<TutorialSheet> createState() => _TutorialSheetState();
}

class _TutorialSheetState extends State<TutorialSheet> {
  final PageController _pageController = PageController();
  int _pageIndex = 0;

  static const List<_TutorialStep> _steps = <_TutorialStep>[
    _TutorialStep(
      icon: Icons.center_focus_strong_rounded,
      accent: Color(0xFF10B981),
      tag: 'Langkah 1 dari 4',
      title: 'Sejajarkan Kertas & Matikan Flash',
      description:
          'Posisikan keempat tepi kertas LJK di dalam bingkai sudut hingga berubah hijau (Auto-Scan 800ms). Biarkan Flash OFF untuk menghindari pantulan kilau pensil 2B.',
    ),
    _TutorialStep(
      icon: Icons.auto_fix_high_rounded,
      accent: Color(0xFF1D4ED8),
      tag: 'Langkah 2 dari 4',
      title: 'Auto-Deteksi Nama, Kelas & Tipe A/B',
      description:
          'Aplikasi membaca kotak PAKET A/B, Nama, dan Kelas (X E.1–X E.6) secara otomatis dan mencocokkan kunci jawaban tanpa perlu mengubah toggle manual.',
    ),
    _TutorialStep(
      icon: Icons.radio_button_checked_rounded,
      accent: Color(0xFFD97706),
      tag: 'Langkah 3 dari 4',
      title: 'Lingkaran Akurat & PG Kompleks (Benar X/Y)',
      description:
          'Setiap bulatan ditandai lingkaran Hijau/Merah tepat di posisi jawaban. Untuk PG Kompleks, ketepatan opsi kunci tampil rinci seperti "Benar 1/3" dan dapat dikoreksi 1 ketukan.',
    ),
    _TutorialStep(
      icon: Icons.table_view_rounded,
      accent: Color(0xFF0F172A),
      tag: 'Langkah 4 dari 4',
      title: 'Rekap 216 Siswa & Export Excel 6 Kelas',
      description:
          'Semua hasil tersimpan offline dalam file JSON lokal anti-duplikasi. Buka tab Rekap untuk ekspor Excel 6 sheet (X E.1–X E.6) atau CSV siap olah.',
    ),
  ];

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  void _next() {
    if (_pageIndex + 1 < _steps.length) {
      _pageController.nextPage(
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
      );
    } else {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final isLast = _pageIndex == _steps.length - 1;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: const Color(0xFFCBD5E1),
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Panduan Cepat Scanner LJK',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Lewati'),
                ),
              ],
            ),
            SizedBox(
              height: 230,
              child: PageView.builder(
                controller: _pageController,
                itemCount: _steps.length,
                onPageChanged: (idx) => setState(() => _pageIndex = idx),
                itemBuilder: (context, idx) {
                  final step = _steps[idx];
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Container(
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: step.accent.withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Icon(
                                  step.icon,
                                  color: step.accent,
                                  size: 26,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Text(
                                step.tag,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: step.accent,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 14),
                          Text(
                            step.title,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Expanded(
                            child: Text(
                              step.description,
                              style: const TextStyle(
                                fontSize: 13.5,
                                height: 1.45,
                                color: Color(0xFF475569),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: List<Widget>.generate(_steps.length, (i) {
                final active = i == _pageIndex;
                return AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  margin: const EdgeInsets.symmetric(horizontal: 4),
                  width: active ? 22 : 7,
                  height: 7,
                  decoration: BoxDecoration(
                    color: active
                        ? const Color(0xFF0F172A)
                        : const Color(0xFFCBD5E1),
                    borderRadius: BorderRadius.circular(999),
                  ),
                );
              }),
            ),
            const SizedBox(height: 14),
            FilledButton(
              onPressed: _next,
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF0F172A),
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
              child: Text(
                isLast ? 'Mulai Scan LJK' : 'Lanjut',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TutorialStep {
  const _TutorialStep({
    required this.icon,
    required this.accent,
    required this.tag,
    required this.title,
    required this.description,
  });

  final IconData icon;
  final Color accent;
  final String tag;
  final String title;
  final String description;
}
