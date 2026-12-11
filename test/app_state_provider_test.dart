import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:ljk_scanner_uas/models/answer_key_model.dart';
import 'package:ljk_scanner_uas/models/layout_config_model.dart';
import 'package:ljk_scanner_uas/models/scan_result_model.dart';
import 'package:ljk_scanner_uas/providers/app_state_provider.dart';
import 'package:ljk_scanner_uas/services/storage_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late StorageService storage;
  late AppStateProvider provider;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('ljk_provider_test_');
    storage = StorageService(directoryProvider: () async => tempDir);
    provider = AppStateProvider(storageService: storage);
    await provider.initialize();
  });

  tearDown(() async {
    provider.dispose();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('initializes with 216 students and default answer keys', () {
    expect(provider.students.length, 216);
    expect(provider.scannedCount, 0);
    expect(provider.activePackage, ExamPackage.tipeA);
    expect(provider.answerKeyConfig.tipeA.totalQuestions, 35);
    expect(provider.answerKeyConfig.tipeB.totalQuestions, 35);
  });

  test('saves, detects duplicate, overwrites, filters, and deletes scan records', () async {
    final res1 = ScanResult(
      studentId: 'XE1_01',
      nama: 'ADITYA PUTRA PRATAMA',
      kelas: 'X E.1',
      noAbsen: 1,
      packageType: ExamPackage.tipeA,
      pgBiasa: const SectionScore(correct: 11, wrong: 4),
      pgKompleks: const SectionScore(correct: 7, wrong: 3),
      benarSalah: const SectionScore(correct: 4, wrong: 1),
      menjodohkan: const SectionScore(correct: 5, wrong: 0),
      scannedAt: DateTime.utc(2026, 12, 10, 11, 0),
    );

    expect(provider.existingResultFor('XE1_01'), isNull);
    await provider.saveScanResult(res1);
    expect(provider.scannedCount, 1);
    expect(provider.existingResultFor('XE1_01')?.totalBenar, 27);

    // Overwrite duplicate
    final resUpdated = res1.copyWith(
      pgBiasa: const SectionScore(correct: 15, wrong: 0),
    );
    await provider.saveScanResult(resUpdated);
    expect(provider.scannedCount, 1);
    expect(provider.existingResultFor('XE1_01')?.totalBenar, 31);

    // Filter by class + scanned status
    final scannedXe1 = provider.filterStudents(
      kelas: 'X E.1',
      statusFilter: ScanFilterMode.scannedOnly,
    );
    expect(scannedXe1.length, 1);
    expect(scannedXe1.first.id, 'XE1_01');

    final unscannedXe1 = provider.filterStudents(
      kelas: 'X E.1',
      statusFilter: ScanFilterMode.unscannedOnly,
    );
    expect(unscannedXe1.length, 35);

    await provider.deleteScanResult('XE1_01');
    expect(provider.scannedCount, 0);
  });

  test('updates answer key and fill threshold persistently', () async {
    await provider.updateFillThreshold(0.46);
    expect(provider.answerKeyConfig.fillThreshold, closeTo(0.46, 0.001));

    final reinitialized = AppStateProvider(storageService: storage);
    await reinitialized.initialize();
    expect(reinitialized.answerKeyConfig.fillThreshold, closeTo(0.46, 0.001));
    reinitialized.dispose();
  });

  test('persists layout config, exports xlsx, and restores JSON backup', () async {
    final newLayout = provider.layoutConfig.copyWith(
      pgBiasaRect: const NormalizedRect(
        left: 0.12,
        top: 0.08,
        width: 0.35,
        height: 0.85,
      ),
    );
    await provider.updateLayoutConfig(newLayout);
    expect(provider.layoutConfig.pgBiasaRect.left, closeTo(0.12, 0.001));

    final xlsxFile = await provider.exportExcelFile();
    expect(await xlsxFile.exists(), isTrue);

    final backupFile = await provider.createBackupJsonFile();
    final backupContent = await backupFile.readAsString();
    await provider.updateLayoutConfig(LayoutConfig.defaults());
    expect(
      provider.layoutConfig.pgBiasaRect.left,
      closeTo(LayoutConfig.defaults().pgBiasaRect.left, 0.001),
    );

    await provider.restoreFromBackupJson(backupContent);
    expect(provider.layoutConfig.pgBiasaRect.left, closeTo(0.12, 0.001));
  });

  test('Mode B processCapturedImage identifies student from OMR identity grid', () async {
    final layout = LayoutConfig.defaults().copyWith(
      identityMode: IdentityReadMode.omrIdentityGrid,
    );
    await provider.updateLayoutConfig(layout);

    const w = 1000;
    const h = 1400;
    final canvas = img.Image(width: w, height: h);
    img.fill(canvas, color: img.ColorRgb8(248, 248, 248));

    void shade(NormalizedRect rect, int rows, int cols, int r, int c) {
      final cellW = (rect.width * w) / cols;
      final cellH = (rect.height * h) / rows;
      final x1 = (rect.left * w + c * cellW + cellW * 0.2).round();
      final y1 = (rect.top * h + r * cellH + cellH * 0.2).round();
      final x2 = (rect.left * w + (c + 1) * cellW - cellW * 0.2).round();
      final y2 = (rect.top * h + (r + 1) * cellH - cellH * 0.2).round();
      img.fillRect(
        canvas,
        x1: x1,
        y1: y1,
        x2: x2,
        y2: y2,
        color: img.ColorRgb8(40, 40, 40),
      );
    }

    // Class X E.1 (row 0), Absen 01 (tens 0, units 1), Name ADITYA
    shade(layout.identityClassGridRect, 6, 1, 0, 0);
    shade(layout.identityAbsenGridRect, 10, 2, 0, 0);
    shade(layout.identityAbsenGridRect, 10, 2, 1, 1);
    const name = 'ADITYA';
    for (var col = 0; col < name.length; col++) {
      shade(layout.identityNameGridRect, 26, 12, name.codeUnitAt(col) - 65, col);
    }

    final bytes = Uint8List.fromList(img.encodeJpg(canvas, quality: 92));
    final draft = await provider.processCapturedImage(bytes);

    expect(draft.selectedStudent?.id, 'XE1_01');
    expect(draft.hasIdentifiedStudent, isTrue);
    expect(draft.canSave, isTrue);
    expect(draft.isRescan, isFalse);
    expect(draft.ocrMatch.detectedClass, 'X E.1');
    expect(draft.ocrMatch.isHighConfidence, isTrue);
    expect(draft.manualTogglePackage, ExamPackage.tipeA);
    expect(draft.wasPackageAutoAdjusted, isFalse);
  });

  test('auto-detects TIPE B from LJK and switches answer key automatically when toggle was TIPE A', () async {
    final layout = LayoutConfig.defaults().copyWith(
      identityMode: IdentityReadMode.omrIdentityGrid,
    );
    await provider.updateLayoutConfig(layout);
    expect(provider.activePackage, ExamPackage.tipeA);

    const w = 1000;
    const h = 1400;
    final canvas = img.Image(width: w, height: h);
    img.fill(canvas, color: img.ColorRgb8(248, 248, 248));

    void shade(NormalizedRect rect, int rows, int cols, int r, int c) {
      final cellW = (rect.width * w) / cols;
      final cellH = (rect.height * h) / rows;
      final x1 = (rect.left * w + c * cellW + cellW * 0.2).round();
      final y1 = (rect.top * h + r * cellH + cellH * 0.2).round();
      final x2 = (rect.left * w + (c + 1) * cellW - cellW * 0.2).round();
      final y2 = (rect.top * h + (r + 1) * cellH - cellH * 0.2).round();
      img.fillRect(
        canvas,
        x1: x1,
        y1: y1,
        x2: x2,
        y2: y2,
        color: img.ColorRgb8(40, 40, 40),
      );
    }

    shade(layout.identityClassGridRect, 6, 1, 0, 0);
    shade(layout.identityAbsenGridRect, 10, 2, 0, 0);
    shade(layout.identityAbsenGridRect, 10, 2, 1, 1);
    const name = 'ADITYA';
    for (var col = 0; col < name.length; col++) {
      shade(layout.identityNameGridRect, 26, 12, name.codeUnitAt(col) - 65, col);
    }
    shade(layout.identityPackageGridRect, 1, 2, 0, 1);

    final bytes = Uint8List.fromList(img.encodeJpg(canvas, quality: 92));
    final draft = await provider.processCapturedImage(bytes);

    expect(draft.manualTogglePackage, ExamPackage.tipeA);
    expect(draft.detectedSheetPackage, ExamPackage.tipeB);
    expect(draft.packageType, ExamPackage.tipeB);
    expect(draft.wasPackageAutoAdjusted, isTrue);
    expect(draft.isPackageAutoDetected, isTrue);
    expect(draft.selectedStudent?.id, 'XE1_01');
    expect(draft.canSave, isTrue);
    expect(draft.requiresManualStudentConfirmation, isFalse);
    expect(provider.activePackage, ExamPackage.tipeB);
  });

  test('leaves the student unidentified and unsaveable when OCR confidence is below 0.68 on blank sheet', () async {
    final canvas = img.Image(width: 400, height: 600);
    img.fill(canvas, color: img.ColorRgb8(245, 245, 245));
    final bytes = Uint8List.fromList(img.encodeJpg(canvas, quality: 85));
    final draft = await provider.processCapturedImage(bytes);
    // No fallback to students.first: a blank sheet must not become Aditya.
    expect(draft.selectedStudent, isNull);
    expect(draft.hasIdentifiedStudent, isFalse);
    expect(draft.hasConfidentIdentity, isFalse);
    expect(draft.canSave, isFalse);
    expect(draft.requiresManualStudentConfirmation, isTrue);
    expect(draft.ocrMargin, 0.0);
    expect(() => draft.toScanResult(), throwsStateError);
  });

  test('defaults match official Tipe A/B keys and auto-migrate legacy swapped keys', () async {
    final defaults = AnswerKeyConfig.defaults();
    expect(defaults.tipeA.pgBiasa.take(5).toList(), ['C', 'A', 'E', 'B', 'D']);
    expect(defaults.tipeA.menjodohkan, ['D', 'F', 'A', 'E', 'B']);
    expect(defaults.tipeB.pgBiasa.take(5).toList(), ['A', 'C', 'B', 'C', 'B']);
    expect(defaults.tipeB.menjodohkan, ['A', 'B', 'C', 'D', 'E']);

    final swappedLegacy = AnswerKeyConfig(
      tipeA: defaults.tipeB.copyWith(packageType: ExamPackage.tipeA),
      tipeB: defaults.tipeA.copyWith(packageType: ExamPackage.tipeB),
      fillThreshold: 0.44,
    );
    await storage.saveAnswerKeys(swappedLegacy);
    final migrated = await storage.loadAnswerKeys();
    expect(migrated.tipeA.pgBiasa, defaults.tipeA.pgBiasa);
    expect(migrated.tipeB.pgBiasa, defaults.tipeB.pgBiasa);
    expect(migrated.fillThreshold, closeTo(0.44, 0.001));
  });
}
