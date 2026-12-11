import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';

import '../models/answer_key_model.dart';
import '../providers/app_state_provider.dart';
import '../widgets/ljk_overlay_painter.dart';
import '../widgets/scan_progress_widget.dart';
import 'scan_result_screen.dart';

/// Live camera viewfinder with TIPE A/B toggle (auto-adapted by LJK OCR),
/// thermal-friendly Auto-Scan (OFF by default so stream & 60fps beam stay idle),
/// automatic torch shutoff right after capture, tap-to-focus, and gallery import.
class ScannerScreen extends StatefulWidget {
  const ScannerScreen({
    super.key,
    required this.provider,
    this.isActiveTab = true,
    this.onShowTutorial,
  });

  final AppStateProvider provider;
  final bool isActiveTab;
  final VoidCallback? onShowTutorial;

  @override
  State<ScannerScreen> createState() => _ScannerScreenState();
}

class _ScannerScreenState extends State<ScannerScreen>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  CameraController? _cameraController;
  PermissionStatus _permissionStatus = PermissionStatus.denied;
  bool _isInitializingCamera = true;
  String? _cameraError;
  // Flash OFF by default to avoid 2B graphite glare and save battery/heat.
  FlashMode _flashMode = FlashMode.off;
  // Auto-Scan OFF by default so continuous YUV streaming does not overheat the phone.
  bool _autoScanEnabled = false;
  bool _isAligned = false;

  late final AnimationController _scanBeamController;
  Offset? _focusPointNormalized;
  Timer? _focusClearTimer;

  bool _isStreaming = false;
  bool _isCapturingAuto = false;
  int _cameraInitEpoch = 0;
  DateTime _lastStreamCheck = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime? _stableSince;
  List<int>? _prevLumaSample;

  // Part C: status progres pemindaian lokal. Hanya berubah dari transisi
  // nyata pipeline (listener provider di bawah) atau dari selesainya
  // processCapturedImage — tidak ada timer / kenaikan progres palsu.
  // ValueNotifier dipakai supaya hanya overlay progres yang rebuild saat
  // tahap berubah, bukan seluruh Stack kamera.
  final ValueNotifier<ScanProgressState> _scanProgress =
      ValueNotifier<ScanProgressState>(const ScanProgressState.initial());

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scanBeamController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2100),
    );
    widget.provider.addListener(_syncScanProgressFromProvider);
    _initCameraWithPermission();
  }

  @override
  void didUpdateWidget(covariant ScannerScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isActiveTab != oldWidget.isActiveTab) {
      if (!widget.isActiveTab) {
        _stopImageStreamSafe();
        _syncBeamAnimation(active: false);
        if (_isAligned && mounted) {
          setState(() => _isAligned = false);
        }
      } else {
        _syncBeamAnimation(active: _shouldAnimateBeam);
        if (_autoScanEnabled && !widget.provider.isProcessingScan) {
          _startAutoScanStream();
        }
      }
    }
  }

  bool get _shouldAnimateBeam => widget.isActiveTab && _autoScanEnabled;

  @override
  void dispose() {
    _cameraInitEpoch++;
    WidgetsBinding.instance.removeObserver(this);
    widget.provider.removeListener(_syncScanProgressFromProvider);
    _scanProgress.dispose();
    _focusClearTimer?.cancel();
    _scanBeamController.dispose();
    _stopImageStreamSafe();
    _cameraController?.dispose();
    super.dispose();
  }

  void _syncBeamAnimation({required bool active}) {
    final reduceMotion = WidgetsBinding
        .instance
        .platformDispatcher
        .accessibilityFeatures
        .disableAnimations;
    if (widget.isActiveTab && active && !reduceMotion) {
      if (!_scanBeamController.isAnimating) {
        _scanBeamController.repeat(reverse: true);
      }
    } else if (_scanBeamController.isAnimating) {
      _scanBeamController.stop();
    }
  }

  /// Menerjemahkan transisi tahap nyata provider
  /// (`processingStep` 1 = OMR, 2 = OCR identitas, 3 = paket / skor)
  /// menjadi status progres lokal. Dipanggil lewat listener provider,
  /// jadi overlay bergerak tepat saat pipeline berpindah tahap.
  void _syncScanProgressFromProvider() {
    if (!mounted) return;
    _setScanProgress(
      ScanProgressState.fromProvider(
        isProcessing: widget.provider.isProcessingScan,
        processingStep: widget.provider.processingStep,
      ),
    );
  }

  void _setScanProgress(ScanProgressState next) {
    // ValueNotifier hanya memberi tahu pendengar bila nilainya berubah
    // (ScanProgressState mengimplementasikan ==), jadi tahap yang sama
    // tidak memicu rebuild berulang.
    _scanProgress.value = next;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final controller = _cameraController;
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      _cameraInitEpoch++;
      if (controller != null && controller.value.isInitialized) {
        _stopImageStreamSafe();
        controller.dispose();
        _cameraController = null;
      }
    } else if (state == AppLifecycleState.resumed &&
        (_cameraController == null ||
            !_cameraController!.value.isInitialized)) {
      _initCameraWithPermission();
    }
  }

  Future<void> _initCameraWithPermission() async {
    final epoch = ++_cameraInitEpoch;
    final previous = _cameraController;
    _cameraController = null;
    if (previous != null) {
      await _stopImageStreamSafe();
      await previous.dispose();
    }
    if (!mounted || epoch != _cameraInitEpoch) return;

    setState(() {
      _isInitializingCamera = true;
      _cameraError = null;
    });

    try {
      final status = await Permission.camera.request();
      if (!mounted || epoch != _cameraInitEpoch) return;
      _permissionStatus = status;

      if (!status.isGranted) {
        setState(() => _isInitializingCamera = false);
        return;
      }

      final cameras = await availableCameras();
      if (!mounted || epoch != _cameraInitEpoch) return;
      if (cameras.isEmpty) {
        setState(() {
          _isInitializingCamera = false;
          _cameraError = 'Tidak ada kamera belakang yang terdeteksi.';
        });
        return;
      }

      final backCamera = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );

      final controller = CameraController(
        backCamera,
        ResolutionPreset.high,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.yuv420,
      );
      await controller.initialize();
      if (!mounted || epoch != _cameraInitEpoch) {
        await controller.dispose();
        return;
      }
      await controller.setFlashMode(_flashMode);

      if (!mounted || epoch != _cameraInitEpoch) {
        await controller.dispose();
        return;
      }

      setState(() {
        _cameraController = controller;
        _isInitializingCamera = false;
      });
      _syncBeamAnimation(active: _shouldAnimateBeam);

      if (widget.isActiveTab && _autoScanEnabled) {
        await _startAutoScanStream();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isInitializingCamera = false;
        _cameraError = 'Kamera tidak tersedia di perangkat ini ($e).';
      });
    }
  }

  Future<void> _startAutoScanStream() async {
    final controller = _cameraController;
    if (!widget.isActiveTab ||
        controller == null ||
        !controller.value.isInitialized ||
        _isStreaming ||
        !_autoScanEnabled ||
        widget.provider.isProcessingScan) {
      return;
    }
    _prevLumaSample = null;
    _stableSince = null;
    try {
      await controller.startImageStream(_onCameraFrame);
      _isStreaming = true;
    } catch (_) {
      _isStreaming = false;
    }
  }

  Future<void> _stopImageStreamSafe() async {
    final controller = _cameraController;
    if (controller != null &&
        controller.value.isInitialized &&
        controller.value.isStreamingImages) {
      try {
        await controller.stopImageStream();
      } catch (_) {}
    }
    _isStreaming = false;
    _stableSince = null;
    _prevLumaSample = null;
  }

  Future<void> _turnOffTorchAfterCapture(CameraController controller) async {
    if (_flashMode == FlashMode.torch) {
      try {
        await controller.setFlashMode(FlashMode.off);
      } catch (_) {}
      if (mounted) {
        setState(() => _flashMode = FlashMode.off);
      } else {
        _flashMode = FlashMode.off;
      }
    }
  }

  void _onCameraFrame(CameraImage image) {
    if (!widget.isActiveTab ||
        !_autoScanEnabled ||
        _isCapturingAuto ||
        widget.provider.isProcessingScan ||
        image.planes.isEmpty) {
      return;
    }

    final now = DateTime.now();
    if (now.difference(_lastStreamCheck).inMilliseconds < 240) return;
    _lastStreamCheck = now;

    final yPlane = image.planes.first;
    final bytes = yPlane.bytes;
    final rowStride = yPlane.bytesPerRow;
    final w = image.width;
    final h = image.height;
    if (w < 16 || h < 16) return;

    const grid = 12;
    final sample = List<int>.filled(grid * grid, 0);
    var minLuma = 255;
    var maxLuma = 0;

    for (var gy = 0; gy < grid; gy++) {
      final py = ((gy + 1) * h) ~/ (grid + 1);
      for (var gx = 0; gx < grid; gx++) {
        final px = ((gx + 1) * w) ~/ (grid + 1);
        final idx = py * rowStride + px;
        final val = idx < bytes.length ? bytes[idx] : 128;
        sample[gy * grid + gx] = val;
        if (val < minLuma) minLuma = val;
        if (val > maxLuma) maxLuma = val;
      }
    }

    final prev = _prevLumaSample;
    _prevLumaSample = sample;
    if (prev == null) return;

    var diffSum = 0;
    var centerSum = 0;
    var centerCount = 0;
    var transitions = 0;

    for (var gy = 0; gy < grid; gy++) {
      for (var gx = 0; gx < grid; gx++) {
        final idx = gy * grid + gx;
        final val = sample[idx];
        diffSum += (val - prev[idx]).abs();
        if (gx >= 2 && gx <= 9 && gy >= 2 && gy <= 9) {
          centerSum += val;
          centerCount++;
        }
        if (gx > 0 && (val - sample[idx - 1]).abs() >= 22) {
          transitions++;
        }
        if (gy > 0 && (val - sample[idx - grid]).abs() >= 22) {
          transitions++;
        }
      }
    }

    final meanDiff = diffSum / sample.length;
    final centerMean = centerCount > 0 ? centerSum / centerCount : 0.0;
    final hasPaperContrast = (maxLuma - minLuma) >= 40;
    final looksLikeLjkSheet = centerMean >= 95 && transitions >= 14;
    final steadyNow =
        meanDiff < 6.5 && hasPaperContrast && looksLikeLjkSheet;

    if (steadyNow) {
      _stableSince ??= now;
      if (!_isAligned && mounted) {
        setState(() => _isAligned = true);
      }
      if (now.difference(_stableSince!).inMilliseconds >= 800) {
        _triggerAutoCapture();
      }
    } else {
      _stableSince = null;
      if (_isAligned && mounted) {
        setState(() => _isAligned = false);
      }
    }
  }

  Future<void> _triggerAutoCapture() async {
    final controller = _cameraController;
    if (_isCapturingAuto ||
        controller == null ||
        !controller.value.isInitialized) {
      return;
    }
    _isCapturingAuto = true;
    try {
      await _stopImageStreamSafe();
      try {
        await controller.setFocusMode(FocusMode.locked);
      } catch (_) {}
      await HapticFeedback.mediumImpact();
      await SystemSound.play(SystemSoundType.click);
      final xfile = await controller.takePicture();
      await _turnOffTorchAfterCapture(controller);
      try {
        await controller.setFocusMode(FocusMode.auto);
      } catch (_) {}
      final bytes = await File(xfile.path).readAsBytes();
      await _processAndNavigate(bytes);
    } catch (e) {
      _showError('Gagal auto-capture: $e');
    } finally {
      _isCapturingAuto = false;
      if (mounted && _autoScanEnabled) {
        await _startAutoScanStream();
      }
    }
  }

  Future<void> _toggleAutoScan() async {
    final next = !_autoScanEnabled;
    setState(() {
      _autoScanEnabled = next;
      if (!next) _isAligned = false;
    });
    _syncBeamAnimation(active: _shouldAnimateBeam);
    if (next) {
      await _startAutoScanStream();
    } else {
      await _stopImageStreamSafe();
    }
  }

  Future<void> _cycleFlash() async {
    final nextMode = switch (_flashMode) {
      FlashMode.off => FlashMode.auto,
      FlashMode.auto => FlashMode.torch,
      _ => FlashMode.off,
    };
    setState(() => _flashMode = nextMode);
    final controller = _cameraController;
    if (controller != null && controller.value.isInitialized) {
      try {
        await controller.setFlashMode(nextMode);
      } catch (_) {}
    }
  }

  Future<void> _captureFromCamera() async {
    final controller = _cameraController;
    if (controller == null ||
        !controller.value.isInitialized ||
        widget.provider.isProcessingScan ||
        _isCapturingAuto) {
      return;
    }

    await _stopImageStreamSafe();
    await HapticFeedback.mediumImpact();
    await SystemSound.play(SystemSoundType.click);
    try {
      try {
        await controller.setFocusMode(FocusMode.locked);
      } catch (_) {}
      final xfile = await controller.takePicture();
      await _turnOffTorchAfterCapture(controller);
      try {
        await controller.setFocusMode(FocusMode.auto);
      } catch (_) {}
      final bytes = await File(xfile.path).readAsBytes();
      await _processAndNavigate(bytes);
    } catch (e) {
      _showError('Gagal mengambil gambar: $e');
    } finally {
      if (mounted && _autoScanEnabled) {
        await _startAutoScanStream();
      }
    }
  }

  Future<void> _pickFromGallery() async {
    if (widget.provider.isProcessingScan) return;
    await _stopImageStreamSafe();
    try {
      final picked = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        imageQuality: 95,
      );
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
      await _processAndNavigate(bytes);
    } catch (e) {
      _showError('Gagal membuka gambar galeri: $e');
    } finally {
      if (mounted && _autoScanEnabled) {
        await _startAutoScanStream();
      }
    }
  }

  Future<void> _handleViewfinderTap(
    TapUpDetails details,
    BoxConstraints constraints,
  ) async {
    final controller = _cameraController;
    if (controller == null || !controller.value.isInitialized) return;
    final dx = (details.localPosition.dx / constraints.maxWidth).clamp(0.05, 0.95);
    final dy =
        (details.localPosition.dy / constraints.maxHeight).clamp(0.05, 0.95);
    final normalized = Offset(dx, dy);

    _focusClearTimer?.cancel();
    setState(() => _focusPointNormalized = normalized);
    _focusClearTimer = Timer(const Duration(milliseconds: 950), () {
      if (mounted) {
        setState(() => _focusPointNormalized = null);
      }
    });

    try {
      await controller.setFocusPoint(normalized);
      await controller.setExposurePoint(normalized);
    } catch (_) {}
  }

  void _showActiveKeysPeek() {
    final activePkg = widget.provider.activePackage;
    final pkgKey = widget.provider.answerKeyConfig.forPackage(activePkg);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: activePkg == ExamPackage.tipeA
                            ? const Color(0xFF1D4ED8)
                            : const Color(0xFF4F46E5),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        activePkg.label,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w800,
                          fontSize: 12,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: Text(
                        'Kunci Jawaban Aktif',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                _KeyPreviewRow('PG Biasa (1–15)', pkgKey.pgBiasa.join(', ')),
                _KeyPreviewRow(
                  'PG Kompleks (16–25)',
                  pkgKey.pgKompleks
                      .asMap()
                      .entries
                      .map((e) => '${16 + e.key}:${(e.value.toList()..sort()).join(",")}')
                      .join(' | '),
                ),
                _KeyPreviewRow(
                  'Benar / Salah (26–30)',
                  pkgKey.benarSalah.join(', '),
                ),
                _KeyPreviewRow(
                  'Menjodohkan (31–35)',
                  pkgKey.menjodohkan.join(', '),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _processAndNavigate(Uint8List bytes) async {
    // Matikan dulu beam pindai: repaint CustomPaint tiap frame selama
    // pemrosesan bersaing dengan pratinjau kamera + OCR. Indikator
    // pemrosesan sekarang overlay progres bertahap di bawah.
    _syncBeamAnimation(active: false);
    // Publikasikan tahap nyata pertama, lalu yield satu giliran event
    // loop supaya overlay sempat menggambar frame pertamanya SEBELUM
    // pekerjaan berat (OMR isolate + persiapan gambar OCR di isolate
    // utama) dimulai. Tanpa yield ini, label tahap pertama bisa tidak
    // pernah ter-paint sampai pekerjaan selesai.
    _setScanProgress(
      const ScanProgressState(step: ScanStep.membacaJawaban, progress: 0.25),
    );
    await Future<void>.delayed(Duration.zero);
    try {
      final draft = await widget.provider.processCapturedImage(bytes);
      if (!mounted) return;

      // Unknown / low-confidence identity (confidence < 0.68 or margin
      // < 0.08, or no student identified at all) gets the alert sound; the
      // result screen then forces an explicit student pick.
      if (draft.hasConfidentIdentity) {
        await SystemSound.play(SystemSoundType.click);
      } else {
        await SystemSound.play(SystemSoundType.alert);
        await HapticFeedback.heavyImpact();
      }

      if (!mounted) return;

      // Draf selesai: tampilkan status 100% satu frame (yield di bawah)
      // sebelum pindah ke layar hasil — tempat guru benar-benar menyimpan.
      // Provider sudah mematikan isProcessingScan di finally-nya, jadi
      // overlay tetap terlihat lewat kondisi progress >= 1.0 di build().
      _setScanProgress(
        const ScanProgressState(step: ScanStep.menyimpanHasil, progress: 1.0),
      );
      await Future<void>.delayed(Duration.zero);

      if (!mounted) return;
      final saved = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => ScanResultScreen(
            provider: widget.provider,
            draft: draft,
          ),
        ),
      );
      if (saved == true && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Hasil LJK disimpan. Siap memindai lembar berikutnya.'),
            behavior: SnackBarBehavior.floating,
            duration: Duration(seconds: 2),
          ),
        );
      }
    } catch (e) {
      _showError('Gagal memproses LJK: $e');
    } finally {
      _setScanProgress(const ScanProgressState.initial());
      if (mounted) {
        _syncBeamAnimation(active: _shouldAnimateBeam);
      }
    }
  }

  void _showError(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: const Color(0xFFEF4444),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  IconData get _flashIcon => switch (_flashMode) {
        FlashMode.torch => Icons.flash_on_rounded,
        FlashMode.off => Icons.flash_off_rounded,
        _ => Icons.flash_auto_rounded,
      };

  String get _flashLabel => switch (_flashMode) {
        FlashMode.torch => 'Nyala',
        FlashMode.off => 'OFF (2B)',
        _ => 'Auto',
      };

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.provider,
      builder: (context, _) {
        final activePkg = widget.provider.activePackage;
        final scanned = widget.provider.scannedCount;
        final total = widget.provider.totalStudents > 0
            ? widget.provider.totalStudents
            : 216;

        return Scaffold(
          backgroundColor: const Color(0xFF0F172A),
          body: Stack(
            fit: StackFit.expand,
            children: [
              _buildCameraViewport(),

              Positioned.fill(
                child: LayoutBuilder(
                  builder: (context, constraints) => GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onTapUp: (details) =>
                        _handleViewfinderTap(details, constraints),
                    child: AnimatedBuilder(
                      animation: _scanBeamController,
                      builder: (context, _) => CustomPaint(
                        painter: LjkOverlayPainter(
                          isAligned: _isAligned,
                          layoutConfig: widget.provider.layoutConfig,
                          scanProgress: _shouldAnimateBeam
                              ? _scanBeamController.value
                              : null,
                          focusPointNormalized: _focusPointNormalized,
                        ),
                      ),
                    ),
                  ),
                ),
              ),

              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: SafeArea(
                  bottom: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: _PackageToggleBar(
                                activePackage: activePkg,
                                onChanged: widget.provider.setActivePackage,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Material(
                              color: _flashMode == FlashMode.torch
                                  ? const Color(0xFFD97706)
                                  : const Color(0xCC1E293B),
                              borderRadius: BorderRadius.circular(12),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(12),
                                onTap: _cycleFlash,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 10,
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        _flashIcon,
                                        color: Colors.white,
                                        size: 18,
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        _flashLabel,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xCC0F172A),
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(color: Colors.white24),
                              ),
                              child: Text(
                                'Terscan: $scanned / $total',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  fontFeatures: [FontFeature.tabularFigures()],
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 9,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xCC1E3A8A),
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(
                                  color: const Color(0x6693C5FD),
                                ),
                              ),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.auto_fix_high_rounded,
                                    color: Color(0xFF93C5FD),
                                    size: 13,
                                  ),
                                  SizedBox(width: 4),
                                  Text(
                                    'Auto Tipe A/B',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const Spacer(),
                            Material(
                              color: _autoScanEnabled
                                  ? const Color(0xFF059669)
                                  : const Color(0xCC1E293B),
                              borderRadius: BorderRadius.circular(999),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(999),
                                onTap: _toggleAutoScan,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 11,
                                    vertical: 5,
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        _autoScanEnabled
                                            ? Icons.auto_awesome_rounded
                                            : Icons.touch_app_rounded,
                                        color: Colors.white,
                                        size: 14,
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        _autoScanEnabled
                                            ? 'Auto: ON'
                                            : 'Auto: OFF',
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            if (widget.onShowTutorial != null) ...[
                              const SizedBox(width: 6),
                              Tooltip(
                                message: 'Panduan Scan LJK',
                                child: Material(
                                  color: const Color(0xCC0F172A),
                                  shape: const CircleBorder(),
                                  child: InkWell(
                                    customBorder: const CircleBorder(),
                                    onTap: widget.onShowTutorial,
                                    child: const Padding(
                                      padding: EdgeInsets.all(6),
                                      child: Icon(
                                        Icons.help_outline_rounded,
                                        color: Colors.white,
                                        size: 17,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              Positioned(
                left: 0,
                right: 0,
                bottom: 18,
                child: SafeArea(
                  top: false,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton.filledTonal(
                            onPressed: widget.provider.isProcessingScan
                                ? null
                                : _pickFromGallery,
                            style: IconButton.styleFrom(
                              backgroundColor: const Color(0xCC1E293B),
                              foregroundColor: Colors.white,
                              minimumSize: const Size(52, 52),
                            ),
                            icon: const Icon(Icons.photo_library_rounded),
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            'Galeri',
                            style:
                                TextStyle(color: Colors.white70, fontSize: 11),
                          ),
                        ],
                      ),
                      GestureDetector(
                        onTap: (_cameraController != null &&
                                _cameraController!.value.isInitialized &&
                                !widget.provider.isProcessingScan)
                            ? _captureFromCamera
                            : null,
                        child: Container(
                          width: 78,
                          height: 78,
                          padding: const EdgeInsets.all(5),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: _isAligned
                                  ? const Color(0xFF10B981)
                                  : Colors.white,
                              width: 4,
                            ),
                          ),
                          child: Container(
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: activePkg == ExamPackage.tipeA
                                  ? const Color(0xFF1D4ED8)
                                  : const Color(0xFF7C3AED),
                            ),
                            child: const Icon(
                              Icons.camera_alt_rounded,
                              color: Colors.white,
                              size: 30,
                            ),
                          ),
                        ),
                      ),
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton.filledTonal(
                            onPressed: _showActiveKeysPeek,
                            style: IconButton.styleFrom(
                              backgroundColor: const Color(0xCC1E293B),
                              foregroundColor: Colors.white,
                              minimumSize: const Size(52, 52),
                            ),
                            icon: const Icon(Icons.key_rounded),
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            'Cek Kunci',
                            style:
                                TextStyle(color: Colors.white70, fontSize: 11),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),

              // Overlay progres bertahap (Part C). ValueListenableBuilder
              // membuat hanya overlay ini yang rebuild saat tahap berubah,
              // bukan seluruh Stack kamera. Terlihat selama provider
              // memproses, plus satu frame pada 100% untuk serah-terima
              // draf (provider sudah mematikan isProcessingScan saat
              // draf kembali, jadi kondisi lokal ini yang menahannya).
              Positioned.fill(
                child: ValueListenableBuilder<ScanProgressState>(
                  valueListenable: _scanProgress,
                  builder: (context, progress, _) {
                    final visible = widget.provider.isProcessingScan ||
                        progress.progress >= 1.0;
                    if (!visible) return const SizedBox.shrink();
                    return AbsorbPointer(
                      child: ScanProgressWidget(state: progress),
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildCameraViewport() {
    if (_isInitializingCamera) {
      return const Center(
        child: CircularProgressIndicator(color: Colors.white),
      );
    }

    if (!_permissionStatus.isGranted) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.no_photography_rounded,
                color: Colors.white70,
                size: 56,
              ),
              const SizedBox(height: 12),
              const Text(
                'Izin Kamera Diperlukan',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Aktifkan izin kamera untuk memindai LJK secara offline.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white70),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _initCameraWithPermission,
                icon: const Icon(Icons.camera_alt_rounded),
                label: const Text('Izinkan Kamera'),
              ),
            ],
          ),
        ),
      );
    }

    if (_cameraError != null ||
        _cameraController == null ||
        !_cameraController!.value.isInitialized) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            _cameraError ?? 'Kamera tidak siap.',
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white70),
          ),
        ),
      );
    }

    return Center(child: CameraPreview(_cameraController!));
  }
}

