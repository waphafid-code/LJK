import 'package:flutter/material.dart';

import '../models/answer_key_model.dart';
import '../models/scan_result_model.dart';
import '../models/student_model.dart';
import '../providers/app_state_provider.dart';
import '../services/omr_processor_service.dart';
import '../widgets/question_breakdown_card.dart';
import '../widgets/student_picker_sheet.dart';

/// Displays detected identity, 4-type breakdown score, zoomable annotated LJK preview,
/// PERLU_CEK warning banner, 1-tap question grid manual audit, and duplicate-safe save flow.
class ScanResultScreen extends StatefulWidget {
  const ScanResultScreen({
    super.key,
    required this.provider,
    required this.draft,
  });

  final AppStateProvider provider;
  final PendingScanDraft draft;

  @override
  State<ScanResultScreen> createState() => _ScanResultScreenState();
}

class _ScanResultScreenState extends State<ScanResultScreen> {
  Student? _selectedStudent;
  late ExamPackage _packageType;
  late OmrProcessingResult _omrResult;
  late Map<int, Set<String>> _selectedByQuestion;
  late Set<int> _needsCheckNumbers;
  bool _isReprocessing = false;
  bool _isSaving = false;
  bool _hasManualEdits = false;
  bool _studentConfirmed = true;

  /// True once the teacher explicitly kept the toggle key on a package
  /// conflict ("Tetap ..."), dismissing the conflict banner for this sheet.
  /// The sheet stays graded with the toggle key; the banner does not return
  /// unless the package is switched again.
  bool _packageConflictAcknowledged = false;

  @override
  void initState() {
    super.initState();
    _selectedStudent = widget.draft.selectedStudent;
    _packageType = widget.draft.packageType;
    _studentConfirmed = !widget.draft.requiresManualStudentConfirmation;
    _initFromOmr(widget.draft.omrResult);
  }

  void _initFromOmr(OmrProcessingResult omr) {
    _omrResult = omr;
    _hasManualEdits = false;
    _selectedByQuestion = <int, Set<String>>{
      for (final d in omr.details) d.number: Set<String>.from(d.detectedOptions),
    };
    _needsCheckNumbers = omr.details
        .where((d) => d.needsCheck || d.status == AnswerStatus.needsCheck)
        .map((d) => d.number)
        .toSet();
  }

  Future<void> _pickStudent() async {
    // When the sheet's class could not be read, never fall back to a
    // default class (previously the picker opened on all 216 students,
    // with X E.1 first in line): the teacher must pick the class first,
    // then only that class's 36 students are shown.
    final classUnknown = widget.draft.ocrMatch.detectedClass == null &&
        _selectedStudent == null;
    final chosen = await StudentPickerSheet.show(
      context,
      students: widget.provider.students,
      scanHistory: widget.provider.scanHistory,
      // Class-filtered full picker, starting from the detected class so the
      // teacher only sees the relevant class first. Never pre-fills a student.
      initialClass:
          widget.draft.ocrMatch.detectedClass ?? _selectedStudent?.kelas,
      selectedStudentId: _selectedStudent?.id,
      requireClassFirst: classUnknown,
    );
    if (chosen != null && mounted) {
      setState(() {
        _selectedStudent = chosen;
        _studentConfirmed = true;
      });
    }
  }

  /// One-tap pick from the top-3 OCR candidates. This is the primary path
  /// out of the unknown-identity state and counts as explicit confirmation.
  void _pickTopCandidate(Student candidate) {
    setState(() {
      _selectedStudent = candidate;
      _studentConfirmed = true;
    });
  }

