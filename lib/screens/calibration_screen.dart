import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../models/answer_key_model.dart';
import '../models/layout_config_model.dart';
import '../providers/app_state_provider.dart';
import '../services/omr_processor_service.dart';

enum _LjkAreaKind {
  header('Kotak Nama (OCR)', Color(0xFF2563EB)),
  classBox('Kotak Kelas (OCR)', Color(0xFF0EA5E9)),
  packageBox('Kotak Paket A/B (OCR)', Color(0xFF0284C7)),
  identityClassGrid('Grid Kelas (OMR)', Color(0xFF2563EB)),
  identityAbsenGrid('Grid No. Absen (OMR)', Color(0xFF0EA5E9)),
  identityNameGrid('Grid Huruf Nama (OMR)', Color(0xFF6366F1)),
  identityPackageGrid('Grid Paket A/B (OMR)', Color(0xFF0284C7)),
  pgBiasa('Blok PG Biasa', Color(0xFF10B981)),
  pgKompleks('Blok PG Kompleks', Color(0xFF7C3AED)),
  benarSalah('Blok Benar/Salah', Color(0xFFD97706)),
  menjodohkan('Blok Menjodohkan', Color(0xFFDC2626));

  const _LjkAreaKind(this.label, this.color);

  final String label;
  final Color color;
}

/// Interactive visual bounding-box calibration screen supporting:
/// - Mode A: Pencil 2B Handwriting OCR (`Kotak Nama` + `Kotak Kelas`)
/// - Mode B: OMR Identity Bubble Grid (`Grid Kelas`, `Grid Absen`, `Grid Huruf Nama`)
class CalibrationScreen extends StatefulWidget {
  const CalibrationScreen({
    super.key,
    required this.provider,
  });

  final AppStateProvider provider;

  @override
  State<CalibrationScreen> createState() => _CalibrationScreenState();
}

class _CalibrationScreenState extends State<CalibrationScreen> {
  late LayoutConfig _layout;
  _LjkAreaKind _selectedArea = _LjkAreaKind.pgBiasa;
  Uint8List? _sampleImageBytes;
  bool _isSaving = false;
  bool _isTestingSample = false;

  @override
  void initState() {
    super.initState();
    _layout = widget.provider.layoutConfig;
  }

  List<_LjkAreaKind> get _visibleAreas {
    final identityZones = _layout.identityMode == IdentityReadMode.pencilHandwriting
        ? const <_LjkAreaKind>[
            _LjkAreaKind.header,
            _LjkAreaKind.classBox,
            _LjkAreaKind.packageBox,
          ]
        : const <_LjkAreaKind>[
            _LjkAreaKind.identityClassGrid,
            _LjkAreaKind.identityAbsenGrid,
            _LjkAreaKind.identityNameGrid,
            _LjkAreaKind.identityPackageGrid,
          ];
    return <_LjkAreaKind>[
      ...identityZones,
      _LjkAreaKind.pgBiasa,
      _LjkAreaKind.pgKompleks,
      _LjkAreaKind.benarSalah,
      _LjkAreaKind.menjodohkan,
    ];
  }

  NormalizedRect _rectFor(_LjkAreaKind kind) {
    return switch (kind) {
      _LjkAreaKind.header => _layout.headerRect,
      _LjkAreaKind.classBox => _layout.classBoxRect,
      _LjkAreaKind.packageBox => _layout.packageBoxRect,
      _LjkAreaKind.identityClassGrid => _layout.identityClassGridRect,
      _LjkAreaKind.identityAbsenGrid => _layout.identityAbsenGridRect,
      _LjkAreaKind.identityNameGrid => _layout.identityNameGridRect,
      _LjkAreaKind.identityPackageGrid => _layout.identityPackageGridRect,
      _LjkAreaKind.pgBiasa => _layout.pgBiasaRect,
      _LjkAreaKind.pgKompleks => _layout.pgKompleksRect,
      _LjkAreaKind.benarSalah => _layout.benarSalahRect,
      _LjkAreaKind.menjodohkan => _layout.menjodohkanRect,
    };
  }

