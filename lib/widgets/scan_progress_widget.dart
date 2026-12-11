import 'package:flutter/material.dart';

/// Tahapan pemindaian LJK, dalam urutan pipeline sebenarnya.
///
/// Pipeline di AppStateProvider.processCapturedImage adalah:
/// 1. OMR jawaban 1–35 di isolate (OmrProcessorService.processImage),
/// 2. OCR nama + kelas (OcrMatcherService.recognizeAndMatch) — paket
///    A/B ikut terdeteksi dari pass OCR yang sama,
/// 3. kunci paket yang terdeteksi diterapkan / skor dihitung,
/// 4. draf selesai dan diserahkan ke layar hasil (tempat guru menekan
///    "Simpan").
///
/// Urutan di bawah mengikuti pipeline itu, bukan urutan tampilan lama.
/// Setiap tahap hanya menjadi aktif dari transisi nyata provider
/// ([ScanProgressState.fromProvider]) — tidak ada timer dan tidak ada
/// kenaikan progres palsu.
enum ScanStep {
  /// OMR jawaban 1–35 (isolate). Provider `processingStep == 1`.
  membacaJawaban('Membaca jawaban 1–35…', 0.25),

  /// OCR nama + kelas. Provider `processingStep == 2`.
  membacaNama('Membaca nama…', 0.5),

  /// Keputusan paket diterapkan (kunci diganti bila paket terdeteksi
  /// berbeda) dan skor dihitung. Provider `processingStep == 3`.
  mendeteksiPaket('Mendeteksi paket…', 0.75),

  /// Draf selesai; layar hasil dibuka dan guru menyimpan dari sana.
  /// Hanya dicapai setelah `processCapturedImage` benar-benar selesai.
  menyimpanHasil('Menyimpan hasil…', 1.0);

  const ScanStep(this.label, this.progress);

  /// Label tahap dalam Bahasa Indonesia, persis seperti yang tampil.
  final String label;

  /// Nilai progres (0.0–1.0) saat tahap ini aktif.
  final double progress;
}

/// Status progres pemindaian yang sebenarnya.
///
/// Nilai ini hanya berubah dari transisi nyata pipeline (lihat
/// [ScanProgressState.fromProvider]) atau dari selesainya
/// `processCapturedImage` di `ScannerScreen`. Widget tidak pernah
/// menaikkan progres sendiri.
@immutable
class ScanProgressState {
  const ScanProgressState({required this.step, required this.progress});

  /// Keadaan awal: belum ada progres.
  const ScanProgressState.initial()
      : step = ScanStep.membacaJawaban,
        progress = 0.0;

  /// Tahap yang sedang berjalan.
  final ScanStep step;

  /// Progres 0.0–1.0.
  final double progress;

  /// `true` hanya bila pipeline selesai (draf sudah ada).
  bool get isComplete => progress >= 1.0;

  /// Memetakan status nyata provider ke status progres.
  ///
  /// [isProcessing] adalah `AppStateProvider.isProcessingScan` dan
  /// [processingStep] adalah `AppStateProvider.processingStep`
  /// (1 = OMR, 2 = OCR identitas, 3 = paket diterapkan / skor).
  /// Bila tidak sedang memproses, hasilnya [ScanProgressState.initial].
  factory ScanProgressState.fromProvider({
    required bool isProcessing,
    required int processingStep,
  }) {
    if (!isProcessing || processingStep <= 0) {
      return const ScanProgressState.initial();
    }
    switch (processingStep) {
      case 1:
        return const ScanProgressState(
          step: ScanStep.membacaJawaban,
          progress: 0.25,
        );
      case 2:
        return const ScanProgressState(
          step: ScanStep.membacaNama,
          progress: 0.5,
        );
      default:
        return const ScanProgressState(
          step: ScanStep.mendeteksiPaket,
          progress: 0.75,
        );
    }
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ScanProgressState &&
          runtimeType == other.runtimeType &&
          step == other.step &&
          progress == other.progress;

  @override
  int get hashCode => Object.hash(step, progress);
}

/// Indikator progres pemindaian LJK yang halus dan jujur.
///
/// - Bilah progres dianimasikan dengan [AnimationController] dari nilai
///   lama ke nilai baru (600 ms, `easeOutCubic`), bukan melompat lewat
///   `setState`.
/// - Daftar tahap menunjukkan tahap aktif / selesai / menunggu dari
///   [ScanProgressState] — tidak ada spinner dekoratif yang berputar
///   saat tidak ada yang terjadi.
/// - Placeholder shimmer (baris abu-abu berdenyut) hanya hidup selama
///   widget ini terpasang, yaitu selama pemindaian berjalan; animasinya
///   hanya mengubah opacity (murah, tidak memicu layout ulang) dan
///   dimatikan bila `disableAnimations` aktif.
/// - Semua yang tampil berasal dari [state]; widget ini tidak punya
///   timer dan tidak menaikkan progres sendiri.
class ScanProgressWidget extends StatefulWidget {
  const ScanProgressWidget({super.key, required this.state});

