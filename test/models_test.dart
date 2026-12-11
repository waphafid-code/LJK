import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:ljk_scanner_uas/models/answer_key_model.dart';
import 'package:ljk_scanner_uas/models/layout_config_model.dart';
import 'package:ljk_scanner_uas/models/scan_result_model.dart';
import 'package:ljk_scanner_uas/models/student_model.dart';

void main() {
  group('Student model', () {
    test('serializes and deserializes JSON accurately', () {
      const student = Student(
        id: 'XE1_01',
        kelas: 'X E.1',
        noAbsen: 1,
        nama: 'ADITYA PUTRA PRATAMA',
      );
      final map = student.toJson();
      expect(map['id'], 'XE1_01');
      expect(map['kelas'], 'X E.1');
      expect(map['no_absen'], 1);
      expect(map['nama'], 'ADITYA PUTRA PRATAMA');

      final parsed = Student.fromJson(map);
      expect(parsed, equals(student));
    });

    test('sorts deterministically by kelas X E.1..X E.6 then noAbsen', () {
      final list = [
        const Student(id: 'XE2_01', kelas: 'X E.2', noAbsen: 1, nama: 'B'),
        const Student(id: 'XE1_10', kelas: 'X E.1', noAbsen: 10, nama: 'C'),
        const Student(id: 'XE1_02', kelas: 'X E.1', noAbsen: 2, nama: 'A'),
      ]..sort();

      expect(list.map((s) => s.id).toList(), ['XE1_02', 'XE1_10', 'XE2_01']);
    });
  });

  group('AnswerKeyConfig & parsing', () {
    test('defaults load 35 questions for both Tipe A and Tipe B', () {
      final config = AnswerKeyConfig.defaults();
      expect(config.fillThreshold, closeTo(0.42, 0.001));
      expect(config.tipeA.pgBiasa.length, 15);
      expect(config.tipeA.pgKompleks.length, 10);
      expect(config.tipeA.benarSalah.length, 5);
      expect(config.tipeA.menjodohkan.length, 5);
      expect(config.tipeA.totalQuestions, 35);
      expect(config.tipeA.validate().isValid, isTrue);

      expect(config.tipeB.totalQuestions, 35);
      expect(config.tipeB.validate().isValid, isTrue);
    });

    test('parses comma-separated and line-separated single choices', () {
      final parsed = PackageAnswerKey.parseSingleChoiceList(
        '1. a, 2. C\n3: b; D\nE',
        allowed: {'A', 'B', 'C', 'D', 'E'},
      );
      expect(parsed, ['A', 'C', 'B', 'D', 'E']);
    });

    test('parses complex multi-answer lines such as A,C, 16. A, C, D, and compact ACD', () {
      final parsed = PackageAnswerKey.parseComplexChoiceList(
        '16. A, C, D,\n17. ACD\n18: B,D\nA,E',
        allowed: {'A', 'B', 'C', 'D', 'E'},
      );
      expect(parsed, [
        {'A', 'C', 'D'},
        {'A', 'C', 'D'},
        {'B', 'D'},
        {'A', 'E'},
      ]);
    });

    test('hasIdenticalPackages detects accidental duplicate Tipe A and Tipe B keys', () {
      final defaults = AnswerKeyConfig.defaults();
      expect(defaults.hasIdenticalPackages, isFalse);

      final duplicated = defaults.copyWith(
        tipeB: defaults.tipeA.copyWith(packageType: ExamPackage.tipeB),
      );
      expect(duplicated.hasIdenticalPackages, isTrue);
    });

    test('validation rejects invalid option letters and empty lists', () {
      final invalid = PackageAnswerKey(
        packageType: ExamPackage.tipeA,
        pgBiasa: const ['A', 'Z'],
        pgKompleks: [
          {'A', 'B'},
          {},
        ],
        benarSalah: const ['B', 'X'],
        menjodohkan: const ['A'],
      );
      final result = invalid.validate();
      expect(result.isValid, isFalse);
      expect(result.errors.length, greaterThanOrEqualTo(3));
    });

    test('JSON round-trip preserves all keys and threshold', () {
      final original = AnswerKeyConfig.defaults().copyWith(fillThreshold: 0.45);
      final encoded = jsonEncode(original.toJson());
      final decoded = AnswerKeyConfig.fromJson(
        jsonDecode(encoded) as Map<String, dynamic>,
      );
      expect(decoded.fillThreshold, 0.45);
      expect(decoded.tipeA.pgBiasa, original.tipeA.pgBiasa);
      expect(decoded.tipeB.pgKompleks, original.tipeB.pgKompleks);
      expect(decoded.tipeB.menjodohkan, original.tipeB.menjodohkan);
    });
  });

  group('ScanResult model', () {
    test('computes totalBenar, totalSalah, and JSON round-trip', () {
      final result = ScanResult(
        studentId: 'XE1_01',
        nama: 'ADITYA PUTRA PRATAMA',
        kelas: 'X E.1',
        noAbsen: 1,
        packageType: ExamPackage.tipeA,
        pgBiasa: const SectionScore(correct: 12, wrong: 3, blank: 1),
        pgKompleks: const SectionScore(correct: 8, wrong: 2),
        benarSalah: const SectionScore(correct: 4, wrong: 1),
        menjodohkan: const SectionScore(correct: 5, wrong: 0),
        scannedAt: DateTime.utc(2026, 12, 10, 8, 30),
        ocrConfidence: 0.94,
      );

      expect(result.totalBenar, 29);
      expect(result.totalSalah, 6);

      final roundTrip = ScanResult.fromJson(result.toJson());
      expect(roundTrip.studentId, 'XE1_01');
      expect(roundTrip.packageType, ExamPackage.tipeA);
      expect(roundTrip.totalBenar, 29);
      expect(roundTrip.totalSalah, 6);
      expect(roundTrip.pgBiasa.blank, 1);
      expect(roundTrip.ocrConfidence, closeTo(0.94, 0.001));
    });
  });

  group('LayoutConfig model', () {
    test('defaults and JSON round-trip preserve Mode A/B identity, package zones, and SMAN 4 LJK multi-column geometry', () {
      final layout = LayoutConfig.defaults();
      expect(layout.menjodohkanColumnCount, 6);
      expect(layout.pgBiasaColumnCount, 3);
      expect(layout.pgBiasaRowsPerColumn, 10);
      expect(layout.pgKompleksTotalRows, 10);
      expect(layout.pgKompleksColumnCount, 6);
      expect(layout.benarSalahTotalRows, 10);
      expect(layout.menjodohkanTotalRows, 10);
      final updated = layout.copyWith(
        identityMode: IdentityReadMode.omrIdentityGrid,
        menjodohkanColumnCount: 5,
        pgBiasaColumnCount: 1,
        headerRect: layout.headerRect.copyWith(left: 0.08, height: 0.24),
        packageBoxRect: layout.packageBoxRect.copyWith(left: 0.62),
        identityPackageGridRect: layout.identityPackageGridRect.copyWith(top: 0.22),
      );
      final encoded = jsonEncode(updated.toJson());
      final decoded = LayoutConfig.fromJson(
        jsonDecode(encoded) as Map<String, dynamic>,
      );

      expect(decoded.identityMode, IdentityReadMode.omrIdentityGrid);
      expect(decoded.menjodohkanColumnCount, 5);
      expect(decoded.headerRect.left, closeTo(0.08, 0.0001));
      expect(decoded.headerRect.height, closeTo(0.24, 0.0001));
      expect(decoded.classBoxRect, layout.classBoxRect);
      expect(decoded.packageBoxRect.left, closeTo(0.62, 0.0001));
      expect(decoded.identityPackageGridRect.top, closeTo(0.22, 0.0001));
      expect(decoded.identityClassGridRect, layout.identityClassGridRect);
      expect(decoded.identityAbsenGridRect, layout.identityAbsenGridRect);
      expect(decoded.identityNameGridRect, layout.identityNameGridRect);
      expect(decoded.pgBiasaRect, layout.pgBiasaRect);
      expect(decoded.pgKompleksRect, layout.pgKompleksRect);
      expect(decoded.benarSalahRect, layout.benarSalahRect);
      expect(decoded.menjodohkanRect, layout.menjodohkanRect);
      expect(layout.copyWith(menjodohkanColumnCount: 99).menjodohkanColumnCount, 6);
      expect(layout.copyWith(menjodohkanColumnCount: 2).menjodohkanColumnCount, 5);
    });
  });
}
