import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../models/answer_key_model.dart';
import '../models/scan_result_model.dart';
import '../models/student_model.dart';
import 'storage_service.dart';

/// Builds and saves a readable recap PDF ("Rekap Hasil Koreksi LJK").
///
/// Pure offline: uses the built-in Helvetica font only (no custom font
/// download), `package:pdf` for rendering, and `path_provider` for the
/// save location — the same documents-directory + `share_plus` flow the
/// CSV/Excel exports use (the share step lives in `RecapScreen`).
///
/// The per-question recap reuses [StorageService.buildQuestionRecap], so
/// the PDF and the CSV "REKAP PER SOAL" section always agree.
class PdfExportService {
  PdfExportService({
    Future<Directory> Function()? directoryProvider,
  }) : _directoryProvider =
            directoryProvider ?? getApplicationDocumentsDirectory;

  static const String exportPdfFileName = 'Rekap_Koreksi_LJK_UAS.pdf';

  final Future<Directory> Function() _directoryProvider;

  /// Builds the recap PDF bytes for [students] and their [resultsById].
  ///
  /// Contains: title block (report title, school, export date, classes,
  /// scanned count), a per-student table (No, Nama, Kelas, Paket, Benar,
  /// Salah, Nilai), a per-question recap table (Soal, Tipe, Kunci A,
  /// Kunci B, Benar, Salah, % Benar), and totals. Students without a scan
  /// are listed only when [includeUnscanned] is true (marked "BELUM").
  Future<Uint8List> buildPdf({
    required List<Student> students,
    required Map<String, ScanResult> resultsById,
    AnswerKeyConfig? answerKeys,
    bool includeUnscanned = false,
    DateTime? generatedAt,
  }) async {
    final sortedStudents = List<Student>.from(students)..sort();
    final scanned = sortedStudents
        .where((s) => resultsById.containsKey(s.id))
        .toList();
    final classes = sortedStudents.map((s) => s.kelas).toSet().toList()
      ..sort();
    final now = generatedAt ?? DateTime.now();
    final recap = StorageService.buildQuestionRecap(
      resultsById: resultsById,
      answerKeys: answerKeys,
    );

    final totalBenar =
        scanned.fold<int>(0, (sum, s) => sum + resultsById[s.id]!.totalBenar);
    final totalSalah =
        scanned.fold<int>(0, (sum, s) => sum + resultsById[s.id]!.totalSalah);
    final averageScore = scanned.isEmpty
        ? 0.0
        : scanned
                .map((s) => StorageService.scorePercent(resultsById[s.id]!))
                .reduce((a, b) => a + b) /
            scanned.length;

    final doc = pw.Document();
    const headerColor = PdfColor.fromInt(0xFF0F172A);
    const accentColor = PdfColor.fromInt(0xFF059669);
    const headerTextStyle = pw.TextStyle(
      fontSize: 9,
      fontWeight: pw.FontWeight.bold,
      color: PdfColors.white,
    );
    const cellTextStyle = pw.TextStyle(fontSize: 9);

    final studentRows = <List<String>>[];
    for (final student in sortedStudents) {
      final result = resultsById[student.id];
      // "No" counts listed rows only, so it stays sequential when
      // unscanned students are excluded.
      final rowNo = '${studentRows.length + 1}';
      if (result == null) {
        if (!includeUnscanned) continue;
        studentRows.add(<String>[
          rowNo,
          student.nama,
          student.kelas,
          'BELUM',
          '-',
          '-',
          '-',
        ]);
      } else {
        studentRows.add(<String>[
          rowNo,
          student.nama,
          student.kelas,
          result.packageType.label,
          '${result.totalBenar}',
          '${result.totalSalah}',
          StorageService.scorePercent(result).toStringAsFixed(1),
        ]);
      }
    }

    final questionRows = <List<String>>[
      for (final row in recap)
        <String>[
          '${row.number}',
          row.type.shortLabel,
          row.keyA,
          row.keyB,
          '${row.correct}',
          '${row.wrong}',
          row.percentCorrect.toStringAsFixed(1),
        ],
    ];

    pw.Widget sectionTitle(String text) => pw.Padding(
          padding: const pw.EdgeInsets.only(top: 14, bottom: 6),
          child: pw.Text(
            text,
            style: pw.TextStyle(
              fontSize: 13,
              fontWeight: pw.FontWeight.bold,
              color: headerColor,
            ),
          ),
        );

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        header: (pw.Context context) => context.pageNumber == 1
            ? pw.SizedBox(height: 0)
            : pw.Padding(
                padding: const pw.EdgeInsets.only(bottom: 8),
                child: pw.Text(
                  'Rekap Hasil Koreksi LJK — UAS Informatika SMAN 4 Padang',
                  style: const pw.TextStyle(
                    fontSize: 9,
                    color: PdfColors.grey700,
                  ),
                ),
              ),
        footer: (pw.Context context) => pw.Padding(
          padding: const pw.EdgeInsets.only(top: 8),
          child: pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text(
                'LJK Scanner UAS — ${StorageService.formatExportDateTime(now)}',
                style: const pw.TextStyle(
                  fontSize: 8,
                  color: PdfColors.grey600,
                ),
              ),
              pw.Text(
                'Halaman ${context.pageNumber} / ${context.pagesCount}',
                style: const pw.TextStyle(
                  fontSize: 8,
                  color: PdfColors.grey600,
                ),
              ),
            ],
          ),
        ),
        build: (pw.Context context) => <pw.Widget>[
          pw.Text(
            'Rekap Hasil Koreksi LJK',
            style: pw.TextStyle(
              fontSize: 20,
              fontWeight: pw.FontWeight.bold,
              color: headerColor,
            ),
          ),
          pw.SizedBox(height: 2),
          const pw.Text(
            'UAS Informatika — SMAN 4 Padang',
            style: pw.TextStyle(fontSize: 12, color: PdfColors.grey700),
          ),
          pw.SizedBox(height: 8),
          pw.Text(
            'Tanggal export: ${StorageService.formatExportDateTime(now)}',
            style: const pw.TextStyle(fontSize: 10),
          ),
          pw.Text(
            'Kelas: ${classes.isEmpty ? '-' : classes.join(', ')}',
            style: const pw.TextStyle(fontSize: 10),
          ),
          pw.Text(
            'Jumlah siswa discan: ${scanned.length} dari ${sortedStudents.length}',
            style: const pw.TextStyle(fontSize: 10),
          ),
          pw.SizedBox(height: 4),
          pw.Text(
            'Total benar: $totalBenar   •   Total salah: $totalSalah   •   '
            'Rata-rata nilai: ${averageScore.toStringAsFixed(1)}',
            style: pw.TextStyle(
              fontSize: 10,
              fontWeight: pw.FontWeight.bold,
              color: accentColor,
            ),
          ),
          sectionTitle('Hasil Per Siswa'),
          pw.TableHelper.fromTextArray(
            headers: const <String>[
              'No',
              'Nama',
              'Kelas',
              'Paket',
              'Benar',
              'Salah',
              'Nilai',
            ],
            data: studentRows,
            headerStyle: headerTextStyle,
            headerDecoration: const pw.BoxDecoration(color: headerColor),
            headerAlignment: pw.Alignment.center,
            cellStyle: cellTextStyle,
            cellAlignment: pw.Alignment.centerLeft,
            cellAlignments: <int, pw.Alignment>{
              0: pw.Alignment.center,
              3: pw.Alignment.center,
              4: pw.Alignment.center,
              5: pw.Alignment.center,
              6: pw.Alignment.center,
            },
            columnWidths: <int, pw.TableColumnWidth>{
              0: const pw.FixedColumnWidth(28),
              1: const pw.FlexColumnWidth(3),
              2: const pw.FixedColumnWidth(52),
              3: const pw.FixedColumnWidth(52),
              4: const pw.FixedColumnWidth(42),
              5: const pw.FixedColumnWidth(42),
              6: const pw.FixedColumnWidth(48),
            },
          ),
          sectionTitle('Rekap Per Soal'),
          pw.TableHelper.fromTextArray(
            headers: const <String>[
              'Soal',
              'Tipe',
              'Kunci A',
              'Kunci B',
              'Benar',
              'Salah',
              '% Benar',
            ],
            data: questionRows,
            headerStyle: headerTextStyle,
            headerDecoration: const pw.BoxDecoration(color: headerColor),
            headerAlignment: pw.Alignment.center,
            cellStyle: cellTextStyle,
            cellAlignment: pw.Alignment.center,
            columnWidths: <int, pw.TableColumnWidth>{
              0: const pw.FixedColumnWidth(34),
              1: const pw.FlexColumnWidth(2),
              2: const pw.FixedColumnWidth(56),
              3: const pw.FixedColumnWidth(56),
              4: const pw.FixedColumnWidth(44),
              5: const pw.FixedColumnWidth(44),
              6: const pw.FixedColumnWidth(52),
            },
          ),
          pw.SizedBox(height: 12),
          pw.Text(
            'Total soal: ${recap.length}   •   '
            '"Jumlah Siswa" per soal dihitung dari siswa yang memiliki '
            'rincian jawaban untuk soal tersebut.',
            style: const pw.TextStyle(
              fontSize: 9,
              color: PdfColors.grey700,
            ),
          ),
        ],
      ),
    );

    return doc.save();
  }

  /// Builds the recap PDF and writes `Rekap_Koreksi_LJK_UAS.pdf` to the
  /// app documents directory. Returns the saved file (same flow as the
  /// CSV/Excel exports; the caller shares it with `share_plus`).
  Future<File> exportPdfFile({
    required List<Student> students,
    required Map<String, ScanResult> resultsById,
    AnswerKeyConfig? answerKeys,
    bool includeUnscanned = false,
  }) async {
    final bytes = await buildPdf(
      students: students,
      resultsById: resultsById,
      answerKeys: answerKeys,
      includeUnscanned: includeUnscanned,
    );
    final dir = await _directoryProvider();
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final file =
        File('${dir.path}${Platform.pathSeparator}$exportPdfFileName');
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }
}