class _PackageToggleBar extends StatelessWidget {
  const _PackageToggleBar({
    required this.activePackage,
    required this.onChanged,
  });

  final ExamPackage activePackage;
  final ValueChanged<ExamPackage> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: const Color(0xCC1E293B),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white24),
      ),
      child: Row(
        children: [
          _buildSegment(
            package: ExamPackage.tipeA,
            label: 'TIPE A',
            selectedColor: const Color(0xFF1D4ED8),
          ),
          const SizedBox(width: 4),
          _buildSegment(
            package: ExamPackage.tipeB,
            label: 'TIPE B',
            selectedColor: const Color(0xFF7C3AED),
          ),
        ],
      ),
    );
  }

  Widget _buildSegment({
    required ExamPackage package,
    required String label,
    required Color selectedColor,
  }) {
    final selected = activePackage == package;
    return Expanded(
      child: GestureDetector(
        onTap: () => onChanged(package),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: selected ? selectedColor : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: TextStyle(
              color: selected ? Colors.white : Colors.white70,
              fontWeight: FontWeight.w800,
              fontSize: 13,
              letterSpacing: 0.4,
            ),
          ),
        ),
      ),
    );
  }
}

class _KeyPreviewRow extends StatelessWidget {
  const _KeyPreviewRow(this.title, this.value);

  final String title;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: Color(0xFF475569),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: Color(0xFF0F172A),
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}
