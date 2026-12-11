import 'dart:io';

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../models/answer_key_model.dart';
import '../models/scan_result_model.dart';
import '../models/student_model.dart';
import '../providers/app_state_provider.dart';
import '../services/pdf_export_service.dart';
import '../widgets/question_breakdown_card.dart';

/// Displays 216-student progress, class/status/search filters, JSON backup/restore,
/// 6-sheet Excel (.xlsx) export, combined UTF-8 BOM CSV export, and recap PDF
/// export via `share_plus`.
class RecapScreen extends StatefulWidget {
  const RecapScreen({
    super.key,
    required this.provider,
  });

  final AppStateProvider provider;

  @override
  State<RecapScreen> createState() => _RecapScreenState();
}

class _RecapScreenState extends State<RecapScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _selectedClass = 'Semua';
  ScanFilterMode _statusFilter = ScanFilterMode.all;
  bool _isExporting = false;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _exportExcel() async {
    if (_isExporting) return;
    setState(() => _isExporting = true);
    try {
      final file = await widget.provider.exportExcelFile();
      await SharePlus.instance.share(
        ShareParams(
          files: [
            XFile(
              file.path,
              mimeType:
                  'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
            ),
          ],
          subject: 'Rekap UAS Informatika 216 Siswa (6 Sheet)',
          text:
              'Rekap 6 kelas X E.1–X E.6 (${widget.provider.scannedCount}/${widget.provider.totalStudents} siswa terscan).',
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Gagal export Excel (.xlsx): $e'),
          backgroundColor: const Color(0xFFEF4444),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isExporting = false);
      }
    }
  }

  Future<void> _exportCsv() async {
    if (_isExporting) return;

    final scannedCount = widget.provider.scannedCount;
    if (scannedCount == 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Belum ada data LJK yang discan untuk diexport.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final includeUnscanned = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Export CSV Gabungan (.csv)'),
        content: Text(
          'Terdapat $scannedCount dari ${widget.provider.totalStudents} siswa yang sudah discan. '
          'Pilih baris untuk file Rekap_Koreksi_LJK_UAS.csv:',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(null),
            child: const Text('Batal'),
          ),
          OutlinedButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Hanya Sudah Discan'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF0F172A),
            ),
            child: const Text('Semua 216 Siswa'),
          ),
        ],
      ),
    );
    if (includeUnscanned == null) return;

    setState(() => _isExporting = true);
    try {
      final file = await widget.provider.exportCsvFile(
        includeUnscanned: includeUnscanned,
      );
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path, mimeType: 'text/csv')],
          subject: 'Rekap Koreksi LJK UAS SMAN 4 Padang (CSV)',
          text:
              'Rekap koreksi LJK UAS (${widget.provider.scannedCount}/${widget.provider.totalStudents} siswa).',
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Gagal export CSV: $e'),
          backgroundColor: const Color(0xFFEF4444),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isExporting = false);
      }
    }
  }

  Future<void> _exportPdf() async {
    if (_isExporting) return;

    final scannedCount = widget.provider.scannedCount;
    if (scannedCount == 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Belum ada data LJK yang discan untuk diexport.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final includeUnscanned = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Export PDF (.pdf)'),
        content: Text(
          'Terdapat $scannedCount dari ${widget.provider.totalStudents} siswa yang sudah discan. '
          'Pilih baris untuk file Rekap_Koreksi_LJK_UAS.pdf:',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(null),
            child: const Text('Batal'),
          ),
          OutlinedButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Hanya Sudah Discan'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF0F172A),
            ),
            child: const Text('Semua 216 Siswa'),
          ),
        ],
      ),
    );
    if (includeUnscanned == null) return;

    setState(() => _isExporting = true);
    try {
      final file = await PdfExportService().exportPdfFile(
        students: widget.provider.students,
        resultsById: widget.provider.scanHistory,
        answerKeys: widget.provider.answerKeyConfig,
        includeUnscanned: includeUnscanned,
      );
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path, mimeType: 'application/pdf')],
          subject: 'Rekap Koreksi LJK UAS SMAN 4 Padang (PDF)',
          text:
              'Rekap koreksi LJK UAS (${widget.provider.scannedCount}/${widget.provider.totalStudents} siswa).',
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Gagal export PDF: $e'),
          backgroundColor: const Color(0xFFEF4444),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isExporting = false);
      }
    }
  }

  Future<void> _backupJson() async {
    try {
      final file = await widget.provider.createBackupJsonFile();
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path, mimeType: 'application/json')],
          subject: 'Backup LJK UAS SMAN 4 Padang',
          text: 'File backup JSON riwayat LJK, kunci jawaban, dan tata letak.',
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Gagal membuat backup JSON: $e'),
          backgroundColor: const Color(0xFFEF4444),
        ),
      );
    }
  }

  Future<void> _restoreJson() async {
    final savedBackups = await widget.provider.listBackupFiles();
    if (!mounted) return;

    final pasteCtrl = TextEditingController();
    File? selectedFile = savedBackups.isNotEmpty ? savedBackups.first : null;

    final rawJson = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Restore Backup JSON'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (savedBackups.isNotEmpty) ...[
                  const Text(
                    'Pilih file backup lokal:',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                  ),
                  const SizedBox(height: 6),
                  ...savedBackups.take(5).map((f) {
                    final name = f.uri.pathSegments.last;
                    final isSelected = selectedFile?.path == f.path;
                    return ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        isSelected
                            ? Icons.radio_button_checked_rounded
                            : Icons.radio_button_off_rounded,
                        color: const Color(0xFF0F172A),
                      ),
                      title: Text(name, style: const TextStyle(fontSize: 12)),
                      onTap: () => setDialogState(() => selectedFile = f),
                    );
                  }),
                  const Divider(),
                ],
                const Text(
                  'Atau tempel isi JSON backup di bawah ini:',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                ),
                const SizedBox(height: 6),
                TextField(
                  controller: pasteCtrl,
                  maxLines: 4,
                  decoration: const InputDecoration(
                    hintText: '{"app": "ljk_scanner_uas", ...}',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(null),
              child: const Text('Batal'),
            ),
            FilledButton(
              onPressed: () async {
                if (pasteCtrl.text.trim().isNotEmpty) {
                  Navigator.of(ctx).pop(pasteCtrl.text.trim());
                } else if (selectedFile != null) {
                  final text = await selectedFile!.readAsString();
                  if (ctx.mounted) Navigator.of(ctx).pop(text);
                }
              },
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF0F172A),
              ),
              child: const Text('Pulihkan Data'),
            ),
          ],
        ),
      ),
    );
    pasteCtrl.dispose();

    if (rawJson == null || rawJson.isEmpty) return;

    try {
      await widget.provider.restoreFromBackupJson(rawJson);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Backup JSON berhasil dipulihkan.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('JSON backup tidak valid: $e'),
          backgroundColor: const Color(0xFFEF4444),
        ),
      );
    }
  }

  Future<void> _confirmDelete(Student student) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Hapus Hasil Scan?'),
        content: Text(
          'Hapus hasil koreksi untuk ${student.nama} (${student.kelas})? '
          'Siswa dapat dipindai ulang kapan saja.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFEF4444),
            ),
            child: const Text('Hapus'),
          ),
        ],
      ),
    );
      if (confirm == true) {
      await widget.provider.deleteScanResult(student.id);
    }
  }

  void _showResultDetailSheet(Student student, ScanResult res) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.72,
        minChildSize: 0.45,
        maxChildSize: 0.92,
        builder: (ctx, scrollCtrl) => SafeArea(
          child: SingleChildScrollView(
            controller: scrollCtrl,
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
            child: Column(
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
                const SizedBox(height: 14),
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Detail Hasil Koreksi',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: res.packageType == ExamPackage.tipeA
                            ? const Color(0xFF1D4ED8)
                            : const Color(0xFF4F46E5),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        res.packageType.label,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  student.nama,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF0F172A),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${student.kelas} • No. Absen ${student.noAbsen} • Akurasi OCR ${(res.ocrConfidence * 100).round()}%',
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: Color(0xFF475569),
                  ),
                ),
                const SizedBox(height: 14),
                QuestionBreakdownCard(
                  pgBiasa: res.pgBiasa,
                  pgKompleks: res.pgKompleks,
                  benarSalah: res.benarSalah,
                  menjodohkan: res.menjodohkan,
                  totalBenar: res.totalBenar,
                  totalSalah: res.totalSalah,
                ),
                if (res.details.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  const Text(
                    'Rincian Per Nomor Soal',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: res.details.map((d) {
                      final isCorrect = d.status == AnswerStatus.correct;
                      final ink = isCorrect
                          ? const Color(0xFF059669)
                          : const Color(0xFFDC2626);
                      final fill = isCorrect
                          ? const Color(0xFFECFDF5)
                          : const Color(0xFFFEF2F2);
                      final ans = d.detectedOptions.isEmpty
                          ? '-'
                          : (d.detectedOptions.toList()..sort()).join(',');
                      return Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: fill,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: ink.withValues(alpha: 0.4)),
                        ),
                        child: Text(
                          d.partialCorrectLabel != null
                              ? '${d.number}: $ans (${d.partialCorrectLabel})'
                              : '${d.number}: $ans',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: ink,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.provider,
      builder: (context, _) {
        final total = widget.provider.totalStudents;
        final scanned = widget.provider.scannedCount;
        final progress = total > 0 ? scanned / total : 0.0;
        final filtered = widget.provider.filterStudents(
          kelas: _selectedClass,
          searchQuery: _searchController.text,
          statusFilter: _statusFilter,
        );

        return Scaffold(
          backgroundColor: const Color(0xFFF8FAFC),
          appBar: AppBar(
            title: const Text('Rekap 216 Siswa'),
            actions: [
              PopupMenuButton<String>(
                icon: const Icon(Icons.more_vert_rounded),
                tooltip: 'Backup, Restore, CSV & PDF',
                onSelected: (val) {
                  if (val == 'csv') _exportCsv();
                  if (val == 'pdf') _exportPdf();
                  if (val == 'backup') _backupJson();
                  if (val == 'restore') _restoreJson();
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(
                    value: 'csv',
                    child: ListTile(
                      leading: Icon(Icons.description_outlined),
                      title: Text('Export CSV Gabungan (.csv)'),
                      dense: true,
                    ),
                  ),
                  PopupMenuItem(
                    value: 'pdf',
                    child: ListTile(
                      leading: Icon(Icons.picture_as_pdf_outlined),
                      title: Text('Export PDF (.pdf)'),
                      dense: true,
                    ),
                  ),
                  PopupMenuItem(
                    value: 'backup',
                    child: ListTile(
                      leading: Icon(Icons.backup_outlined),
                      title: Text('Backup JSON'),
                      dense: true,
                    ),
                  ),
                  PopupMenuItem(
                    value: 'restore',
                    child: ListTile(
                      leading: Icon(Icons.restore_rounded),
                      title: Text('Restore JSON'),
                      dense: true,
                    ),
                  ),
                ],
              ),
            ],
          ),
          body: Column(
            children: [
              // Progress Summary Card + Quick Export Actions
              Container(
                margin: const EdgeInsets.fromLTRB(16, 10, 16, 8),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFF0F172A),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Progres Koreksi UAS',
                            style: Theme.of(context)
                                .textTheme
                                .titleSmall
                                ?.copyWith(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w700,
                                ),
                          ),
                        ),
                        Text(
                          '$scanned / $total Siswa',
                          style: const TextStyle(
                            color: Color(0xFF34D399),
                            fontWeight: FontWeight.w800,
                            fontSize: 15,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(999),
                      child: LinearProgressIndicator(
                        value: progress,
                        minHeight: 8,
                        backgroundColor: Colors.white24,
                        valueColor: const AlwaysStoppedAnimation<Color>(
                          Color(0xFF10B981),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: _exportCsv,
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.white,
                              side: const BorderSide(color: Colors.white30),
                              padding: const EdgeInsets.symmetric(vertical: 8),
                            ),
                            icon: const Icon(Icons.table_rows_outlined, size: 16),
                            label: const Text(
                              'Export CSV Gabungan (.csv)',
                              style: TextStyle(fontSize: 11.5),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        IconButton.outlined(
                          onPressed: _backupJson,
                          style: IconButton.styleFrom(
                            foregroundColor: Colors.white,
                            side: const BorderSide(color: Colors.white30),
                          ),
                          tooltip: 'Backup JSON',
                          icon: const Icon(Icons.cloud_download_outlined, size: 18),
                        ),
                        const SizedBox(width: 4),
                        IconButton.outlined(
                          onPressed: _restoreJson,
                          style: IconButton.styleFrom(
                            foregroundColor: Colors.white,
                            side: const BorderSide(color: Colors.white30),
                          ),
                          tooltip: 'Restore JSON',
                          icon: const Icon(Icons.restore_rounded, size: 18),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: _exportPdf,
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.white,
                              side: const BorderSide(color: Colors.white30),
                              padding: const EdgeInsets.symmetric(vertical: 8),
                            ),
                            icon: const Icon(
                              Icons.picture_as_pdf_outlined,
                              size: 16,
                            ),
                            label: const Text(
                              'Export PDF (.pdf)',
                              style: TextStyle(fontSize: 11.5),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),

              // Search & Filter Controls
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: TextField(
                  controller: _searchController,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: 'Cari nama atau no. absen...',
                    prefixIcon: const Icon(Icons.search_rounded),
                    suffixIcon: _searchController.text.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear_rounded),
                            onPressed: () {
                              _searchController.clear();
                              setState(() {});
                            },
                          )
                        : null,
                    isDense: true,
                    filled: true,
                    fillColor: Colors.white,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: 38,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  children: ['Semua', ...kAllClasses].map((kelas) {
                    final selected = _selectedClass == kelas;
                    return Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        label: Text(kelas),
                        selected: selected,
                        onSelected: (_) =>
                            setState(() => _selectedClass = kelas),
                      ),
                    );
                  }).toList(),
                ),
              ),
              const SizedBox(height: 6),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: ScanFilterMode.values.map((mode) {
                    final selected = _statusFilter == mode;
                    return Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: FilterChip(
                        label: Text(mode.label),
                        selected: selected,
                        onSelected: (_) =>
                            setState(() => _statusFilter = mode),
                      ),
                    );
                  }).toList(),
                ),
              ),
              const SizedBox(height: 6),

              // Student List
              Expanded(
                child: filtered.isEmpty
                    ? const Center(
                        child: Text(
                          'Tidak ada data siswa yang cocok dengan filter.',
                          style: TextStyle(color: Color(0xFF64748B)),
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 92),
                        itemCount: filtered.length,
                        itemBuilder: (context, index) {
                          final student = filtered[index];
                          final result =
                              widget.provider.scanHistory[student.id];
                          return _StudentRecapTile(
                            student: student,
                            result: result,
                            onTap: result == null
                                ? null
                                : () => _showResultDetailSheet(student, result),
                            onDelete: result == null
                                ? null
                                : () => _confirmDelete(student),
                          );
                        },
                      ),
              ),
            ],
          ),
          floatingActionButton: FloatingActionButton.extended(
            onPressed: _isExporting ? null : _exportExcel,
            backgroundColor: const Color(0xFF10B981),
            foregroundColor: Colors.white,
            icon: _isExporting
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.grid_on_rounded),
            label: const Text(
              'Export Excel 6 Kelas (.xlsx)',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        );
      },
    );
  }
}