  void _updateRect(_LjkAreaKind kind, NormalizedRect updated) {
    setState(() {
      _layout = switch (kind) {
        _LjkAreaKind.header => _layout.copyWith(headerRect: updated),
        _LjkAreaKind.classBox => _layout.copyWith(classBoxRect: updated),
        _LjkAreaKind.packageBox => _layout.copyWith(packageBoxRect: updated),
        _LjkAreaKind.identityClassGrid =>
          _layout.copyWith(identityClassGridRect: updated),
        _LjkAreaKind.identityAbsenGrid =>
          _layout.copyWith(identityAbsenGridRect: updated),
        _LjkAreaKind.identityNameGrid =>
          _layout.copyWith(identityNameGridRect: updated),
        _LjkAreaKind.identityPackageGrid =>
          _layout.copyWith(identityPackageGridRect: updated),
        _LjkAreaKind.pgBiasa => _layout.copyWith(pgBiasaRect: updated),
        _LjkAreaKind.pgKompleks => _layout.copyWith(pgKompleksRect: updated),
        _LjkAreaKind.benarSalah => _layout.copyWith(benarSalahRect: updated),
        _LjkAreaKind.menjodohkan => _layout.copyWith(menjodohkanRect: updated),
      };
    });
  }

  void _switchIdentityMode(IdentityReadMode mode) {
    setState(() {
      _layout = _layout.copyWith(identityMode: mode);
      if (!_visibleAreas.contains(_selectedArea)) {
        _selectedArea = _visibleAreas.first;
      }
    });
  }

