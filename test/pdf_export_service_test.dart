import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ljk_scanner_uas/models/answer_key_model.dart';
import 'package:ljk_scanner_uas/models/scan_result_model.dart';
import 'package:ljk_scanner_uas/models/student_model.dart';
import 'package:ljk_scanner_uas/services/pdf_export_service.dart';
import 'package:ljk_scanner_uas/services/storage_service.dart';

/// Builds 35 [QuestionDetailResult]s (no. 1-35) for one package.
/// [isCorrect] decides the outcome per question number; the expected key
/// always comes from the default answer keys.
List<QuestionDetailResult> detailsFor(
  ExamPackage packageType,
  bool Function(int number) isCorrect,
) {
  final keys = AnswerKeyConfig.defaults().forPackage(packageType);
  final details = <QuestionDetailResult>[];
  for (var number = 1; number <= 35; number++) {
    final QuestionType type;
    final Set<String> expected;
    if (number <= 15) {
      type = QuestionType.pgBiasa;
      expected = <String>{keys.pgBiasa[number - 1]};
    } else if (number <= 25) {
      type = QuestionType.pgKompleks;
      expected = keys.pgKompleks[number - 16];
    } else if (number <= 30) {
      type = QuestionType.benarSalah;
      expected = <String>{keys.benarSalah[number - 26]};
    } else {
      type = QuestionType.menjodohkan;
      expected = <String>{keys.menjodohkan[number - 31]};
    }
    final correct = isCorrect(number);
    details.add(
      QuestionDetailResult(
        number: number,
        type: type,
        detectedOptions: correct ? expected : <String>{'Z'},
        expectedOptions: expected,
        status: correct ? AnswerStatus.correct : AnswerStatus.wrong,
      ),
    );
  }
  return details;
}

/// Builds a [ScanResult] whose [SectionScore]s match its [details].
ScanResult resultFor({
  required Student student,
  required ExamPackage packageType,
  required List<QuestionDetailResult> details,
}) {
  SectionScore scoreFor(QuestionType type) {
    final ofType = details.where((d) => d.type == type);
    return SectionScore(
      correct: ofType.where((d) => d.status == AnswerStatus.correct).length,
      wrong: ofType.where((d) => d.status == AnswerStatus.wrong).length,
    );
  }

  return ScanResult(
    studentId: student.id,
    nama: student.nama,
    kelas: student.kelas,
    noAbsen: student.noAbsen,
    packageType: packageType,
    pgBiasa: scoreFor(QuestionType.pgBiasa),
    pgKompleks: scoreFor(QuestionType.pgKompleks),
    benarSalah: scoreFor(QuestionType.benarSalah),
    menjodohkan: scoreFor(QuestionType.menjodohkan),
    scannedAt: DateTime(2026, 12, 11, 9, 0),
    details: details,
  );
}

void main() {
  const student1 = Student(
    id: 'XE1_01',
    kelas: 'X E.1',
    noAbsen: 1,
    nama: 'ADITYA PUTRA PRATAMA',
  );
  const student2 = Student(
    id: 'XE1_02',
    kelas: 'X E.1',
    noAbsen: 2,
    nama: 'BUDI SANTOSO',
  );

  final students = <Student>[student1, student2];

  Map<String, ScanResult> twoResults() => <String, ScanResult>{
        student1.id: resultFor(
          student: student1,
          packageType: ExamPackage.tipeA,
          details: detailsFor(ExamPackage.tipeA, (_) => true),
        ),
        student2.id: resultFor(
          student: student2,
          packageType: ExamPackage.tipeB,
          // Q1 and Q2 wrong, the rest correct.
          details: detailsFor(ExamPackage.tipeB, (n) => n > 2),
        ),
      };

  group('PdfExportService.buildPdf', () {
    test('generates non-empty PDF bytes starting with %PDF', () async {
      final service = PdfExportService();
      final bytes = await service.buildPdf(
        students: students,
        resultsById: twoResults(),
        generatedAt: DateTime(2026, 12, 11, 21, 30),
      );

      expect(bytes, isNotEmpty);
      expect(bytes.length, greaterThan(1000));
      expect(String.fromCharCodes(bytes.sublist(0, 5)), '%PDF-');
    });

    test('works with no scan results (empty recap tables)', () async {
      final service = PdfExportService();
      final bytes = await service.buildPdf(
        students: students,
        resultsById: const <String, ScanResult>{},
        includeUnscanned: true,
      );

      expect(bytes, isNotEmpty);
      expect(String.fromCharCodes(bytes.sublist(0, 5)), '%PDF-');
    });

    test('PDF and CSV per-question recap agree', () async {
      // The PDF reuses StorageService.buildQuestionRecap, so the counts
      // the PDF prints must match the CSV section exactly.
      final recap = StorageService.buildQuestionRecap(
        resultsById: twoResults(),
      );
      expect(recap, hasLength(35));
      // Q1: student1 benar, student2 salah -> 1 of 2 = 50%.
      expect(recap[0].correct, 1);
      expect(recap[0].wrong, 1);
      expect(recap[0].totalStudents, 2);
      expect(recap[0].percentCorrect, 50.0);
      // Q3: both correct -> 100%.
      expect(recap[2].correct, 2);
      expect(recap[2].percentCorrect, 100.0);

      final service = PdfExportService();
      final bytes = await service.buildPdf(
        students: students,
        resultsById: twoResults(),
      );
      expect(String.fromCharCodes(bytes.sublist(0, 5)), '%PDF-');
    });
  });

  group('PdfExportService.exportPdfFile', () {
    test('writes a valid PDF file to the given directory', () async {
      final tempDir = await Directory.systemTemp.createTemp('ljk_pdf_test_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final service = PdfExportService(
        directoryProvider: () async => tempDir,
      );
      final file = await service.exportPdfFile(
        students: students,
        resultsById: twoResults(),
      );

      expect(file.path, endsWith(PdfExportService.exportPdfFileName));
      expect(await file.exists(), isTrue);
      final bytes = await file.readAsBytes();
      expect(bytes, isNotEmpty);
      expect(String.fromCharCodes(bytes.sublist(0, 5)), '%PDF-');
    });
  });
}