class _StudentRecapTile extends StatelessWidget {
  const _StudentRecapTile({
    required this.student,
    required this.result,
    required this.onTap,
    required this.onDelete,
  });

  final Student student;
  final ScanResult? result;
  final VoidCallback? onTap;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final res = result;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      elevation: 0,
      color: Colors.white,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: res != null
              ? const Color(0xFFA7F3D0)
              : const Color(0xFFE2E8F0),
        ),
      ),
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  CircleAvatar(
                    radius: 16,
                    backgroundColor: res != null
                        ? const Color(0xFF059669)
                        : const Color(0xFFE2E8F0),
                    foregroundColor:
                        res != null ? Colors.white : const Color(0xFF334155),
                    child: Text(
                      '${student.noAbsen}',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          student.nama,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF0F172A),
                          ),
                        ),
                        Text(
                          res != null
                              ? '${student.kelas} • Ketuk untuk detail'
                              : student.kelas,
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xFF64748B),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (res != null) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: res.packageType == ExamPackage.tipeA
                            ? const Color(0xFFDBEAFE)
                            : const Color(0xFFE0E7FF),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        res.packageType.label,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: res.packageType == ExamPackage.tipeA
                              ? const Color(0xFF1D4ED8)
                              : const Color(0xFF4338CA),
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(
                        Icons.delete_outline_rounded,
                        color: Color(0xFFDC2626),
                        size: 20,
                      ),
                      tooltip: 'Hapus data scan',
                      onPressed: onDelete,
                    ),
                  ] else
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF1F5F9),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Text(
                        'Belum Scan',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF64748B),
                        ),
                      ),
                    ),
                ],
              ),
              if (res != null) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    _MiniScoreBadge(
                      label: 'PG',
                      correct: res.pgBiasa.correct,
                      wrong: res.pgBiasa.wrong,
                    ),
                    _MiniScoreBadge(
                      label: 'Kompleks',
                      correct: res.pgKompleks.correct,
                      wrong: res.pgKompleks.wrong,
                    ),
                    _MiniScoreBadge(
                      label: 'B/S',
                      correct: res.benarSalah.correct,
                      wrong: res.benarSalah.wrong,
                    ),
                    _MiniScoreBadge(
                      label: 'Jodoh',
                      correct: res.menjodohkan.correct,
                      wrong: res.menjodohkan.wrong,
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFECFDF5),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFF6EE7B7)),
                      ),
                      child: Text(
                        '${res.totalBenar} Benar',
                        style: const TextStyle(
                          color: Color(0xFF059669),
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFEF2F2),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFFFCA5A5)),
                      ),
                      child: Text(
                        '${res.totalSalah} Salah',
                        style: const TextStyle(
                          color: Color(0xFFDC2626),
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _MiniScoreBadge extends StatelessWidget {
  const _MiniScoreBadge({
    required this.label,
    required this.correct,
    required this.wrong,
  });

  final String label;
  final int correct;
  final int wrong;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: RichText(
        text: TextSpan(
          style: const TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: Color(0xFF334155),
            fontFeatures: [FontFeature.tabularFigures()],
          ),
          children: [
            TextSpan(text: '$label: '),
            TextSpan(
              text: '${correct}B',
              style: const TextStyle(
                color: Color(0xFF059669),
                fontWeight: FontWeight.w800,
              ),
            ),
            const TextSpan(text: '/'),
            TextSpan(
              text: '${wrong}S',
              style: const TextStyle(
                color: Color(0xFFDC2626),
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