  Future<void> _pickSampleImage(ImageSource source) async {
    try {
      final picked = await ImagePicker().pickImage(
        source: source,
        imageQuality: 90,
      );
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
      if (!mounted) return;
      setState(() => _sampleImageBytes = bytes);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal memuat gambar contoh: $e')),
      );
    }
  }

  Future<void> _testSampleCalibration() async {
    final sample = _sampleImageBytes;
    if (sample == null || _isTestingSample) return;
    setState(() => _isTestingSample = true);
    try {
      final activePkg = widget.provider.activePackage;
      final activeKey = widget.provider.answerKeyConfig.forPackage(activePkg);
      final result = await OmrProcessorService().processImage(
        imageBytes: sample,
        answerKey: activeKey,
        layoutConfig: _layout,
        fillThreshold: widget.provider.answerKeyConfig.fillThreshold,
      );
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Hasil Uji Kalibrasi (${activePkg.label})'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Terdeteksi ${result.totalBenar} Benar · ${result.totalSalah} Salah'
                  '${result.totalNeedsCheck > 0 ? " (${result.totalNeedsCheck} perlu cek)" : ""}',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 6),
                Text(
                  'PG: ${result.pgBiasa.correct}B/${result.pgBiasa.wrong}S · '
                  'PGK: ${result.pgKompleks.correct}B/${result.pgKompleks.wrong}S · '
                  'B/S: ${result.benarSalah.correct}B/${result.benarSalah.wrong}S · '
                  'Jodoh: ${result.menjodohkan.correct}B/${result.menjodohkan.wrong}S',
                  style: const TextStyle(fontSize: 12, color: Color(0xFF475569)),
                ),
                const SizedBox(height: 10),
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Image.memory(
                    result.annotatedImageBytes,
                    fit: BoxFit.contain,
                  ),
                ),
              ],
            ),
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Tutup'),
            ),
          ],
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal menguji kalibrasi: $e')),
      );
    } finally {
      if (mounted) {
        setState(() => _isTestingSample = false);
      }
    }
  }

  Future<void> _saveLayout() async {
    if (_isSaving) return;
    setState(() => _isSaving = true);
    try {
      await widget.provider.updateLayoutConfig(_layout);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Kalibrasi tata letak & mode identitas disimpan.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      Navigator.of(context).pop(true);
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final areas = _visibleAreas;
    final activeKind = areas.contains(_selectedArea) ? _selectedArea : areas.first;
    final activeRect = _rectFor(activeKind);

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: const Text('Kalibrasi Tata Letak LJK'),
        actions: [
          IconButton(
            icon: const Icon(Icons.restart_alt_rounded),
            tooltip: 'Reset Default',
            onPressed: () =>
                setState(() => _layout = LayoutConfig.defaults()),
          ),
        ],
      ),
      body: Column(
        children: [
          // Identity Mode Selector (Mode A vs Mode B)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
            child: SegmentedButton<IdentityReadMode>(
              segments: const [
                ButtonSegment(
                  value: IdentityReadMode.pencilHandwriting,
                  label: Text('Mode A: Tulisan 2B', style: TextStyle(fontSize: 12)),
                  icon: Icon(Icons.edit_note_rounded, size: 18),
                ),
                ButtonSegment(
                  value: IdentityReadMode.omrIdentityGrid,
                  label: Text('Mode B: Grid OMR', style: TextStyle(fontSize: 12)),
                  icon: Icon(Icons.grid_on_rounded, size: 18),
                ),
              ],
              selected: {_layout.identityMode},
              onSelectionChanged: (set) => _switchIdentityMode(set.first),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _pickSampleImage(ImageSource.camera),
                    icon: const Icon(Icons.camera_alt_rounded, size: 18),
                    label: const Text('Foto Contoh'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _pickSampleImage(ImageSource.gallery),
                    icon: const Icon(Icons.photo_library_rounded, size: 18),
                    label: const Text('Dari Galeri'),
                  ),
                ),
                if (_sampleImageBytes != null) ...[
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    onPressed: _isTestingSample ? null : _testSampleCalibration,
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF0F172A),
                    ),
                    icon: _isTestingSample
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.play_arrow_rounded, size: 18),
                    label: const Text('Uji Scan'),
                  ),
                ],
              ],
            ),
          ),
          SizedBox(
            height: 40,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: areas.map((kind) {
                final selected = kind == activeKind;
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    avatar: CircleAvatar(
                      backgroundColor: kind.color,
                      radius: 6,
                    ),
                    label: Text(kind.label),
                    selected: selected,
                    onSelected: (_) => setState(() => _selectedArea = kind),
                  ),
                );
              }).toList(),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: Text(
              'Geser kotak ${activeKind.label} untuk memindahkan, tarik sudut kanan bawah untuk ubah ukuran. '
              '(${(activeRect.left * 100).round()}%, ${(activeRect.top * 100).round()}% | '
              '${(activeRect.width * 100).round()}% × ${(activeRect.height * 100).round()}%)',
              style: const TextStyle(fontSize: 12, color: Color(0xFF475569)),
            ),
          ),

          Expanded(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: AspectRatio(
                  aspectRatio: 1000 / 1400,
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final canvasW = constraints.maxWidth;
                      final canvasH = constraints.maxHeight;

                      return Container(
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: const Color(0xFFCBD5E1),
                            width: 1.5,
                          ),
                          boxShadow: const [
                            BoxShadow(
                              color: Color(0x140F172A),
                              blurRadius: 12,
                              offset: Offset(0, 4),
                            ),
                          ],
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: Stack(
                          children: [
                            if (_sampleImageBytes != null)
                              Positioned.fill(
                                child: Image.memory(
                                  _sampleImageBytes!,
                                  fit: BoxFit.fill,
                                ),
                              )
                            else
                              Positioned.fill(
                                child: _SampleSheetGuideBackground(
                                  mode: _layout.identityMode,
                                ),
                              ),
                            for (final kind in areas)
                              _DraggableZoneBox(
                                kind: kind,
                                rect: _rectFor(kind),
                                layout: _layout,
                                activeKey: widget.provider.answerKeyConfig
                                    .forPackage(widget.provider.activePackage),
                                canvasWidth: canvasW,
                                canvasHeight: canvasH,
                                isSelected: kind == activeKind,
                                onSelect: () =>
                                    setState(() => _selectedArea = kind),
                                onChanged: (r) => _updateRect(kind, r),
                              ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
          decoration: const BoxDecoration(
            color: Colors.white,
            border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
          ),
          child: FilledButton.icon(
            onPressed: _isSaving ? null : _saveLayout,
            icon: const Icon(Icons.save_rounded),
            label: const Text(
              'Simpan Kalibrasi Tata Letak',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF0F172A),
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
          ),
        ),
      ),
    );
  }
}

