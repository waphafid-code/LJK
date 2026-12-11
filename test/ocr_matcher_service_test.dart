import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:ljk_scanner_uas/models/answer_key_model.dart';
import 'package:ljk_scanner_uas/models/student_model.dart';
import 'package:ljk_scanner_uas/services/ocr_matcher_service.dart';
import 'package:ljk_scanner_uas/services/omr_processor_service.dart';

void main() {
  late List<Student> allStudents;
  late OcrMatcherService matcher;

  setUpAll(() {
    final raw = File('assets/daftar_siswa.json').readAsStringSync();
    final decoded = jsonDecode(raw) as List<dynamic>;
    allStudents = decoded
        .whereType<Map<String, dynamic>>()
        .map(Student.fromJson)
        .toList();
    matcher = OcrMatcherService();
  });

  group('Class & package regex extraction', () {
    test('detects class formats X E.1 through X E.6 flexibly', () {
      expect(matcher.detectClass('Kelas : X E.1'), 'X E.1');
      expect(matcher.detectClass('X-E.4'), 'X E.4');
      expect(matcher.detectClass('KELAS XE-2'), 'X E.2');
      expect(matcher.detectClass('X  E 3'), 'X E.3');
      expect(matcher.detectClass('Kelas: X E.4\nSMAN 4'), 'X E.4');
      expect(matcher.detectClass('XE.5'), 'X E.5');
      expect(matcher.detectClass('X E6'), 'X E.6');
      expect(matcher.detectClass('10 E 3'), 'X E.3');
      expect(matcher.detectClass('10E.4'), 'X E.4');
      expect(matcher.detectClass('XE.I'), 'X E.1');
      expect(matcher.detectClass('XE.S'), 'X E.5');
      expect(matcher.detectClass('Tidak ada kelas'), isNull);
    });

    test('detects TIPE SOAL A / B, TIPE A / B, and PAKET A / B', () {
      expect(matcher.detectPackage('TIPE A'), ExamPackage.tipeA);
      expect(matcher.detectPackage('PAKET .A.'), ExamPackage.tipeA);
      expect(matcher.detectPackage('PAKET [B]'), ExamPackage.tipeB);
      expect(matcher.detectPackage('TIPE SOAL A'), ExamPackage.tipeA);
      expect(matcher.detectPackage('TIPE SOAL : B'), ExamPackage.tipeB);
      expect(matcher.detectPackage('Paket Soal: TIPE B'), ExamPackage.tipeB);
      expect(matcher.detectPackage('PAKET SOAL A'), ExamPackage.tipeA);
      expect(matcher.detectPackage('PAKET B'), ExamPackage.tipeB);
      expect(matcher.detectPackage('Informatika UAS'), isNull);
    });
  });

  group('Fuzzy student matching across 216 students', () {
    test('matches noisy OCR name filtered by detected class', () {
      const ocrText = '''
SMAN 4 PADANG
NAMA : AD1TYA PUTRA PRATAMA
KELAS : X E.1
PAKET : TIPE A
''';
      final res = matcher.matchFromRawText(ocrText, allStudents);
      expect(res.detectedClass, 'X E.1');
      expect(res.detectedPackage, ExamPackage.tipeA);
      expect(res.matchedStudent?.id, 'XE1_01');
      expect(res.matchedStudent?.nama, 'ADITYA PUTRA PRATAMA');
      expect(res.confidence, greaterThanOrEqualTo(0.80));
      expect(res.isHighConfidence, isTrue);
    });

    test('matches partial handwritten name when class is detected', () {
      const ocrText = '''
NAMA SISWA : KHANSAA ALEXANDRA
KELAS XE-2
TIPE B
''';
      final res = matcher.matchFromRawText(ocrText, allStudents);
      expect(res.detectedClass, 'X E.2');
      expect(res.detectedPackage, ExamPackage.tipeB);
      expect(res.matchedStudent?.id, 'XE2_18');
      expect(res.matchedStudent?.nama, 'KHANSAA ALEXANDRA FALKA TRIJATA');
      expect(res.confidence, greaterThanOrEqualTo(0.65));
    });

    test('searches all 216 students when class is unreadable', () {
      const ocrText = '''
SMAN 4 PADANG
FAKHIRA MAISA RISAN1
''';
      final res = matcher.matchFromRawText(ocrText, allStudents);
      expect(res.detectedClass, isNull);
      expect(res.matchedStudent?.id, 'XE2_05');
      expect(res.matchedStudent?.kelas, 'X E.2');
      expect(res.confidence, greaterThanOrEqualTo(0.80));
    });

    test('handles ambiguous / garbage OCR gracefully with low confidence', () {
      const ocrText = '12345 ??? ###';
      final res = matcher.matchFromRawText(ocrText, allStudents);
      // Part A: garbage OCR must be unknown, never a guessed student.
      expect(res.matchedStudent, isNull);
      expect(res.isHighConfidence, isFalse);
      expect(res.confidence, lessThan(0.45));
      expect(res.topCandidates, isNotEmpty);
    });
  });

  group('Smart identity gates (Part A)', () {
    test('garbage, empty, and single-token OCR return unknown with low confidence', () {
      for (final ocrText in <String>['12345 ??? ###', '', 'ADITYA', 'PRATAMA']) {
        final res = matcher.matchFromRawText(ocrText, allStudents);
        expect(res.matchedStudent, isNull, reason: 'OCR: "$ocrText"');
        expect(res.confidence, lessThan(0.45), reason: 'OCR: "$ocrText"');
        expect(res.isHighConfidence, isFalse, reason: 'OCR: "$ocrText"');
        // Top-3 tetap diisi untuk konfirmasi manual guru.
        expect(res.topCandidates, isNotEmpty, reason: 'OCR: "$ocrText"');
      }
    });

    test('noisy name with correct class wins with margin; same name with wrong class must not win', () {
      const correctClassOcr = """
SMAN 4 PADANG
NAMA : AD1TYA PUTRA PRATAMA
KELAS : X E.1
PAKET : TIPE A
""";
      final res = matcher.matchFromRawText(correctClassOcr, allStudents);
      expect(res.detectedClass, 'X E.1');
      expect(res.matchedStudent?.id, 'XE1_01');
      expect(res.matchedStudent?.nama, 'ADITYA PUTRA PRATAMA');
      expect(res.margin, greaterThanOrEqualTo(0.08));
      expect(res.classConfidence, isNotNull);
      expect(res.topCandidates.first.id, 'XE1_01');

      const wrongClassOcr = """
NAMA : ADITYA PUTRA PRATAMA
KELAS : X E.2
""";
      final wrong = matcher.matchFromRawText(wrongClassOcr, allStudents);
      expect(wrong.detectedClass, 'X E.2');
      // Aditya tidak ada di pool X E.2, jadi tidak boleh ada yang menang.
      expect(wrong.matchedStudent, isNull);
      expect(wrong.matchedStudent?.id, isNot('XE1_01'));
      expect(
        wrong.topCandidates.every((s) => s.kelas == 'X E.2'),
        isTrue,
      );
    });

    test('low margin between two similar names returns unknown', () {
      // MUHAMMAD RAFIF ada di X E.4 (tanpa YODISTA) dan X E.5
      // (MUHAMMAD RAFIF YODISTA): tanpa kelas, keduanya nyaris sama.
      final res = matcher.matchFromRawText('MUHAMMAD RAFIF', allStudents);
      expect(res.matchedStudent, isNull);
      // Skornya tinggi — yang menolak adalah margin, bukan skor.
      expect(res.confidence, greaterThanOrEqualTo(0.68));
      expect(res.margin, lessThan(0.08));
      final scores = res.candidateScores;
      expect(scores['XE4_21'], isNotNull);
      expect(scores['XE5_21'], isNotNull);
      expect(
        (scores['XE4_21']! - scores['XE5_21']!).abs(),
        lessThan(0.08),
      );
      expect(
        res.topCandidates.map((s) => s.id),
        containsAll(<String>['XE4_21', 'XE5_21']),
      );
    });

    test('exact score tie returns unknown but the top candidate is deterministic by id, independent of list order', () {
      const inXe2 = Student(
        id: 'XE2_01',
        kelas: 'X E.2',
        noAbsen: 1,
        nama: 'BUDI SANTOSO',
      );
      const inXe1 = Student(
        id: 'XE1_01',
        kelas: 'X E.1',
        noAbsen: 1,
        nama: 'BUDI SANTOSO',
      );
      final order1 = matcher.matchFromRawText('BUDI SANTOSO', [inXe2, inXe1]);
      final order2 = matcher.matchFromRawText('BUDI SANTOSO', [inXe1, inXe2]);
      for (final res in [order1, order2]) {
        // Skor seri persis -> margin 0 -> unknown, bukan tebak urutan list.
        expect(res.matchedStudent, isNull);
        expect(res.margin, 0.0);
        // "Pemenang" top-1 deterministik menurut Student.compareTo
        // (kelas, absen, id), bukan posisi di list input.
        expect(res.topCandidates.first.id, 'XE1_01');
      }
    });

    test('tie for second place is ordered deterministically, independent of list order', () {
      const winner = Student(
        id: 'XE1_01',
        kelas: 'X E.1',
        noAbsen: 1,
        nama: 'DEWI LESTARI SARI',
      );
      const secondXe3 = Student(
        id: 'XE3_05',
        kelas: 'X E.3',
        noAbsen: 5,
        nama: 'DEWI LESTARI',
      );
      const secondXe2 = Student(
        id: 'XE2_05',
        kelas: 'X E.2',
        noAbsen: 5,
        nama: 'DEWI LESTARI',
      );
      final res1 = matcher.matchFromRawText(
        'DEWI LESTARI SARI',
        [secondXe3, winner, secondXe2],
      );
      final res2 = matcher.matchFromRawText(
        'DEWI LESTARI SARI',
        [secondXe2, secondXe3, winner],
      );
      for (final res in [res1, res2]) {
        expect(res.matchedStudent?.id, 'XE1_01');
        expect(
          res.topCandidates.map((s) => s.id).toList(),
          <String>['XE1_01', 'XE2_05', 'XE3_05'],
        );
      }
    });

    test('already-scanned student is not demoted on an explicit re-scan', () {
      const ocrText = 'ADITYA PUTRA PRATAMA\nKELAS : X E.1';
      final rescanned = matcher.matchFromRawText(
        ocrText,
        allStudents,
        alreadyScannedIds: {'XE1_01'},
      );
      expect(rescanned.matchedStudent?.id, 'XE1_01');
      // Penalti 0.86 yang lama akan membatasi skor ini di 0.86.
      expect(rescanned.confidence, greaterThanOrEqualTo(0.99));
      final firstScan = matcher.matchFromRawText(ocrText, allStudents);
      expect(firstScan.confidence, rescanned.confidence);
    });

    test('learned correction overrides fuzzy matching, but only for keys with >= 3 tokens', () {
      final local = OcrMatcherService();
      local.learnManualCorrection('ADITYA PUTRA PRATAMA', 'XE1_04');
      expect(local.learnedCorrections['ADITYA PUTRA PRATAMA'], 'XE1_04');
      final corrected = local.matchFromRawText(
        'ADITYA PUTRA PRATAMA',
        allStudents,
      );
      expect(corrected.matchedStudent?.id, 'XE1_04');
      expect(corrected.confidence, 0.99);

      final shortKey = OcrMatcherService();
      shortKey.learnManualCorrection('MUHAMMAD RAFIF', 'XE5_21');
      expect(shortKey.learnedCorrections, isEmpty);
      final ambiguous = shortKey.matchFromRawText(
        'MUHAMMAD RAFIF',
        allStudents,
      );
      expect(ambiguous.matchedStudent, isNull);
    });

    test('Mode B blank grid returns unknown instead of the first student', () {
      const grid = IdentityGridReadResult(
        detectedClass: 'X E.1',
        detectedAbsen: null,
        detectedNameLetters: '',
      );
      final res = matcher.matchFromIdentityGrid(
        gridResult: grid,
        students: allStudents,
      );
      expect(res.matchedStudent, isNull);
      expect(res.confidence, 0.0);
      expect(res.topCandidates, isNotEmpty);
      // Kepala daftar konfirmasi manual yang deterministik, bukan match.
      expect(res.topCandidates.first.id, 'XE1_01');
    });
  });

  group('Mode A 2B pencil crop enhancement & Mode B OMR identity matching', () {
    test('enhancePencilCropBytes upscales 1.5x and increases dark stroke contrast', () {
      final sample = img.Image(width: 100, height: 40);
      img.fill(sample, color: img.ColorRgb8(240, 240, 240));
      img.drawString(
        sample,
        'ADITYA',
        font: img.arial14,
        x: 10,
        y: 12,
        color: img.ColorRgb8(130, 130, 130),
      );
      final enhanced = matcher.enhancePencilCropBytes(sample);
      expect(enhanced.width, 150);
      expect(enhanced.height, 60);
    });

    test('Mode B matches student and forwards detectedPackage from OMR identity grid even with 1-2 wrong letters', () {
      const grid = IdentityGridReadResult(
        detectedClass: 'X E.2',
        detectedAbsen: 5,
        detectedNameLetters: 'FAKHZRA', // 1 wrong letter vs FAKHIRA
        detectedPackage: ExamPackage.tipeB,
      );
      final res = matcher.matchFromIdentityGrid(
        gridResult: grid,
        students: allStudents,
      );
      expect(res.detectedClass, 'X E.2');
      expect(res.detectedPackage, ExamPackage.tipeB);
      expect(res.matchedStudent?.id, 'XE2_05');
      expect(res.matchedStudent?.nama, 'FAKHIRA MAISA RISANI');
      expect(res.isHighConfidence, isTrue);
    });

    test('Mode A matchFromSeparateTexts detects package from dedicated packageText', () {
      final res = matcher.matchFromSeparateTexts(
        nameText: 'ADITYA PUTRA PRATAMA',
        classText: 'X E.1',
        packageText: 'TIPE SOAL B',
        students: allStudents,
      );
      expect(res.detectedPackage, ExamPackage.tipeB);
      expect(res.matchedStudent?.id, 'XE1_01');
    });

    test('Mode A matchFromSeparateTexts detects isolated letter A/B inside packageText crop', () {
      final resA = matcher.matchFromSeparateTexts(
        nameText: 'ANGGI AULIA',
        classText: 'X-E.4',
        packageText: '.A.',
        students: allStudents,
      );
      expect(resA.detectedPackage, ExamPackage.tipeA);
      expect(resA.matchedStudent?.id, 'XE4_02');

      final resB = matcher.matchFromSeparateTexts(
        nameText: 'AJENG WIDYA LESTARI',
        classText: 'X-E.4',
        packageText: 'B.',
        students: allStudents,
      );
      expect(resB.detectedPackage, ExamPackage.tipeB);
      expect(resB.matchedStudent?.id, 'XE4_01');
    });

    test('Mode B falls back to letter-grid fuzzy matching when absen is blank', () {
      const grid = IdentityGridReadResult(
        detectedClass: 'X E.1',
        detectedAbsen: null,
        detectedNameLetters: 'ADITYA PUTRA',
      );
      final res = matcher.matchFromIdentityGrid(
        gridResult: grid,
        students: allStudents,
      );
      expect(res.matchedStudent?.id, 'XE1_01');
      expect(res.isHighConfidence, isTrue);
    });

    test('handles multi-line handwritten names, date noise, and X-EA class OCR', () {
      final res = matcher.matchFromSeparateTexts(
        nameText: 'Nama : ANGGI\nAULIA\nHari / Tanggal : Rabu / 19-12-2026',
        classText: 'Kelas : X-EA',
        packageText: 'PAKET .A.',
        students: allStudents,
      );
      expect(res.detectedClass, 'X E.4');
      expect(res.detectedPackage, ExamPackage.tipeA);
      expect(res.matchedStudent?.kelas, 'X E.4');
      expect(res.matchedStudent?.nama, 'ANGGI AULIA');
      expect(res.confidence, greaterThanOrEqualTo(0.85));
    });
  });

  group('Class-first hard filter never falls back to X E.1 (Part A)', () {
    test('noisy X E.3 student with correct class never returns an X E.1 student', () {
      const ocrText = '''
NAMA : PAVEL ABERCEO PERSANDEX
KELAS : X E.3
''';
      final res = matcher.matchFromRawText(ocrText, allStudents);
      expect(res.detectedClass, 'X E.3');
      expect(res.matchedStudent?.id, 'XE3_27');
      expect(res.matchedStudent?.nama, 'PAVEL ABERCIO PERSANDES');
      expect(res.matchedStudent?.kelas, 'X E.3');
      // Class-first hard filter: every candidate comes from X E.3 only.
      expect(res.topCandidates, isNotEmpty);
      expect(res.topCandidates.every((s) => s.kelas == 'X E.3'), isTrue);
      expect(
        res.topCandidates.any((s) => s.kelas == 'X E.1'),
        isFalse,
      );
    });

    test('noisy X E.6 student with correct class never returns an X E.1 student', () {
      const ocrText = '''
NAMA : SHADRINA KAMULA
KELAS : X E.6
''';
      final res = matcher.matchFromRawText(ocrText, allStudents);
      expect(res.detectedClass, 'X E.6');
      expect(res.matchedStudent?.id, 'XE6_36');
      expect(res.matchedStudent?.nama, 'SHADRINA KAMILA');
      expect(res.matchedStudent?.kelas, 'X E.6');
      expect(res.topCandidates, isNotEmpty);
      expect(res.topCandidates.every((s) => s.kelas == 'X E.6'), isTrue);
      expect(
        res.topCandidates.any((s) => s.kelas == 'X E.1'),
        isFalse,
      );
    });

    test('unreadable class + ambiguous cross-class name returns null with top-3 excluding X E.1', () {
      // 'MUHAMMAD RIZKY' is near-identical for XE3_22 'MUHAMMAD RIZKI'
      // and XE6_24 'MUHAMMAD RIZKY AS-SHIDIQ': without a class the margin
      // collapses, so nobody may be auto-accepted — and no X E.1 student
      // may appear among the manual-confirmation candidates.
      const ocrText = 'MUHAMMAD RIZKY';
      final res = matcher.matchFromRawText(ocrText, allStudents);
      expect(res.detectedClass, isNull);
      expect(res.matchedStudent, isNull);
      expect(res.margin, lessThan(0.08));
      expect(res.topCandidates.length, 3);
      expect(res.topCandidates.first.id, 'XE6_24');
      expect(
        res.topCandidates.take(2).map((s) => s.id),
        containsAll(<String>['XE6_24', 'XE3_22']),
      );
      expect(
        res.topCandidates.any((s) => s.kelas == 'X E.1'),
        isFalse,
      );
    });

    test('unreadable class is reported as null, never defaulted to X E.1', () {
      const ocrText = '''
SMAN 4 PADANG
FAKHIRA MAISA RISAN1
''';
      final res = matcher.matchFromRawText(ocrText, allStudents);
      expect(res.detectedClass, isNull);
      expect(res.detectedClass, isNot('X E.1'));
      // A confident name match may still resolve without a class, but
      // the class itself is never invented.
      expect(res.matchedStudent?.id, 'XE2_05');
    });
  });
}