  Future<void> _switchPackage(ExamPackage pkg) async {
    if (pkg == _packageType || _isReprocessing) return;
    if (_hasManualEdits) {
      final confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Ganti Paket & Reset Koreksi Manual?'),
          content: Text(
            'Mengganti kunci ke ${pkg.label} akan menghitung ulang hasil scan dari awal dan menghapus koreksi manual pada lembar ini.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Batal'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF0F172A),
              ),
              child: Text('Ganti ke ${pkg.label}'),
            ),
          ],
        ),
      );
      if (confirm != true) return;
    }
    setState(() => _isReprocessing = true);
    try {
      final newOmr = await widget.provider.reprocessForPackage(
        widget.draft.originalImageBytes,
        pkg,
      );
      if (!mounted) return;
      widget.provider.setActivePackage(pkg);
      setState(() {
        _packageType = pkg;
        _initFromOmr(newOmr);
      });
    } finally {
      if (mounted) {
        setState(() => _isReprocessing = false);
      }
    }
  }

  Future<void> _editQuestionManual(QuestionDetailResult detail) async {
    final List<String> availableOptions = switch (detail.type) {
      QuestionType.pgBiasa || QuestionType.pgKompleks => const [
          'A',
          'B',
          'C',
          'D',
          'E',
        ],
      QuestionType.benarSalah => const ['B', 'S'],
      QuestionType.menjodohkan =>
        widget.provider.layoutConfig.menjodohkanColumnCount == 6
            ? const ['A', 'B', 'C', 'D', 'E', 'F']
            : const ['A', 'B', 'C', 'D', 'E'],
    };

    final current = Set<String>.from(
      _selectedByQuestion[detail.number] ?? detail.detectedOptions,
    );

    final updatedSet = await showModalBottomSheet<Set<String>>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        var working = Set<String>.from(current);
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            final isMulti = detail.type == QuestionType.pgKompleks;
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Koreksi Manual No. ${detail.number} (${detail.type.shortLabel})',
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                        ),
                        Text(
                          'Kunci: ${(detail.expectedOptions.toList()..sort()).join(",")}',
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF10B981),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    if (isMulti) ...[
                      Builder(
                        builder: (_) {
                          final matched = working
                              .intersection(detail.expectedOptions)
                              .length;
                          final totalExp = detail.expectedOptions.length;
                          final extra = working
                              .difference(detail.expectedOptions)
                              .length;
                          final exact = matched == totalExp && extra == 0;
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: exact
                                    ? const Color(0xFFECFDF5)
                                    : const Color(0xFFFFFBEB),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: exact
                                      ? const Color(0xFF10B981)
                                      : const Color(0xFFF59E0B),
                                ),
                              ),
                              child: Text(
                                extra > 0
                                    ? 'Kecocokan: Benar $matched/$totalExp (+$extra keliru)'
                                    : 'Kecocokan: Benar $matched/$totalExp jawaban kunci',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: exact
                                      ? const Color(0xFF047857)
                                      : const Color(0xFFB45309),
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ],
                    Text(
                      isMulti
                          ? 'Pilih satu atau lebih opsi jawaban siswa, lalu ketuk Terapkan.'
                          : 'Ketuk pilihan jawaban siswa (1 ketukan langsung tersimpan):',
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: Color(0xFF64748B),
                      ),
                    ),
                    if (detail.fillRatios.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: (detail.fillRatios.entries.toList()
                              ..sort((a, b) => a.key.compareTo(b.key)))
                            .map((entry) {
                          final pct = (entry.value * 100).round();
                          final isDark = entry.value >=
                              widget.provider.answerKeyConfig.fillThreshold;
                          return Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: isDark
                                  ? const Color(0xFF0F172A)
                                  : const Color(0xFFF1F5F9),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              '${entry.key}: $pct%',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: isDark
                                    ? Colors.white
                                    : const Color(0xFF475569),
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                    ],
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        ...availableOptions.map((opt) {
                          final selected = working.contains(opt);
                          return ChoiceChip(
                            label: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              child: Text(
                                opt,
                                style: TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 15,
                                  color: selected
                                      ? Colors.white
                                      : const Color(0xFF0F172A),
                                ),
                              ),
                            ),
                            selected: selected,
                            selectedColor: const Color(0xFF0F172A),
                            onSelected: (_) {
                              if (!isMulti) {
                                Navigator.of(ctx).pop(<String>{opt});
                              } else {
                                setModalState(() {
                                  if (selected) {
                                    working.remove(opt);
                                  } else {
                                    working.add(opt);
                                  }
                                });
                              }
                            },
                          );
                        }),
                        ActionChip(
                          avatar: const Icon(Icons.block_rounded, size: 16),
                          label: const Text('Kosong'),
                          onPressed: () =>
                              Navigator.of(ctx).pop(<String>{}),
                        ),
                      ],
                    ),
                    if (isMulti) ...[
                      const SizedBox(height: 16),
                      FilledButton(
                        onPressed: () => Navigator.of(ctx).pop(working),
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFF0F172A),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                        child: const Text('Terapkan Pilihan'),
                      ),
                    ],
                  ],
                ),
              ),
            );
          },
        );
      },
    );

    if (updatedSet == null || !mounted) return;

    _selectedByQuestion[detail.number] = updatedSet;
    _needsCheckNumbers.remove(detail.number);

    final existingRatios = <int, Map<String, double>>{
      for (final d in _omrResult.details)
        if (d.fillRatios.isNotEmpty) d.number: d.fillRatios,
    };

    final updatedOmr = widget.provider.reannotateManualEdits(
      cleanWarpedImageBytes: _omrResult.cleanWarpedImageBytes,
      package: _packageType,
      selectedByQuestion: _selectedByQuestion,
      remainingNeedsCheckNumbers: _needsCheckNumbers,
      usedPerspectiveWarp: _omrResult.usedPerspectiveWarp,
      usedOpenCv: _omrResult.usedOpenCv,
      layoutOverride: _omrResult.effectiveLayout,
      existingFillRatios: existingRatios,
    );

    setState(() {
      _omrResult = updatedOmr;
      _hasManualEdits = true;
    });
  }

  Future<void> _saveAndContinue() async {
    if (_isSaving || _isReprocessing) return;

    final selected = _selectedStudent;
    if (selected == null) {
      // Unknown identity: there is nothing to save yet. The only path
      // forward is picking a student — never save as a fallback student.
      final decision = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Siswa Belum Teridentifikasi'),
          content: const Text(
            'Siswa tidak teridentifikasi — pilih dari 3 kandidat teratas '
            'atau dari daftar siswa sebelum menyimpan.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop('cancel'),
              child: const Text('Batal'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop('pick'),
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF0F172A),
              ),
              child: const Text('Pilih Siswa'),
            ),
          ],
        ),
      );
      if (decision == 'pick' && mounted) {
        await _pickStudent();
      }
      return;
    }

    if (!_studentConfirmed) {
      // Defensive: a selected-but-unconfirmed student (low OCR confidence).
      // "Tetap Simpan" is only offered when OCR actually produced evidence
      // (confidence > 0 and at least one candidate); with confidence 0.0 or
      // no candidates the only path is picking a student.
      final canKeepSaving = widget.draft.ocrMatch.confidence > 0.0 &&
          widget.draft.ocrMatch.topCandidates.isNotEmpty;
      final decision = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Konfirmasi Identitas Siswa'),
          content: Text(
            'Keyakinan OCR rendah (${(widget.draft.ocrMatch.confidence * 100).round()}%). '
            'Pastikan siswa benar-benar ${selected.nama} (${selected.kelas}) '
            'atau pilih dari daftar siswa.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop('pick'),
              child: const Text('Ganti Siswa'),
            ),
            if (canKeepSaving)
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop('confirm'),
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF0F172A),
                ),
                child: const Text('Tetap Simpan'),
              ),
          ],
        ),
      );
      if (decision == 'pick') {
        await _pickStudent();
        return;
      }
      if (decision != 'confirm') return;
      if (!mounted) return;
      setState(() => _studentConfirmed = true);
    }

    if (!mounted) return;
    final student = _selectedStudent;
    if (student == null) return;
    final existing = widget.provider.existingResultFor(student.id);
    if (existing != null) {
      final confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Data Siswa Sudah Ada'),
          content: Text(
            'Data ${student.nama} (${student.kelas}) sudah tercatat '
            '(Benar: ${existing.totalBenar}, Salah: ${existing.totalSalah}). '
            'Timpa dengan hasil scan baru?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Batal'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF0F172A),
              ),
              child: const Text('Timpa Data'),
            ),
          ],
        ),
      );
      if (confirm != true) return;
    }

    setState(() => _isSaving = true);
    try {
      if (student.id != widget.draft.ocrMatch.matchedStudent?.id) {
        widget.provider.learnManualCorrection(
          widget.draft.ocrMatch.rawOcrText,
          student.id,
        );
      }
      final result = ScanResult(
        studentId: student.id,
        nama: student.nama,
        kelas: student.kelas,
        noAbsen: student.noAbsen,
        packageType: _packageType,
        pgBiasa: _omrResult.pgBiasa,
        pgKompleks: _omrResult.pgKompleks,
        benarSalah: _omrResult.benarSalah,
        menjodohkan: _omrResult.menjodohkan,
        scannedAt: DateTime.now(),
        ocrConfidence: widget.draft.ocrMatch.confidence,
        details: _omrResult.details,
      );
      await widget.provider.saveScanResult(result);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // Identity is "confident" only under the provider gate (confidence
    // >= 0.68 and top-2 margin >= 0.08); a bare matcher score is not enough.
    final highConfidence = widget.draft.hasConfidentIdentity;
    final student = _selectedStudent;
    final packageColor = _packageType == ExamPackage.tipeA
        ? const Color(0xFF1D4ED8)
        : const Color(0xFF4F46E5);
    final ambiguousList = _omrResult.details
        .where((d) => d.needsCheck || d.status == AnswerStatus.needsCheck)
        .toList();
    final detectedPkg = widget.draft.detectedSheetPackage;
    final manualPkg = widget.draft.manualTogglePackage;

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: const Text('Hasil Koreksi LJK'),
        centerTitle: false,
      ),
      body: Stack(
        children: [
          SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 108),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Konflik Paket Soal: the sheet's detected package disagrees
                // with the teacher's manual toggle. The sheet is graded
                // with the TOGGLE key (never silently re-graded with the
                // detected key) until the teacher confirms a switch here.
                // The banner stays visible until the active package equals
                // the detected package.
                if (widget.draft.hasPackageConflict &&
                    detectedPkg != null &&
                    !_packageConflictAcknowledged &&
                    _packageType != detectedPkg) ...[
                  Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEF2F2),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFFCA5A5)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Row(
                          children: [
                            Icon(
                              Icons.warning_amber_rounded,
                              color: Color(0xFFDC2626),
                              size: 20,
                            ),
                            SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                'Konflik Paket Soal',
                                style: TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 13,
                                  color: Color(0xFF991B1B),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Toggle: ${manualPkg.label} — Terdeteksi: ${detectedPkg.label}. '
                          'Hasil ini dikoreksi dengan kunci ${manualPkg.label} '
                          '(toggle Anda). Periksa paket soal pada lembar sebelum mengganti kunci.',
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xFF7F1D1D),
                          ),
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: FilledButton(
                                onPressed: () =>
                                    _switchPackage(detectedPkg),
                                style: FilledButton.styleFrom(
                                  backgroundColor: const Color(0xFFDC2626),
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 10,
                                  ),
                                ),
                                child: Text(
                                  'Gunakan ${detectedPkg.label}',
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: OutlinedButton(
                                onPressed: () {
                                  // Keep the toggle key: the sheet is
                                  // already graded with it, so there is
                                  // nothing to re-grade — just dismiss the
                                  // banner for this sheet.
                                  setState(() {
                                    _packageConflictAcknowledged = true;
                                  });
                                },
                                style: OutlinedButton.styleFrom(
                                  foregroundColor:
                                      const Color(0xFF991B1B),
                                  side: const BorderSide(
                                    color: Color(0xFFFCA5A5),
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 10,
                                  ),
                                ),
                                child: Text(
                                  'Tetap ${manualPkg.label}',
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],

                // Unknown identity: no student is selected yet. The teacher
                // must pick one of the top-3 candidates or from the full
                // (class-filtered) list before anything can be saved.
                if (student == null) ...[
                  _UnknownIdentityCard(
                    draft: widget.draft,
                    onPickCandidate: _pickTopCandidate,
                    onPickFromList: _pickStudent,
                  ),
                ] else if (!_studentConfirmed) ...[
                  Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFFBEB),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFFCD34D)),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.person_search_rounded,
                          color: Color(0xFFD97706),
                          size: 20,
                        ),
                        const SizedBox(width: 10),
                        const Expanded(
                          child: Text(
                            'Nama siswa belum terbaca pasti. Ketuk Ganti Siswa untuk memastikan tidak salah masuk ke siswa lain.',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF92400E),
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: _pickStudent,
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                          ),
                          child: const Text('Pilih'),
                        ),
                      ],
                    ),
                  ),
                ],

                // Identity Card (flat Swiss card)
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Column(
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
                              color: highConfidence
                                  ? const Color(0xFFECFDF5)
                                  : const Color(0xFFFFFBEB),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  highConfidence
                                      ? Icons.verified_rounded
                                      : Icons.warning_amber_rounded,
                                  size: 16,
                                  color: highConfidence
                                      ? const Color(0xFF10B981)
                                      : const Color(0xFFF59E0B),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  highConfidence
                                      ? 'Cocok Otomatis (${(widget.draft.ocrMatch.confidence * 100).round()}%)'
                                      : 'Periksa Nama',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: highConfidence
                                        ? const Color(0xFF047857)
                                        : const Color(0xFFB45309),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const Spacer(),
                          InkWell(
                            borderRadius: BorderRadius.circular(10),
                            onTap: () => _switchPackage(
                              _packageType == ExamPackage.tipeA
                                  ? ExamPackage.tipeB
                                  : ExamPackage.tipeA,
                            ),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 7,
                              ),
                              decoration: BoxDecoration(
                                color: packageColor,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    _packageType.label,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: 0.5,
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  const Icon(
                                    Icons.swap_horiz_rounded,
                                    color: Colors.white,
                                    size: 16,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Text(
                        student?.nama ?? 'Siswa tidak teridentifikasi',
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.w800,
                              color: const Color(0xFF0F172A),
                            ),
                      ),
                      if (widget.draft.ocrMatch.rawOcrText.trim().isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          'Bacaan pensil: ${widget.draft.ocrMatch.rawOcrText.replaceAll('\n', ' • ').trim()}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xFF64748B),
                            fontStyle: FontStyle.italic,
                          ),
                        ),
                      ],
                      const SizedBox(height: 8),
                      if (detectedPkg != null) ...[
                        Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF1F5F9),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            'Deteksi LJK: TIPE SOAL ${detectedPkg.shortCode} (ketuk badge kanan atas untuk ubah manual)',
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF475569),
                            ),
                          ),
                        ),
                      ],
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: widget.draft.ocrMatch.detectedClass != null
                                  ? const Color(0xFFDBEAFE)
                                  : const Color(0xFFF1F5F9),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.class_rounded,
                                  size: 15,
                                  color: widget.draft.ocrMatch.detectedClass != null
                                      ? const Color(0xFF1D4ED8)
                                      : const Color(0xFF334155),
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  student == null
                                      ? (widget.draft.ocrMatch.detectedClass !=
                                              null
                                          ? 'Kelas terdeteksi: ${widget.draft.ocrMatch.detectedClass}'
                                          : 'Kelas belum terdeteksi')
                                      : (widget.draft.ocrMatch.detectedClass !=
                                              null
                                          ? 'Kelas: ${student.kelas}'
                                          : student.kelas),
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    color: widget.draft.ocrMatch.detectedClass != null
                                        ? const Color(0xFF1D4ED8)
                                        : const Color(0xFF334155),
                                    fontSize: 13,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (student != null) ...[
                            const SizedBox(width: 8),
                            _InfoChip(
                              icon: Icons.format_list_numbered_rounded,
                              label: 'No. Absen ${student.noAbsen}',
                            ),
                          ],
                          const Spacer(),
                          OutlinedButton.icon(
                            onPressed: _pickStudent,
                            icon: const Icon(Icons.person_search_rounded, size: 18),
                            label: const Text('Ganti Siswa'),
                          ),
                        ],
                      ),
                      // OCR decision log: detected class, confidence, top-2
                      // margin and the top-3 candidates with their scores.
                      const SizedBox(height: 10),
                      Text(
                        _ocrDecisionSummary(widget.draft),
                        style: const TextStyle(
                          fontSize: 11,
                          height: 1.45,
                          color: Color(0xFF64748B),
                        ),
                      ),
                      if (widget.draft.isRescan) ...[
                        const SizedBox(height: 6),
                        const Text(
                          'Pemindaian ulang: siswa ini sudah tersimpan — menyimpan akan menimpa data lama.',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFFB45309),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),

                // PERLU_CEK Warning Banner
                if (ambiguousList.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFFBEB),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFF59E0B)),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(
                          Icons.warning_amber_rounded,
                          color: Color(0xFFD97706),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'PERLU CEK (${ambiguousList.length} nomor): No. '
                            '${ambiguousList.map((e) => e.number).join(", ")} memiliki arsiran ragu-ragu. '
                            'Ketuk nomor soal di bawah untuk koreksi cepat.',
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF92400E),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],

                const SizedBox(height: 16),

                // Score Breakdown Card
                Text(
                  'Rincian Jawaban per Jenis Soal',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: const Color(0xFF0F172A),
                      ),
                ),
                const SizedBox(height: 10),
                QuestionBreakdownCard(
                  pgBiasa: _omrResult.pgBiasa,
                  pgKompleks: _omrResult.pgKompleks,
                  benarSalah: _omrResult.benarSalah,
                  menjodohkan: _omrResult.menjodohkan,
                  totalBenar: _omrResult.totalBenar,
                  totalSalah: _omrResult.totalSalah,
                ),
                const SizedBox(height: 10),
                // OMR engine diagnostics (small text): warp + engine used.
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Text(
                    'Diagnostik OMR — Mesin: ${_omrResult.usedOpenCv ? 'OpenCV' : 'Dart (fallback)'}'
                    ' • Warp perspektif: ${_omrResult.usedPerspectiveWarp ? 'ya' : 'tidak'}'
                    ' • Ambang isi: ${(widget.provider.answerKeyConfig.fillThreshold * 100).round()}%',
                    style: const TextStyle(
                      fontSize: 11,
                      color: Color(0xFF64748B),
                    ),
                  ),
                ),

                // PG Kompleks Partial Match Card ("Benar 1/3", etc.)
                if (_omrResult.details
                    .any((d) => d.type == QuestionType.pgKompleks)) ...[
                  const SizedBox(height: 12),
                  _PgKompleksPartialCard(
                    details: _omrResult.details
                        .where((d) => d.type == QuestionType.pgKompleks)
                        .toList(),
                    onTapQuestion: _editQuestionManual,
                  ),
                ],

                const SizedBox(height: 18),

                // Zoomable LJK Preview
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Pratinjau Visual LJK Terkoreksi',
                        style: Theme.of(context).textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: const Color(0xFF0F172A),
                            ),
                      ),
                    ),
                    const Text(
                      'Cubitan untuk zoom',
                      style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                const Wrap(
                  spacing: 10,
                  runSpacing: 6,
                  children: [
                    _LegendDot(color: Color(0xFF10B981), label: 'Benar'),
                    _LegendDot(color: Color(0xFFEF4444), label: 'Salah / Ganda'),
                    _LegendDot(color: Color(0xFFF59E0B), label: 'Perlu Cek / Kosong'),
                  ],
                ),
                const SizedBox(height: 10),
                Container(
                  height: 360,
                  decoration: BoxDecoration(
                    color: const Color(0xFF0F172A),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: InteractiveViewer(
                    minScale: 1.0,
                    maxScale: 4.5,
                    child: Center(
                      child: Image.memory(
                        _omrResult.annotatedImageBytes,
                        fit: BoxFit.contain,
                      ),
                    ),
                  ),
                ),

                const SizedBox(height: 18),

                // 1-Tap Manual Question Correction Grid
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Koreksi Manual 1-Ketukan (No. 1–${_omrResult.details.length})',
                        style: Theme.of(context).textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: const Color(0xFF0F172A),
                            ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                const Text(
                  'Ketuk nomor soal mana saja untuk mengubah pilihan siswa dan menghitung ulang skor secara langsung.',
                  style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                ),
                const SizedBox(height: 10),
                ...QuestionType.values.map((qType) {
                  final sectionDetails = _omrResult.details
                      .where((d) => d.type == qType)
                      .toList();
                  if (sectionDetails.isEmpty) return const SizedBox.shrink();
                  final firstNum = sectionDetails.first.number;
                  final lastNum = sectionDetails.last.number;
                  final rangeLabel = firstNum == lastNum
                      ? 'No. $firstNum'
                      : 'No. $firstNum–$lastNum';
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF1F5F9),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            '${qType.label} ($rangeLabel)',
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        GridView.builder(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          gridDelegate:
                              const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 5,
                            mainAxisSpacing: 8,
                            crossAxisSpacing: 8,
                            childAspectRatio: 1.08,
                          ),
                          itemCount: sectionDetails.length,
                          itemBuilder: (context, index) {
                            final d = sectionDetails[index];
                            final color = switch (d.status) {
                              AnswerStatus.correct => const Color(0xFF10B981),
                              AnswerStatus.needsCheck ||
                              AnswerStatus.blank =>
                                const Color(0xFFF59E0B),
                              _ => const Color(0xFFEF4444),
                            };
                            final detectedText = d.detectedOptions.isEmpty
                                ? '-'
                                : (d.detectedOptions.toList()..sort()).join(',');
                            final partialShort =
                                d.type == QuestionType.pgKompleks
                                    ? '${d.matchedExpectedCount}/${d.expectedOptions.length}'
                                    : null;
                            return Material(
                              key: ValueKey<String>('question_btn_${d.number}'),
                              color: color.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(10),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(10),
                                onTap: () => _editQuestionManual(d),
                                child: Container(
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                      color: color.withValues(alpha: 0.7),
                                      width: d.needsCheck ? 2 : 1,
                                    ),
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 4,
                                    vertical: 4,
                                  ),
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Text(
                                        '${d.number}',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w800,
                                          color: color,
                                        ),
                                      ),
                                      Text(
                                        detectedText,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          color: Color(0xFF0F172A),
                                        ),
                                      ),
                                      if (d.fillRatios.isNotEmpty)
                                        Text(
                                          'isi maks ${((d.fillRatios.values.reduce((a, b) => a > b ? a : b)) * 100).round()}%',
                                          style: const TextStyle(
                                            fontSize: 9,
                                            fontWeight: FontWeight.w600,
                                            color: Color(0xFF64748B),
                                            fontFeatures: [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                        ),
                                      if (partialShort != null)
                                        Text(
                                          partialShort,
                                          style: TextStyle(
                                            fontSize: 9.5,
                                            fontWeight: FontWeight.w700,
                                            color: color,
                                            fontFeatures: const [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                  );
                }),

                // E. Essay / Uraian OCR & Guide
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Essay Singkat / Uraian (No. 36–40 • ${_packageType.label})',
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'Bacaan OCR Uraian Siswa:',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF334155),
                        ),
                      ),
                      const SizedBox(height: 4),
                      if (widget.draft.essayOcrLines.isEmpty)
                        const Text(
                          'Belum ada tulisan uraian terbaca jelas.',
                          style: TextStyle(
                            fontSize: 12,
                            fontStyle: FontStyle.italic,
                            color: Color(0xFF64748B),
                          ),
                        )
                      else
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: const Color(0xFFE2E8F0)),
                          ),
                          child: Text(
                            widget.draft.essayOcrLines.join('\n'),
                            style: const TextStyle(
                              fontSize: 12,
                              height: 1.4,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                        ),
                      const SizedBox(height: 10),
                      const Text(
                        'Kunci / Pedoman Essay:',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF047857),
                        ),
                      ),
                      const SizedBox(height: 4),
                      ...AnswerKeyConfig.essayGuides(_packageType).map(
                        (guide) => Padding(
                          padding: const EdgeInsets.only(bottom: 3),
                          child: Text(
                            guide,
                            style: const TextStyle(
                              fontSize: 12,
                              color: Color(0xFF334155),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (_isReprocessing)
            Container(
              color: const Color(0x880F172A),
              child: const Center(
                child: Card(
                  child: Padding(
                    padding: EdgeInsets.all(20),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CircularProgressIndicator(),
                        SizedBox(height: 12),
                        Text('Menghitung ulang kunci paket...'),
                      ],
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
          child: Row(
            children: [
              OutlinedButton.icon(
                onPressed: _isSaving ? null : () => Navigator.of(context).pop(false),
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Ulangi Foto'),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton.icon(
                  // Disabled until a student is identified/picked: an
                  // unidentified draft must never be saved.
                  onPressed: (_isSaving ||
                          _isReprocessing ||
                          _selectedStudent == null)
                      ? null
                      : _saveAndContinue,
                  icon: _isSaving
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.check_circle_rounded),
                  label: const Text(
                    'Simpan & Scan Berikutnya',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF0F172A),
                    padding: const EdgeInsets.symmetric(vertical: 14),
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

/// One-line summary of the OCR identity decision for the diagnostics line.
String _ocrDecisionSummary(PendingScanDraft draft) {
  final match = draft.ocrMatch;
  final candidates = draft.topCandidates;
  final candidateText = candidates.isEmpty
      ? 'tidak ada kandidat'
      : candidates.map((c) {
          final score = draft.scoreFor(c);
          final scoreText =
              score == null ? 'skor —' : 'skor ${(score * 100).round()}%';
          return '${c.nama} ($scoreText)';
        }).join(', ');
  return 'Diagnosis OCR — kelas terdeteksi: ${draft.detectedClass ?? '—'}'
      ' • keyakinan ${(match.confidence * 100).round()}%'
      ' • margin ${(draft.ocrMargin * 100).round()}%'
      '\nKandidat: $candidateText';
}

/// Unknown-identity card: shown when OCR could not identify the student.
/// Offers the top-3 candidates as one-tap buttons plus the class-filtered
/// full student picker. Never pre-fills any student.
class _UnknownIdentityCard extends StatelessWidget {
  const _UnknownIdentityCard({
    required this.draft,
    required this.onPickCandidate,
    required this.onPickFromList,
  });

  final PendingScanDraft draft;
  final ValueChanged<Student> onPickCandidate;
  final VoidCallback onPickFromList;

  @override
  Widget build(BuildContext context) {
    final detectedClass = draft.ocrMatch.detectedClass;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFFEF2F2),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFFCA5A5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Row(
            children: [
              Icon(
                Icons.person_off_rounded,
                color: Color(0xFFDC2626),
                size: 20,
              ),
              SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Siswa tidak teridentifikasi — pilih dari 3 kandidat teratas',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF991B1B),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            detectedClass != null
                ? 'Kelas terdeteksi: $detectedClass. Ketuk salah satu kandidat di bawah ini.'
                : 'Kelas tidak teridentifikasi — pilih kelas dulu.',
            style: const TextStyle(
              fontSize: 12,
              color: Color(0xFF7F1D1D),
            ),
          ),
          const SizedBox(height: 12),
          if (draft.topCandidates.isEmpty)
            const Text(
              'Tidak ada kandidat — OCR tidak membaca nama sama sekali. '
              'Pilih dari daftar siswa atau ulangi foto dengan pencahayaan lebih baik.',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: Color(0xFF7F1D1D),
              ),
            )
          else
            ...draft.topCandidates.map((candidate) {
              final score = draft.scoreFor(candidate);
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: OutlinedButton(
                  onPressed: () => onPickCandidate(candidate),
                  style: OutlinedButton.styleFrom(
                    backgroundColor: Colors.white,
                    side: const BorderSide(color: Color(0xFFFCA5A5)),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    alignment: Alignment.centerLeft,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              candidate.nama,
                              style: const TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF0F172A),
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${candidate.kelas} • No. Absen ${candidate.noAbsen}',
                              style: const TextStyle(
                                fontSize: 12,
                                color: Color(0xFF475569),
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (score != null)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFEF2F2),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            '${(score * 100).round()}%',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFFDC2626),
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              );
            }),
          OutlinedButton.icon(
            onPressed: onPickFromList,
            icon: const Icon(Icons.list_rounded, size: 18),
            label: Text(
              detectedClass != null
                  ? 'Pilih dari Daftar Siswa ($detectedClass)'
                  : 'Pilih dari Daftar Siswa',
            ),
            style: OutlinedButton.styleFrom(
              foregroundColor: const Color(0xFF991B1B),
              side: const BorderSide(color: Color(0xFFFCA5A5)),
              padding: const EdgeInsets.symmetric(vertical: 12),
            ),
          ),
        ],
      ),
    );
  }
}

class _InfoChip extends StatelessWidget {
  const _InfoChip({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: const Color(0xFF334155)),
          const SizedBox(width: 5),
          Text(
            label,
            style: const TextStyle(
              fontWeight: FontWeight.w600,
              color: Color(0xFF334155),
              fontSize: 13,
            ),
          ),
        ],
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 5),
        Text(
          label,
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: Color(0xFF334155),
          ),
        ),
      ],
    );
  }
}