class _DraggableZoneBox extends StatelessWidget {
  const _DraggableZoneBox({
    required this.kind,
    required this.rect,
    required this.layout,
    required this.activeKey,
    required this.canvasWidth,
    required this.canvasHeight,
    required this.isSelected,
    required this.onSelect,
    required this.onChanged,
  });

  final _LjkAreaKind kind;
  final NormalizedRect rect;
  final LayoutConfig layout;
  final PackageAnswerKey activeKey;
  final double canvasWidth;
  final double canvasHeight;
  final bool isSelected;
  final VoidCallback onSelect;
  final ValueChanged<NormalizedRect> onChanged;

  int get _rows => switch (kind) {
    _LjkAreaKind.pgBiasa =>
      layout.pgBiasaColumnCount > 1
          ? layout.pgBiasaRowsPerColumn
          : activeKey.pgBiasa.length,
    _LjkAreaKind.pgKompleks =>
      layout.pgKompleksTotalRows > activeKey.pgKompleks.length
          ? layout.pgKompleksTotalRows
          : activeKey.pgKompleks.length,
    _LjkAreaKind.benarSalah =>
      layout.benarSalahTotalRows > activeKey.benarSalah.length
          ? layout.benarSalahTotalRows
          : activeKey.benarSalah.length,
    _LjkAreaKind.menjodohkan =>
      layout.menjodohkanTotalRows > activeKey.menjodohkan.length
          ? layout.menjodohkanTotalRows
          : activeKey.menjodohkan.length,
    _LjkAreaKind.identityClassGrid => 6,
    _LjkAreaKind.identityAbsenGrid => 10,
    _LjkAreaKind.identityPackageGrid => 1,
    _ => 0,
  };

  int get _cols => switch (kind) {
    _LjkAreaKind.pgBiasa => 5,
    _LjkAreaKind.pgKompleks => layout.pgKompleksColumnCount,
    _LjkAreaKind.benarSalah => 2,
    _LjkAreaKind.menjodohkan => layout.menjodohkanColumnCount,
    _LjkAreaKind.identityClassGrid => 1,
    _LjkAreaKind.identityAbsenGrid => 2,
    _LjkAreaKind.identityPackageGrid => 2,
    _ => 0,
  };

  int get _colGroups =>
      kind == _LjkAreaKind.pgBiasa ? layout.pgBiasaColumnCount : 1;

