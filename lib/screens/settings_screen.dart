import 'package:flutter/material.dart';

import '../models/answer_key_model.dart';
import '../models/layout_config_model.dart';
import '../providers/app_state_provider.dart';
import 'calibration_screen.dart';

/// Dynamic Answer Key editor (TIPE A & TIPE B, 4 question types) + OMR threshold calibration.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.provider,
  });

  final AppStateProvider provider;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  ExamPackage _selectedTab = ExamPackage.tipeA;
  late double _threshold;
  late int _menjodohkanCols;
  late int _pgBiasaCols;
  late int _pgKompleksCols;
  bool _hasUnsavedChanges = false;
  late AnswerKeyConfig _lastSeenAnswerConfig;
  late LayoutConfig _lastSeenLayoutConfig;

  // Tipe A controllers
  late TextEditingController _aPgBiasa;
  late TextEditingController _aPgKompleks;
  late TextEditingController _aBenarSalah;
  late TextEditingController _aMenjodohkan;

  // Tipe B controllers
  late TextEditingController _bPgBiasa;
  late TextEditingController _bPgKompleks;
  late TextEditingController _bBenarSalah;
  late TextEditingController _bMenjodohkan;

  @override
  void initState() {
    super.initState();
    _aPgBiasa = TextEditingController();
    _aPgKompleks = TextEditingController();
    _aBenarSalah = TextEditingController();
    _aMenjodohkan = TextEditingController();
    _bPgBiasa = TextEditingController();
    _bPgKompleks = TextEditingController();
    _bBenarSalah = TextEditingController();
    _bMenjodohkan = TextEditingController();
    _lastSeenAnswerConfig = widget.provider.answerKeyConfig;
    _lastSeenLayoutConfig = widget.provider.layoutConfig;
    _syncFromConfig(_lastSeenAnswerConfig, _lastSeenLayoutConfig);
    widget.provider.addListener(_onProviderChanged);
  }

  void _onProviderChanged() {
    final nextKeys = widget.provider.answerKeyConfig;
    final nextLayout = widget.provider.layoutConfig;
    if (identical(nextKeys, _lastSeenAnswerConfig) &&
        identical(nextLayout, _lastSeenLayoutConfig)) {
      return;
    }
    _lastSeenAnswerConfig = nextKeys;
    _lastSeenLayoutConfig = nextLayout;
    if (!_hasUnsavedChanges && mounted) {
      setState(() {
        _syncFromConfig(nextKeys, nextLayout);
      });
    }
  }

  void _syncFromConfig(AnswerKeyConfig config, [LayoutConfig? layout]) {
    _threshold = config.fillThreshold;
    final resolvedLayout = layout ?? widget.provider.layoutConfig;
    _menjodohkanCols = resolvedLayout.menjodohkanColumnCount;
    _pgBiasaCols = resolvedLayout.pgBiasaColumnCount;
    _pgKompleksCols = resolvedLayout.pgKompleksColumnCount;
    _aPgBiasa.text = config.tipeA.formatPgBiasa();
    _aPgKompleks.text = config.tipeA.formatPgKompleks();
    _aBenarSalah.text = config.tipeA.formatBenarSalah();
    _aMenjodohkan.text = config.tipeA.formatMenjodohkan();

    _bPgBiasa.text = config.tipeB.formatPgBiasa();
    _bPgKompleks.text = config.tipeB.formatPgKompleks();
    _bBenarSalah.text = config.tipeB.formatBenarSalah();
    _bMenjodohkan.text = config.tipeB.formatMenjodohkan();
    _hasUnsavedChanges = false;
  }

  void _setUnsaved(bool dirty) {
    _hasUnsavedChanges = dirty;
    widget.provider.setHasUnsavedSettingsChanges(dirty);
  }

  @override
  void dispose() {
    widget.provider.removeListener(_onProviderChanged);
    _aPgBiasa.dispose();
    _aPgKompleks.dispose();
    _aBenarSalah.dispose();
    _aMenjodohkan.dispose();
    _bPgBiasa.dispose();
    _bPgKompleks.dispose();
    _bBenarSalah.dispose();
    _bMenjodohkan.dispose();
    super.dispose();
  }

  PackageAnswerKey _buildKeyFromControllers(ExamPackage pkg) {
    final pgCtrl = pkg == ExamPackage.tipeA ? _aPgBiasa : _bPgBiasa;
    final compCtrl = pkg == ExamPackage.tipeA ? _aPgKompleks : _bPgKompleks;
    final bsCtrl = pkg == ExamPackage.tipeA ? _aBenarSalah : _bBenarSalah;
    final matchCtrl = pkg == ExamPackage.tipeA ? _aMenjodohkan : _bMenjodohkan;

    return PackageAnswerKey(
      packageType: pkg,
      pgBiasa: PackageAnswerKey.parseSingleChoiceList(
        pgCtrl.text,
        allowed: PackageAnswerKey.allowedPgOptions,
      ),
      pgKompleks: PackageAnswerKey.parseComplexChoiceList(
        compCtrl.text,
        allowed: PackageAnswerKey.allowedPgOptions,
      ),
      benarSalah: PackageAnswerKey.parseSingleChoiceList(
        bsCtrl.text,
        allowed: PackageAnswerKey.allowedBsOptions,
      ),
      menjodohkan: PackageAnswerKey.parseSingleChoiceList(
        matchCtrl.text,
        allowed: PackageAnswerKey.allowedMatchOptions,
      ),
    );
  }

  Future<void> _saveAll() async {
    final keyA = _buildKeyFromControllers(ExamPackage.tipeA);
    final keyB = _buildKeyFromControllers(ExamPackage.tipeB);
    final valA = keyA.validate();
    final valB = keyB.validate();

    final hasFInMenjodohkan = _menjodohkanCols == 5 &&
        (keyA.menjodohkan.contains('F') || keyB.menjodohkan.contains('F'));

    if (!valA.isValid || !valB.isValid || hasFInMenjodohkan) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            hasFInMenjodohkan
                ? 'Mode 5 kolom (A-E) tidak valid karena kunci Menjodohkan masih mengandung huruf F.'
                : 'Periksa kembali format kunci yang masih error.',
          ),
          backgroundColor: const Color(0xFFEF4444),
        ),
      );
      return;
    }

    final newConfig = AnswerKeyConfig(
      tipeA: keyA,
      tipeB: keyB,
      fillThreshold: _threshold,
    );
    await widget.provider.updateAnswerKeyConfig(newConfig);
    final curLayout = widget.provider.layoutConfig;
    if (_menjodohkanCols != curLayout.menjodohkanColumnCount ||
        _pgBiasaCols != curLayout.pgBiasaColumnCount ||
        _pgKompleksCols != curLayout.pgKompleksColumnCount) {
      await widget.provider.updateLayoutConfig(
        curLayout.copyWith(
          menjodohkanColumnCount: _menjodohkanCols,
          pgBiasaColumnCount: _pgBiasaCols,
          pgKompleksColumnCount: _pgKompleksCols,
        ),
      );
    }

    if (!mounted) return;
    setState(() {
      _lastSeenAnswerConfig = widget.provider.answerKeyConfig;
      _lastSeenLayoutConfig = widget.provider.layoutConfig;
      _setUnsaved(false);
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Kunci jawaban & kalibrasi OMR berhasil disimpan.'),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _resetDefaults() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Reset ke Kunci Default?'),
        content: const Text(
          'Mengembalikan kunci Tipe A & Tipe B ke konfigurasi bawaan SMAN 4 Padang (35 soal) dan sensitivitas 42%.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Reset'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    final defaults = AnswerKeyConfig.defaults();
    await widget.provider.updateAnswerKeyConfig(defaults);
    if (!mounted) return;
    setState(() {
      _lastSeenAnswerConfig = widget.provider.answerKeyConfig;
      _lastSeenLayoutConfig = widget.provider.layoutConfig;
      _syncFromConfig(defaults, widget.provider.layoutConfig);
      _setUnsaved(false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final keyA = _buildKeyFromControllers(ExamPackage.tipeA);
    final keyB = _buildKeyFromControllers(ExamPackage.tipeB);
    final valA = keyA.validate();
    final valB = keyB.validate();
    final hasFInMenjodohkan = _menjodohkanCols == 5 &&
        (keyA.menjodohkan.contains('F') || keyB.menjodohkan.contains('F'));
    final allValid = valA.isValid && valB.isValid && !hasFInMenjodohkan;
    final hasIdenticalPackages =
        AnswerKeyConfig(tipeA: keyA, tipeB: keyB).hasIdenticalPackages;

    final activeKey = _selectedTab == ExamPackage.tipeA ? keyA : keyB;
    final activeVal = _selectedTab == ExamPackage.tipeA ? valA : valB;

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: const Text('Kunci Jawaban & Kalibrasi'),
        actions: [
          IconButton(
            icon: const Icon(Icons.restart_alt_rounded),
            tooltip: 'Reset ke Default',
            onPressed: _resetDefaults,
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
        children: [
          // Visual Layout Calibration Launcher Bar (clean Swiss bordered style)
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFF0F172A),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.white12,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(
                    Icons.crop_free_rounded,
                    color: Colors.white,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Kalibrasi Tata Letak Visual',
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                        ),
                      ),
                      SizedBox(height: 2),
                      Text(
                        'Sesuaikan posisi kotak Identitas, Paket A/B & 4 blok soal LJK.',
                        style: TextStyle(color: Colors.white70, fontSize: 11.5),
                      ),
                    ],
                  ),
                ),
                FilledButton(
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<bool>(
                        builder: (_) =>
                            CalibrationScreen(provider: widget.provider),
                      ),
                    );
                  },
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF10B981),
                    foregroundColor: Colors.white,
                    minimumSize: const Size(64, 42),
                  ),
                  child: const Text('Atur'),
                ),
              ],
            ),
          ),

          if (_hasUnsavedChanges) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: const Color(0xFFFFFBEB),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFFDE68A)),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.pending_actions_rounded,
                    color: Color(0xFFD97706),
                    size: 20,
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      'Ada perubahan belum disimpan. Tekan tombol Simpan agar langsung dipakai kamera.',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF92400E),
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () => setState(() {
                      _syncFromConfig(
                        widget.provider.answerKeyConfig,
                        widget.provider.layoutConfig,
                      );
                    }),
                    child: const Text('Batal'),
                  ),
                ],
              ),
            ),
          ],

          if (hasIdenticalPackages) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: const Color(0xFFFEF2F2),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFFECACA)),
              ),
              child: const Row(
                children: [
                  Icon(
                    Icons.warning_amber_rounded,
                    color: Color(0xFFDC2626),
                    size: 20,
                  ),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Kunci Tipe A dan Tipe B identik! Pastikan Anda tidak salah menempelkan kunci yang sama.',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF991B1B),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],

          const SizedBox(height: 12),

          // Package Tab Switcher (TIPE A vs TIPE B) prioritized above fold
          SegmentedButton<ExamPackage>(
            segments: const [
              ButtonSegment(
                value: ExamPackage.tipeA,
                label: Text('Paket TIPE A'),
                icon: Icon(Icons.looks_one_rounded),
              ),
              ButtonSegment(
                value: ExamPackage.tipeB,
                label: Text('Paket TIPE B'),
                icon: Icon(Icons.looks_two_rounded),
              ),
            ],
            selected: {_selectedTab},
            onSelectionChanged: (set) =>
                setState(() => _selectedTab = set.first),
          ),

          const SizedBox(height: 10),

          // Live Question Count Preview
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: activeVal.isValid
                  ? const Color(0xFFECFDF5)
                  : const Color(0xFFFEF2F2),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: activeVal.isValid
                    ? const Color(0xFFA7F3D0)
                    : const Color(0xFFFECACA),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Preview ${_selectedTab.label}: Total ${activeKey.totalQuestions} soal '
                  '(PG ${activeKey.pgBiasa.length} • Kompleks ${activeKey.pgKompleks.length} • '
                  'B/S ${activeKey.benarSalah.length} • Jodoh ${activeKey.menjodohkan.length})',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 12.5,
                    color: activeVal.isValid
                        ? const Color(0xFF047857)
                        : const Color(0xFFB91C1C),
                  ),
                ),
                if (!activeVal.isValid) ...[
                  const SizedBox(height: 6),
                  ...activeVal.errors.take(4).map(
                        (e) => Text(
                          '• $e',
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xFFB91C1C),
                          ),
                        ),
                      ),
                ],
              ],
            ),
          ),

          const SizedBox(height: 12),

          _KeyInputField(
            title: '1. Pilihan Ganda Biasa (Opsi A–E, pisah koma/baris)',
            hint: 'Contoh: A, C, B, C, B, ...',
            controller:
                _selectedTab == ExamPackage.tipeA ? _aPgBiasa : _bPgBiasa,
            count: activeKey.pgBiasa.length,
            onChanged: (_) => setState(() => _setUnsaved(true)),
          ),
          const SizedBox(height: 12),
          _KeyInputField(
            title: '2. Pilihan Ganda Kompleks (1 baris = 1 soal, misal A,C,D)',
            hint: 'Contoh per baris:\nA, C, D\nA, B, C',
            controller:
                _selectedTab == ExamPackage.tipeA ? _aPgKompleks : _bPgKompleks,
            count: activeKey.pgKompleks.length,
            maxLines: 6,
            onChanged: (_) => setState(() => _setUnsaved(true)),
          ),
          const SizedBox(height: 12),
          _KeyInputField(
            title: '3. Benar / Salah (Opsi B atau S, pisah koma/baris)',
            hint: 'Contoh: B, S, B, B, S',
            controller:
                _selectedTab == ExamPackage.tipeA ? _aBenarSalah : _bBenarSalah,
            count: activeKey.benarSalah.length,
            onChanged: (_) => setState(() => _setUnsaved(true)),
          ),
          const SizedBox(height: 12),
          _KeyInputField(
            title: '4. Menjodohkan (Opsi A–E/F, pisah koma/baris)',
            hint: 'Contoh: A, B, C, D, E',
            controller: _selectedTab == ExamPackage.tipeA
                ? _aMenjodohkan
                : _bMenjodohkan,
            count: activeKey.menjodohkan.length,
            onChanged: (_) => setState(() => _setUnsaved(true)),
          ),

          const SizedBox(height: 14),

          // OMR Sensitivity & Menjodohkan Grid Calibration Card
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
                    const Icon(Icons.tune_rounded, color: Color(0xFF0F172A)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Kalibrasi Sensitivitas Arsiran OMR',
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0F172A),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        '${(_threshold * 100).round()}%',
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                const Text(
                  'Default 42% (zona ragu-ragu 25%–42% ditandai PERLU CEK). Turunkan jika pensil tipis; naikkan jika coretan terbaca ganda.',
                  style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                ),
                Slider(
                  value: _threshold.clamp(0.25, 0.65),
                  min: 0.25,
                  max: 0.65,
                  divisions: 16,
                  label: '${(_threshold * 100).round()}%',
                  onChanged: (v) => setState(() {
                    _threshold = v;
                    _setUnsaved(true);
                  }),
                ),
                const Divider(height: 20, color: Color(0xFFE2E8F0)),
                const Text(
                  'Jumlah Kolom Opsi Menjodohkan pada Lembar LJK',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                    color: Color(0xFF0F172A),
                  ),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Samakan dengan kolom tercetak di kertas LJK agar pembacaan Tipe A & Tipe B presisi.',
                  style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<int>(
                    segments: const [
                      ButtonSegment(
                        value: 5,
                        label: Text('5 (A-E)'),
                      ),
                      ButtonSegment(
                        value: 6,
                        label: Text('6 (A-F)'),
                      ),
                    ],
                    selected: {_menjodohkanCols},
                    onSelectionChanged: (set) => setState(() {
                      _menjodohkanCols = set.first;
                      _setUnsaved(true);
                    }),
                  ),
                ),
                if (hasFInMenjodohkan) ...[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEF2F2),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFFCA5A5)),
                    ),
                    child: const Row(
                      children: [
                        Icon(
                          Icons.error_outline_rounded,
                          color: Color(0xFFDC2626),
                          size: 18,
                        ),
                        SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Mode 5 kolom (A-E) tidak valid karena kunci Menjodohkan Tipe A atau B masih mengandung huruf F.',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFFB91C1C),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                const Text(
                  'Tata Letak Kolom PG Biasa & PG Kompleks',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                    color: Color(0xFF0F172A),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: SegmentedButton<int>(
                        segments: const [
                          ButtonSegment(value: 3, label: Text('PG 3 Kolom')),
                          ButtonSegment(value: 1, label: Text('PG 1 Kolom')),
                        ],
                        selected: {_pgBiasaCols == 1 ? 1 : 3},
                        onSelectionChanged: (set) => setState(() {
                          _pgBiasaCols = set.first;
                          _setUnsaved(true);
                        }),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: SegmentedButton<int>(
                        segments: const [
                          ButtonSegment(value: 6, label: Text('PGK 6 Opsi (A-F)')),
                          ButtonSegment(value: 5, label: Text('PGK 5 Opsi (A-E)')),
                        ],
                        selected: {_pgKompleksCols == 5 ? 5 : 6},
                        onSelectionChanged: (set) => setState(() {
                          _pgKompleksCols = set.first;
                          _setUnsaved(true);
                        }),
                      ),
                    ),
                  ],
                ),
              ],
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
            onPressed: allValid ? _saveAll : null,
            icon: const Icon(Icons.save_rounded),
            label: Text(
              allValid
                  ? 'Simpan Kunci Jawaban (Tipe A & B)'
                  : 'Perbaiki Kunci yang Tidak Valid',
              style: const TextStyle(fontWeight: FontWeight.w700),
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

class _KeyInputField extends StatelessWidget {
  const _KeyInputField({
    required this.title,
    required this.hint,
    required this.controller,
    required this.count,
    required this.onChanged,
    this.maxLines = 3,
  });

  final String title;
  final String hint;
  final TextEditingController controller;
  final int count;
  final ValueChanged<String> onChanged;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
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
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13.5,
                    color: Color(0xFF0F172A),
                  ),
                ),
              ),
              Chip(
                label: Text(
                  '$count no',
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                visualDensity: VisualDensity.compact,
              ),
            ],
          ),
          const SizedBox(height: 8),
          TextField(
            controller: controller,
            maxLines: maxLines,
            minLines: 2,
            onChanged: onChanged,
            textCapitalization: TextCapitalization.characters,
            decoration: InputDecoration(
              hintText: hint,
              filled: true,
              fillColor: const Color(0xFFF8FAFC),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