class _PgKompleksPartialCard extends StatelessWidget {
  const _PgKompleksPartialCard({
    required this.details,
    required this.onTapQuestion,
  });

  final List<QuestionDetailResult> details;
  final ValueChanged<QuestionDetailResult> onTapQuestion;

  @override
  Widget build(BuildContext context) {
    var totalMatched = 0;
    var totalExpected = 0;
    for (final d in details) {
      totalMatched += d.matchedExpectedCount;
      totalExpected += d.expectedOptions.length;
    }
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Detail Ketepatan PG Kompleks',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF0F172A),
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  'Opsi Cocok $totalMatched/$totalExpected',
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF334155),
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: details.map((d) {
              final isExact = d.status == AnswerStatus.correct;
              final hasPartial = d.matchedExpectedCount > 0 && !isExact;
              final accent = isExact
                  ? const Color(0xFF059669)
                  : (hasPartial
                        ? const Color(0xFFD97706)
                        : const Color(0xFFDC2626));
              final fill = isExact
                  ? const Color(0xFFECFDF5)
                  : (hasPartial
                        ? const Color(0xFFFFFBEB)
                        : const Color(0xFFFEF2F2));
              final extraSuffix = d.extraSelectedCount > 0 && !isExact
                  ? ' (+${d.extraSelectedCount}X)'
                  : '';
              return InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => onTapQuestion(d),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: fill,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: accent.withValues(alpha: 0.45)),
                  ),
                  child: Text(
                    'No.${d.number}: ${d.partialCorrectLabel}$extraSuffix',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: accent,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }
}