  /// Status progres nyata dari pipeline pemindaian.
  final ScanProgressState state;

  @override
  State<ScanProgressWidget> createState() => _ScanProgressWidgetState();
}

class _ScanProgressWidgetState extends State<ScanProgressWidget>
    with TickerProviderStateMixin {
  static const _barDuration = Duration(milliseconds: 600);
  static const _shimmerDuration = Duration(milliseconds: 1400);

  late final AnimationController _barController;
  late final AnimationController _shimmerController;
  late final Animation<double> _shimmer;

  bool get _reduceMotion => WidgetsBinding
      .instance
      .platformDispatcher
      .accessibilityFeatures
      .disableAnimations;

  @override
  void initState() {
    super.initState();
    _barController = AnimationController(
      vsync: this,
      duration: _reduceMotion ? Duration.zero : _barDuration,
      value: widget.state.progress.clamp(0.0, 1.0),
    );
    _shimmerController = AnimationController(
      vsync: this,
      duration: _shimmerDuration,
    );
    _shimmer = Tween<double>(begin: 0.45, end: 1.0).animate(
      CurvedAnimation(parent: _shimmerController, curve: Curves.easeInOut),
    );
    if (!_reduceMotion) {
      _shimmerController.repeat(reverse: true);
    }
  }

  @override
  void didUpdateWidget(covariant ScanProgressWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = widget.state.progress.clamp(0.0, 1.0);
    if (next != oldWidget.state.progress.clamp(0.0, 1.0)) {
      // Animasikan dari nilai saat ini ke nilai baru — bukan dari 0 —
      // supaya bilah bergerak mulus antar tahap.
      _barController.animateTo(next, curve: Curves.easeOutCubic);
    }
  }

  @override
  void dispose() {
    _barController.dispose();
    _shimmerController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Scrim tembus pandang: pratinjau kamera tetap terlihat (dan tetap
    // dirender) di balik kartu, bukan tertutup lapisan buram penuh.
    return Container(
      color: const Color(0x990F172A),
      child: Center(
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 28),
          padding: const EdgeInsets.all(22),
          decoration: BoxDecoration(
            color: const Color(0xFF1E293B),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: Colors.white12),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Memproses LJK',
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                        fontSize: 16,
                      ),
                    ),
                  ),
                  AnimatedBuilder(
                    animation: _barController,
                    builder: (context, _) => Text(
                      '${(_barController.value * 100).round()}%',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                        fontSize: 14,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              AnimatedBuilder(
                animation: _barController,
                builder: (context, _) => ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: LinearProgressIndicator(
                    value: _barController.value,
                    minHeight: 8,
                    backgroundColor: Colors.white12,
                    valueColor: const AlwaysStoppedAnimation<Color>(
                      Color(0xFF10B981),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              for (final step in ScanStep.values) _buildStepRow(step),
              const SizedBox(height: 16),
              const Text(
                'Hasil pindai',
                style: TextStyle(
                  color: Colors.white38,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              _buildSkeleton(widthFactor: 0.85),
              const SizedBox(height: 8),
              _buildSkeleton(widthFactor: 0.6),
              const SizedBox(height: 8),
              _buildSkeleton(widthFactor: 0.72),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStepRow(ScanStep step) {
    final current = widget.state.step;
    final done = widget.state.isComplete || step.index < current.index;
    final active = !widget.state.isComplete && step == current;
    final icon = done
        ? Icons.check_circle_rounded
        : active
            ? Icons.radio_button_checked_rounded
            : Icons.radio_button_unchecked_rounded;
    final color = done
        ? const Color(0xFF10B981)
        : active
            ? Colors.white
            : Colors.white38;

    Widget row = Row(
      children: [
        Icon(icon, color: color, size: 20),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            step.label,
            style: TextStyle(
              color: active
                  ? Colors.white
                  : done
                      ? Colors.white70
                      : Colors.white38,
              fontWeight: active ? FontWeight.w700 : FontWeight.w500,
              fontSize: 13.5,
            ),
          ),
        ),
      ],
    );

    // Tahap aktif berdenyut pelan (opacity saja) supaya terlihat hidup
    // tanpa memicu layout ulang tiap frame.
    if (active) {
      row = AnimatedBuilder(
        animation: _shimmer,
        builder: (context, child) =>
            Opacity(opacity: _shimmer.value, child: child),
        child: row,
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: row,
    );
  }

  Widget _buildSkeleton({required double widthFactor}) {
    return AnimatedBuilder(
      animation: _shimmer,
      builder: (context, _) => Opacity(
        opacity: _shimmer.value * 0.55,
        child: FractionallySizedBox(
          alignment: Alignment.centerLeft,
          widthFactor: widthFactor,
          child: Container(
            height: 10,
            decoration: BoxDecoration(
              color: Colors.white24,
              borderRadius: BorderRadius.circular(999),
            ),
          ),
        ),
      ),
    );
  }
}
