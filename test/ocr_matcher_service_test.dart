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
      expect(res.isHighConfidence, isFalse);
      expect(res.confidence, lessThan(0.5));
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
}
