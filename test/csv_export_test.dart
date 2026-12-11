import 'package:csv/csv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ljk_scanner_uas/models/answer_key_model.dart';
import 'package:ljk_scanner_uas/models/scan_result_model.dart';
import 'package:ljk_scanner_uas/models/student_model.dart';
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
      blank: ofType.where((d) => d.status == AnswerStatus.blank).length,
      needsCheck:
          ofType.where((d) => d.status == AnswerStatus.needsCheck).length,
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
    // Comma in the name: must stay one CSV field (quoted), not split.
    nama: 'ADITYA, PUTRA PRATAMA',
  );
  const student2 = Student(
    id: 'XE1_02',
    kelas: 'X E.1',
    noAbsen: 2,
    nama: 'BUDI SANTOSO',
  );
  const student3 = Student(
    id: 'XE1_03',
    kelas: 'X E.1',
    noAbsen: 3,
    nama: 'CITRA LESTARI',
  );
  const unscanned = Student(
    id: 'XE1_04',
    kelas: 'X E.1',
    noAbsen: 4,
    nama: 'DEWI ANGGRAINI',
  );

  final students = <Student>[student1, student2, student3, unscanned];

  // Q1: student1 benar, student2 salah, student3 benar -> Benar=2 dari 3.
  // Every other question: all three correct.
  Map<String, ScanResult> threeResults() => <String, ScanResult>{
        student1.id: resultFor(
          student: student1,
          packageType: ExamPackage.tipeA,
          details: detailsFor(ExamPackage.tipeA, (_) => true),
        ),
        student2.id: resultFor(
          student: student2,
          packageType: ExamPackage.tipeA,
          details: detailsFor(ExamPackage.tipeA, (n) => n != 1),
        ),
        student3.id: resultFor(
          student: student3,
          packageType: ExamPackage.tipeB,
          details: detailsFor(ExamPackage.tipeB, (_) => true),
        ),
      };

  List<List<dynamic>> parseCsv(String csv) {
    // Strip the UTF-8 BOM the exporter prepends for Excel.
    final clean = csv.replaceFirst('\uFEFF', '');
    return const CsvToListConverter().convert(clean);
  }

  group('buildCsvContent', () {
    test('has Indonesian title block and headers', () {
      final service = StorageService(
        directoryProvider: () async => throw UnimplementedError(),
      );
      final csv = service.buildCsvContent(
        students: students,
        resultsById: threeResults(),
      );

      expect(csv, contains('Rekap Hasil Koreksi LJK'));
      expect(csv, contains('UAS Informatika - SMAN 4 Padang'));
      expect(csv, contains('Tanggal Export'));
      expect(csv, contains('Jumlah Siswa Discan'));
      expect(csv, contains('Benar Total'));
      expect(csv, contains('Salah Total'));
      expect(csv, contains('Kosong / Perlu Cek'));
      expect(csv, contains('Benar PG Biasa'));
      expect(csv, contains('Benar PG Kompleks'));
      expect(csv, contains('Benar B/S'));
      expect(csv, contains('Benar Menjodohkan'));
      expect(csv, contains('Nilai'));
      expect(csv, contains('REKAP PER SOAL'));
    });

    test('one row per scanned student; comma in name stays one field', () {
      final service = StorageService(
        directoryProvider: () async => throw UnimplementedError(),
      );
      final rows = parseCsv(
        service.buildCsvContent(
          students: students,
          resultsById: threeResults(),
        ),
      );

      final headerIdx =
          rows.indexWhere((r) => r.isNotEmpty && r.first == 'No');
      expect(headerIdx, isNot(-1));
      expect(
        rows[headerIdx].map((c) => c.toString()).toList(),
        StorageService.csvHeaders,
      );

      // Student rows run until the blank separator before REKAP PER SOAL.
      final studentRows = <List<dynamic>>[];
      for (var i = headerIdx + 1; i < rows.length; i++) {
        final row = rows[i];
        if (row.isEmpty || (row.length == 1 && row.first == '')) break;
        studentRows.add(row);
      }
      expect(studentRows, hasLength(3));

      final first = studentRows[0].map((c) => c.toString()).toList();
      expect(first[1], 'XE1_01'); // ID
      expect(first[2], 'ADITYA, PUTRA PRATAMA'); // Nama, comma intact
      expect(first[3], 'X E.1');
      expect(first[4], 'TIPE A');
      expect(first[5], '35'); // Benar Total
      expect(first[6], '0'); // Salah Total
      expect(first[7], '0'); // Kosong / Perlu Cek
      expect(first[12], '100.0'); // Nilai

      final second = studentRows[1].map((c) => c.toString()).toList();
      expect(second[5], '34'); // Benar Total (Q1 salah)
      expect(second[6], '1'); // Salah Total
      expect(second[12], '97.1'); // Nilai 34/35
    });

    test('includeUnscanned adds a BELUM row for unscanned students', () {
      final service = StorageService(
        directoryProvider: () async => throw UnimplementedError(),
      );
      final rows = parseCsv(
        service.buildCsvContent(
          students: students,
          resultsById: threeResults(),
          includeUnscanned: true,
        ),
      );

      final headerIdx =
          rows.indexWhere((r) => r.isNotEmpty && r.first == 'No');
      final studentRows = <List<dynamic>>[];
      for (var i = headerIdx + 1; i < rows.length; i++) {
        final row = rows[i];
        if (row.isEmpty || (row.length == 1 && row.first == '')) break;
        studentRows.add(row);
      }
      expect(studentRows, hasLength(4));
      final last = studentRows[3].map((c) => c.toString()).toList();
      expect(last[2], 'DEWI ANGGRAINI');
      expect(last[4], 'BELUM');
    });

    test('per-question recap counts match the stored details', () {
      final service = StorageService(
        directoryProvider: () async => throw UnimplementedError(),
      );
      final rows = parseCsv(
        service.buildCsvContent(
          students: students,
          resultsById: threeResults(),
        ),
      );

      final recapTitleIdx = rows.indexWhere(
        (r) => r.isNotEmpty && r.first == 'REKAP PER SOAL',
      );
      expect(recapTitleIdx, isNot(-1));
      expect(
        rows[recapTitleIdx + 1].map((c) => c.toString()).toList(),
        StorageService.csvPerQuestionHeaders,
      );

      final questionRows = rows.sublist(recapTitleIdx + 2);
      expect(questionRows, hasLength(35));

      // Q1: 2 of 3 students correct -> Benar=2, % Benar 66.7.
      final q1 = questionRows[0].map((c) => c.toString()).toList();
      expect(q1[0], '1');
      expect(q1[1], 'PG Biasa');
      expect(q1[2], 'C'); // Kunci Tipe A (defaults, soal 1)
      expect(q1[3], 'A'); // Kunci Tipe B (defaults, soal 1)
      expect(q1[4], '2'); // Jumlah Benar
      expect(q1[5], '1'); // Jumlah Salah
      expect(q1[6], '0'); // Jumlah Kosong / Perlu Cek
      expect(q1[7], '3'); // Jumlah Siswa
      expect(q1[8], '66.7'); // % Benar

      // Q2: all three correct -> 100%.
      final q2 = questionRows[1].map((c) => c.toString()).toList();
      expect(q2[4], '3');
      expect(q2[7], '3');
      expect(q2[8], '100.0');

      // Q16 (PG Kompleks): multi-option keys, comma-joined.
      final q16 = questionRows[15].map((c) => c.toString()).toList();
      expect(q16[1], 'PG Kompleks');
      expect(q16[2], 'A,C,E'); // Kunci Tipe A
      expect(q16[3], 'A,C,D'); // Kunci Tipe B
    });
  });

  group('buildQuestionRecap', () {
    test('counts blank / needs-check separately from wrong', () {
      final details = detailsFor(ExamPackage.tipeA, (_) => true);
      // Q2 left blank, Q3 flagged for manual review.
      final tweaked = details.map((d) {
        if (d.number == 2) {
          return QuestionDetailResult(
            number: d.number,
            type: d.type,
            detectedOptions: const <String>{},
            expectedOptions: d.expectedOptions,
            status: AnswerStatus.blank,
          );
        }
        if (d.number == 3) {
          return d.copyWith(status: AnswerStatus.needsCheck);
        }
        return d;
      }).toList();

      final recap = StorageService.buildQuestionRecap(
        resultsById: <String, ScanResult>{
          student1.id: resultFor(
            student: student1,
            packageType: ExamPackage.tipeA,
            details: tweaked,
          ),
        },
      );

      expect(recap, hasLength(35));
      expect(recap[1].correct, 0);
      expect(recap[1].wrong, 0);
      expect(recap[1].blankOrNeedsCheck, 1);
      expect(recap[1].totalStudents, 1);
      expect(recap[1].percentCorrect, 0);
      expect(recap[2].blankOrNeedsCheck, 1);
      expect(recap[2].percentCorrect, 0);
    });

    test('empty history still yields 35 rows with defaults and 0 counts', () {
      final recap = StorageService.buildQuestionRecap(
        resultsById: const <String, ScanResult>{},
      );
      expect(recap, hasLength(35));
      expect(recap[0].keyA, 'C');
      expect(recap[0].keyB, 'A');
      expect(recap[0].totalStudents, 0);
      expect(recap[0].percentCorrect, 0);
    });
  });
}