  @override
  Widget build(BuildContext context) {
    final left = rect.left * canvasWidth;
    final top = rect.top * canvasHeight;
    final width = rect.width * canvasWidth;
    final height = rect.height * canvasHeight;

    return Positioned(
      left: left,
      top: top,
      width: width,
      height: height,
      child: GestureDetector(
        onTap: onSelect,
        onPanUpdate: (details) {
          onSelect();
          onChanged(
            rect.copyWith(
              left: rect.left + details.delta.dx / canvasWidth,
              top: rect.top + details.delta.dy / canvasHeight,
            ),
          );
        },
        child: Container(
          decoration: BoxDecoration(
            color: kind.color.withValues(alpha: isSelected ? 0.20 : 0.08),
            border: Border.all(
              color: kind.color,
              width: isSelected ? 2.5 : 1.2,
            ),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Stack(
            children: [
              if (_rows > 0 && _cols > 0)
                Positioned.fill(
                  child: CustomPaint(
                    painter: _GridCellsPreviewPainter(
                      rows: _rows,
                      cols: _cols,
                      colGroups: _colGroups,
                      color: kind.color,
                      isSelected: isSelected,
                    ),
                  ),
                ),
              Positioned(
                left: 4,
                top: 3,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: kind.color,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    kind.label,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 9.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              Positioned(
                right: 0,
                bottom: 0,
                child: GestureDetector(
                  onPanUpdate: (details) {
                    onSelect();
                    onChanged(
                      rect.copyWith(
                        width: rect.width + details.delta.dx / canvasWidth,
                        height: rect.height + details.delta.dy / canvasHeight,
                      ),
                    );
                  },
                  child: Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: kind.color,
                      borderRadius: const BorderRadius.only(
                        topLeft: Radius.circular(6),
                      ),
                    ),
                    child: const Icon(
                      Icons.open_in_full_rounded,
                      size: 14,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _GridCellsPreviewPainter extends CustomPainter {
  const _GridCellsPreviewPainter({
    required this.rows,
    required this.cols,
    this.colGroups = 1,
    required this.color,
    required this.isSelected,
  });

  final int rows;
  final int cols;
  final int colGroups;
  final Color color;
  final bool isSelected;

  @override
  void paint(Canvas canvas, Size size) {
    if (rows <= 0 || cols <= 0) return;
    final paint = Paint()
      ..color = color.withValues(alpha: isSelected ? 0.50 : 0.25)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8;

    final rowH = size.height / rows;
    final padY = rowH * 0.16;

    if (colGroups <= 1) {
      final colW = size.width / cols;
      final padX = colW * 0.14;
      for (var r = 0; r < rows; r++) {
        for (var c = 0; c < cols; c++) {
          final rect = Rect.fromLTWH(
            c * colW + padX,
            r * rowH + padY,
            (colW - padX * 2).clamp(2.0, colW),
            (rowH - padY * 2).clamp(2.0, rowH),
          );
          canvas.drawRRect(
            RRect.fromRectAndRadius(rect, const Radius.circular(3)),
            paint,
          );
        }
      }
      return;
    }

    final clusterRatio = colGroups == 3 ? 0.207 : 0.34;
    final subW = size.width * clusterRatio;
    final step = (size.width - subW) / (colGroups - 1);
    final colW = subW / cols;
    final padX = colW * 0.14;

    for (var g = 0; g < colGroups; g++) {
      final groupLeft = g * step;
      for (var r = 0; r < rows; r++) {
        for (var c = 0; c < cols; c++) {
          final rect = Rect.fromLTWH(
            groupLeft + c * colW + padX,
            r * rowH + padY,
            (colW - padX * 2).clamp(2.0, colW),
            (rowH - padY * 2).clamp(2.0, rowH),
          );
          canvas.drawRRect(
            RRect.fromRectAndRadius(rect, const Radius.circular(3)),
            paint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _GridCellsPreviewPainter oldDelegate) {
    return oldDelegate.rows != rows ||
        oldDelegate.cols != cols ||
        oldDelegate.colGroups != colGroups ||
        oldDelegate.color != color ||
        oldDelegate.isSelected != isSelected;
  }
}

class _SampleSheetGuideBackground extends StatelessWidget {
  const _SampleSheetGuideBackground({required this.mode});

  final IdentityReadMode mode;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(0xFFF8FAFC),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Text(
            '${mode.label}\n'
            'Ambil foto LJK kosong atau gunakan tata letak default.\n'
            'Tarik & sesuaikan kotak area agar presisi dengan format kertas LJK.',
            textAlign: TextAlign.center,
            style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
          ),
        ),
      ),
    );
  }
}
